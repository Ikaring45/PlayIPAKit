import Foundation

extension UIKitGuest {
    // Use an immutable guest NSData snapshot. Mapping or applying a contiguous
    // region exposes only interpreter addresses, never host Data pointers.
    func dispatchDataCall(_ symbol:String) throws {
        let x = cpu.x
        func read(_ ref:Int) throws -> Data {
            if image.imports[ref] == "__dispatch_data_empty" { return Data() }
            guard let data = collection.data[ref] else { throw Stop("未知の Dispatch Data") }
            return data
        }
        func create(_ bytes:Data) throws -> Int {
            let ref = try make("NSData")
            collection.data[ref] = bytes
            return ref
        }
        func charge(_ size:Int) throws {
            guard size >= 0, size <= 2<<20, size <= cpu.remainingTransfer else {
                throw Stop("Dispatch Data の上限")
            }
            cpu.remainingTransfer -= size
        }
        if symbol == "_dispatch_data_create" {
            let count = x[1], destructor = x[3]
            guard x[0] != 0 || count == 0 else { throw Stop("Dispatch Data のバッファがありません") }
            try charge(count)
            let bytes = try Data((0..<count).map { UInt8(try cpu.read(x[0] &+ $0,1)) })
            let ref = try create(bytes)
            if destructor != 0 {
                switch image.imports[destructor] {
                case "__dispatch_data_destructor_free", "___dispatch_data_destructor_free":
                    // No guest reference to the source buffer survives the copy.
                    try cpu.release(x[0])
                case nil, "__NSConcreteGlobalBlock", "__NSConcreteStackBlock":
                    try enqueueOperation(destructor,queue:x[2])
                default: throw Stop("未対応の Dispatch Data 解放方法")
                }
            }
            cpu.x[0] = ref
            return
        }
        let bytes = try read(x[0])
        switch symbol {
        case "_dispatch_data_get_size": cpu.x[0] = bytes.count
        case "_dispatch_data_create_concat":
            let other = try read(x[1])
            try charge(bytes.count+other.count)
            cpu.x[0] = try create(bytes+other)
        case "_dispatch_data_create_subrange":
            let offset = min(bytes.count,x[1] < 0 ? bytes.count : x[1])
            let size = min(bytes.count-offset,x[2] < 0 ? bytes.count : x[2])
            try charge(size)
            cpu.x[0] = try create(bytes.subdata(in:offset..<(offset+size)))
        case "_dispatch_data_create_map", "_dispatch_data_apply":
            let apply = symbol == "_dispatch_data_apply"
            if apply && bytes.isEmpty { cpu.x[0] = 1; return }
            let ref = try collection.data[x[0]] == nil ? create(bytes) : x[0]
            _ = try foundation("bytes",ref,"NSData",0)
            let ptr = cpu.x[0]
            if apply {
                let entry = try cpu.read(x[1] &+ 16,8)
                cpu.x[0] = try runBlockHelper(entry,x[1],ref,0,ptr,bytes.count) & 1
            } else {
                if x[1] != 0 { try cpu.write(x[1],ptr,8) }
                if x[2] != 0 { try cpu.write(x[2],bytes.count,8) }
                cpu.x[0] = ref
            }
        default: throw Stop("未対応の Dispatch Data 操作")
        }
    }
}
