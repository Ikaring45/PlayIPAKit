import Foundation
import XCTest
#if canImport(AudioToolbox)
import AudioToolbox
#endif
@testable import PlayIPAKit

final class GuestAudioFormatTests:XCTestCase {
    func testBadInputsDoNotWriteOutputs() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu, spec = try cpu.reserve(40), result = try cpu.reserve(8)
        let guardWord = 0x0123456789abcdef
        try cpu.write(result,guardWord,8)
        for symbol in ["_AudioFormatGetPropertyInfo","_AudioFormatGetProperty"] {
            func query(_ property:Int,_ bytes:Int,_ pointer:Int) throws -> Int {
                cpu.x[0] = property
                cpu.x[1] = bytes
                cpu.x[2] = pointer
                cpu.x[3] = result
                cpu.x[4] = result+4
                try g.dispatch(symbol)
                return cpu.x[0]
            }
            let adnc = 0x61646e63
            XCTAssertEqual(try query(0x666e616d,40,1),0x70726f70)
            XCTAssertEqual(try query(adnc,39,1),0x21737063)
            XCTAssertEqual(try query(adnc,40,0),0xffffffce)
            XCTAssertThrowsError(try query(adnc,40,Int.max))
            XCTAssertEqual(try query(adnc,40,spec),0x21666d74)
            try cpu.write(spec+8,0x61616320,4)
            try cpu.write(spec,Int(truncatingIfNeeded:Double.nan.bitPattern),8)
            XCTAssertEqual(try query(adnc,40,spec),0x21666d74)
            try cpu.write(spec,0,8)
            try cpu.write(spec+36,1,4)
            XCTAssertEqual(try query(adnc,40,spec),0x21666d74)
            try cpu.write(spec+36,0,4)
            try cpu.write(spec+8,0,4)
            XCTAssertEqual(try cpu.read(result,8),guardWord)
        }
    }

    func testAACAndOpusInformationMatchesNativeQueries() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let spec = try g.cpu.reserve(40), output = try g.cpu.reserve(4)
        for codec:UInt32 in [0x61616320,0x6f707573] {
            #if canImport(AudioToolbox)
            var description = AudioStreamBasicDescription()
            description.mFormatID = codec
            var size:UInt32 = 0
            let status = AudioFormatGetPropertyInfo(0x61646e63,40,&description,&size)
            #else
            let status:Int32 = 0x666d743f, size:UInt32 = 0
            #endif
            try g.cpu.write(spec+8,Int(codec),4)
            g.cpu.x[0] = 0x61646e63
            g.cpu.x[1] = 40
            g.cpu.x[2] = spec
            g.cpu.x[3] = output
            try g.dispatch("_AudioFormatGetPropertyInfo")
            XCTAssertEqual(g.cpu.x[0],Int(UInt32(bitPattern:status)))
            let written = try g.cpu.read(output,4)
            if status == 0 { XCTAssertEqual(written,Int(size)) }
            print("Guest adnc",String(codec,radix:16),"status",status,"result bytes",size)
        }
    }

    func testDecodeChannelCountsAndByteCapacity() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu, spec = try cpu.reserve(40), size = try cpu.reserve(8)
        let codec = 0x61616320, canary = 0x6c6c6c6c
        try cpu.write(spec+8,codec,4) // AAC, only mFormatID is required.
        try cpu.write(size,canary,4)
        try cpu.write(size+4,canary,4)
        func query(_ info:Bool,_ output:Int) throws -> Int {
            cpu.x[0] = 0x61646e63 | (1 << 48)
            cpu.x[1] = 40 | (1 << 40)
            cpu.x[2] = spec
            cpu.x[3] = size
            cpu.x[4] = output
            try g.dispatch(info ? "_AudioFormatGetPropertyInfo" : "_AudioFormatGetProperty")
            return cpu.x[0]
        }
        defer { XCTAssertEqual(try? cpu.read(size+4,4),canary) }
        #if canImport(AudioToolbox)
        var asbd = AudioStreamBasicDescription()
        asbd.mFormatID = UInt32(codec)
        let property = kAudioFormatProperty_AvailableDecodeNumberChannels
        var count:UInt32 = 0
        let status = AudioFormatGetPropertyInfo(property,40,&asbd,&count)
        XCTAssertEqual(try query(true,Int.max),Int(UInt32(bitPattern:status)))
        guard status == 0 else {
            XCTAssertEqual(try cpu.read(size,4),canary)
            XCTAssertEqual(try query(false,0),Int(UInt32(bitPattern:status)))
            return
        }
        let bytes = Int(count)
        XCTAssertEqual(try cpu.read(size,4),bytes)
        try cpu.write(size,0,4)
        XCTAssertEqual(try query(false,0),0)
        XCTAssertEqual(try cpu.read(size,4),bytes)
        guard bytes > 0, bytes <= 4096, bytes % 4 == 0 else { return }
        let buffer = try cpu.reserve(bytes+4)
        try cpu.write(buffer,canary,4)
        try cpu.write(buffer+bytes,canary,4)
        try cpu.write(size,bytes-1,4)
        XCTAssertEqual(try query(false,buffer),0x2173697a)
        XCTAssertEqual(try cpu.read(size,4),bytes-1)
        XCTAssertEqual(try cpu.read(buffer,4),canary)
        var expected = [UInt32](repeating:0,count:bytes/4)
        let result = expected.withUnsafeMutableBytes { raw in
            AudioFormatGetProperty(property,40,&asbd,&count,raw.baseAddress)
        }
        try cpu.write(size,0xffffffff,4)
        XCTAssertEqual(try query(false,buffer),Int(UInt32(bitPattern:result)))
        XCTAssertEqual(try cpu.read(buffer+bytes,4),canary)
        if result == 0 {
            XCTAssertEqual(try cpu.read(size,4),Int(count))
            for i in 0..<(Int(count)/4) {
                XCTAssertEqual(try cpu.read(buffer+4*i,4),Int(expected[i]))
            }
        }
        #else
        XCTAssertEqual(try query(true,Int.max),0x666d743f)
        XCTAssertEqual(try query(false,size+4),0x666d743f)
        XCTAssertEqual(try cpu.read(size,4),canary)
        #endif
    }
}
