import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestViewTreeTests: XCTestCase {
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0) throws {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + selector)
    }

    private func setFrame(_ g:UIKitGuest,_ view:Int,_ rect:[Double]) throws {
        for (i,value) in rect.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        try send(g,view,"setFrame:")
    }

    func testNestedButtonAndHiddenAncestor() throws {
        // The guest action writes its sender to the controller's first field.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9000402,0xd65f03c0] { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        g.classes[8192] = "Panel"
        g.addedMethods["Panel"] = ["didTap:":4096]
        let controller = try g.make("Panel")
        let root = try g.make("UIView"), outer = try g.make("UIView"), inner = try g.make("UIView")
        let button = try g.make("UIButton")
        g.visible = try g.make("UIWindow")
        g.navigation.current = controller
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":root]
        g.actions[button] = (controller,"didTap:")
        try setFrame(g,outer,[40,90,210,120])
        try setFrame(g,inner,[-5,20,120,60])
        try setFrame(g,button,[7,13,90,32])
        let title = try g.make("NSString")
        g.stringValues[title] = "Select"
        g.cpu.x[3] = 0
        try send(g,button,"setTitle:forState:",title)
        try send(g,root,"addSubview:",outer)
        try send(g,outer,"addSubview:",inner)
        try send(g,inner,"addSubview:",button)
        let frame = try g.snapshot()
        XCTAssertEqual(frame.screen?.labels.first?.text,"Select")
        XCTAssertEqual(frame.screen?.labels.first?.rect,[42,123,90,32])
        XCTAssertEqual(frame.screen?.labels.first?.button,button)
        try send(g,inner,"bounds")
        XCTAssertEqual(g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },[0,0,120,60])
        try send(g,outer,"setHidden:",1)
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
        XCTAssertThrowsError(try g.tap(button))
        XCTAssertEqual(try g.cpu.read(controller+8,8),0)
        try send(g,outer,"setHidden:",0)
        let tapped = try g.tap(button)
        XCTAssertEqual(try g.cpu.read(controller+8,8),button)
        XCTAssertEqual(tapped.screen?.labels.first?.rect,[42,123,90,32])
        try send(g,button,"removeFromSuperview")
        XCTAssertThrowsError(try g.tap(button))
    }

    func testViewOrderReparentingAndCycles() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), box = try g.make("UIView")
        let a = try g.make("UILabel"), b = try g.make("UILabel")
        try setFrame(g,box,[30,20,100,44])
        try setFrame(g,a,[1,4,50,20])
        try setFrame(g,b,[8,2,50,20])
        try send(g,root,"addSubview:",box)
        try send(g,box,"addSubview:",a)
        try send(g,box,"addSubview:",b)
        try send(g,box,"addSubview:",a)
        XCTAssertEqual(try g.displayedLabels(in:root).map { $0.rect[0] },[38,31])
        XCTAssertThrowsError(try send(g,box,"addSubview:",root))
        XCTAssertThrowsError(try send(g,box,"addSubview:",box))
        try send(g,root,"addSubview:",a)
        try send(g,a,"superview")
        XCTAssertEqual(g.cpu.x[0],root)
        XCTAssertEqual(try g.displayedLabels(in:root).map { $0.rect[0] },[38,1])
        XCTAssertThrowsError(try setFrame(g,box,[Double.nan,0,100,100]))
        g.children[b] = [box]
        XCTAssertThrowsError(try g.displayedLabels(in:root))
    }
}
