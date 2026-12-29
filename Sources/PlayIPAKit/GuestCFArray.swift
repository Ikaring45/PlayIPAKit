import Foundation

extension UIKitGuest {
    // This imported constant is a struct, not an object pointer. A guest may
    // copy all five words and replace the retain callback before creating an
    // array. Keep the copy independent of neighboring import slots.
    func installArrayCallbacks() throws {
        let slots = image.imports.compactMap { address,symbol in
            symbol == "_kCFTypeArrayCallBacks" && image.relocated[address] == address ? address : nil
        }
        guard !slots.isEmpty else { return }
        let table = try cpu.reserve(40)
        let retain = try cpu.reserve(8), release = try cpu.reserve(8)
        image.imports[retain] = "playipa.arrayRetain"
        image.imports[release] = "playipa.arrayRelease"
        try cpu.write(table+8,retain,8)
        try cpu.write(table+16,release,8)
        for slot in slots { image.relocated[slot] = table }
    }

    // Only a copy of the guest's own default allocator can be created here.
    // Its callbacks are names interpreted by GuestCPU, never host addresses.
    private func defaultAllocatorContext() throws -> [Int] {
        var fields = Array(repeating:0,count:9)
        for (i,name) in [(5,"_malloc"),(6,"_realloc"),(7,"_free")] {
            let key = "allocator." + name
            if let old = virtualCF.addresses[key] { fields[i] = old; continue }
            let slot = try cpu.reserve(8)
            virtualCF.addresses[key] = slot
            image.imports[slot] = name
            fields[i] = slot
        }
        return fields
    }

    func guestCFArray(_ symbol:String) throws {
        let allocator = cpu.x[0], pointer = cpu.x[1]
        if symbol == "_CFAllocatorGetDefault" {
            let key = "allocator.default"
            if let existing = virtualCF.addresses[key] { cpu.x[0] = existing; return }
            let value = try make("CFAllocator")
            attributes[value,default:[:]]["defaultAllocatorCopy"] = 1
            virtualCF.addresses[key] = value
            cpu.x[0] = value
            return
        }
        if symbol == "_CFGetAllocator" {
            cpu.x[0] = attributes[allocator]?["cfAllocator"] ?? 0
            return
        }
        guard allocator == 0 || image.imports[allocator] == "_kCFAllocatorSystemDefault" ||
              attributes[allocator]?["defaultAllocatorCopy"] == 1 else {
            throw Stop("未対応の CFAllocator")
        }
        switch symbol {
        case "_CFAllocatorGetContext":
            guard pointer != 0, try cpu.read(pointer,8) == 0 else { throw Stop("CFAllocatorContext のバージョン不一致") }
            for (i,value) in try defaultAllocatorContext().enumerated() {
                try cpu.write(pointer &+ i*8,value,8)
            }
        case "_CFAllocatorCreate":
            guard pointer != 0 else { cpu.x[0] = 0; return }
            let fields = try (0..<9).map { try cpu.read(pointer &+ $0*8,8) }
            guard fields == (try defaultAllocatorContext()) else { cpu.x[0] = 0; return }
            let copy = try make("CFAllocator")
            attributes[copy,default:[:]]["defaultAllocatorCopy"] = 1
            cpu.x[0] = copy
        case "_CFArrayCreate":
            let count = cpu.x[2], callbacks = cpu.x[3]
            guard (0...4096).contains(count), count == 0 || pointer != 0,
                  collection.entries <= cpu.objectLimit*8-count else { throw Stop("CFArray の作成上限") }
            var retain = 0
            if callbacks != 0 && image.imports[callbacks] != "_kCFTypeArrayCallBacks" {
                guard try cpu.read(callbacks,8) == 0 else { throw Stop("CFArrayCallBacks のバージョン不一致") }
                retain = try cpu.read(callbacks &+ 8,8)
            }
            collection.entries += count
            var values = [Int]()
            for i in 0..<count {
                let item = try cpu.read(pointer &+ i*8,8)
                let held = try retain == 0 ? item : runBlockHelper(retain,allocator,item)
                values.append(held)
            }
            let array = try make("NSArray")
            collection.arrays[array] = values
            attributes[array,default:[:]]["cfAllocator"] = allocator
            cpu.x[0] = array
        default: throw Stop("未対応の CFArray 関数")
        }
    }
}
