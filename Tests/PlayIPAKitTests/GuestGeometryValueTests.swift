import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestGeometryValueTests:XCTestCase {
    func testGeometryValueUsesFloatingPointRegistersAndPreservesType() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSValue"
        let values = [0.25,-10.5,390.0,776.75].map { Int(truncatingIfNeeded:$0.bitPattern) }
        for (name,count) in [("CGSize",2),("CGPoint",2),("CGRect",4),("CGVector",2),("UIEdgeInsets",4)] {
            g.cpu.x[0] = 8192
            for i in 0..<count { g.cpu.fp[i] = values[i] }
            try g.dispatch("_objc_msgSend$valueWith"+name+":")
            let boxed = g.cpu.x[0]
            XCTAssertEqual(g.type(boxed),"NSValue")
            for i in 0..<count { g.cpu.fp[i] = 0 }
            try g.dispatch("_objc_msgSend$"+name+"Value")
            XCTAssertEqual(Array(g.cpu.fp.prefix(count)),Array(values.prefix(count)))
            g.cpu.x[0] = boxed
            let wrong = name == "CGSize" ? "CGPoint" : "CGSize"
            XCTAssertThrowsError(try g.dispatch("_objc_msgSend$"+wrong+"Value"))
        }
    }
}
