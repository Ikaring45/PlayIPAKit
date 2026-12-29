import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAttributedTextTests:XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ first:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testUTF16SnapshotAndEffectiveRange() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSMutableString"), run = try g.make("NSAttributedString")
        g.stringValues[source] = "A🚆駅"
        XCTAssertEqual(try send(g,run,"initWithString:",source),run)
        g.stringValues[source] = "changed"
        XCTAssertEqual(try send(g,run,"length"),4)
        XCTAssertEqual(try g.text(send(g,run,"string")),"A🚆駅")
        XCTAssertEqual(try send(g,run,"copyWithZone:"),run)
        let range = try g.cpu.reserve(16)
        let style = try send(g,run,"attributesAtIndex:effectiveRange:",2,range)
        XCTAssertEqual(g.type(style),"NSDictionary")
        XCTAssertEqual(try g.cpu.read(range,8),0)
        XCTAssertEqual(try g.cpu.read(range+8,8),4)
        XCTAssertThrowsError(try send(g,run,"attributesAtIndex:effectiveRange:",4))
    }

    func testGuestLabelDisplaysSingleRunAndCanReturnToPlainText() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSString"), style = try g.make("NSMutableDictionary")
        let color = try g.make("UIColor"), font = try g.make("UIFont")
        let run = try g.make("NSMutableAttributedString"), label = try g.make("UILabel")
        g.stringValues[source] = "旅の記録"
        g.attributes[font] = ["size":Int(Double(21).bitPattern),"weight":Int(Double(0.4).bitPattern)]
        g.collection.rgba[color] = [0,0.5,1,1]
        g.collection.dictionaries[style] = ["sNSColor":color,"sNSFont":font]
        try send(g,run,"initWithString:attributes:",source,style)
        g.collection.dictionaries[style] = [:]
        try send(g,label,"setAttributedText:",run)
        let copy = try send(g,label,"attributedText")
        XCTAssertNotEqual(copy,run)
        XCTAssertEqual(g.type(copy),"NSAttributedString")
        XCTAssertEqual(try g.text(send(g,label,"text")),"旅の記録")
        XCTAssertEqual(g.labels[label]?.text,"旅の記録")
        XCTAssertEqual(g.labels[label]?.color,"#0080FFFF")
        XCTAssertEqual(g.labels[label]?.fontSize,21)
        XCTAssertEqual(g.labels[label]?.bold,true)
        let plain = try g.make("NSString")
        g.stringValues[plain] = "plain"
        try send(g,label,"setText:",plain)
        XCTAssertEqual(g.labels[label]?.text,"plain")
        XCTAssertEqual(try send(g,label,"attributedText"),0)
        try send(g,label,"setAttributedText:",copy)
        try send(g,label,"setAttributedText:",0)
        XCTAssertEqual(g.labels[label]?.text,"")
        XCTAssertEqual(try send(g,label,"text"),0)
    }

    func testMissingTextInvalidAttributesAndUnsupportedMutations() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), label = try g.make("UILabel")
        let source = try g.make("NSString")
        g.stringValues[source] = ""
        XCTAssertThrowsError(try send(g,run,"initWithString:",0))
        XCTAssertThrowsError(try send(g,run,"initWithString:",g.make("NSString")))
        XCTAssertThrowsError(try send(g,run,"initWithString:attributes:",source,label))
        XCTAssertThrowsError(try send(g,label,"setAttributedText:",source))
        try send(g,run,"initWithString:attributes:",source,0)
        XCTAssertEqual(try send(g,run,"length"),0)
        XCTAssertThrowsError(try send(g,run,"attributesAtIndex:effectiveRange:",0))
        XCTAssertFalse(try g.attributedText("addAttributes:range:",run,"NSMutableAttributedString",0))
    }
}
