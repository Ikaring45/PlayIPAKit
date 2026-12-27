import Foundation

extension UIKitGuest {
    // The virtual heap uses aligned raw class pointers without packed ISA
    // flags. Swift loads this exported data word through a pointer in the GOT.
    func installGuestClassMask() throws {
        var storage = 0
        for (slot,symbol) in image.imports where symbol == "_swift_isaMask" && image.relocated[slot] == slot {
            if storage == 0 {
                storage = try cpu.reserve(8)
                try cpu.write(storage,~7,8)
            }
            image.relocated[slot] = storage
        }
    }

    func indexGuestProtocols() throws {
        if protocolIDs.isEmpty, let section = image.sections["__objc_protolist"] {
            guard section.size % 8 == 0, section.size/8 <= 131072 else { throw Stop("プロトコル表上限") }
            for i in 0..<(section.size/8) {
                let proto = try image.load(section.address+8*i)
                if proto != 0 && image.imports[proto] == nil {
                    let name = try image.cString(image.load(proto &+ 8))
                    protocolIDs[name] = proto
                }
            }
        }
    }

    // Decode one Objective-C protocol, optionally constrained to an imported
    // superclass. Swift may substitute a word from the preceding identifier
    // into the class name (for example the final "Controller" component).
    func objcProtocolArgument(_ suffix:String) -> (name:String,base:String?)? {
        guard suffix.hasPrefix("So"), suffix.utf8.count <= 512 else { return nil }
        let body = suffix.dropFirst(2)
        let digits = body.prefix { $0.isNumber }
        guard let count = Int(digits), count > 0 else { return nil }
        let proto = String(body.dropFirst(digits.count).prefix(count))
        guard proto.utf8.count == count, proto.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        let tail = body.dropFirst(digits.count+count)
        if tail == "_pG" { return (proto,nil) }
        guard tail.hasPrefix("_So"), tail.hasSuffix("CXcG") else { return nil }
        var encoded = tail.dropFirst(3).dropLast(4)
        let compressed = encoded.first == "0"
        if compressed { encoded = encoded.dropFirst() }
        let length = encoded.prefix { $0.isNumber }
        guard let n = Int(length), n > 0 else { return nil }
        let literal = String(encoded.dropFirst(length.count).prefix(n))
        guard literal.utf8.count == n else { return nil }
        let rest = encoded.dropFirst(length.count+n)
        if !compressed { return rest.isEmpty ? (proto,literal) : nil }
        guard rest.count == 2, rest.last == "0", let code = rest.first?.asciiValue,
              (65...90).contains(code) else { return nil }
        var words = [String](), current = ""
        for c in proto {
            if c == "_" || (c.isUppercase && current.last?.isUppercase == false) {
                if current.count >= 2 { words.append(current) }
                current = ""
            }
            if c != "_" { current.append(c) }
        }
        if current.count >= 2 { words.append(current) }
        let index = Int(code-65)
        guard index < words.count else { return nil }
        return (proto,literal+words[index])
    }

    // Specialize only known non-resilient layouts with a single parameter
    // and no extra generic requirements.
    func objcGenericClass(reference p:Int,length:Int) throws -> Int? {
        guard (13...512).contains(length), let kind = try? image.load(p,1),
              kind == 1 || kind == 2, try image.load(p &+ 5,1) == 121 else { return nil }
        let suffix = try image.string(image.offset(p &+ 6),limit:length-6)
        guard suffix.utf8.count == length-6, let spec = objcProtocolArgument(suffix) else { return nil }
        let protoName = spec.name
        let argumentName = spec.base.map { $0 + " & " + protoName } ?? protoName

        func relative(_ slot:Int) throws -> Int {
            let delta = Int(Int32(truncatingIfNeeded:try image.load(slot,4)))
            return delta == 0 ? 0 : slot &+ delta
        }
        let target = try relative(p &+ 1)
        guard target != 0 else { return nil }
        let desc = try kind == 2 ? image.load(target) : target
        guard desc != 0, image.imports[desc] == nil else { return nil }
        let flags = try image.load(desc,4)
        guard flags & 0x1f == 16, flags & 0x80 != 0, flags & 0x70000000 == 0,
              try image.load(desc+24,4) == 3,
              try image.load(desc+52,4) == 1, try image.load(desc+56,4) == 1,
              try image.load(desc+60,1) == 0x80 else { return nil }
        let parent = try relative(desc+20)
        let native = parent == 0
        if native {
            // A native root class with a thick () -> T closure, an ObjC
            // reference and a two-case enum containing T or no payload.
            // Only accept a field table whose layout can be proved here.
            guard try image.load(desc+28,4) == 15, try image.load(desc+36,4) == 3,
                  try image.load(desc+40,4) == 11 else { return nil }
            let fields = try relative(desc+16)
            guard fields != 0, try image.load(fields+8,4) == 0x000c0001,
                  try image.load(fields+12,4) == 3,
                  try image.cString(relative(fields+20)) == "xyc" else { return nil }
            let ref = try image.cString(relative(fields+32))
            let digits = ref.dropFirst(2).prefix(while:{ $0.isNumber })
            guard ref.hasPrefix("So"), ref.hasSuffix("C"), !digits.isEmpty,
                  Int(digits) == ref.utf8.count-3-digits.count else { return nil }
            let payload = try relative(fields+44)
            guard payload != 0, try image.load(payload,1) == 1,
                  try image.cString(payload+5) == "yx_G" else { return nil }
            let enumDesc = try relative(payload+1)
            guard enumDesc != 0, try image.load(enumDesc,4) & 0x9f == 0x92,
                  try image.load(enumDesc+20,4) == 1, try image.load(enumDesc+24,4) == 1 else { return nil }
            let cases = try relative(enumDesc+16)
            guard cases != 0, try image.load(cases+8,4) == 0x000c0002, try image.load(cases+12,4) == 2,
                  try image.load(cases+32,4) == 0 else { return nil }
            let one = try image.cString(relative(cases+20))
            let label = one.dropFirst().prefix(while:{ $0.isNumber })
            guard one == "x" || (one.hasPrefix("x") && one.hasSuffix("_t") &&
                Int(label) == one.utf8.count-3-label.count) else { return nil }
        } else {
            guard try image.load(desc+36,4) == 0, try image.cString(parent) == "So8NSObjectC" else { return nil }
        }
        let positive = try image.load(desc+28,4), immediate = try image.load(desc+32,4)
        guard (11...16).contains(positive), positive-immediate == 10 else { return nil }
        let module = try relative(desc+4)
        guard module != 0, module & 1 == 0, try image.load(module,4) & 31 == 0 else { return nil }
        let name = try image.cString(relative(module+8)) + "." + image.cString(relative(desc+8)) + "<" + argumentName + ">"
        if let cached = classIDs[name], ui.specializations.contains(cached) { return cached }
        guard classIDs[name] == nil, ui.specializations.count < 1024 else { throw Stop("特殊化クラスの上限または重複") }

        // The Objective-C class and metaclass RO records live in the extra
        // data partial pattern. Reuse their method lists at image addresses.
        let pattern = try relative(desc+48)
        guard pattern != 0, try image.load(pattern+8,4) == 1,
              try image.load(pattern+30,2) == 0 else { return nil }
        let extra = try relative(pattern+32)
        let words = try image.load(pattern+38,2)
        let classOffset = try image.load(pattern+24,2), metaOffset = try image.load(pattern+28,2)
        guard extra != 0, classOffset+9 <= words, metaOffset+9 <= words else { return nil }
        let classRO = extra+8*classOffset, metaRO = extra+8*metaOffset
        guard try image.load(classRO+8,4) == (native ? 40 : 8), try image.load(metaRO,4) & 1 == 1 else { return nil }
        try indexGuestProtocols()
        guard let proto = protocolIDs[protoName] else { throw Stop("未登録の Objective-C プロトコル " + protoName) }
        let argument:Int
        if let known = spec.base == nil ? ui.existentialTypes[proto] : ui.compositions[argumentName] { argument = known }
        else {
            let backing = try make("Swift.Existential")
            try installReferenceTable(backing)
            argument = backing+8
            try cpu.write(argument,0x303,8)
            try cpu.write(argument+12,1,4)
            if let base = spec.base {
                let symbol = "_OBJC_CLASS_$_" + base
                guard let cls = image.imports.first(where:{ $0.value == symbol })?.key else {
                    throw Stop("制約先のクラスがありません " + base)
                }
                let superclass = try importedClassMetadata(cls)
                try cpu.write(argument+8,0x40000000,4)
                try cpu.write(argument+16,superclass,8)
                try cpu.write(argument+24,proto | 1,8)
                ui.compositions[argumentName] = argument
                ui.constrainedTypes[argument] = (superclass,proto)
            } else {
                try cpu.write(argument+16,proto | 1,8)
                ui.existentialTypes[proto] = argument
            }
            objects[argument] = argumentName
        }
        let storage = try make("Swift.Specialization")
        let cls = storage+24, meta = storage+304
        try installWitnesses(cls-8,optional:false)
        func pointer(_ slot:Int,_ value:Int) throws {
            try cpu.write(slot,value,8)
            image.relocated[slot] = value
        }
        let base = image.imports.first(where:{ $0.value == "_OBJC_CLASS_$_NSObject" })?.key ?? 0
        try pointer(cls,meta)
        try pointer(cls+8,native ? 0 : base)
        try pointer(cls+32,classRO | 2)
        try pointer(meta,meta)
        try pointer(meta+8,0)
        try pointer(meta+32,metaRO)
        try cpu.write(cls+40,image.load(pattern+20,4),4)
        try cpu.write(cls+48,native ? 48 : 8,4)
        try cpu.write(cls+52,7,2)
        try cpu.write(cls+56,(positive+3)*8,4)
        try cpu.write(cls+60,24,4)
        try pointer(cls+64,desc)
        try pointer(cls+80,argument)
        if native {
            try cpu.write(cls+88,16,8)
            try cpu.write(cls+96,32,8)
            try cpu.write(cls+104,40,8)
        }
        if flags & 0x80000000 != 0 {
            let start = try image.load(desc+64,4), count = try image.load(desc+68,4)
            guard count == 0 || (start >= (native ? 14 : 11) && start+count <= positive) else { throw Stop("Swift 仮想関数表の範囲外") }
            for i in 0..<count { try pointer(cls+8*(start+i),relative(desc+76+8*i)) }
        }
        classIDs[name] = cls
        classes[cls] = name
        metaOwners[meta] = cls
        ui.bridgedClasses[name] = cls
        ui.specializations.insert(cls)
        ui.genericClasses[desc,default:[:]][argument] = cls
        return cls
    }
}
