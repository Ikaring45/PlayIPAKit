// Pure address conversion for the little-endian arm64 guest. No host sockets.
extension UIKitGuest {
    // ARM64 Darwin ifaddrs followed by a sockaddr_dl in guest storage.
    // This is a URLSession-only route with no IP or hardware address.
    func guestInterfaces() throws -> Int {
        guard network.enabled else { return 0 }
        guard interfaceLists.count < 64 else { throw Stop("インターフェイス一覧の上限") }
        let list = try cpu.reserve(80)
        let link = list+56
        try cpu.write(list+8,link+8,8)
        try cpu.write(list+16,0x41,4) // IFF_UP | IFF_RUNNING
        try cpu.write(list+24,link,8)
        try cpu.write(link,20,1)
        try cpu.write(link+1,18,1) // AF_LINK
        try cpu.write(link+2,1,2) // guest interface index
        try cpu.write(link+4,1,1) // IFT_OTHER
        try cpu.write(link+5,6,1)
        for (i,b) in "guest0".utf8CString.enumerated() { try cpu.write(link+8+i,Int(b),1) }
        interfaceLists.insert(list)
        return list
    }

    // BSD inet_addr and inet_aton share the same numeric syntax. The last
    // component fills 32, 24, 16 or 8 bits depending on the number of dots.
    func guestIPv4(_ pointer:Int) throws -> UInt32? {
        guard pointer != 0 else { return nil }
        var bytes = [UInt8]()
        for offset in 0...4096 {
            let c = UInt8(try cpu.read(pointer &+ offset,1))
            if c == 0 { break }
            guard offset < 4096 else { return nil }
            bytes.append(c)
        }
        while let c = bytes.last, c == 32 || (9...13).contains(c) { bytes.removeLast() }
        let parts = bytes.split(separator:46,omittingEmptySubsequences:false)
        guard (1...4).contains(parts.count) else { return nil }
        var result:UInt32 = 0
        for (index,part) in parts.enumerated() {
            var digits = part
            var base:UInt32 = 10
            if digits.first == 48 {
                if let next = digits.dropFirst().first, next == 120 || next == 88 {
                    base = 16
                    digits = digits.dropFirst(2)
                } else { base = 8 }
            }
            guard !digits.isEmpty else { return nil }
            var value:UInt32 = 0
            for byte in digits {
                let digit:UInt32
                switch byte {
                case 48...57: digit = UInt32(byte - 48)
                case 65...70: digit = UInt32(byte - 65) + 10
                case 97...102: digit = UInt32(byte - 97) + 10
                default: return nil
                }
                guard digit < base, value <= (UInt32.max - digit) / base else { return nil }
                value = value * base + digit
            }
            if index == parts.count - 1 {
                guard value <= UInt32.max >> (8 * index) else { return nil }
                result |= value
            } else {
                guard value <= 255 else { return nil }
                result |= value << (24 - 8 * index)
            }
        }
        return result.byteSwapped
    }
}
