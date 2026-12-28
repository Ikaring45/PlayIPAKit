extension UIKitGuest {
    // Darwin arm64 variadic arguments occupy eight-byte stack slots.
    func formatGuestString(_ output:Int,_ format:Int,_ arguments:Int,capacity:Int? = nil) throws {
        var bytes = [Int](), index = 0, next = arguments
        func take(_ base:Int,_ offset:Int) throws -> Int {
            guard offset < 65536, cpu.remainingTransfer > 0 else { throw Stop("書式文字列上限") }
            cpu.remainingTransfer -= 1
            return try cpu.read(base &+ offset,1)
        }
        while true {
            let byte = try take(format,index)
            if byte == 0 { break }
            index += 1
            guard bytes.count < 65536 else { throw Stop("書式出力上限") }
            if byte != 37 { bytes.append(byte); continue }
            var code = try take(format,index)
            index += 1
            if code == 37 { bytes.append(37); continue }
            let zeroPad = code == 48
            var width = 0
            while (48...57).contains(code) {
                width = width * 10 + code - 48
                guard width <= 65536 else { throw Stop("書式幅上限") }
                code = try take(format,index)
                index += 1
            }
            let start = bytes.count
            let wide = code == 108 || code == 122
            if wide {
                code = try take(format,index)
                index += 1
                if code == 108 { code = try take(format,index); index += 1 }
            }
            let value = try cpu.read(next,8)
            next &+= 8
            switch code {
            case 115 where !wide:
                var i = 0
                while true {
                    let c = try take(value,i)
                    if c == 0 { break }
                    guard bytes.count < 65536 else { throw Stop("書式出力上限") }
                    bytes.append(c)
                    i += 1
                }
            case 100,105:
                bytes += String(wide ? value : Int(Int32(truncatingIfNeeded:value))).utf8.map(Int.init)
            case 117,120,88:
                let number = UInt(bitPattern:wide ? value : value & 0xffffffff)
                bytes += String(number,radix:code == 117 ? 10 : 16,uppercase:code == 88).utf8.map(Int.init)
            case 99 where !wide: bytes.append(value & 255)
            default: throw Stop("未対応の printf 書式コード " + String(code))
            }
            let padding = max(0,width - (bytes.count-start))
            guard bytes.count + padding <= 65536 else { throw Stop("書式出力上限") }
            if padding > 0 {
                let zeros = zeroPad && code != 115 && code != 99
                let sign = zeros && bytes.count > start && bytes[start] == 45
                bytes.insert(contentsOf:repeatElement(zeros ? 48 : 32,count:padding),at:start + (sign ? 1 : 0))
            }
        }
        if let capacity {
            guard capacity >= 0 else { throw Stop("文字列バッファサイズ上限") }
            if capacity > 0 {
                let count = min(capacity-1,bytes.count)
                for i in 0..<count { try cpu.write(output &+ i,bytes[i],1) }
                try cpu.write(output &+ count,0,1)
            }
            // snprintf returns the full byte count even when truncated.
            cpu.x[0] = bytes.count
            return
        }
        let pointer = try cpu.reserve(bytes.count+1)
        for (i,c) in bytes.enumerated() { try cpu.write(pointer+i,c,1) }
        try cpu.write(pointer+bytes.count,0,1)
        try cpu.write(output,pointer,8)
        cpu.x[0] = bytes.count
    }

    func cppConcatenate(_ prefix:Int,_ string:Int,_ output:Int) throws {
        let header = try cpu.read(string &+ 16,8)
        let count = try header < 0 ? cpu.read(string &+ 8,8) : header >> 56
        let pointer = try header < 0 ? cpu.read(string,8) : string
        var length = 0
        while try cpu.read(prefix &+ length,1) != 0 {
            length += 1
            guard length <= 65536 else { throw Stop("C++ string 上限") }
        }
        let saved = cpu.x
        defer { cpu.x = saved }
        try cpu.write(output &+ 16,0,8)
        cpu.x[0] = output
        cpu.x[1] = prefix
        cpu.x[2] = length
        try cppString("6assignEPKcm")
        cpu.x[1] = pointer
        cpu.x[2] = count
        try cppString("6appendEPKcm")
    }

    // Darwin arm64 libc++ alternate string layout. All addresses are guest-only.
    func cppString(_ op:String) throws {
        let object = cpu.x[0], first = cpu.x[1], second = cpu.x[2]
        if op.hasPrefix("C1") || op.hasPrefix("C2") { try cpu.write(object &+ 16,0,8) }
        let header = try cpu.read(object &+ 16,8)
        let long = header < 0
        let buffer = try long ? cpu.read(object,8) : object
        let old = try long ? cpu.read(object &+ 8,8) : header >> 56
        let capacity = long ? (header & Int.max)-1 : 22
        guard old >= 0, old <= capacity, capacity <= 1<<20 else { throw Stop("C++ string のサイズ不正") }
        var count = old, minimum = old
        var fill = 0, source:Int?, start = old, insertion:[UInt8]?
        switch op {
        case "7compareEPKc":
            // Only the C string ends at NUL. The left side can contain
            // embedded zeros and uses its stored size.
            guard first != 0 else { throw Stop("C++ 比較文字列がありません") }
            for i in 0...old {
                guard cpu.remainingTransfer > 0 else { throw Stop("C++ 文字列比較上限") }
                cpu.remainingTransfer -= 1
                let rhs = try cpu.read(first &+ i,1)
                if i == old { cpu.x[0] = rhs == 0 ? 0 : 0xffffffff; return }
                if rhs == 0 { cpu.x[0] = 1; return }
                let lhs = try cpu.read(buffer &+ i,1)
                if lhs != rhs { cpu.x[0] = lhs < rhs ? 0xffffffff : 1; return }
            }
            return
        case "4findEcm":
            cpu.x[0] = -1
            guard (0..<old).contains(second) else { return }
            for i in second..<old {
                guard cpu.remainingTransfer > 0 else { throw Stop("文字列検索上限") }
                cpu.remainingTransfer -= 1
                if try cpu.read(buffer &+ i,1) == (first & 255) { cpu.x[0] = i; break }
            }
            return
        case "21__grow_by_and_replaceEmmmmmmPKc":
            let keep = cpu.x[4], remove = cpu.x[5], insert = cpu.x[6], pointer = cpu.x[7]
            guard first == capacity, cpu.x[3] == old, (0...old).contains(keep),
                  (0...(old-keep)).contains(remove), (0...1048576).contains(insert),
                  (0...1048576).contains(second) else { throw Stop("C++ string 置換範囲不正") }
            let length = old-remove+insert
            let bytes = max(length,capacity+second)+1
            guard bytes <= 1<<20, length <= cpu.remainingTransfer else { throw Stop("文字列転送上限") }
            cpu.remainingTransfer -= length
            let result = try cpu.reserve(bytes)
            for i in 0..<length {
                let address:Int
                if i < keep { address = buffer &+ i }
                else if i < keep+insert { address = pointer &+ (i-keep) }
                else { address = buffer &+ (i-insert+remove) }
                try cpu.write(result+i,cpu.read(address,1),1)
            }
            try cpu.write(object,result,8)
            try cpu.write(object &+ 8,length,8)
            try cpu.write(object &+ 16,Int.min | bytes,8)
            if long { try cpu.release(buffer) }
            return
        case "6insertEmPKcm":
            let n = cpu.x[3]
            guard (0...old).contains(first), (0...((1<<20)-old)).contains(n),
                  old+n <= cpu.remainingTransfer else { throw Stop("C++ 文字列の挿入範囲不正") }
            guard n > 0 else { return }
            // The source may point into the same string. Capture both ranges
            // before moving the tail or changing a short string into a long one.
            start = first
            count = old+n
            var tail = [UInt8]()
            tail.reserveCapacity(count-start)
            for i in 0..<n { tail.append(UInt8(try cpu.read(second &+ i,1))) }
            for i in start..<old { tail.append(UInt8(try cpu.read(buffer &+ i,1))) }
            insertion = tail
        case "6appendEmc","6assignEmc":
            start = op == "6appendEmc" ? old : 0
            guard first >= 0, first <= (1<<20)-start else { throw Stop("C++ 文字列の繰り返し上限") }
            count = start + first
            fill = second & 255
        case "6resizeEmc": count = first; fill = second & 255
        case "7reserveEm": minimum = first
        case "9push_backEc": count = old+1; fill = first & 255
        case "C2ERKS5_mmRKS4_","C1ERKS5_mmRKS4_","6assignERKS5_mm","aSERKS5_","C1ERKS5_","C2ERKS5_","6appendERKS5_":
            let other = try cpu.read(first &+ 16,8)
            let length = try other < 0 ? cpu.read(first &+ 8,8) : other >> 56
            guard (0...1048576).contains(length) else { throw Stop("C++ string コピー範囲不正") }
            start = op == "6appendERKS5_" ? old : 0
            source = try other < 0 ? cpu.read(first,8) : first
            if op.contains("ERKS5_mm") {
                guard (0...length).contains(second), let address = source else { throw Stop("C++ 部分文字列の範囲不正") }
                source = address &+ second
                count = Int(min(UInt(length-second),UInt(bitPattern:cpu.x[3])))
            } else { count = start+length }
        case "6appendEPKc","6assignEPKc","aSEPKc","C2EPKc","C1EPKc":
            if !op.contains("append") { start = 0 }
            var length = 0
            while try cpu.read(first &+ length,1) != 0 {
                length += 1
                guard length <= 65536 else { throw Stop("C++ string 上限") }
            }
            source = first
            count = start+length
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
        if let insertion {
            for (i,b) in insertion.enumerated() { try cpu.write(target &+ (start+i),Int(b),1) }
        } else if count > start {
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
