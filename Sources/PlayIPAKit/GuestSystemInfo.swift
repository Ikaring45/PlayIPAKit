import Foundation

extension UIKitGuest {
    // Darwin LP64 struct tm. Keep pointers to the zone strings in guest storage.
    func guestBrokenDownTime(_ source:Int,_ output:Int,zone:TimeZone) throws {
        func failure(_ code:Int) throws {
            if guestErrno == 0 { guestErrno = try make("errno") }
            try cpu.write(guestErrno,code,4)
            cpu.x[0] = 0
        }
        guard source != 0 && output != 0 else { return try failure(14) }
        let seconds = try cpu.read(source,8)
        guard (-11644473600...253402300799).contains(seconds) else { return try failure(84) }
        let instant = Date(timeIntervalSince1970:TimeInterval(seconds))
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.second,.minute,.hour,.day,.month,.year,.weekday],from:instant)
        guard let second = c.second, let minute = c.minute, let hour = c.hour, let day = c.day,
              let month = c.month, let year = c.year, let weekday = c.weekday,
              let ordinal = calendar.ordinality(of:.day,in:.year,for:instant) else { return try failure(84) }
        let name = zone.abbreviation(for:instant) ?? zone.identifier
        let address:Int
        if let known = collection.zoneNames[name] { address = known }
        else {
            guard collection.zoneNames.count < 256, name.utf8.count < 128 else { return try failure(84) }
            address = try cpu.reserve(name.utf8.count+1)
            for (i,b) in name.utf8.enumerated() { try cpu.write(address+i,Int(b),1) }
            collection.zoneNames[name] = address
        }
        let fields = [second,minute,hour,day,month-1,year-1900,weekday-1,ordinal-1,
                      zone.isDaylightSavingTime(for:instant) ? 1 : 0]
        for (i,field) in fields.enumerated() { try cpu.write(output &+ (i*4),field,4) }
        try cpu.write(output &+ 40,zone.secondsFromGMT(for:instant),8)
        try cpu.write(output &+ 48,address,8)
        cpu.x[0] = output
    }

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
