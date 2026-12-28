import Foundation

extension UIKitGuest {
    // This is a virtual build label, shared with the guest SystemVersion.plist.
    // It is not the build number of the device running the interpreter.
    var guestBuildVersion:String { "PlayIPA18" }

    func readGuestSystemInfo(byName:Bool) throws {
        let x = cpu.x
        let i = byName ? 1 : 2
        let out = x[i], size = x[i+1]
        func fail(_ code:Int) throws {
            try cpu.write(guestErrno,code,4)
            cpu.x[0] = 0xffffffff
        }
        guard x[i+2] == 0, x[i+3] == 0 else { return try fail(1) }
        let name:String
        if byName {
            guard x[0] != 0 else { return try fail(14) }
            name = try runtimeName(x[0])
        } else {
            guard x[1] & 0xffffffff == 2, x[0] != 0 else { return try fail(45) }
            switch (try cpu.read(x[0],4),try cpu.read(x[0] &+ 4,4)) {
            case (1,65): name = "kern.osversion"
            case (6,1): name = "hw.machine"
            default: return try fail(45)
            }
        }
        let value:String
        switch name {
        case "kern.osversion": value = guestBuildVersion
        case "kern.osproductversion": value = guestSystemVersion
        case "hw.machine": value = "arm64"
        default: return try fail(45)
        }
        let bytes = Array(value.utf8)+[0]
        guard size != 0 else { return try fail(14) }
        if out == 0 {
            try cpu.write(size,bytes.count,8)
        } else {
            let available = try cpu.read(size,8)
            let n = min(Int(clamping:UInt(bitPattern:available)),bytes.count)
            for j in 0..<n { try cpu.write(out &+ j,Int(bytes[j]),1) }
            try cpu.write(size,n,8)
            if n < bytes.count { return try fail(12) }
        }
        cpu.x[0] = 0
    }
}
