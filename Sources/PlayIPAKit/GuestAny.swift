import Foundation

extension UIKitGuest {
    // Swift exports the full metadata record. Its address point follows the
    // witness-table pointer. An import slot cannot double as this record:
    // adding one word to a GOT entry would alias the next imported symbol.
    func installAnyMetadata() throws {
        var tables = [String:Int]()
        for (slot,name) in image.imports where image.relocated[slot] == slot &&
            (name == "_$sBOWV" || name == "_$sBoWV") {
            if tables[name] == nil {
                let backing = try make("Swift.ReferenceWitnesses")
                try installReferenceTable(backing)
                tables[name] = backing+128
            }
            image.relocated[slot] = tables[name]
        }
        for (slot,name) in image.imports where image.relocated[slot] == slot &&
            (name == "_$sypN" || name == "_$syXlN") {
            if ui.anyMetadata[name] == nil {
                let storage = try make("Swift.FullExistential")
                let metadata = storage+8
                try installWitnesses(storage,optional:false)
                try cpu.write(metadata,0x303,8)
                if name == "_$sypN" {
                    let table = storage+128
                    try cpu.write(metadata+8,0x80000000,4)
                    image.imports[0x500000108] = "PlayIPA.copy"
                    for index in [0,2,3,4,5] { try cpu.write(table+8*index,0x500000108,8) }
                    try cpu.write(table+64,32,8)
                    try cpu.write(table+72,32,8)
                    try cpu.write(table+80,0x30007,4)
                }
                ui.anyMetadata[name] = storage
            }
            image.relocated[slot] = ui.anyMetadata[name]
        }
        for (name,slot) in ui.anyMetadata { image.imports[slot+8] = name }
    }

    // One Swift protocol referenced by a direct or indirect context descriptor
    // and the mangling suffix "_p". ObjC protocols use a different layout.
    func swiftProtocolType(reference:Int,length:Int) throws -> Int? {
        guard length == 7, let kind = try? image.load(reference,1),
              kind == 1 || kind == 2, try image.load(reference &+ 5,2) == 0x705f else { return nil }
        let slot = reference &+ 1
        let delta = Int(Int32(truncatingIfNeeded:try image.load(slot,4)))
        guard delta != 0 else { return nil }
        let desc = try kind == 1 ? slot &+ delta : image.load(slot &+ delta)
        if let existing = ui.protocolTypes[desc] { return existing }
        guard desc != 0, image.imports[desc] == nil else { return nil }
        let flags = try image.load(desc,4)
        guard flags & 31 == 3, flags & 0xfc0000 == 0 else { return nil }
        let classOnly = flags & 0x10000 == 0
        let size = classOnly ? 16 : 40
        let storage = try make("Swift.ProtocolType"), metadata = storage+8, table = storage+128
        try installWitnesses(storage,optional:false)
        let operation = classOnly ? 0x500000138 : 0x500000130
        image.imports[operation] = classOnly ? "PlayIPA.classProtocolCopy" : "PlayIPA.protocolCopy"
        for i in [0,2,3,4,5] { try cpu.write(table+i*8,operation,8) }
        try cpu.write(table+64,size,8)
        try cpu.write(table+72,size,8)
        try cpu.write(table+80,classOnly ? 0x10007 : 0x30007,4)
        try cpu.write(metadata,0x303,8)
        try cpu.write(metadata+8,classOnly ? 1 : 0x80000001,4)
        try cpu.write(metadata+12,1,4)
        try cpu.write(metadata+16,desc,8)
        ui.swiftProtocols[metadata] = (desc,classOnly)
        ui.protocolTypes[desc] = metadata
        return metadata
    }

    // A dyld import slot holds no Swift metadata. In particular, the preceding
    // word may be an unrelated import, not a pointer to value witnesses.
    func importedClassMetadata(_ cls:Int) throws -> Int {
        guard let symbol = image.imports[cls], symbol.hasPrefix("_OBJC_CLASS_$_") else { return cls }
        let kind = type(cls)
        if let existing = ui.bridgedClasses[kind] { return existing }
        let storage = try make("Swift.ObjCClassWrapper")
        let metadata = storage+8
        try installReferenceTable(storage)
        try cpu.write(metadata,0x305,8)
        try cpu.write(metadata+8,cls,8)
        objects[metadata] = kind
        ui.bridgedClasses[kind] = metadata
        ui.importedClassForMetadata[metadata] = cls
        return metadata
    }

    func guestObjectType(_ object:Int) throws -> Int {
        let kind = namedColors.contains(object) ? "UIColor" : type(object)
        // Objective-C class records do not have a Swift value witness pointer
        // at offset -8. Use guest metadata even for image-defined classes.
        if let metadata = ui.bridgedClasses[kind] { return metadata }
        if classIDs[kind] == nil {
            let symbol = "_OBJC_CLASS_$_" + kind
            if let cls = image.imports.first(where:{ $0.value == symbol })?.key {
                return try importedClassMetadata(cls)
            }
        }
        guard classIDs[kind] != nil || ["NSNull","NSString","NSNumber","NSArray","NSDictionary","NSSet"].contains(kind)
        else { throw Stop("未対応のゲスト型 " + kind) }
        let storage = try make("Swift.ObjectMetadata")
        let metadata = storage + 8
        try installWitnesses(storage,optional:false)
        try cpu.write(metadata,metadata,8)
        ui.bridgedClasses[kind] = metadata
        objects[metadata] = kind
        return metadata
    }

    func installReferenceTable(_ storage:Int) throws {
        try installWitnesses(storage,optional:false)
        let table = storage+128
        image.imports[0x500000140] = "PlayIPA.loadReferenceTag"
        image.imports[0x500000148] = "PlayIPA.storeReferenceTag"
        try cpu.write(table+48,0x500000140,8)
        try cpu.write(table+56,0x500000148,8)
        try cpu.write(table+84,1,4)
    }

    func installWitnesses(_ storage:Int, optional:Bool) throws {
        let table = storage + 128
        let copy = 0x500000120, tag = 0x500000128, destroy = 0x500000100
        image.imports[copy] = "PlayIPA.objectCopy"
        image.imports[tag] = "PlayIPA.objectTag"
        image.imports[destroy] = "PlayIPA.destroy"
        try cpu.write(storage,table,8)
        for index in [0,2,3,4,5] { try cpu.write(table+8*index,copy,8) }
        try cpu.write(table+8,destroy,8)
        try cpu.write(table+64,8,8)
        try cpu.write(table+72,8,8)
        try cpu.write(table+80,optional ? 0x210007 : 0x10007,4)
        if optional { try cpu.write(table+88,tag,8) }
    }

    // The last word of an Any containing Optional<AnyObject>.none is
    // nonzero even though the value in the first word is nil.
    func bridgeObject(_ object:Int, into result:Int) throws {
        let metadata:Int
        if object == 0 {
            if ui.optionalObject == 0 {
                let storage = try make("Swift.Optional<AnyObject>")
                try installWitnesses(storage,optional:true)
                try cpu.write(storage+8,0x202,8)
                ui.optionalObject = storage+8
            }
            metadata = ui.optionalObject
        } else { metadata = try guestObjectType(object) }
        try cpu.write(result,object,8)
        try cpu.write(result &+ 8,0,8)
        try cpu.write(result &+ 16,0,8)
        try cpu.write(result &+ 24,metadata,8)
    }
}

extension UIKitGuest {
    // Look up unconditional, non-resilient conformances in the main image.
    // The bridge's metadata is synthetic, so use the original class descriptor.
    func classWitness(metadata:Int,protocolDescriptor:Int) throws -> Int {
        guard let cls = classIDs[type(metadata)], classes[cls] != nil,
              let table = image.sections["__swift5_proto"] else {
            throw Stop("Swift クラスの準拠情報がありません")
        }
        func relative(_ site:Int) throws -> Int {
            let delta = Int(Int32(truncatingIfNeeded:try image.load(site,4)))
            return delta == 0 ? 0 : site &+ delta
        }
        if ui.staticConformances == nil {
            guard table.size % 4 == 0, table.size <= 4*131072 else { throw Stop("Swift 準拠情報の上限") }
            var index = [Int:[Int]]()
            for i in 0..<(table.size/4) {
                let record = try relative(table.address+i*4)
                guard record != 0 else { continue }
                let ref = try relative(record)
                let key = try ref & 1 == 0 ? ref : image.load(ref-1)
                index[key,default:[]].append(record)
            }
            ui.staticConformances = index
        }
        var current = cls
        for _ in 0..<64 {
            guard classes[current] != nil else { return 0 }
            if try image.load(current &+ 32) & 2 != 0 {
                let descriptor = try image.load(current &+ 64)
                for record in ui.staticConformances?[protocolDescriptor] ?? [] {
                    let flags = try image.load(record &+ 12,4)
                    let reference = try relative(record &+ 4)
                    let matches:Bool
                    switch (flags >> 3) & 7 {
                    case 0: matches = descriptor != 0 && descriptor == reference
                    case 1: matches = try image.load(reference) == descriptor
                    case 2: matches = try image.cString(reference) == classes[current]
                    case 3: matches = try image.load(reference) == current
                    default: throw Stop("未対応の Swift 型参照")
                    }
                    if !matches { continue }
                    let witness = try relative(record &+ 8)
                    guard flags & ~0x78 == 0, witness != 0, try image.load(witness) == record else {
                        throw Stop("動的な Swift プロトコル準拠は未対応です")
                    }
                    return witness
                }
            }
            current = try image.load(current &+ 8)
        }
        throw Stop("Swift クラス継承の上限")
    }
}
