import Foundation

enum GuestDictionaryLayout: Equatable {
    case stringArray, stringAny, nsStringKeyAny, hashableBlock
    case wordEnumWeak(key:Int,wrapper:Int,protocolName:String)
    case classProtocolArray(key:Int,protocolName:String)
    case numberProtocol(protocolName:String)
    case numberDataBlock(protocolName:String)
    var hasWordPair:Bool {
        switch self {
        case .wordEnumWeak, .classProtocolArray, .numberProtocol, .numberDataBlock: return true
        default: return false
        }
    }
    var keyStride:Int { self == .hashableBlock ? 40 : (hasWordPair || self == .nsStringKeyAny ? 8 : 16) }
    var valueStride:Int { hasWordPair || self == .stringArray || self == .hashableBlock ? 8 : 32 }
}

struct GuestDictionaryStorage {
    let layout:GuestDictionaryLayout
    let metadata:Int, buckets:Int, scale:Int, keys:Int, values:Int
    var capacity:Int { buckets*3/4 }
}

extension UIKitGuest {
    // Complete imported single-reference structs have a statically initialized
    // metadata candidate. Do not publish a candidate with a pending initializer.
    func foreignReferenceType(_ candidate:Int) throws -> Int {
        guard candidate != 0, try cpu.read(candidate,8) == 0x200 else {
            throw Stop("未対応の Swift 外部型")
        }
        let desc = try cpu.read(candidate &+ 8,8)
        guard try image.load(desc,4) & 0x30000 == 0x20000,
              try image.load(desc &+ 28,4) == 0,
              try isNSStringWrapper(desc) else { throw Stop("未対応の Swift 外部型レイアウト") }
        if let existing = ui.foreignTypes[desc] { return existing }
        ui.foreignTypes[desc] = candidate
        return candidate
    }

    // Objective-C block accepting optional Data and producing an optional
    // imported Objective-C protocol reference. Resolve the symbolic reference
    // to Data before deciding how many words the stored value occupies.
    func numberDataBlockShape(_ p:Int,length:Int,tuple:Bool) throws -> String? {
        let prefix = tuple ? "So8NSNumberC_So" : "So8NSNumberCSo"
        let suffix = tuple ? "SgXBt" : "SgXBG"
        let firstLength = length-10
        guard (prefix.count+6...512).contains(firstLength),
              try image.load(p,1) == 83,
              let head = try? image.string(image.offset(p),limit:firstLength),
              head.utf8.count == firstLength, head.hasPrefix(prefix), head.hasSuffix("_pSg"),
              try image.load(p &+ firstLength,1) == 2,
              try image.string(image.offset(p &+ firstLength &+ 5),limit:5) == suffix else { return nil }
        let offset = p &+ firstLength &+ 1
        let relative = Int(Int32(truncatingIfNeeded:try image.load(offset,4)))
        guard image.imports[offset &+ relative] == "_$s10Foundation4DataVMn" else { return nil }
        let body = head.dropFirst(prefix.count).dropLast(4)
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        let name = String(body.dropFirst(digits.count))
        guard !name.isEmpty, digits.first != "0", Int(digits) == name.utf8.count,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        return name
    }

    func dictionaryLayout(_ p:Int,length:Int) throws -> GuestDictionaryLayout? {
        guard (11...512).contains(length), try image.load(p,1) == 2 else { return nil }
        func relative(_ a:Int) throws -> Int {
            let delta = Int(Int32(truncatingIfNeeded:try image.load(a,4)))
            return delta == 0 ? 0 : a &+ delta
        }
        guard try image.imports[relative(p &+ 1)] == "_$ss18_DictionaryStorageCMn",
              try image.load(p &+ 5,1) == 121 else { return nil }
        if length >= 26, try image.load(p &+ length &- 1,1) == 71,
           let value = try? weakShape(p &+ 11,length:length-12), !value.optional,
           let key = try? localDescriptor(p &+ 6), (try? isWordEnum(key)) == true {
            return .wordEnumWeak(key:key,wrapper:value.wrapper,protocolName:value.protocolName)
        }
        if let name = try? numberDataBlockShape(p &+ 6,length:length-6,tuple:false) {
            return .numberDataBlock(protocolName:name)
        }
        // NSNumber and a single imported Objective-C protocol existential
        // are both one pointer wide. Exclude compositions and optional values.
        if length >= 25, try image.load(p &+ 6,2) == 0x6f53,
           let shape = try? image.string(image.offset(p &+ 6),limit:length-6),
           shape.utf8.count == length-6, shape.hasPrefix("So8NSNumberCSo"), shape.hasSuffix("_pG") {
            let body = shape.dropFirst("So8NSNumberCSo".count).dropLast(3)
            let digits = body.prefix { $0.isASCII && $0.isNumber }
            let name = body.dropFirst(digits.count)
            guard !name.isEmpty, digits.first != "0", Int(digits) == name.utf8.count,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            return .numberProtocol(protocolName:String(name))
        }
        // A local class reference paired with Array<any ImportedProtocol>.
        // Both the object key and the array's storage reference are one word.
        if length >= 22, let key = try? localDescriptor(p &+ 6),
           let flags = try? image.load(key,4), flags & 0x9f == 16,
           let suffix = try? image.string(image.offset(p &+ 11),limit:length-11),
           suffix.utf8.count == length-11, suffix.hasPrefix("SaySo"), suffix.hasSuffix("_pGG") {
            let body = suffix.dropFirst(5).dropLast(4)
            let digits = body.prefix { $0.isNumber }
            let name = body.dropFirst(digits.count)
            guard !name.isEmpty, Int(digits) == name.utf8.count,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            return .classProtocolArray(key:key,protocolName:String(name))
        }
        // AnyHashable paired with a single Objective-C block reference:
        // @convention(block) (ImportedClass) -> Bool.
        if length >= 21, try image.load(p &+ 6,1) == 2,
           try image.imports[relative(p &+ 7)] == "_$ss11AnyHashableVMn" {
            let shape = try image.string(image.offset(p &+ 11),limit:length-11)
            guard shape.utf8.count == length-11, shape.hasPrefix("SbSo"), shape.hasSuffix("CXBG") else { return nil }
            let body = shape.dropFirst(4).dropLast(4)
            let digits = body.prefix { $0.isNumber }
            let name = body.dropFirst(digits.count)
            guard !name.isEmpty, Int(digits) == name.utf8.count,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            return .hashableBlock
        }
        if length == 11, try image.string(image.offset(p &+ 6),limit:5) == "SSypG" { return .stringAny }
        if length >= 14, try image.load(p &+ 6,4) == 0x61535353,
           try image.load(p &+ 10,1) == 121, try image.load(p &+ length &- 2,2) == 0x4747 {
            return .stringArray
        }
        // y <symbolic reference to a struct> yp G. Verify the one-word
        // NSString-backed newtype rather than assuming all Keys are Strings.
        guard length == 14, try image.load(p &+ 11,2) == 0x7079,
              try image.load(p &+ 13,1) == 71 else { return nil }
        let tag = try image.load(p &+ 6,1)
        guard tag == 1 || tag == 2 else { return nil }
        let ref = try relative(p &+ 7)
        guard ref != 0 else { return nil }
        let desc = try tag == 1 ? ref : image.load(ref)
        return try isNSStringWrapper(desc) ? .nsStringKeyAny : nil
    }

    private func isNSStringWrapper(_ desc:Int) throws -> Bool {
        func relative(_ a:Int) throws -> Int {
            let delta = Int(Int32(truncatingIfNeeded:try image.load(a,4)))
            return delta == 0 ? 0 : a &+ delta
        }
        guard desc != 0, image.imports[desc] == nil,
              try image.load(desc,4) & 0x9f == 17,
              try image.load(desc &+ 20,4) == 1 else { return false }
        let fields = try relative(desc &+ 16)
        guard fields != 0, try image.load(fields &+ 8,4) == 0x000c0000,
              try image.load(fields &+ 12,4) == 1,
              try image.cString(relative(fields &+ 20)) == "So8NSStringC",
              try image.cString(relative(fields &+ 24)) == "_rawValue" else { return false }
        return true
    }

    // The caller initializes the allocated buckets, including any rehash.
    // A same-size Swift copy also needs the old seed and age for stable indices.
    func allocateDictionary(_ metadata:Int,capacity:Int,copying source:Int? = nil) throws -> Int {
        guard let layout = ui.dictionaryLayouts[metadata] else { throw Stop("未対応の Swift 辞書型") }
        guard (1...4096).contains(capacity) else { throw Stop("Swift 辞書の要求容量が範囲外です") }
        var buckets = 2, scale = 1
        while buckets*3/4 < capacity { buckets *= 2; scale += 1 }
        let words = (buckets+63)/64, keys = 64+words*8, values = keys+buckets*layout.keyStride
        let p = try cpu.reserve(values+buckets*layout.valueStride)
        let seed = try source.map { try cpu.read($0+40,8) } ?? Int.random(in:1...Int.max)
        let age = try source.map { try cpu.read($0+36,4) } ?? Int.random(in:0...0xffffffff)
        try cpu.write(p,metadata,8)
        try cpu.write(p+8,3,8)
        try cpu.write(p+24,buckets*3/4,8)
        try cpu.write(p+32,scale,1)
        try cpu.write(p+36,age,4)
        try cpu.write(p+40,seed,8)
        try cpu.write(p+48,p+keys,8)
        try cpu.write(p+56,p+values,8)
        if buckets < 64 { try cpu.write(p+64,-1 << buckets,8) }
        ui.dictionaries[p] = GuestDictionaryStorage(layout:layout,metadata:metadata,buckets:buckets,
                                                    scale:scale,keys:p+keys,values:p+values)
        return p
    }

    func checkedDictionary(_ p:Int) throws -> (GuestDictionaryStorage,Int) {
        guard let info = ui.dictionaries[p], try cpu.read(p,8) == info.metadata,
              try cpu.read(p+24,8) == info.capacity, try cpu.read(p+32,1) == info.scale,
              try cpu.read(p+48,8) == info.keys, try cpu.read(p+56,8) == info.values else {
            throw Stop("Swift 辞書の領域が不正です")
        }
        let count = try cpu.read(p+16,8)
        guard (0...min(info.capacity,4096)).contains(count) else { throw Stop("Swift 辞書の要素数が不正です") }
        return (info,count)
    }

    func resizeDictionary(_ metadata:Int,original:Int,capacity:Int) throws -> Int {
        if image.imports[original] == "__swiftEmptyDictionarySingleton" {
            guard try cpu.read(original &+ 16,8) == 0 else { throw Stop("空の Swift 辞書が不正です") }
        } else {
            let (info,count) = try checkedDictionary(original)
            guard ui.dictionaryLayouts[metadata] == info.layout, capacity >= count else {
                throw Stop("Swift 辞書の再配置が不正です")
            }
        }
        return try allocateDictionary(metadata,capacity:capacity)
    }

    func objectiveCValue(at address:Int,metadata:Int) throws -> Int {
        let value = try cpu.read(address,8)
        if image.imports[metadata] == "_$sSSN" {
            let string = try swiftString(value,cpu.read(address &+ 8,8))
            let object = try make("NSString")
            stringValues[object] = string
            return object
        }
        guard (ui.optionalObject != 0 && metadata == ui.optionalObject) ||
              ui.bridgedClasses.values.contains(metadata) || classes[metadata] != nil ||
              ui.existentialTypes.values.contains(metadata) || ui.constrainedTypes[metadata] != nil || image.imports[metadata] == "_$syXlN" else {
            throw Stop("未対応の Swift 逆変換")
        }
        if value == 0 {
            if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
            return ui.nullObject
        } else { return value }
    }

    // Materialize a new table when the source belongs to Foundation. Guest
    // specialized lookups use Hasher.init(_seed:), String.hash(into:) and
    // linear probing. Use the same seed convention as SwiftUIRuntime.
    func importStringDictionary(_ id:Int) throws -> Int {
        guard let entries = collection.dictionaries[id], (1...4096).contains(entries.count),
              entries.allSatisfy({ $0.key.first == "s" && $0.value != 0 }) else {
            throw Stop("Swift 辞書に変換できないキーまたは値です")
        }
        let metadata:Int
        if let existing = ui.dictionaryLayouts.first(where:{ $0.value == .stringAny }) {
            metadata = existing.key
        } else {
            let storage = try make("Swift._DictionaryStorage<String, Any>")
            metadata = storage+8
            try installWitnesses(storage,optional:false)
            try cpu.write(metadata,metadata,8)
            ui.dictionaryLayouts[metadata] = .stringAny
        }
        let p = try allocateDictionary(metadata,capacity:entries.count)
        let (info,_) = try checkedDictionary(p)
        let seed = try cpu.read(p+40,8), mask = info.buckets-1
        for (name,object) in entries {
            let key = String(name.dropFirst())
            var hasher = Hasher()
            if seed != 0 { hasher.combine(seed) }
            key.hash(into:&hasher)
            var bucket = hasher.finalize() & mask
            while try cpu.read(p+64+(bucket>>3),1) & (1 << (bucket&7)) != 0 {
                bucket = (bucket+1) & mask
            }
            let (lo,hi) = try encodeString(key)
            try cpu.write(info.keys+bucket*16,lo,8)
            try cpu.write(info.keys+bucket*16+8,hi,8)
            try bridgeObject(object,into:info.values+bucket*32)
            let byte = p+64+(bucket>>3)
            try cpu.write(byte,cpu.read(byte,1) | (1 << (bucket&7)),1)
        }
        try cpu.write(p+16,entries.count,8)
        return p
    }

    func bridgeDictionary(_ p:Int) throws -> Int {
        var entries = [String:Int](), keys = [String:Int]()
        if image.imports[p] == "__swiftEmptyDictionarySingleton" {
            guard try cpu.read(p &+ 16,8) == 0 else { throw Stop("空の Swift 辞書が不正です") }
        } else {
            let (info,count) = try checkedDictionary(p)
            let dataBlock:Bool
            if case .numberDataBlock = info.layout { dataBlock = true } else { dataBlock = false }
            let numeric:Bool
            if case .numberProtocol = info.layout { numeric = true } else { numeric = dataBlock }
            guard (!info.layout.hasWordPair || numeric), info.layout != .stringArray, count <= cpu.objectLimit*8-collection.entries else {
                throw Stop("NSDictionary に変換できない Swift 辞書です")
            }
            for i in 0..<info.buckets {
                guard try cpu.read(p+64+(i>>3),1) & (1 << (i&7)) != 0 else { continue }
                guard entries.count < count else { throw Stop("Swift 辞書の使用位置が不正です") }
                let k = info.keys + i*info.layout.keyStride
                let key:Int
                if numeric {
                    key = try cpu.read(k,8)
                } else if info.layout == .hashableBlock {
                    key = try hashableIdentity(at:k)
                } else if info.layout == .nsStringKeyAny {
                    key = try cpu.read(k,8)
                    guard type(key) == "NSString" else { throw Stop("Swift 辞書の文字列キーが不正です") }
                } else {
                    key = try make("NSString")
                    stringValues[key] = try swiftString(cpu.read(k,8),cpu.read(k+8,8))
                }
                let name:String
                if numeric {
                    guard collection.floating[key] == nil, let value = try numberValue(key) else {
                        throw Stop("Swift 辞書の整数キーが不正です")
                    }
                    name = "n" + String(value)
                } else { name = try info.layout == .hashableBlock ? "p" + String(key) : "s" + text(key) }
                guard entries[name] == nil else { throw Stop("Swift 辞書のキーが重複しています") }
                let v = info.values + i*info.layout.valueStride
                let object:Int
                if numeric {
                    object = try cpu.read(v,8)
                    guard dataBlock ? isStableBlock(object) : objects[object] != nil else { throw Stop("Swift 辞書のオブジェクト値が不正です") }
                } else if info.layout == .hashableBlock {
                    object = try cpu.read(v,8)
                    guard isStableBlock(object) else { throw Stop("Swift 辞書のブロック値が不正です") }
                } else {
                    object = try objectiveCValue(at:v,metadata:cpu.read(v+24,8))
                }
                guard object != 0 else { throw Stop("Swift 辞書の値が不正です") }
                keys[name] = collectionElement(key)
                entries[name] = collectionElement(object)
            }
            guard entries.count == count else { throw Stop("Swift 辞書の使用数が一致しません") }
        }
        let result = try make("NSDictionary")
        collection.entries += entries.count
        collection.dictionaries[result] = entries
        originalKeys[result] = keys
        ui.dictionarySources[result] = p
        return result
    }
}
