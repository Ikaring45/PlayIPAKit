import Foundation

extension UIKitGuest {
    // Only the face aliases emitted by GuestFontMetrics are available by name.
    // A nil result lets the guest choose its own fallback for bundled fonts.
    private static let systemFaceWeights: [String:Double] = [
        "Ultralight": -0.8, "Thin": -0.6, "Light": -0.4, "Regular": 0,
        "Medium": 0.23, "Semibold": 0.3, "Bold": 0.4, "Heavy": 0.56, "Black": 0.62
    ]

    func fontDescriptorCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        func requestedSize(_ fallback:Double) throws -> Double {
            let size = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard (0...4096).contains(size) else { throw Stop("フォントサイズが不正です") }
            return size == 0 ? fallback : size
        }
        func create(_ name:String,_ size:Double,_ weight:Double,_ italic:Bool) throws -> Int {
            guard size > 0, size <= 4096, weight.isFinite else { throw Stop("フォント値が不正です") }
            let result = try make(name)
            attributes[result] = ["size":Int(truncatingIfNeeded:size.bitPattern),
                                  "weight":Int(truncatingIfNeeded:weight.bitPattern),
                                  "italic":italic ? 1 : 0]
            return result
        }
        if kind == "UIFont", selector == "fontWithName:size:" {
            let name = try text(arg)
            guard name.hasPrefix(".SFUI-") else { cpu.x[0] = 0; return true }
            var face = String(name.dropFirst(6))
            let italic = face.hasSuffix("Italic")
            if italic {
                face.removeLast(6)
                if face == "Regular" { cpu.x[0] = 0; return true }
                if face.isEmpty { face = "Regular" }
            }
            guard let weight = Self.systemFaceWeights[face] else { cpu.x[0] = 0; return true }
            cpu.x[0] = try create("UIFont",requestedSize(17),weight,italic)
            return true
        }
        if kind == "UIFontDescriptor", selector == "fontDescriptorWithFontAttributes:" {
            guard type(arg) == "NSDictionary" || type(arg) == "NSMutableDictionary" else {
                throw Stop("フォント属性の辞書が必要です")
            }
            let fields = collection.dictionaries[arg] ?? [:]
            func scalar(_ ref:Int?,_ fallback:Double) throws -> Double {
                guard let ref else { return fallback }
                if let value = collection.floating[ref] { return value }
                guard let n = try numberValue(ref) else { throw Stop("フォント属性の数値が不正です") }
                return Double(n)
            }
            var traits = [String:Int]()
            if let ref = fields["sNSFontTraitsAttribute"] {
                guard type(ref) == "NSDictionary" || type(ref) == "NSMutableDictionary" else {
                    throw Stop("フォント特性の辞書が必要です")
                }
                traits = collection.dictionaries[ref] ?? [:]
            }
            let size = try scalar(fields["sNSFontSizeAttribute"],17)
            let symbolic = try numberValue(traits["sNSCTFontSymbolicTrait"] ?? 0) ?? 0
            let weight = try scalar(traits["sNSCTFontWeightTrait"],symbolic & 2 == 0 ? 0 : 0.4)
            // Use system metrics if the requested family is unavailable.
            // A zero size passed later to fontWithDescriptor:size: retains this size.
            let slant = try scalar(traits["sNSCTFontSlantTrait"],symbolic & 1 == 0 ? 0 : 0.2)
            let width = try scalar(traits["sNSCTFontWidthTrait"],0)
            guard width.isFinite, slant.isFinite else { throw Stop("フォント特性が不正です") }
            let result = try create("UIFontDescriptor",size == 0 ? 17 : size,weight,slant != 0 || symbolic & 1 != 0)
            attributes[result]?["width"] = Int(truncatingIfNeeded:width.bitPattern)
            attributes[result]?["slant"] = Int(truncatingIfNeeded:slant.bitPattern)
            if let ref = fields["sNSFontFamilyAttribute"] { attributes[result]?["family"] = ref }
            cpu.x[0] = result
            return true
        }
        let source:Int
        switch (kind,selector) {
        case ("UIFont","fontDescriptor"):
            guard objects[object] == "UIFont" else { return false }
            if let descriptor = attributes[object]?["fontDescriptor"] {
                cpu.x[0] = descriptor
                return true
            }
            source = object
        case ("UIFont","fontWithDescriptor:size:"):
            guard objects[arg] == "UIFontDescriptor" else { throw Stop("フォント記述子が不正です") }
            source = arg
        case ("UIFontDescriptor","objectForKey:"), ("UIFontDescriptor","fontDescriptorWithSymbolicTraits:"),
             ("UIFontDescriptor","symbolicTraits"), ("UIFontDescriptor","pointSize"),
             ("UIFontDescriptor","copy"), ("UIFontDescriptor","copyWithZone:"):
            guard objects[object] == "UIFontDescriptor" else { return false }
            source = object
        default: return false
        }
        guard let fields = attributes[source], let bits = fields["size"] else {
            throw Stop("システムフォントの情報がありません")
        }
        let size = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
        let weight = Double(bitPattern:UInt64(truncatingIfNeeded:fields["weight"] ?? 0))
        guard size > 0, size <= 4096, weight.isFinite else { throw Stop("フォント値が不正です") }
        let italic = fields["italic"] == 1, bold = weight >= 0.35
        func derived(_ kind:String,_ size:Double,_ weight:Double,_ useItalic:Bool) throws -> Int {
            let result = try create(kind,size,weight,useItalic)
            attributes[result]?["family"] = fields["family"]
            attributes[result]?["width"] = fields["width"]
            if useItalic == italic { attributes[result]?["slant"] = fields["slant"] }
            return result
        }
        switch selector {
        case "objectForKey:":
            let key = try text(arg)
            switch key {
            case "NSFontSizeAttribute": cpu.x[0] = try boxedScalar(size)
            case "NSFontFamilyAttribute": cpu.x[0] = fields["family"] ?? 0
            case "NSFontTraitsAttribute":
                if let traits = fields["traits"] { cpu.x[0] = traits; break }
                let traits = try make("NSDictionary")
                let slant = fields["slant"].map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) } ?? (italic ? 0.2 : 0)
                collection.dictionaries[traits] = [
                    "sNSCTFontWeightTrait":try boxedScalar(weight),
                    "sNSCTFontSlantTrait":try boxedScalar(slant),
                    "sNSCTFontWidthTrait":try boxedScalar(Double(bitPattern:UInt64(truncatingIfNeeded:fields["width"] ?? 0))),
                    "sNSCTFontSymbolicTrait":try boxedScalar((italic ? 1 : 0)+(bold ? 2 : 0))
                ]
                attributes[object]?["traits"] = traits
                cpu.x[0] = traits
            default: cpu.x[0] = 0
            }
        case "fontDescriptor":
            let descriptor = try derived("UIFontDescriptor",size,weight,italic)
            attributes[object]?["fontDescriptor"] = descriptor
            cpu.x[0] = descriptor
        case "fontWithDescriptor:size:":
            cpu.x[0] = try derived("UIFont",requestedSize(size),weight,italic)
        case "symbolicTraits": cpu.x[0] = (italic ? 1 : 0) | (bold ? 2 : 0)
        case "fontDescriptorWithSymbolicTraits:":
            // Replace the trait set. Keep the exact weight unless bold changes.
            let traits = UInt32(truncatingIfNeeded:arg)
            guard traits <= 3 else { cpu.x[0] = 0; return true }
            let wantsBold = traits & 2 != 0
            let nextWeight = wantsBold == bold ? weight : (wantsBold ? 0.4 : 0)
            cpu.x[0] = try derived("UIFontDescriptor",size,nextWeight,traits & 1 != 0)
        case "pointSize":
            cpu.fp[0] = bits
            cpu.fpHigh[0] = 0
        default: cpu.x[0] = object // Immutable descriptor copy.
        }
        return true
    }
}
