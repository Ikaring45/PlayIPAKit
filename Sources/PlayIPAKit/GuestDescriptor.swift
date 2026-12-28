import Foundation

// Read-only snapshots. Descriptor numbers are local to one guest. Paths are
// never passed to host file APIs, including the two virtual random devices.
enum GuestDescriptor {
    case snapshot(Data,Int)
    case directory(String)
    case random
}

extension UIKitGuest {
    var guestSystemVersion:String {
        let v = guestOSVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion == 0 ? "" : ".\(v.patchVersion)")
    }

    // Darwin error numbers are independent of the host OS.
    func guestErrorString(_ code:Int,_ buffer:Int,_ capacity:Int) throws {
        let messages = [1:"Operation not permitted",2:"No such file or directory",4:"Interrupted system call",
            5:"Input/output error",9:"Bad file descriptor",12:"Cannot allocate memory",13:"Permission denied",
            14:"Bad address",17:"File exists",20:"Not a directory",21:"Is a directory",22:"Invalid argument",
            24:"Too many open files",28:"No space left on device",30:"Read-only file system",
            34:"Result too large",45:"Operation not supported",60:"Operation timed out"]
        guard capacity > 0 else { cpu.x[0] = 34; return }
        guard buffer != 0 else { cpu.x[0] = 14; return }
        let message = messages[code] ?? "Unknown error: " + String(code)
        let count = min(capacity-1,message.utf8.count)
        for (i,c) in message.utf8.prefix(count).enumerated() { try cpu.write(buffer &+ i,Int(c),1) }
        try cpu.write(buffer &+ count,0,1)
        cpu.x[0] = count < message.utf8.count ? 34 : (messages[code] == nil ? 22 : 0)
    }

    func descriptorCall(_ symbol:String,path:String?) throws {
        let x = cpu.x
        func fail(_ code:Int) throws {
            if guestErrno == 0 { guestErrno = try make("errno") }
            try cpu.write(guestErrno,code,4)
            cpu.x[0] = symbol == "_read" || symbol == "_write" || symbol == "_getxattr" ? -1 : 0xffffffff
        }
        let statPath = ["_stat","_stat$INODE64","_lstat","_lstat$INODE64"].contains(symbol)
        var resolved:GuestDescriptor?
        let attribute = symbol == "_setxattr" || symbol == "_getxattr" || symbol == "_removexattr"
        if symbol == "_open" || symbol == "_mkdir" || statPath || attribute {
            guard let raw = path else { return try fail(14) }
            guard raw.utf8.count <= 4096 else { return try fail(63) }
            let parts = raw.split(separator:"/").filter { $0 != "." }
            guard raw.hasPrefix("/"), !parts.contains("..") else { return try fail(13) }
            guard parts.count <= 64 else { return try fail(63) }
            let name = "/" + parts.joined(separator:"/")
            if attribute {
                guard parts.first == "App", collection.directories.contains(name) || collection.files[name] != nil else {
                    return try fail(2)
                }
                guard x[1] != 0 else { return try fail(14) }
                let key = try runtimeName(x[1])
                guard !key.isEmpty, key.utf8.count <= 127 else { return try fail(22) }
                let prior = collection.extendedAttributes[name]?[key]
                let remove = symbol == "_removexattr"
                let options = x[remove ? 2 : 5] & 0xffffffff
                guard options & ~(symbol == "_setxattr" ? 7 : 1) == 0, options & 6 != 6,
                      remove || x[4] & 0xffffffff == 0 else { return try fail(22) }
                if symbol == "_getxattr" {
                    guard let prior else { return try fail(93) }
                    if x[2] != 0 && x[3] != 0 {
                        guard x[3] >= prior.count else { return try fail(34) }
                        guard prior.count <= cpu.remainingTransfer else { throw Stop("ゲストの読み込み上限") }
                        cpu.remainingTransfer -= prior.count
                        for (i,b) in prior.enumerated() { try cpu.write(x[2] &+ i,Int(b),1) }
                    }
                    cpu.x[0] = prior.count
                    return
                }
                if remove {
                    guard let prior else { return try fail(93) }
                    collection.extendedAttributes[name]?[key] = nil
                    if collection.extendedAttributes[name]?.isEmpty == true { collection.extendedAttributes[name] = nil }
                    collection.attributeCount -= 1
                    collection.attributeBytes -= prior.count
                } else {
                    if options & 2 != 0 && prior != nil { return try fail(17) }
                    if options & 4 != 0 && prior == nil { return try fail(93) }
                    guard (0...65536).contains(x[3]) else { return try fail(34) }
                    guard x[2] != 0 || x[3] == 0 else { return try fail(14) }
                    let total = collection.attributeBytes - (prior?.count ?? 0) + x[3]
                    guard total <= 1048576, prior != nil || collection.attributeCount < 1024 else { return try fail(28) }
                    guard x[3] <= cpu.remainingTransfer else { throw Stop("ゲストの書き込み上限") }
                    cpu.remainingTransfer -= x[3]
                    var data = Data(capacity:x[3])
                    for i in 0..<x[3] { data.append(UInt8(try cpu.read(x[2] &+ i,1))) }
                    collection.extendedAttributes[name,default:[:]][key] = data
                    if prior == nil { collection.attributeCount += 1 }
                    collection.attributeBytes = total
                }
                cpu.x[0] = 0
                return
            }
            if symbol == "_mkdir" {
                guard parts.first == "App" else { return try fail(13) }
                if collection.directories.contains(name) || collection.files[name] != nil || sql.contains(name) {
                    return try fail(17)
                }
                let parent = "/" + parts.dropLast().joined(separator:"/")
                guard collection.directories.contains(parent) else {
                    return try fail(collection.files[parent] != nil || sql.contains(parent) ? 20 : 2)
                }
                guard collection.directories.count < 4096 else { return try fail(28) }
                collection.directories.insert(name)
                cpu.x[0] = 0
                return
            }
            // There are no symbolic links in the guest filesystem.
            let path = name
            let flags = statPath ? 0 : x[1] & 0xffffffff
            // Darwin O_RDONLY, O_CLOEXEC, O_DIRECTORY and O_NOFOLLOW.
            guard flags & ~0x01100100 == 0 else { return try fail(45) }
            let item:GuestDescriptor
            if path == "/System/Library/CoreServices/SystemVersion.plist" {
                let fields = ["ProductName":"iPhone OS","ProductVersion":guestSystemVersion,"ProductBuildVersion":guestBuildVersion]
                item = .snapshot(try PropertyListSerialization.data(fromPropertyList:fields,format:.xml,options:0),0)
            } else if path == "/dev/urandom" || path == "/dev/random" { item = .random }
            else if path == "/dev/null" { item = .snapshot(Data(),0) }
            else if path == "/App" || path.hasPrefix("/App/") {
                if collection.directories.contains(path) { item = .directory(path) }
                else if let bytes = collection.files[path] { item = .snapshot(bytes,0) }
                else { return try fail(2) }
            } else { return try fail(2) }
            if flags & 0x00100000 != 0 {
                guard case .directory = item else { return try fail(20) }
            }
            if !statPath {
                guard let fd = (3..<67).first(where:{ descriptors[$0] == nil }) else { return try fail(24) }
                descriptors[fd] = item
                cpu.x[0] = fd
                return
            }
            resolved = item
        }
        let fd = x[0] & 0xffffffff
        if symbol == "_write" {
            // Standard output and error are discard-only streams. Never copy
            // guest log messages to the console, files or diagnostics.
            guard fd == 1 || fd == 2 else { return try fail(9) }
            guard (0...1048576).contains(x[2]), x[2] <= cpu.remainingTransfer else { return try fail(22) }
            if x[2] > 0 {
                guard x[1] != 0 else { return try fail(14) }
                _ = try cpu.read(x[1],1)
                _ = try cpu.read(x[1] &+ (x[2]-1),1)
            }
            cpu.remainingTransfer -= x[2]
            cpu.x[0] = x[2]
            return
        }
        if statPath || symbol == "_fstat" || symbol == "_fstat$INODE64" {
            // Darwin arm64 struct stat. The fixed layout is independent of the
            // host platform. The guest filesystem does not keep timestamps.
            guard x[1] != 0 else { return try fail(14) }
            let size:Int, mode:Int
            if !statPath && fd <= 2 {
                size = 0
                mode = fd == 0 ? 0o020444 : 0o020222
            } else {
                guard let file = resolved ?? descriptors[fd] else { return try fail(9) }
                switch file {
                case .snapshot(let bytes,_): size = bytes.count; mode = 0o100444
                case .random: size = 0; mode = 0o020444
                case let .directory(path): size = 0; mode = 0o040000 | (collection.directoryModes[path] ?? 0o555)
                }
            }
            for i in stride(from:0,to:144,by:8) { try cpu.write(x[1] &+ i,0,8) }
            try cpu.write(x[1] &+ 4,mode,2)
            try cpu.write(x[1] &+ 6,1,2)
            try cpu.write(x[1] &+ 96,size,8)
            try cpu.write(x[1] &+ 104,(size+511)/512,8)
            try cpu.write(x[1] &+ 112,4096,4)
            cpu.x[0] = 0
            return
        }
        guard let file = descriptors[fd] else { return try fail(9) }
        if symbol == "_close" {
            descriptors[fd] = nil
            cpu.x[0] = 0
            return
        }
        guard symbol == "_read", (0...1048576).contains(x[2]) else { return try fail(22) }
        let count:Int
        switch file {
        case .snapshot(let bytes,let position): count = min(bytes.count-position,x[2])
        case .random: count = x[2]
        case .directory: return try fail(21)
        }
        guard count <= cpu.remainingTransfer else { throw Stop("ゲストの読み込み上限") }
        guard count == 0 || x[1] != 0 else { return try fail(14) }
        cpu.remainingTransfer -= count
        switch file {
        case .snapshot(let bytes,let position):
            for i in 0..<count { try cpu.write(x[1] &+ i,Int(bytes[bytes.startIndex+position+i]),1) }
            descriptors[fd] = .snapshot(bytes,position+count)
        case .random:
            var rng = SystemRandomNumberGenerator()
            for i in stride(from:0,to:count,by:8) {
                let word:UInt64 = rng.next()
                for j in 0..<min(8,count-i) { try cpu.write(x[1] &+ (i+j),Int((word >> (j*8)) & 255),1) }
            }
        case .directory: return try fail(21)
        }
        cpu.x[0] = count
    }
}
