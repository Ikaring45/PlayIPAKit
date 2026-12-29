import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStringHashTests:XCTestCase {
    private func dispatch(_ g:UIKitGuest,_ symbol:String,_ receiver:Int,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[1] = arg
        g.cpu.x[2] = arg
        try g.dispatch(symbol)
        return g.cpu.x[0]
    }

    func testStringHashAgreesAcrossBridgesAndMutations() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let plain = try g.make("NSString"), mutable = try g.make("NSMutableString")
        g.stringValues[plain] = "快速🚃"
        g.stringValues[mutable] = g.stringValues[plain]
        let hash = try dispatch(g,"_objc_msgSend$hash",plain)
        XCTAssertEqual(try dispatch(g,"_CFHash",mutable),hash)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$hash",mutable),hash)
        XCTAssertEqual(try dispatch(g,"_CFEqual",mutable,plain),1)
        g.stringValues[mutable] = "各駅"
        XCTAssertEqual(try dispatch(g,"_CFEqual",plain,mutable),0)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$hash",mutable),"各駅".hashValue)
    }

    func testAttributedHashUsesTextSnapshot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSMutableString"), styled = try g.make("NSMutableAttributedString")
        g.stringValues[source] = "横浜"
        _ = try dispatch(g,"_objc_msgSend$initWithString:",styled,source)
        let copy = try dispatch(g,"_objc_msgSend$copy",styled)
        g.stringValues[source] = "札幌"
        let hash = try dispatch(g,"_objc_msgSend$hash",styled)
        XCTAssertEqual(try dispatch(g,"_CFHash",copy),hash)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$hash",copy),hash)
        XCTAssertEqual(hash,"横浜".hashValue)
    }
}
