import Foundation

// A class-constrained generic struct whose only field is weak Optional<T>.
// Keep distinct guest protocols distinct even when their memory layouts match.
struct GuestWeakShape:Hashable {
    let wrapper:Int, protocolName:String, optional:Bool
}

extension UIKitGuest {
    private func typeRelative(_ address:Int) throws -> Int {
        let delta = Int(Int32(truncatingIfNeeded:try image.load(address,4)))
        return delta == 0 ? 0 : address &+ delta
    }

    func localDescriptor(_ p:Int) throws -> Int? {
        let tag = try image.load(p,1)
        guard tag == 1 || tag == 2 else { return nil }
        let ref = try typeRelative(p &+ 1)
        guard ref != 0, image.imports[ref] == nil else { return nil }
        let desc = try tag == 1 ? ref : image.load(ref)
        return desc == 0 || image.imports[desc] != nil ? nil : desc
    }

    // Case count alone does not establish the width of an imported enum.
    // Recognize only an ADRP/ADD/MOV X1,#0/RET accessor returning a static
    // enum metadata record with a matching descriptor and Builtin.Int64 VWT.
    func isWordEnum(_ desc:Int) throws -> Bool {
        guard try image.load(desc,4) & 0x9f == 18,
              try image.load(desc &+ 20,4) == 0,
              try image.load(desc &+ 24,4) > 0 else { return false }
        let pc = try typeRelative(desc &+ 12)
        guard pc != 0 else { return false }
        let hi = try image.load(pc,4), lo = try image.load(pc &+ 4,4)
        guard hi & 0x9f00001f == 0x90000000, lo & 0xffc003ff == 0x91000000,
              try image.load(pc &+ 8,4) == 0xd2800001,
              try image.load(pc &+ 12,4) == 0xd65f03c0 else { return false }
        let pages = ((hi >> 29) & 3) | (((hi >> 5) & 0x7ffff) << 2)
        let delta = pages >= 0x100000 ? pages - 0x200000 : pages
        let meta = (pc & ~4095) &+ (delta << 12) &+ ((lo >> 10) & 4095)
        guard image.imports[meta &- 8] == "_$sBi64_WV",
              try image.load(meta,8) == 0x201,
              try image.load(meta &+ 8,8) == desc else { return false }
        return true
    }

    func weakShape(_ p:Int,length:Int) throws -> GuestWeakShape? {
        guard (14...512).contains(length), let desc = try localDescriptor(p) else { return nil }
        let suffix = try image.string(image.offset(p &+ 5),limit:length-5)
        let optional = suffix.hasSuffix("_pGSg")
        guard suffix.utf8.count == length-5, suffix.hasPrefix("y_So"),
              optional || suffix.hasSuffix("_pG") else { return nil }
        let body = suffix.dropFirst(4).dropLast(optional ? 5 : 3)
        let digits = body.prefix { $0.isNumber }
        let name = body.dropFirst(digits.count)
        guard !name.isEmpty, Int(digits) == name.utf8.count,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
              try image.load(desc,4) & 0x9f == 0x91,
              try image.load(desc &+ 20,4) == 1,
              try image.load(desc &+ 24,4) == 3,
              try image.load(desc &+ 36,4) == 0x10001,
              try image.load(desc &+ 40,4) == 1,
              try image.load(desc &+ 44,1) == 0x80,
              try image.load(desc &+ 48,4) == 0x1f,
              try image.cString(typeRelative(desc &+ 52)) == "x" else { return nil }
        let fields = try typeRelative(desc &+ 16)
        guard fields != 0, try image.load(fields &+ 8,4) == 0x000c0000,
              try image.load(fields &+ 12,4) == 1,
              try image.load(fields &+ 16,4) == 2,
              try image.cString(typeRelative(fields &+ 20)) == "xSgXw" else { return nil }
        return GuestWeakShape(wrapper:desc,protocolName:String(name),optional:optional)
    }

    // Weak references are one guest word. A nil reference is still a valid
    // payload, so Optional uses a separate tag immediately after that word.
    func weakMetadata(_ shape:GuestWeakShape) throws -> Int {
        if let meta = ui.weakTypes[shape] { return meta }
        let record = try cpu.reserve(352), meta = record+8, table = record+128
        let optional = shape.optional
        try cpu.write(record,table,8)
        try cpu.write(meta,optional ? 0x202 : 0x200,8)
        if optional {
            let value = GuestWeakShape(wrapper:shape.wrapper,protocolName:shape.protocolName,optional:false)
            try cpu.write(meta+16,weakMetadata(value),8)
        } else {
            try cpu.write(meta+8,shape.wrapper,8)
            try cpu.write(meta+24,0,4) // first and only field
        }
        let prefix = optional ? "PlayIPA.weakOptional." : "PlayIPA.weak."
        func install(_ op:String,at offset:Int) throws {
            let entry = record+240+offset
            image.imports[entry] = prefix+op
            try cpu.write(table+offset,entry,8)
        }
        let ops = ["buffer","destroy","copy","copy","take","take","getTag","setTag"]
        for (i,op) in ops.enumerated() { try install(op,at:i*8) }
        try cpu.write(table+64,optional ? 9 : 8,8)
        try cpu.write(table+72,optional ? 16 : 8,8)
        // Non-POD, non-inline, non-bitwise-takable, alignment 8.
        try cpu.write(table+80,optional ? 0x330007 : 0x130007,8)
        if optional {
            try install("tag",at:88)
            try install("project",at:96)
            try install("inject",at:104)
        }
        ui.weakTypes[shape] = meta
        return meta
    }

    // Dictionary literals can use a transient array of (NSNumber, any ObjCProtocol).
    // Both members are single references. A Swift protocol, composition, or
    // Optional has a different mangling and must not inherit this layout.
    func numberProtocolTupleMetadata(_ ref:Int,length:Int) throws -> Int? {
        if let blockName = try? numberDataBlockShape(ref,length:length,tuple:true) {
            return try referenceTupleMetadata("block:"+blockName)
        }
        let prefix = "So8NSNumberC_So"
        guard (20...512).contains(length), (try? image.load(ref,1)) == 83,
              let raw = try? image.string(image.offset(ref),limit:length),
              raw.utf8.count == length, raw.hasPrefix(prefix), raw.hasSuffix("_pt") else { return nil }
        let body = raw.dropFirst(prefix.count).dropLast(3)
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        let name = String(body.dropFirst(digits.count))
        guard !name.isEmpty, digits.first != "0", Int(digits) == name.utf8.count,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        return try referenceTupleMetadata(name)
    }

    private func referenceTupleMetadata(_ name:String) throws -> Int {
        if let existing = ui.numberProtocolTuples[name] { return existing }
        let storage = try make("Swift.NumberProtocolTuple.Type")
        let metadata = storage+8, table = storage+128
        try installWitnesses(storage,optional:false)
        let copy = 0x500000138
        image.imports[copy] = "PlayIPA.classProtocolCopy"
        for slot in [0,2,3,4,5] { try cpu.write(table+slot*8,copy,8) }
        try cpu.write(table+64,16,8)
        try cpu.write(table+72,16,8)
        try cpu.write(metadata,0x301,8)
        try cpu.write(metadata+8,2,8)
        try cpu.write(metadata+48,8,8)
        ui.numberProtocolTuples[name] = metadata
        return metadata
    }

    // Preserve Optional tags and leave tail padding untouched. The directional
    // move variants can slide overlapping ranges of the same array.
    func guestArrayOperation(_ symbol:String) throws {
        let destroy = symbol == "_swift_arrayDestroy"
        let dst = cpu.x[0], src = destroy ? dst : cpu.x[1]
        let count = cpu.x[destroy ? 1 : 2], metadata = cpu.x[destroy ? 2 : 3]
        if count == 0 { return }
        guard (1...4096).contains(count) else { throw Stop("Swift 配列の個数が不正です") }
        let shape = ui.weakTypes.first(where:{ $0.value == metadata })?.key
        let referencePair = ui.numberProtocolTuples.values.contains(metadata)
        let stride:Int, size:Int, witness:Int
        let slot = destroy ? 8 : (symbol.hasSuffix("Copy") ? 16 : 32)
        if referencePair {
            stride = 16
            size = 16
            witness = 0
        } else if let shape {
            stride = shape.optional ? 16 : 8
            size = shape.optional ? 9 : 8
            witness = 0
        } else {
            // A concrete struct can supply its own value operations. Interpret
            // only static witnesses from the guest's executable text section.
            guard metadata >= 8, metadata < cpu.heapBase, metadata & 7 == 0,
                  try image.load(metadata,8) == 0x200,
                  try image.load(image.load(metadata &+ 8,8),4) & 0x9f == 17,
                  let text = image.sections["__text"], text.size >= 4 else {
                throw Stop("未対応の Swift 配列要素型")
            }
            let table = try image.load(metadata-8,8)
            size = try image.load(table &+ 64,8)
            stride = try image.load(table &+ 72,8)
            let mask = try image.load(table &+ 80,1)
            witness = try image.load(table &+ slot,8)
            guard (1...4096).contains(size), [0,1,3,7].contains(mask),
                  stride == (size + mask) & ~mask, witness & 3 == 0, witness >= text.address,
                  witness - text.address <= text.size - 4, image.imports[witness] == nil else {
                throw Stop("Swift 配列要素の操作テーブルが不正です")
            }
        }
        let span = (count-1)*stride + size
        func valid(_ p:Int) -> Bool {
            p & 7 == 0 && ((p >= cpu.heapBase && p <= cpu.heapBase+cpu.heap.count-span) ||
                (p >= cpu.low && p <= cpu.low+cpu.stack.count-span))
        }
        guard valid(dst), valid(src), span <= cpu.remainingTransfer else { throw Stop("Swift 配列の領域外") }
        let overlap = dst < src+span && src < dst+span
        let backward = symbol.hasSuffix("BackToFront")
        if !destroy && overlap {
            guard (backward && dst >= src) || (symbol.hasSuffix("FrontToBack") && dst <= src),
                  (dst-src) % stride == 0 else { throw Stop("Swift 配列の重複範囲が不正です") }
        }
        cpu.remainingTransfer -= span
        let prefix = shape?.optional == true ? "PlayIPA.weakOptional." : "PlayIPA.weak."
        let op = destroy ? "destroy" : (symbol.hasSuffix("Copy") ? "copy" : "take")
        defer { cpu.x[0] = dst; cpu.x[1] = destroy ? count : src }
        for i in 0..<count {
            let offset = (backward ? count-1-i : i)*stride
            if referencePair {
                // Objective-C references live in the guest arena. Destruction
                // does not invalidate the objects now owned by the dictionary.
                let key = try cpu.read(src+offset,8)
                let value = try cpu.read(src+offset+8,8)
                if !destroy {
                    try cpu.write(dst+offset,key,8)
                    try cpu.write(dst+offset+8,value,8)
                }
            } else if witness != 0 {
                _ = try runBlockHelper(witness,dst+offset,destroy ? metadata : src+offset,metadata)
            } else {
                cpu.x[0] = dst+offset
                cpu.x[1] = src+offset
                try weakOperation(prefix+op)
            }
        }
    }

    func weakOperation(_ symbol:String) throws {
        let optional = symbol.hasPrefix("PlayIPA.weakOptional.")
        let dst = cpu.x[0], src = cpu.x[1], size = optional ? 9 : 8
        func tag(_ address:Int) throws -> Int {
            let value = try cpu.read(address,1)
            guard value <= 1 else { throw Stop("Swift 弱参照のタグが不正です") }
            return value
        }
        func setTag(_ address:Int,_ value:Int) throws {
            guard value == 0 || value == 1 else { throw Stop("Swift 弱参照のタグが不正です") }
            if value == 1 { try cpu.write(address,0,8) }
            try cpu.write(address &+ 8,value,1)
        }
        func clear(_ address:Int) throws {
            if optional { try setTag(address,1) }
            else { try cpu.write(address,0,8) }
        }
        switch symbol.split(separator:".").last {
        case "buffer":
            // Non-inline value buffers share their guest box for the session.
            try cpu.write(dst,cpu.read(src,8),8)
        case "destroy": try clear(dst)
        case "copy","take":
            let empty = optional ? try tag(src &+ 8) : 0
            let ref = empty == 1 ? 0 : try cpu.read(src,8)
            try cpu.write(dst,ref,8)
            if optional { try cpu.write(dst &+ 8,empty,1) }
            if dst != src && symbol.hasSuffix(".take") { try clear(src) }
        case "getTag":
            guard src == 1 else { throw Stop("未対応の Swift 弱参照のケース数") }
            cpu.x[0] = try tag(dst &+ size)
        case "setTag":
            guard cpu.x[2] == 1 else { throw Stop("未対応の Swift 弱参照のケース数") }
            guard src == 0 || src == 1 else { throw Stop("Swift 弱参照のタグが不正です") }
            if src == 1 {
                try cpu.write(dst,0,8)
                if optional { try cpu.write(dst &+ 8,0,1) }
            }
            try cpu.write(dst &+ size,src,1)
        case "tag": cpu.x[0] = try tag(dst &+ 8)
        case "project":
            guard try tag(dst &+ 8) == 0 else { throw Stop("Swift 弱参照の値がありません") }
        case "inject": try setTag(dst,src)
        default: throw Stop("未対応の Swift 弱参照操作")
        }
    }
}
