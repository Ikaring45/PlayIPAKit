import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVectorTests:XCTestCase {
    private func example(_ instructions:[UInt32]) throws -> UIKitGuest {
        var code = Data(count:32)
        for word in instructions + [0xd65f03c0] {
            withUnsafeBytes(of:word.littleEndian) { code.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(code))
        g.image.segments.append((4096,32,code.count-32))
        return g
    }

    func testCompareAllFourDoubleLanes() throws {
        // Compare two pairs of doubles, then reduce their four equality flags.
        for different in -1...4 {
            let g = try example([0x4e66e4e7,0x4e64e463,0x4e8318e7,0x0e6128e7,0x2e71a8e7])
            for i in 0..<4 {
                let left = i < 2 ? 7 : 3, right = i < 2 ? 6 : 4
                let a = different == 4 ? Double.nan : Double(i)
                let b = different == i ? 99.0 : (i == 0 ? -0.0 : a)
                for (reg,number) in [(left,a),(right,b)] {
                    let bits = Int(truncatingIfNeeded:number.bitPattern)
                    if i%2 == 0 { g.cpu.fp[reg] = bits } else { g.cpu.fpHigh[reg] = bits }
                }
            }
            try g.cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(g.cpu.fp[7],different == -1 ? 0xffff : 0)
            XCTAssertEqual(g.cpu.fpHigh[7],0)
        }
    }

    func testSinglePrecisionAndNarrowVector() throws {
        for op:UInt32 in [0x0e22e425,0x4e22e425] {
            let g = try example([op])
            g.cpu.fp[1] = Int(Float.nan.bitPattern)
            g.cpu.fp[2] = Int(Float.nan.bitPattern)
            g.cpu.fpHigh[1] = Int(Float(-0.0).bitPattern)
            g.cpu.fpHigh[5] = 17
            try g.cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(g.cpu.fp[5],-4294967296)
            XCTAssertEqual(g.cpu.fpHigh[5],op == 0x0e22e425 ? 0 : -1)
        }
    }

    func testOddLanesNarrowHighAndUnsignedMinimum() throws {
        let g = try example([0x4e875867,0x4e6128e7,0x6e71a8e5])
        g.cpu.fp[3] = 0x1234567800000000
        g.cpu.fpHigh[3] = 0x2345678900000000
        g.cpu.fp[7] = 0x3456abcd00000000
        g.cpu.fpHigh[7] = 0x4567800100000000
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.fp[7],0x2345678912345678)
        XCTAssertEqual(g.cpu.fpHigh[7],Int(truncatingIfNeeded:UInt64(0x8001abcd67895678)))
        XCTAssertEqual(g.cpu.fp[5],0x1234)
        XCTAssertEqual(g.cpu.fpHigh[5],0)
    }
}
