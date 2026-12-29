import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestButtonImageTests: XCTestCase {
    func testAttributedTitleUsesStateFallbackAndPreservesTheNormalTitle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton")
        @discardableResult func send(_ id:Int,_ name:String,_ arg:Int = 0,_ state:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = arg
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$"+name)
            return g.cpu.x[0]
        }
        let normal = try g.make("NSAttributedString"), pressed = try g.make("NSAttributedString")
        try send(normal,"initWithString:",g.modelText("Open"))
        try send(pressed,"initWithString:",g.modelText("Opening"))
        try send(button,"setTitle:forState:",g.modelText("Plain"))
        try send(button,"setAttributedTitle:forState:",normal)
        try send(button,"setAttributedTitle:forState:",pressed,1)
        XCTAssertEqual(g.labels[button]?.text,"Open")
        let saved = try send(button,"currentAttributedTitle")
        XCTAssertEqual(g.stringValues[saved],"Open")
        try send(button,"setHighlighted:",1)
        XCTAssertEqual(g.labels[button]?.text,"Opening")
        XCTAssertEqual(g.labels[button]?.button,button)
        try send(button,"setAttributedTitle:forState:",0,1)
        XCTAssertEqual(try send(button,"currentAttributedTitle"),saved)
        XCTAssertEqual(g.labels[button]?.text,"Open")
        try send(button,"setAttributedTitle:forState:",0)
        XCTAssertEqual(g.labels[button]?.text,"Plain")
    }

    func testHuggingAndCompressionAreIndependentPerAxis() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let label = try g.make("UILabel")
        func send(_ name:String,_ axis:Int,_ value:Float = 0) throws -> Float {
            g.cpu.x[0] = label
            g.cpu.x[2] = axis
            g.cpu.fp[0] = Int(value.bitPattern)
            try g.dispatch("_objc_msgSend$"+name)
            return Float(bitPattern:UInt32(truncatingIfNeeded:g.cpu.fp[0]))
        }
        _ = try send("setContentCompressionResistancePriority:forAxis:",1,900.5)
        _ = try send("setContentHuggingPriority:forAxis:",0,252)
        XCTAssertEqual(try send("contentHuggingPriorityForAxis:",0),252)
        XCTAssertEqual(try send("contentHuggingPriorityForAxis:",1),250)
        XCTAssertEqual(try send("contentCompressionResistancePriorityForAxis:",1),900.5)
        XCTAssertEqual(try send("contentCompressionResistancePriorityForAxis:",0),750)
        XCTAssertThrowsError(try send("setContentHuggingPriority:forAxis:",1,.nan))
        XCTAssertThrowsError(try send("contentCompressionResistancePriorityForAxis:",2))
    }

    func testGuestPositionedTitleKeepsButtonHitAreaAndRespectsClipping() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), button = try g.make("UIButton")
        try g.attachView(button,to:root)
        var budget = 16
        try g.applyFrame(button,"UIButton",[5,8,80,28],0,&budget)
        @discardableResult func send(_ selector:String,_ arg:Int = 0,_ state:Int = 0) throws -> Int {
            g.cpu.x[0] = button
            g.cpu.x[2] = arg
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        let text = try g.make("NSString")
        g.stringValues[text] = "Library"
        try send("setTitle:forState:",text)
        try send("setTitleColor:forState:",g.make("systemGreenColor"),4)
        try send("setSelected:",1)
        let title = try send("titleLabel")
        g.labels[button]?.fontSize = 11
        let image = try g.registerPicture(XCTUnwrap(GuestRaster(width:48,height:48)),scale:2)
        try send("setImage:forState:",image)
        let icon = try send("imageView")
        try g.applyFrame(icon,"UIImageView",[28,0,24,24],0,&budget)
        // Merely reading titleLabel should leave the default title in place.
        XCTAssertEqual(try g.displayedLabels(in:root).first?.text,"Library")
        try g.applyFrame(title,"UILabel",[10,26,60,15],0,&budget)
        let rows = try g.displayedLabels(in:root)
        XCTAssertEqual(rows.filter { !$0.text.isEmpty }.count,1)
        let action = try XCTUnwrap(rows.first { $0.button == button })
        XCTAssertEqual(action.visibleRect,[5,8,80,28])
        XCTAssertEqual(action.accessibilityLabel,"Library")
        XCTAssertEqual(action.text,"")
        XCTAssertEqual(rows.first { $0.picture != nil }?.visibleRect,[33,8,24,24])
        let caption = try XCTUnwrap(rows.first { $0.text == "Library" })
        XCTAssertEqual(caption.visibleRect,[15,34,60,15])
        XCTAssertEqual(caption.fontSize,11)
        XCTAssertEqual(caption.color,"systemGreenColor")
        XCTAssertTrue(caption.accessibilityHidden)
        XCTAssertNil(caption.button)

        try send("setClipsToBounds:",1)
        let clipped = try g.displayedLabels(in:root).first { $0.text == "Library" }
        XCTAssertEqual(clipped?.visibleRect,[15,34,60,2])
        g.attributes[title]?["setHidden:"] = 1
        XCTAssertFalse(try g.displayedLabels(in:root).contains { $0.text == "Library" })
    }

    func testButtonImageInDisplayTreeTracksSelectionAndRemoval() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), button = try g.make("UIButton")
        try g.attachView(button,to:root)
        var budget = 16
        try g.applyFrame(button,"UIButton",[10,40,97,24],0,&budget)

        @discardableResult func send(_ selector:String,_ arg:Int = 0,_ state:Int = 0) throws -> Int {
            g.cpu.x[0] = button
            g.cpu.x[2] = arg
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        var raster = try XCTUnwrap(GuestRaster(width:72,height:72))
        raster.pixels[3] = 255
        let normal = try g.registerPicture(raster,scale:3)
        raster.pixels[0] = 255
        let selected = try g.registerPicture(raster,scale:3)
        try send("setImage:forState:",normal)
        try send("setImage:forState:",selected,4)
        let view = try send("imageView")
        XCTAssertEqual(g.attributes[view]?["superview"],button)

        // A custom button lays out its image view in button-local coordinates.
        for (i,value) in [0.0,0,97,24].enumerated() {
            g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
        }
        try send("imageRectForContentRect:")
        let rect = g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        try g.applyFrame(view,"UIImageView",rect,0,&budget)

        func checkDisplayedImage(_ expected:Int) throws {
            let rows = try g.displayedLabels(in:root).filter { $0.picture != nil }
            XCTAssertEqual(rows.count,1)
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.visibleRect,[46.5,40,24,24])
            XCTAssertEqual(row.picture?.bytes,g.pictures[expected]?.bytes)
        }
        try checkDisplayedImage(normal)
        try send("setSelected:",1)
        try checkDisplayedImage(selected)
        try send("setSelected:",0)
        try checkDisplayedImage(normal)
        try send("setSelected:",1)
        try send("setImage:forState:",0,4)
        try checkDisplayedImage(normal)
        try send("setImage:forState:",0)
        XCTAssertFalse(try g.displayedLabels(in:root).contains { $0.picture != nil })
        XCTAssertEqual(try send("imageView"),view)
        XCTAssertEqual(g.children[button],[view])
    }
}
