import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestParagraphStyleTests:XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testDefaultStyleAndSingleLineSettings() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertTrue(try g.foundation("defaultParagraphStyle",0,"NSParagraphStyle",0))
        let original = g.cpu.x[0]
        XCTAssertEqual(g.type(original),"NSParagraphStyle")
        XCTAssertEqual(try send(g,original,"alignment"),4)
        XCTAssertEqual(try send(g,original,"baseWritingDirection"),-1)
        XCTAssertEqual(try send(g,original,"lineBreakMode"),0)
        XCTAssertEqual(try send(g,original,"allowsDefaultTighteningForTruncation"),0)
        let style = try g.make("NSMutableParagraphStyle")
        XCTAssertEqual(try send(g,style,"init"),style)
        XCTAssertEqual(try send(g,style,"isEqual:",original),1)
        try send(g,style,"setAlignment:",1)
        try send(g,style,"setLineBreakMode:",4)
        try send(g,style,"setBaseWritingDirection:",1)
        try send(g,style,"setAllowsDefaultTighteningForTruncation:",1)
        XCTAssertEqual(try send(g,style,"alignment"),1)
        XCTAssertEqual(try send(g,style,"lineBreakMode"),4)
        XCTAssertEqual(try send(g,style,"baseWritingDirection"),1)
        XCTAssertEqual(try send(g,style,"allowsDefaultTighteningForTruncation"),1)
        XCTAssertEqual(try send(g,style,"isEqualToParagraphStyle:",original),0)
        try send(g,style,"setParagraphStyle:",original)
        XCTAssertEqual(try send(g,style,"isEqual:",original),1)
        XCTAssertEqual(try send(g,style,"hash"),try send(g,original,"hash"))
    }

    func testCGFloatAndFloatUseSeparateWidthsInV0() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let style = try g.make("NSMutableParagraphStyle")
        for (name,value) in [("lineSpacing",1.25),("tailIndent",-8.5),("lineHeightMultiple",1.1)] {
            let bits = Int(truncatingIfNeeded:value.bitPattern)
            g.cpu.fp[0] = bits
            try send(g,style,"set"+name.prefix(1).uppercased()+name.dropFirst()+":",99)
            g.cpu.fp[0] = 0
            g.cpu.fpHigh[0] = 123
            try send(g,style,name)
            XCTAssertEqual(g.cpu.fp[0],bits)
            XCTAssertEqual(g.cpu.fpHigh[0],0)
        }
        let factor = Int(Float(0.375).bitPattern)
        g.cpu.fp[0] = factor | (0xffff << 32)
        try send(g,style,"setHyphenationFactor:",99)
        g.cpu.fp[0] = 0
        try send(g,style,"hyphenationFactor")
        XCTAssertEqual(g.cpu.fp[0],factor)
    }

    func testSnapshotsAndIndependentMutableCopies() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let style = try g.make("NSMutableParagraphStyle")
        try send(g,style,"setLineBreakMode:",4)
        let snapshot = try send(g,style,"copyWithZone:")
        XCTAssertEqual(g.type(snapshot),"NSParagraphStyle")
        XCTAssertEqual(try send(g,snapshot,"copy"),snapshot)
        let other = try send(g,snapshot,"mutableCopy")
        XCTAssertEqual(g.type(other),"NSMutableParagraphStyle")
        XCTAssertEqual(try send(g,style,"isEqual:",other),1)
        XCTAssertEqual(try send(g,style,"hash"),try send(g,other,"hash"))
        try send(g,other,"setLineBreakMode:",3)
        try send(g,style,"setLineBreakMode:",0)
        XCTAssertEqual(try send(g,snapshot,"lineBreakMode"),4)
        XCTAssertEqual(try send(g,other,"lineBreakMode"),3)
        XCTAssertEqual(try send(g,style,"isEqual:",try g.make("NSParagraphStyle")),1)
        XCTAssertEqual(try send(g,style,"isEqual:",try g.make("NSString")),0)
        XCTAssertThrowsError(try send(g,snapshot,"setLineBreakMode:",2))
    }

    func testInvalidValuesCannotPartiallyChangeStyle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let style = try g.make("NSMutableParagraphStyle")
        try send(g,style,"setAlignment:",1)
        let snapshot = try send(g,style,"copy")
        XCTAssertThrowsError(try send(g,style,"setAlignment:",12))
        XCTAssertThrowsError(try send(g,style,"setParagraphStyle:",0))
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,style,"setLineSpacing:"))
        g.cpu.fp[0] = Int(Float(1.2).bitPattern)
        XCTAssertThrowsError(try send(g,style,"setHyphenationFactor:"))
        XCTAssertEqual(try send(g,style,"isEqual:",snapshot),1)
        XCTAssertFalse(try g.paragraphStyleCall("tabStops",style,"NSMutableParagraphStyle",0))
    }
}
