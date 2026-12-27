extension UIKitGuest {
    // Darwin arm64 libc++ alternate string layout. All addresses are guest-only.
    func cppString(_ op:String) throws {
        let object = cpu.x[0], first = cpu.x[1], second = cpu.x[2]
        let header = try cpu.read(object &+ 16,8)
        let long = header < 0
        let buffer = try long ? cpu.read(object,8) : object
        let old = try long ? cpu.read(object &+ 8,8) : header >> 56
        let capacity = long ? (header & Int.max)-1 : 22
        guard old >= 0, old <= capacity, capacity <= 1<<20 else { throw Stop("C++ string のサイズ不正") }
        var count = old, minimum = old
        var fill = 0, source:Int?, start = old
        switch op {
        case "6resizeEmc": count = first; fill = second & 255
        case "7reserveEm": minimum = first
        case "9push_backEc": count = old+1; fill = first & 255
        case "6appendEPKcm","6assignEPKcm":
            if op.contains("assign") { start = 0 }
            guard (0...1048576).contains(second) else { throw Stop("C++ string のデータ上限") }
            source = first
            count = start + second
        case "D1Ev","D2Ev":
            if long { try cpu.release(buffer) }
            return
        default: throw Stop("未対応の C++ string 操作 " + op)
        }
        guard count >= 0, minimum >= 0, max(count,minimum) <= min(cpu.remainingTransfer,1<<20) else {
            throw Stop("C++ string の上限")
        }
        cpu.remainingTransfer -= count
        let grow = max(count,minimum) > capacity
        let newCapacity = max(count,minimum)+1
        let target = try grow ? cpu.reserve(newCapacity) : buffer
        if grow {
            for i in 0..<min(start,count) { try cpu.write(target+i,cpu.read(buffer &+ i,1),1) }
        }
        if count > start {
            for i in start..<count {
                let byte = try source.map { try cpu.read($0 &+ (i-start),1) } ?? fill
                try cpu.write(target &+ i,byte,1)
            }
        }
        try cpu.write(target &+ count,0,1)
        if grow {
            try cpu.write(object,target,8)
            try cpu.write(object &+ 16,Int.min | newCapacity,8)
            if long { try cpu.release(buffer) }
        }
        if grow || long { try cpu.write(object &+ 8,count,8) }
        else { try cpu.write(object &+ 23,count,1) }
    }
}
