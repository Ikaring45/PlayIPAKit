import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStringBytesTests: XCTestCase {
    func testUTF8RangeByteAndUnitCountsAndNoTrailingNull() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buffer = try cpu.reserve(16), used = try cpu.reserve(8)
        g.stringValues[string] = "X日😀Z"
        try cpu.write(cpu.x[31],used,8)
        func convert(_ out:Int,_ max:Int) throws -> Int {
            cpu.x[0] = string
            cpu.x[1] = 1
            cpu.x[2] = 3
            cpu.x[3] = 0x08000100
            cpu.x[6] = out
            cpu.x[7] = max
            try g.dispatch("_CFStringGetBytes")
            return cpu.x[0]
        }
        XCTAssertEqual(try convert(0,0),3)
        XCTAssertEqual(try cpu.read(used,8),7)
        try cpu.write(buffer,-1,8)
        XCTAssertEqual(try convert(buffer,6),1)
        XCTAssertEqual(try cpu.read(used,8),3)
        XCTAssertEqual(try cpu.read(buffer+3,1),255)
        XCTAssertEqual(try convert(buffer,8),3)
        for (i,b) in "日😀".utf8.enumerated() { XCTAssertEqual(try cpu.read(buffer+i,1),Int(b)) }
        XCTAssertEqual(try cpu.read(buffer+7,1),255)
        XCTAssertThrowsError(try convert(buffer,-1))
    }

    func testCppComparisonUsesStoredLengthAndUnsignedBytes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let ref = try cpu.reserve(24), bytes = try cpu.reserve(64)
        let right = try cpu.reserve(64)
        let symbol = "__ZNKSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE7compareEPKc"
        func compare(_ a:[UInt8],_ b:[UInt8]) throws -> Int {
            for (i,v) in a.enumerated() { try cpu.write(bytes+i,Int(v),1) }
            for (i,v) in (b+[0]).enumerated() { try cpu.write(right+i,Int(v),1) }
            cpu.x[0] = ref
            cpu.x[1] = bytes
            cpu.x[2] = a.count
            try g.cppString("6assignEPKcm")
            cpu.x[0] = ref
            cpu.x[1] = right
            try g.dispatch(symbol)
            return Int(Int32(truncatingIfNeeded:cpu.x[0]))
        }
        XCTAssertEqual(try compare([],[]),0)
        XCTAssertEqual(try compare([97],[97,98]),-1)
        XCTAssertEqual(try compare([97,0,98],[97]),1)
        XCTAssertEqual(try compare([255],[1]),1)
        let long = [UInt8](repeating:90,count:40)
        XCTAssertEqual(try compare(long,long),0)
        XCTAssertEqual(try compare(long,long+[1]),-1)
    }

    func testOverlappingStringInsertionAcrossShortAndLongStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try cpu.reserve(24)
        cpu.x[0] = string
        cpu.x[1] = try g.registerSelector("abcdefghijklmnopqr")
        try g.cppString("6assignEPKc")
        cpu.x[1] = 1
        cpu.x[2] = string+2
        cpu.x[3] = 3
        try g.cppString("6insertEmPKcm")
        XCTAssertEqual(try g.runtimeName(string),"acdebcdefghijklmnopqr")
        cpu.x[1] = 0
        cpu.x[2] = string
        cpu.x[3] = 4
        try g.cppString("6insertEmPKcm")
        XCTAssertEqual(try cpu.read(string+8,8),25)
        XCTAssertEqual(try g.runtimeName(cpu.read(string,8)),"acdeacdebcdefghijklmnopqr")
        cpu.x[1] = 26
        XCTAssertThrowsError(try g.cppString("6insertEmPKcm"))
    }

    func testRepeatedCharacterAppendPreservesInlinePrefixAndTerminator() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try cpu.reserve(24)
        cpu.x[0] = string
        cpu.x[1] = 2
        cpu.x[2] = 65
        try g.cppString("6assignEmc")
        XCTAssertEqual(try cpu.read(string,3),0x4141)
        cpu.x[1] = 24
        cpu.x[2] = 0x17a
        try g.cppString("6appendEmc")
        XCTAssertEqual(cpu.x[0],string)
        let p = try cpu.read(string,8)
        XCTAssertEqual(try cpu.read(string+8,8),26)
        XCTAssertEqual(try cpu.read(p,2),0x4141)
        for i in 2..<26 { XCTAssertEqual(try cpu.read(p+i,1),0x7a) }
        XCTAssertEqual(try cpu.read(p+26,1),0)
        cpu.x[1] = Int.max
        XCTAssertThrowsError(try g.cppString("6appendEmc"))
        XCTAssertEqual(try cpu.read(string+8,8),26)
    }

    func testExternalUTF8DoesNotDropRequiredPrefix() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buf = try cpu.reserve(16)
        g.stringValues[string] = "A"
        try cpu.write(buf,-1,8)
        try cpu.write(cpu.x[31],buf+4,8)
        cpu.x[2] = 1
        cpu.x[3] = 0x08000100
        cpu.x[5] = 1
        cpu.x[6] = buf
        for capacity in [2,4] {
            cpu.x[0] = string
            cpu.x[7] = capacity
            try g.dispatch("_CFStringGetBytes")
            XCTAssertEqual(try cpu.read(buf+4,8),capacity == 2 ? 0 : 4)
            XCTAssertEqual(try cpu.read(buf,4),capacity == 2 ? 0xffffffff : 0x41bfbbef)
        }
    }

    func testLossAndRangeChecks() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buffer = try cpu.reserve(8)
        g.stringValues[string] = "A雪"
        cpu.x[1] = 0
        cpu.x[2] = 2
        cpu.x[3] = 0x0600
        cpu.x[6] = buffer
        cpu.x[7] = 2
        for loss in [0,63] {
            cpu.x[0] = string
            cpu.x[4] = loss
            try g.dispatch("_CFStringGetBytes")
            XCTAssertEqual(cpu.x[0],loss == 0 ? 1 : 2)
        }
        XCTAssertEqual(try cpu.read(buffer,2),0x3f41)
        cpu.x[0] = string
        cpu.x[1] = Int.max
        XCTAssertThrowsError(try g.dispatch("_CFStringGetBytes"))
    }
}
