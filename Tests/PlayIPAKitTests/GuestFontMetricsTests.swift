import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestFontMetricsTests:XCTestCase {
    private func font(_ g:UIKitGuest,_ size:Double,_ method:String = "systemFontOfSize:",weight:Double = 0) throws -> Int {
        g.cpu.fp[0] = Int(truncatingIfNeeded:size.bitPattern)
        g.cpu.fp[1] = Int(truncatingIfNeeded:weight.bitPattern)
        XCTAssertTrue(try g.foundation(method,0,"UIFont",0))
        return g.cpu.x[0]
    }

    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testFloatResultsMatchGuestLineBox() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let f = try font(g,15.5), label = try g.make("UILabel")
        XCTAssertTrue(try g.foundation("setFont:",label,"UILabel",f))
        g.labels[label]?.text = "Line"
        let measured = try g.guestIntrinsicSize(label,kind:"UILabel")
        func metric(_ name:String) throws -> Double {
            g.cpu.fpHigh[0] = -1
            _ = try send(g,f,name)
            XCTAssertEqual(g.cpu.fpHigh[0],0)
            return Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0]))
        }
        let line = try metric("lineHeight"), ascent = try metric("ascender")
        let descent = try metric("descender"), gap = try metric("leading")
        let cap = try metric("capHeight"), x = try metric("xHeight")
        XCTAssertEqual(line,measured.height)
        XCTAssertEqual(ascent - descent + gap,line,accuracy:0.00001)
        XCTAssertLessThan(descent,0)
        XCTAssertGreaterThanOrEqual(gap,0)
        XCTAssertTrue(ascent > cap && cap > x && x > 0)
    }

    func testResizingKeepsTraitsAndNamesWithoutChangingOriginal() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for method in ["italicSystemFontOfSize:","boldSystemFontOfSize:","systemFontOfSize:weight:"] {
            let f = try font(g,13,method,weight:-0.4)
            let name = try send(g,f,"fontName")
            XCTAssertEqual(try send(g,f,"fontName"),name)
            XCTAssertFalse(try g.text(name).isEmpty)
            g.cpu.fp[0] = Int(18.5.bitPattern)
            let resized = try send(g,f,"fontWithSize:")
            XCTAssertNotEqual(f,resized)
            XCTAssertEqual(g.attributes[f]?["size"],Int(13.0.bitPattern))
            XCTAssertEqual(g.attributes[resized]?["size"],Int(18.5.bitPattern))
            XCTAssertEqual(g.attributes[resized]?["weight"],g.attributes[f]?["weight"])
            XCTAssertEqual(g.attributes[resized]?["italic"],g.attributes[f]?["italic"])
            XCTAssertEqual(try g.text(send(g,resized,"fontName")),try g.text(name))
            XCTAssertEqual(try g.text(send(g,resized,"familyName")),try g.text(send(g,f,"familyName")))
            XCTAssertEqual(try send(g,resized,"isEqual:",f),0)
        }
    }

    func testEqualityAndHashUseSizeWeightAndItalicOnly() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let label = try g.make("UILabel")
        XCTAssertTrue(try g.foundation("font",label,"UILabel",0))
        let labelFont = g.cpu.x[0], regular = try font(g,17)
        let bold = try font(g,17,"boldSystemFontOfSize:"), italic = try font(g,17,"italicSystemFontOfSize:")
        let weighted = try font(g,17,"systemFontOfSize:weight:",weight:0.4)
        _ = try send(g,regular,"fontName")
        for (a,b) in [(regular,labelFont),(bold,weighted)] {
            XCTAssertEqual(try send(g,a,"isEqual:",b),1)
            XCTAssertEqual(try send(g,a,"hash"),try send(g,b,"hash"))
        }
        for other in [0,label,bold,italic] { XCTAssertEqual(try send(g,regular,"isEqual:",other),0) }
    }

    func testResizeBoundsAndUnsupportedMessages() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), f = try font(g,12)
        for invalid in [Double.nan,Double.infinity,-1.0,4097.0] {
            g.cpu.fp[0] = Int(truncatingIfNeeded:invalid.bitPattern)
            XCTAssertThrowsError(try send(g,f,"fontWithSize:"))
        }
        g.cpu.fp[0] = 0
        let normal = try send(g,f,"fontWithSize:")
        XCTAssertEqual(g.attributes[normal]?["size"],Int(17.0.bitPattern))
        XCTAssertFalse(try g.fontMetricCall("unhandled",f,0))
        XCTAssertFalse(try g.fontMetricCall("lineHeight",0,0))
    }
}
