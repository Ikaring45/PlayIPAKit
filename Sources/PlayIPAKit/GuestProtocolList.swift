import Foundation

extension UIKitGuest {
    // Framework classes have no class_ro_t in the guest image. Only use
    // known protocol declarations when the in-image superclass chain ends.
    private static let externalProtocolNames:[String:Set<String>] = [
        "NSObject":["NSObject"],
        "NSNull":["NSObject","NSCopying","NSCoding","NSSecureCoding"],
        "UIView":["NSCoding","UIAppearance","UIAppearanceContainer","UICoordinateSpace",
                  "UIAccessibilityIdentification","UITraitEnvironment","CALayerDelegate"],
        "UIViewController":["NSCoding","UIAppearanceContainer","UITraitEnvironment"]
    ]

    private func guestProtocolName(_ proto:Int) throws -> String? {
        if proto == 0 { return nil }
        if let symbol = image.imports[proto] {
            let prefix = "_OBJC_PROTOCOL_$_"
            guard symbol.hasPrefix(prefix), symbol.count > prefix.count else { return nil }
            return String(symbol.dropFirst(prefix.count))
        }
        let value = try image.cString(image.load(proto &+ 8))
        return value.isEmpty ? nil : value
    }

    func guestConforms(_ id:Int,to target:Int) throws -> Bool {
        guard id != 0, target != 0 else { return false }
        let expected = try guestProtocolName(target)
        var base = type(id)
        guard base != "?" else { throw Stop("未知の準拠型 " + base) }
        var cls = classIDs[base] ?? 0
        var visited = Set<Int>(), lists = [Int]()
        while classes[cls] != nil {
            guard visited.insert(cls).inserted, visited.count <= 64 else { throw Stop("継承上限") }
            lists.append(try image.load(ro(cls) &+ 40))
            cls = try image.load(cls &+ 8)
            base = type(cls)
        }
        // Different images may emit distinct records for one named protocol.
        var budget = 2048
        while let list = lists.popLast() {
            if list == 0 { continue }
            let count = try image.load(list)
            guard (0...budget).contains(count) else { throw Stop("プロトコル数超過") }
            budget -= count
            for i in 0..<count {
                let proto = try image.load(list &+ (8+8*i))
                if proto == target { return true }
                if let expected, try guestProtocolName(proto) == expected { return true }
                if proto != 0, visited.insert(proto).inserted, image.imports[proto] == nil {
                    lists.append(try image.load(proto &+ 16))
                }
            }
        }
        guard let expected else { return false }
        for _ in 0..<16 {
            if Self.externalProtocolNames[base]?.contains(expected) == true { return true }
            guard let parent = Self.externalParents[base] else { return false }
            base = parent
        }
        throw Stop("UIKit の継承上限")
    }

    // Single-selector lookup includes methods inherited through adopted
    // protocols. Keep the list-copying API local to the declaration.
    func protocolDescription(_ proto:Int,key:String,required:Bool,instance:Bool) throws -> (selector:Int,types:Int)? {
        var pending = [proto], seen = Set<Int>(), links = 2048, remaining = 65536
        while let current = pending.popLast() {
            guard current != 0, seen.insert(current).inserted, image.imports[current] == nil else { continue }
            let methods = try protocolMethods(current,required:required,instance:instance)
            remaining -= methods.count
            guard remaining >= 0 else { throw Stop("プロトコルメソッドの検索上限") }
            if let match = try methods.first(where:{ try image.cString($0.selector) == key }) {
                selectors[match.selector] = key
                return match
            }
            let list = try image.load(current &+ 16)
            if list == 0 { continue }
            let count = try image.load(list)
            guard (0...links).contains(count) else { throw Stop("プロトコル数超過") }
            links -= count
            for i in (0..<count).reversed() {
                pending.append(try image.load(list &+ (8+8*i)))
            }
        }
        return nil
    }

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
