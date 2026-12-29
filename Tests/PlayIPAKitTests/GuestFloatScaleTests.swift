import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestFloatScaleTests: XCTestCase {
    func testSinglePrecisionScalingUsesSignedW0AndIndependentS0() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for name in ["_ldexpf","_scalbnf"] {
            func scale(_ value:Float,_ exponent:Int32) throws -> Float {
                g.cpu.x[0] = (17 << 32) | Int(UInt32(bitPattern:exponent))
                g.cpu.fp[0] = Int(value.bitPattern)
                g.cpu.fpHigh[0] = 7
                try g.dispatch(name)
                XCTAssertEqual(g.cpu.fpHigh[0],0)
                return Float(bitPattern:UInt32(truncatingIfNeeded:g.cpu.fp[0]))
            }
            XCTAssertEqual(try scale(-1.5,3),-12)
            XCTAssertEqual(try scale(0.75,-2),0.1875)
            XCTAssertEqual(try scale(1,-149),Float.leastNonzeroMagnitude)
            XCTAssertEqual(try scale(-0.0,10).bitPattern,Float(-0.0).bitPattern)
            XCTAssertEqual(try scale(1,128),.infinity)
        }
    }

    func testDoublePrecisionScalingPreservesLowBits() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for name in ["_ldexp","_scalbn"] {
            g.cpu.x[0] = Int(UInt32(bitPattern:-1))
            g.cpu.fp[0] = Int(truncatingIfNeeded:(-Double(1).nextUp).bitPattern)
            try g.dispatch(name)
            XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0])), -Double(0.5).nextUp)
        }
    }
}
