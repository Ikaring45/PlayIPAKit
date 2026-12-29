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
