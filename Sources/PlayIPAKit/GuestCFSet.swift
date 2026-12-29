import Foundation

extension UIKitGuest {
    // Retain the guest handles in the same storage used by NSSet. NULL
    // callbacks mean pointer identity, including for NSString instances.
    func cfSetCall(_ symbol:String) throws -> Bool {
        let id = cpu.x[0], arg = cpu.x[1], extra = cpu.x[2]
        func makeSet(_ mutable:Bool,_ values:[Int],_ callbacks:Int) throws -> Int {
            guard values.count <= 4096, collection.entries + values.count <= cpu.objectLimit*8 else {
                throw Stop("CFSet 要素数の上限")
            }
            let ref = try make(mutable ? "NSMutableSet" : "NSSet")
            attributes[ref,default:[:]]["cfCallbacks"] = callbacks
            collection.arrays[ref] = values
            collection.entries += values.count
            return ref
        }
        switch symbol {
        case "_CFSetCreateMutable":
            guard (0...65536).contains(arg) else { throw Stop("CFSet 容量上限") }
            cpu.x[0] = try makeSet(true,[],extra)
            return true
        case "_CFSetCreateCopy","_CFSetCreateMutableCopy":
            let mutable = symbol == "_CFSetCreateMutableCopy"
            let source = mutable ? extra : arg
            guard (!mutable || (0...65536).contains(arg)), ["NSSet","NSMutableSet"].contains(type(source)) else {
                throw Stop("不正な CFSet コピー")
            }
            cpu.x[0] = try makeSet(mutable,collection.arrays[source] ?? [],attributes[source]?["cfCallbacks"] ?? 1)
            return true
        default: break
        }
        guard ["NSSet","NSMutableSet"].contains(type(id)) else { return false }
        var values = collection.arrays[id] ?? []
        guard values.count <= 4096 else { throw Stop("CFSet 要素数の上限") }
        func index() throws -> Int? {
            if let i = values.firstIndex(of:arg) { return i }
            guard attributes[id]?["cfCallbacks"] != 0 else { return nil }
            if ["NSString","NSMutableString"].contains(type(arg)) {
                let key = try text(arg)
                return try values.firstIndex { ref in
                    guard ["NSString","NSMutableString"].contains(type(ref)) else { return false }
                    return try text(ref) == key
                }
            }
            if type(arg) == "NSNumber", let n = try numberValue(arg) {
                return try values.firstIndex { ref in
                    guard type(ref) == "NSNumber" else { return false }
                    return try numberValue(ref) == n && collection.floating[ref] == collection.floating[arg]
                }
            }
            return nil
        }
        switch symbol {
        case "_CFSetGetCount": cpu.x[0] = values.count
        case "_CFSetGetValue": cpu.x[0] = try index().map { values[$0] } ?? 0
        case "_CFSetContainsValue", "_CFSetGetCountOfValue": cpu.x[0] = try index() == nil ? 0 : 1
        case "_CFSetGetValueIfPresent":
            if let i = try index() {
                if extra != 0 { try cpu.write(extra,values[i],8) }
                cpu.x[0] = 1
            } else { cpu.x[0] = 0 }
        case "_CFSetGetValues":
            for (i,value) in values.enumerated() { try cpu.write(arg &+ i*8,value,8) }
        case "_CFSetApplyFunction":
            guard image.containsInstruction(arg) else { throw Stop("CFSet のコールバックが不正です") }
            for value in values { try runBlockHelper(arg,value,extra) }
        case "_CFSetAddValue","_CFSetSetValue","_CFSetReplaceValue","_CFSetRemoveValue","_CFSetRemoveAllValues":
            guard type(id) == "NSMutableSet" else { throw Stop("変更できない CFSet") }
            if symbol == "_CFSetRemoveAllValues" { values.removeAll() }
            else if let i = try index() {
                if symbol == "_CFSetRemoveValue" { values.remove(at:i) }
                else if symbol != "_CFSetAddValue" { values[i] = arg }
            } else if symbol == "_CFSetAddValue" || symbol == "_CFSetSetValue" {
                guard values.count < 4096, collection.entries < cpu.objectLimit*8 else { throw Stop("CFSet 要素数の上限") }
                values.append(arg)
                collection.entries += 1
            }
            collection.arrays[id] = values
        default: return false
        }
        return true
    }
}
