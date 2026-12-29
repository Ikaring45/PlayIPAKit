import Foundation

extension UIKitGuest {
    // UIFont instances constructed by the bridge are immutable system fonts.
    // Older label-created fonts may only store the size.
    private struct SystemFont:Hashable {
        let size:Double, weight:Double, italic:Bool

        init(_ fields:[String:Int]?) throws {
            size = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["size"] ?? Int(17.0.bitPattern)))
            weight = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["weight"] ?? 0))
            italic = fields?["italic"] == 1
            guard size > 0, size <= 4096, weight.isFinite else { throw Stop("フォント値が不正です") }
        }

        // Stable face aliases for the guest, independent of installed host fonts.
        var name:String {
            let face:String
            switch weight {
            case ..<(-0.7): face = "Ultralight"
            case ..<(-0.5): face = "Thin"
            case ..<(-0.2): face = "Light"
            case ..<0.115: face = italic ? "" : "Regular"
            case ..<0.265: face = "Medium"
            case ..<0.35: face = "Semibold"
            case ..<0.48: face = "Bold"
            case ..<0.59: face = "Heavy"
            default: face = "Black"
            }
            return ".SFUI-" + face + (italic ? "Italic" : "")
        }
    }

    func fontMetricCall(_ selector:String,_ object:Int,_ arg:Int) throws -> Bool {
        guard objects[object] == "UIFont" else { return false }
        let font = try SystemFont(attributes[object])
        // Portable layout estimates. Keep the line box identical to the
        // guest UILabel and SwiftUI text measurement. Approximate the baseline
        // and glyph heights in em units, assigning rounding space to leading.
        let line = ceil(font.size * 1.28), ascent = font.size * 0.96, descent = -font.size * 0.24
        let value:Double
        switch selector {
        case "lineHeight": value = line
        case "ascender": value = ascent
        case "descender": value = descent
        case "capHeight": value = font.size * 0.72
        case "xHeight": value = font.size * 0.52
        case "leading": value = line - ascent + descent
        case "fontName","familyName":
            if let cached = attributes[object]?[selector] { cpu.x[0] = cached }
            else {
                let name = try modelText(selector == "fontName" ? font.name : ".AppleSystemUIFont")
                attributes[object,default:[:]][selector] = name
                cpu.x[0] = name
            }
            return true
        case "fontWithSize:":
            let requested = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard (0...4096).contains(requested) else { throw Stop("フォントサイズが不正です") }
            let size = requested == 0 ? 17.0 : requested
            if size == font.size { cpu.x[0] = object; return true }
            let resized = try make("UIFont")
            attributes[resized] = ["size":Int(truncatingIfNeeded:size.bitPattern),
                                   "weight":Int(truncatingIfNeeded:font.weight.bitPattern),
                                   "italic":font.italic ? 1 : 0]
            cpu.x[0] = resized
            return true
        case "isEqual:":
            guard objects[arg] == "UIFont" else { cpu.x[0] = 0; return true }
            cpu.x[0] = try font == SystemFont(attributes[arg]) ? 1 : 0
            return true
        case "hash":
            cpu.x[0] = font.hashValue
            return true
        default: return false
        }
        cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
        cpu.fpHigh[0] = 0
        return true
    }
}
