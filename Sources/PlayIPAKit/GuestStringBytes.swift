import Foundation

extension UIKitGuest {
    func guestCharacter(_ object:Int,at index:Int) throws -> Int {
        let units = try text(object).utf16
        guard (0..<units.count).contains(index) else { throw Stop("文字の範囲外") }
        return Int(units[units.index(units.startIndex,offsetBy:index)])
    }

    // CFRange and the result are in UTF-16 code units. The ninth Darwin ARM64
    // argument is a pointer to a byte count on the caller's argument stack.
    func guestStringBytes() throws {
        let x = cpu.x
        let start = x[1], length = x[2], encoding = x[3] & 0xffffffff
        let loss = UInt8(truncatingIfNeeded:x[4]), external = x[5] & 255 != 0
        let buffer = x[6], used = try cpu.read(x[31],8)
        let input = try text(x[0])
        guard start >= 0, length >= 0, length <= 65536, start <= input.utf16.count-length,
              buffer == 0 || x[7] >= 0 else { throw Stop("CFString 変換範囲が不正です") }
        let capacity = buffer == 0 ? Int.max : x[7]
        let units = Array(input.utf16.dropFirst(start).prefix(length))
        var bytes = [UInt8]()
        var consumed = 0
        if external && ((encoding == 0x08000100 && capacity < 3) || (encoding == 0x0100 && capacity < 2)) {
            if used != 0 { try cpu.write(used,0,8) }
            cpu.x[0] = 0
            return
        }
        switch encoding {
        case 0x08000100: if external && capacity >= 3 { bytes = [0xef,0xbb,0xbf] }
        case 0x0100: if external && capacity >= 2 { bytes = [0xff,0xfe] }
        case 0x10000100,0x14000100,0x0600,0x0201: break
        default: throw Stop("未対応の CFString エンコード")
        }
        while consumed < length {
            let unit = units[consumed]
            if encoding == 0x0100 || encoding == 0x10000100 || encoding == 0x14000100 {
                if capacity - bytes.count < 2 { break }
                let pair = encoding == 0x10000100 ? unit.byteSwapped : unit
                bytes.append(UInt8(truncatingIfNeeded:pair))
                bytes.append(UInt8(pair >> 8))
                consumed += 1
                continue
            }
            let width = (0xd800...0xdbff).contains(unit) && consumed+1 < length &&
                (0xdc00...0xdfff).contains(units[consumed+1]) ? 2 : 1
            let part:[UInt8]
            if encoding == 0x08000100 && (width == 2 || !(0xd800...0xdfff).contains(unit)) {
                part = Array(String(decoding:units[consumed..<(consumed+width)],as:UTF16.self).utf8)
            } else if unit < (encoding == 0x0201 ? 256 : 128) { part = [UInt8(unit)] }
            else if loss != 0 { part = [loss] }
            else { break }
            if capacity - bytes.count < part.count { break }
            bytes += part
            consumed += width
        }
        guard bytes.count <= cpu.remainingTransfer else { throw Stop("CFString 転送上限") }
        cpu.remainingTransfer -= bytes.count
        if buffer != 0 {
            for (i,byte) in bytes.enumerated() { try cpu.write(buffer &+ i,Int(byte),1) }
        }
        if used != 0 { try cpu.write(used,bytes.count,8) }
        cpu.x[0] = consumed
    }
}
