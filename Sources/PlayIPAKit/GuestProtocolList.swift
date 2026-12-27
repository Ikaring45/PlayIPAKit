import Foundation

extension UIKitGuest {
    // Only the selected list on this protocol. Objective-C's copy API does
    // not recursively append descriptions from adopted protocols.
    func protocolMethods(_ proto:Int,required:Bool,instance:Bool) throws -> [(selector:Int,types:Int)] {
        if proto == 0 { return [] }
        let field = 24 + (required ? 0 : 16) + (instance ? 0 : 8)
        let list = try image.load(proto &+ field)
        if list == 0 { return [] }
        let flags = try image.load(list,4), count = try image.load(list &+ 4,4)
        let relative = flags & 0x80000000 != 0
        let stride = flags & 0xfffc
        guard stride >= (relative ? 12 : 16), stride <= 256, count <= 16384 else {
            throw Stop("未対応のプロトコル記述")
        }
        func resolve(_ p:Int) throws -> Int {
            let delta = Int(Int32(truncatingIfNeeded:try image.load(p,4)))
            return delta == 0 ? 0 : p &+ delta
        }
        return try (0..<count).map { i in
            let slot = list &+ 8 &+ (stride*i)
            var sel = try relative ? resolve(slot) : image.load(slot)
            if relative && flags & 0x40000000 == 0 { sel = try image.load(sel) }
            let types = try relative ? resolve(slot &+ 4) : image.load(slot &+ 8)
            return (sel,types)
        }
    }

    func copyProtocolMethods(_ proto:Int,required:Bool,instance:Bool,count:Int) throws -> Int {
        let methods = try protocolMethods(proto,required:required,instance:instance)
        if count != 0 { try cpu.write(count,methods.count,4) }
        guard !methods.isEmpty else { return 0 }
        // cpu.reserve supplies zero-filled space including the last pair.
        let storage = try cpu.reserve((methods.count+1)*16)
        for (i,m) in methods.enumerated() {
            selectors[m.selector] = try image.cString(m.selector)
            try cpu.write(storage+i*16,m.selector,8)
            try cpu.write(storage+i*16+8,m.types,8)
        }
        return storage
    }
}
