import Foundation

struct GuestReferenceSet {
    let metadata:Int, scale:Int, buckets:Int, elements:Int
    var capacity:Int { buckets*3/4 }
}

extension UIKitGuest {
    // A class element occupies one reference-sized slot. Keep the element's
    // descriptor so a storage specialization can be matched to its initializer.
    func referenceSetMetadata(_ descriptor:Int) throws -> Int {
        guard descriptor != 0, try image.load(descriptor,4) & 0x9f == 16 else {
            throw Stop("未対応の Swift Set 要素型")
        }
        if let existing = ui.referenceSetTypes[descriptor] { return existing }
        let meta = try make("Swift.ReferenceSet.Type")
        ui.referenceSetTypes[descriptor] = meta
        return meta
    }

    func referenceSetDescriptor(_ p:Int,length:Int) throws -> Int? {
        guard length == 12, try image.load(p,1) == 2, try image.load(p &+ 5,1) == 121,
              try image.load(p &+ 11,1) == 71 else { return nil }
        let slot = p &+ 1
        let offset = Int(Int32(truncatingIfNeeded:try image.load(slot,4)))
        guard offset != 0, image.imports[slot &+ offset] == "_$ss11_SetStorageCMn",
              let desc = try localDescriptor(p &+ 6), try image.load(desc,4) & 0x9f == 16 else { return nil }
        return desc
    }

    // The specialized guest code inserts keys and performs any rehash.
    // The occupancy bitmap starts at byte 56, one word earlier than Dictionary.
    func allocateReferenceSet(_ meta:Int,minimum:Int,copying:Int? = nil) throws -> Int {
        guard ui.referenceSetTypes.values.contains(meta), (0...4096).contains(minimum) else {
            throw Stop("Swift Set の型または容量が不正です")
        }
        var buckets = 2, scale = 1
        while buckets*3/4 < minimum { buckets *= 2; scale += 1 }
        let offset = 56 + ((buckets+63)/64)*8
        let p = try cpu.reserve(offset + buckets*8)
        let seed = try copying.map { try cpu.read($0+40,8) } ?? Int.random(in:1...Int.max)
        let age = try copying.map { try cpu.read($0+36,4) } ?? Int.random(in:0...0xffffffff)
        try cpu.write(p,meta,8)
        try cpu.write(p+8,3,8)
        try cpu.write(p+24,buckets*3/4,8)
        try cpu.write(p+32,scale,1)
        try cpu.write(p+36,age,4)
        try cpu.write(p+40,seed,8)
        try cpu.write(p+48,p+offset,8)
        if buckets < 64 { try cpu.write(p+56,-1 << buckets,8) }
        ui.referenceSets[p] = GuestReferenceSet(metadata:meta,scale:scale,buckets:buckets,elements:p+offset)
        return p
    }

    func copyReferenceSet(_ p:Int,metadata:Int,minimum:Int?) throws -> Int {
        guard let info = ui.referenceSets[p], info.metadata == metadata,
              try cpu.read(p,8) == metadata, try cpu.read(p+24,8) == info.capacity,
              try cpu.read(p+32,1) == info.scale, try cpu.read(p+48,8) == info.elements else {
            throw Stop("Swift Set の領域が不正です")
        }
        let count = try cpu.read(p+16,8)
        guard (0...min(info.capacity,4096)).contains(count), count <= (minimum ?? info.capacity) else {
            throw Stop("Swift Set の要素数が不正です")
        }
        return try allocateReferenceSet(metadata,minimum:minimum ?? min(info.capacity,4096),
                                        copying:minimum == nil ? p : nil)
    }
}
