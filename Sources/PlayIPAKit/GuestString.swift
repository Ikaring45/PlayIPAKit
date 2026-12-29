extension UIKitGuest {
    // Darwin arm64 libc++ char ostringstream. Both the complete object and
    // its ostream construction table place the virtual basic_ios at +112.
    // Only the offsets and address points are provided. Unsupported virtual
    // calls stop at a guest symbol, never an arbitrary address or a null PC.
    func installOutputStreamTables() throws {
        let type = "NSt3__119basic_ostringstreamIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        let vtt = "__ZTT" + type, vtable = "__ZTV" + type
        let sites = image.imports.filter { $0.value == vtt || $0.value == vtable }
        // A streambuf vtable is a data import. A self-reference here would
        // otherwise dispatch a virtual call through an unrelated adjacent import.
        let bufferName = "__ZTVNSt3__115basic_stringbufIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        let buffers = image.imports.filter { $0.value == bufferName }
        if !buffers.isEmpty {
            let bufferTable = try cpu.reserve(144)
            for (slot,method) in ["~basic_stringbuf","delete","imbue","setbuf","seekoff","seekpos",
                                  "sync","showmanyc","xsgetn","underflow","uflow","pbackfail","xsputn","overflow"].enumerated() {
                let endpoint = bufferTable+128+slot
                image.imports[endpoint] = "std::basic_stringbuf<char>::" + method
                try cpu.write(bufferTable+16+slot*8,endpoint,8)
            }
            for site in buffers.keys { image.relocated[site] = bufferTable }
        }
        guard !sites.isEmpty else { return }
        let table = try cpu.reserve(208)
        let construction = table+80, pointers = table+160, unsupported = table+192
        image.imports[unsupported] = "std::ostringstream (virtual call)"
        for base in [table,construction] {
            try cpu.write(base,112,8)
            try cpu.write(base+40,-112,8)
            try cpu.write(base+48,-112,8)
            for slot in [24,32,64,72] { try cpu.write(base+slot,unsupported,8) }
        }
        for (i,address) in [table+24,construction+24,construction+64,table+64].enumerated() {
            try cpu.write(pointers+8*i,address,8)
        }
        for (site,name) in sites { image.relocated[site] = name == vtt ? pointers : table }
    }

    // The default C locale has one opaque identity for the guest's lifetime.
    // Named locales and user-installed facets are not represented.
    func classicLocale() throws -> Int {
        if classicLocaleStorage == 0 { classicLocaleStorage = try cpu.reserve(16) }
        return classicLocaleStorage
    }

    func copyClassicLocale(from source:Int,to target:Int) throws {
        let locale = try classicLocale()
        guard try cpu.read(source,8) == locale else { throw Stop("未対応の C++ ロケール") }
        try cpu.write(target,locale,8)
    }

    // The classic char facet can widen a single char without any change
    // to its byte representation. Other operations need their own slots.
    func guestLocaleFacet(_ locale:Int,_ identifier:Int) throws -> Int {
        guard try cpu.read(locale,8) == classicLocale(),
              image.imports[identifier] == "__ZNSt3__15ctypeIcE2idE" else {
            throw Stop("未対応の C++ ロケールファセット")
        }
        if classicCharFacet == 0 {
            let object = try cpu.reserve(144)
            let table = object+32, unsupported = object+120, widen = object+128
            image.imports[unsupported] = "std::ctype<char> (virtual call)"
            image.imports[widen] = "std::ctype<char>::do_widen(char)"
            try cpu.write(object,table,8)
            for i in 0..<11 { try cpu.write(table+8*i,i == 7 ? widen : unsupported,8) }
            classicCharFacet = object
        }
        return classicCharFacet
    }

    // Keep the vptr installed by the guest constructor.
    func initializeGuestStream(_ base:Int,_ buffer:Int) throws {
        for off in stride(from:8,to:136,by:8) { try cpu.write(base &+ off,0,8) }
        try cpu.write(base &+ 8,0x1002,4) // skipws | dec
        try cpu.write(base &+ 16,6,8)
        try cpu.write(base &+ 32,buffer == 0 ? 1 : 0,4)
        try cpu.write(base &+ 40,buffer,8)
        try cpu.write(base &+ 48,classicLocale(),8)
    }

    // An ostream sentry validates the stream before formatted output. Tied
    // streams and implicit flushes require a streambuf implementation.
    func streamSentry(_ sentry:Int,_ stream:Int,ending:Bool) throws {
        let owner = try ending ? cpu.read(sentry &+ 8,8) : stream
        let primary = try cpu.read(owner,8)
        let delta = try cpu.read(primary &- 24,8)
        let ios = owner &+ delta
        if delta == 216 {
            // This stream has a larger inline buffer, with both in/out bits
            // set. Only the sentry examines ios_base. Do not reinterpret the
            // buffer as a stringbuf or open a host stream.
            guard try cpu.read(ios &+ 40,8) == owner &+ 8,
                  try cpu.read(owner &+ 104,4) == 24 else { throw Stop("未対応の C++ 入出力バッファ") }
        } else if delta != 112 { throw Stop("未対応の C++ 出力ストリーム形式") }
        let good = try cpu.read(ios &+ 32,4) == 0
        if ending {
            if good, try cpu.read(ios &+ 40,8) != 0, try cpu.read(ios &+ 8,4) & 0x2000 != 0 {
                throw Stop("未対応の C++ 出力ストリーム同期")
            }
        } else {
            if good, try cpu.read(ios &+ 136,8) != 0 { throw Stop("未対応の C++ ストリーム連結") }
            try cpu.write(sentry,good ? 1 : 0,1)
            try cpu.write(sentry &+ 8,owner,8)
        }
    }

    // ios::in | ios::out alone does not identify a stringbuf. Require the
    // address point installed by installOutputStreamTables for a duplex sink.
    private func streamMode(_ object:Int) throws -> Int {
        let mode = try cpu.read(object &+ 96,4)
        if mode == 16 { return mode }
        guard mode == 24 else { throw Stop("未対応の C++ ストリームモード") }
        let table = try cpu.read(object,8)
        guard table > 0, table <= Int.max-104,
              image.imports[try cpu.read(table+96,8)] == "std::basic_stringbuf<char>::xsputn",
              image.imports[try cpu.read(table,8)] == "std::basic_stringbuf<char>::~basic_stringbuf" else {
            throw Stop("未対応の C++ 入出力バッファ")
        }
        return mode
    }

    private func outputState(_ owner:Int) throws -> Int {
        let delta = try cpu.read(cpu.read(owner,8) &- 24,8)
        guard delta == 112 || delta == 216 else { throw Stop("未対応の C++ 出力ストリーム形式") }
        let ios = owner &+ delta
        guard try cpu.read(ios &+ 136,8) == 0, try cpu.read(ios &+ 48,8) == classicLocale() else {
            throw Stop("未対応の C++ 出力ストリーム")
        }
        if delta == 216 {
            guard try cpu.read(ios &+ 40,8) == owner &+ 8, try streamMode(owner &+ 8) == 24 else {
                throw Stop("未対応の C++ 入出力バッファ")
            }
        }
        return ios
    }

    // stringbuf has no external sink. Its bytes are already in guest memory,
    // so flush only validates that this is the supported in-memory buffer.
    func guestOutput(_ owner:Int,byte:Int?) throws {
        let saved = cpu.x
        defer { cpu.x = saved }
        let ios = try outputState(owner)
        guard try cpu.read(ios &+ 32,4) == 0 else { return }
        let buffer = try cpu.read(ios &+ 40,8)
        guard buffer == owner &+ 8 else { throw Stop("未対応の C++ 出力ストリーム同期") }
        _ = try streamMode(buffer)
        if let byte {
            let temporary = try cpu.reserve(1)
            defer { try? cpu.release(temporary) }
            try cpu.write(temporary,byte,1)
            try streamPut(buffer,temporary,1)
        }
    }

    // Integer insertion for an untied ostringstream in the classic locale.
    func putGuestInteger(_ owner:Int,_ value:Int,_ code:Character) throws {
        let saved = cpu.x
        defer { cpu.x = saved }
        let ios = try outputState(owner)
        guard try cpu.read(ios &+ 32,4) == 0 else { return }
        let flags = try cpu.read(ios &+ 8,4), width = try cpu.read(ios &+ 24,8)
        let buffer = try cpu.read(ios &+ 40,8)
        guard buffer == owner &+ 8, flags & 0x2000 == 0, width <= 65536 else {
            throw Stop("未対応の C++ 数値書式")
        }
        // Format the guest address itself without ever dereferencing it.
        let pointer = code == "p"
        let radix = pointer || flags & 8 != 0 ? 16 : (flags & 64 != 0 ? 8 : 10)
        let upper = !pointer && flags & 0x4000 != 0
        let signed = code == "i" || code == "l" || code == "x"
        let narrow = code == "i" || code == "j"
        let number = narrow ? Int(Int32(truncatingIfNeeded:value)) : value
        var prefix = ""
        let magnitude:UInt
        if signed && radix == 10 {
            prefix = number < 0 ? "-" : flags & 0x800 != 0 ? "+" : ""
            magnitude = number.magnitude
        } else {
            magnitude = UInt(bitPattern:narrow ? value & 0xffffffff : value)
            if pointer || (flags & 0x200 != 0 && magnitude != 0) {
                if radix == 16 { prefix = upper ? "0X" : "0x" }
                if radix == 8 { prefix = "0" }
            }
        }
        let digits = String(magnitude,radix:radix,uppercase:upper)
        let raw = try cpu.read(ios &+ 144,4)
        let fill:UInt8 = raw == 0xffffffff ? 32 : UInt8(truncatingIfNeeded:raw)
        let padding = [UInt8](repeating:fill,count:max(0,max(0,width)-prefix.utf8.count-digits.utf8.count))
        var bytes = Array(prefix.utf8)+Array(digits.utf8)
        let align = flags & 0xb0
        bytes.insert(contentsOf:padding,at:align == 0x20 ? bytes.count : align == 0x10 ? prefix.utf8.count : 0)
        let temporary = try cpu.reserve(bytes.count)
        defer { try? cpu.release(temporary) }
        for (i,b) in bytes.enumerated() { try cpu.write(temporary+i,Int(b),1) }
        try streamPut(buffer,temporary,bytes.count)
        try cpu.write(ios &+ 24,0,8)
    }

    // In-memory stringbuf, with an inline or heap-backed libc++ string.
    // Snapshot the input first, since the guest may append its own buffer.
    func streamPut(_ object:Int,_ source:Int,_ count:Int) throws {
        let duplex = try streamMode(object) == 24
        var start = try cpu.read(object &+ 40,8), next = try cpu.read(object &+ 48,8)
        var end = try cpu.read(object &+ 56,8)
        let high = try cpu.read(object &+ 88,8)
        let string = object &+ 64
        let header = try cpu.read(string &+ 16,8)
        let buffer = try header < 0 ? cpu.read(string,8) : string
        let capacity = header < 0 ? (header & Int.max)-1 : 22
        let size = try header < 0 ? cpu.read(string &+ 8,8) : header >> 56
        // An initially empty duplex buffer may not have a put area yet.
        let empty = duplex && start == 0 && next == 0 && end == 0 && high == 0 && header >= 0 && size == 0
        if empty { start = string; next = string; end = string }
        guard start == buffer, start > 0, (0...1048576).contains(capacity),
              size >= 0, size <= capacity,
              start <= next, next <= end, end <= start &+ capacity,
              high == 0 || (high >= start && high <= end),
              count >= 0, count <= 1048576 - (next-start), count <= cpu.remainingTransfer else {
            throw Stop("C++ ストリームの書き込み範囲不正")
        }
        var getStart = 0, getNext = 0
        if duplex {
            if header < 0 {
                guard cpu.allocationSize(start) > capacity,
                      start > object &+ 103 || start &+ capacity < object else {
                    throw Stop("C++ 入出力ストリームの文字列範囲不正")
                }
            }
            let lower = try cpu.read(object &+ 16,8), current = try cpu.read(object &+ 24,8)
            let upper = try cpu.read(object &+ 32,8)
            if lower != 0 || current != 0 || upper != 0 {
                guard lower >= start, lower <= current, current <= upper, upper <= max(high,next) else {
                    throw Stop("C++ 入出力ストリームの読み込み範囲不正")
                }
                getStart = lower-start
                getNext = current-start
            }
        }
        if count == 0 { cpu.x[0] = 0; return }
        let used = next-start+count
        // An inlined sputc may have advanced pptr beyond string::size.
        // Preserve that extra prefix too when resize moves the storage.
        let writeAt = used > end-start ? min(size,next-start) : next-start
        guard used-writeAt <= cpu.remainingTransfer else { throw Stop("C++ ストリーム転送上限") }
        var bytes = [UInt8]()
        bytes.reserveCapacity(used-writeAt)
        for i in writeAt..<(next-start) { bytes.append(UInt8(try cpu.read(start &+ i,1))) }
        for i in 0..<count { bytes.append(UInt8(try cpu.read(source &+ i,1))) }
        cpu.remainingTransfer -= bytes.count
        var target = start
        if used > end-start {
            let saved = cpu.x
            defer { cpu.x = saved }
            cpu.x[0] = string
            cpu.x[1] = min(1048575,used <= capacity ? capacity : max(used,capacity*2))
            cpu.x[2] = 0
            guard used <= cpu.x[1] else { throw Stop("C++ ストリーム上限") }
            try cppString("6resizeEmc")
            target = try cpu.read(string &+ 16,8) < 0 ? cpu.read(string,8) : string
            try cpu.write(object &+ 40,target,8)
            try cpu.write(object &+ 56,target &+ cpu.x[1],8)
        }
        for (i,b) in bytes.enumerated() { try cpu.write(target &+ (writeAt+i),Int(b),1) }
        let upper = target &+ max(used,high-start)
        try cpu.write(object &+ 48,target &+ used,8)
        try cpu.write(object &+ 88,upper,8)
        if duplex {
            try cpu.write(object &+ 16,target &+ getStart,8)
            try cpu.write(object &+ 24,target &+ getNext,8)
            try cpu.write(object &+ 32,upper,8)
        }
        cpu.x[0] = count
    }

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
