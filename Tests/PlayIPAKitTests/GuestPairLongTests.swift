import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPairLongTests:XCTestCase {
    private func run(_ instruction:UInt32,_ lo:Int,_ hi:Int,prior:Int = 0) throws -> GuestCPU {
        var data = Data(count:32)
        for var op:UInt32 in [instruction,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        let cpu = g.cpu
        let d = Int(instruction & 31), n = Int((instruction >> 5) & 31)
        cpu.fp[d] = prior
        cpu.fpHigh[d] = prior
        cpu.fp[n] = lo
        cpu.fpHigh[n] = hi
        try cpu.execute(4096,call:g.dispatch)
        return cpu
    }

    func testNarrowReadsAllSourceLanesBeforeWritingAliasedDestination() throws {
        let words = try run(0x0ea12800,0x0123456789abcdef,Int(bitPattern:0xfedcba9887654321))
        XCTAssertEqual(words.fp[0],Int(bitPattern:0x8765432189abcdef))
        XCTAssertEqual(words.fpHigh[0],0)
        let halves = try run(0x0e612841,0x123456781234abcd,Int(bitPattern:0xfedcba9812345678))
        XCTAssertEqual(halves.fp[1],Int(bitPattern:0xba9856785678abcd))
        let bytes = try run(0x0e212883,0x0102030405060708,0x1112131415161718)
        XCTAssertEqual(bytes.fp[3],0x1214161802040608)
        let upper = try run(0x4ea128c5,-1,0x1234567800112233,prior:91)
        XCTAssertEqual(upper.fp[5],91)
        XCTAssertEqual(upper.fpHigh[5],0x00112233ffffffff)
    }

    func testWidenShiftsAndVectorConversion() throws {
        let widened = try run(0x2f20a400,Int(bitPattern:0xffffffff12345678),-1)
        XCTAssertEqual(widened.fp[0],0x12345678)
        XCTAssertEqual(widened.fpHigh[0],0xffffffff)
        let high = try run(0x4f11a400,0,Int(bitPattern:0xfffe00048000ffff))
        XCTAssertEqual(high.fp[0],Int(bitPattern:0xffff0000fffffffe))
        XCTAssertEqual(high.fpHigh[0],Int(bitPattern:0xfffffffc00000008))
        let cvt = try run(0x6e61d800,255,-1)
        XCTAssertEqual(cvt.fp[0],Int(truncatingIfNeeded:Double(255).bitPattern))
        XCTAssertEqual(cvt.fpHigh[0],Int(truncatingIfNeeded:Double(UInt.max).bitPattern))
        let single = try run(0x0e21d800,Int(bitPattern:0xffffffff00000001),-1)
        XCTAssertEqual(single.fp[0],Int(bitPattern:0xbf8000003f800000))
        XCTAssertEqual(single.fpHigh[0],0)
        XCTAssertThrowsError(try run(0x2e61d800,1,2))
        XCTAssertThrowsError(try run(0x2f40a400,1,2))
    }

    func testModifiedImmediateShiftsOnesBeforeInverting() throws {
        let narrow = try run(0x2f01d7e0,0,0,prior:-1)
        XCTAssertEqual(narrow.fp[0],Int(bitPattern:0xffc00000ffc00000))
        XCTAssertEqual(narrow.fpHigh[0],0)
        let wide = try run(0x4f01c7e0,0,0,prior:-1)
        XCTAssertEqual(wide.fp[0],0x00003fff00003fff)
        XCTAssertEqual(wide.fpHigh[0],wide.fp[0])
        let ones = try run(0x6f07d7e0,0,0)
        XCTAssertEqual(ones.fp[0],Int(bitPattern:0xff000000ff000000))
        XCTAssertEqual(ones.fpHigh[0],ones.fp[0])
    }

    func testVectorMultiplyAndNarrowReduction() throws {
        var bytes = Data(count:32)
        for var op:UInt32 in [0x4ea39c42,0x4eb1b840,0xd65f03c0] {
            withUnsafeBytes(of:&op) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((4096,32,12))
        cpu.fp[2] = 0x00000003ffffffff
        cpu.fpHigh[2] = 0x0000000200000004
        cpu.fp[3] = 0x0000000400000002
        cpu.fpHigh[3] = 0x0000000600000005
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[2],0x0000000cfffffffe)
        XCTAssertEqual(cpu.fpHigh[2],0x0000000c00000014)
        XCTAssertEqual(cpu.fp[0],42)
        XCTAssertEqual(cpu.fpHigh[0],0)
    }

    func testWideningVectorAddSelectsHalvesAndSupportsAliasing() throws {
        var bytes = Data(count:32)
        for var op:UInt32 in [0x6ea20001,0x0ea20003,0x6ea21000,0xd65f03c0] {
            withUnsafeBytes(of:&op) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        cpu.fp[0] = -1
        cpu.fpHigh[0] = 0x00000002ffffffff
        cpu.fp[2] = 0x00000007fffffffe
        cpu.fpHigh[2] = 0x0000000300000001
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[1],0x100000000)
        XCTAssertEqual(cpu.fpHigh[1],5)
        XCTAssertEqual(cpu.fp[3],-3)
        XCTAssertEqual(cpu.fpHigh[3],6)
        XCTAssertEqual(cpu.fp[0],0)
        XCTAssertEqual(cpu.fpHigh[0],0x300000002)
        let bytesAdded = try run(0x0e200000,-1,0)
        XCTAssertEqual(bytesAdded.fp[0],Int(bitPattern:0xfffefffefffefffe))
        XCTAssertEqual(bytesAdded.fpHigh[0],bytesAdded.fp[0])
        XCTAssertThrowsError(try run(0x6ee00000,0,0))
    }

    func testUnsignedWidenPairsAndAliasedRegister() throws {
        let x = try run(0x6e202800,-1,0x0807060504030201)
        XCTAssertEqual(x.fp[0],0x01fe01fe01fe01fe)
        XCTAssertEqual(x.fpHigh[0],0x000f000b00070003)
        let short = try run(0x2e202820,0x0000fffe,123,prior:99)
        XCTAssertEqual(short.fp[0],509)
        XCTAssertEqual(short.fpHigh[0],0)
    }

    func testSignedPairsAccumulateAndRejectReservedEncoding() throws {
        let signed = try run(0x4e602840,-1,0x7fff7fff00010000)
        XCTAssertEqual(signed.fp[0],Int(bitPattern:0xfffffffefffffffe))
        XCTAssertEqual(signed.fpHigh[0],0x0000fffe00000001)
        let acc = try run(0x6ea06862,1,-1,prior:Int.max)
        XCTAssertEqual(acc.fp[2],Int.min)
        XCTAssertEqual(acc.fpHigh[2],Int.max &+ 0x1fffffffe)
        XCTAssertThrowsError(try run(0x6ee02800,0,0))
    }
}
