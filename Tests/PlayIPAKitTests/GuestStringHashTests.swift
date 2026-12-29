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

    func testEqualityConsidersAttributesAcrossDifferentRunBoundaries() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let plain = try g.modelText("東京駅"), key = try g.modelText("line"), value = try g.modelText("中央")
        let a = try g.make("NSMutableAttributedString"), b = try g.make("NSMutableAttributedString")
        for ref in [a,b] { _ = try dispatch(g,"_objc_msgSend$initWithString:",ref,plain) }
        func add(_ target:Int,_ start:Int,_ count:Int) throws {
            g.cpu.x[3] = value
            g.cpu.x[4] = start
            g.cpu.x[5] = count
            _ = try dispatch(g,"_objc_msgSend$addAttribute:value:range:",target,key)
        }
        try add(a,0,3)
        try add(b,0,1)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$isEqual:",a,b),0)
        try add(b,1,2)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$isEqualToAttributedString:",a,b),1)
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$hash",a),try dispatch(g,"_objc_msgSend$hash",b))
        XCTAssertEqual(try dispatch(g,"_objc_msgSend$isEqual:",a,plain),0)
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
