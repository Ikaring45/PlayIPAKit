import Foundation

extension UIKitGuest {
    func guestObjectType(_ object:Int) throws -> Int {
        let kind = type(object)
        // Objective-C class records do not have a Swift value witness pointer
        // at offset -8. Use guest metadata even for image-defined classes.
        if let metadata = ui.bridgedClasses[kind] { return metadata }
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

    private func installWitnesses(_ storage:Int, optional:Bool) throws {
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
