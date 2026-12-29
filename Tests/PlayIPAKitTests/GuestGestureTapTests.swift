import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestGestureTapTests:XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0,
                      _ extra:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        g.cpu.x[3] = extra
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func fixture() throws -> (UIKitGuest,Int,Int,Int,Int) {
        var data = Data(count:32)
        let words:[UInt32] = [
            // didTap: captures the recognizer (+8) and its live state (+16).
            0xa9bf7bf3,0xaa0003f3,0xf9000662,0xaa0203e0,
            0x9400000a,0xf9000a60,0xa8c17bf3,0xd65f03c0,
            // No-argument action marks +24.
            0xd2800028,0xf9000c08,0xd65f03c0,
            // A delegate records the touch (+32) then vetoes recognition.
            0xf9001003,0xd2800000,0xd65f03c0
        ]
        for word in words { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,words.count*4))
        g.image.imports[4096+56] = "_objc_msgSend$state"
        g.classes[8192] = "TapPanel"
        g.addedMethods["TapPanel"] = ["didTap:":4096,"handleTap":4096+32,
                                      "gestureRecognizer:shouldReceiveTouch:":4096+44]
        let panel = try g.make("TapPanel"), root = try g.make("UIView")
        let parent = try g.make("UIView"), view = try g.make("UIView")
        let tap = try g.make("UITapGestureRecognizer")
        g.visible = try g.make("UIWindow")
        g.navigation.current = panel
        g.attributes[g.visible] = ["setRootViewController:":panel]
        g.attributes[panel] = ["view":root]
        g.viewFrames[parent] = [40,90,100,45]
        g.viewFrames[view] = [-12,10,100,40]
        try send(g,root,"addSubview:",parent)
        try send(g,parent,"addSubview:",view)
        try send(g,parent,"setClipsToBounds:",1)
        try send(g,tap,"initWithTarget:action:",panel,g.registerSelector("didTap:"))
        try send(g,tap,"addTarget:action:",panel,g.registerSelector("handleTap"))
        try send(g,view,"addGestureRecognizer:",tap)
        return (g,panel,parent,view,tap)
    }

    func testSwipeDirectionIsIndependentOfTapRecognition() throws {
        let (g,panel,_,view,tap) = try fixture()
        let swipe = try g.make("UISwipeGestureRecognizer")
        try send(g,swipe,"initWithTarget:action:",panel,g.registerSelector("didTap:"))
        try send(g,view,"addGestureRecognizer:",swipe)
        XCTAssertEqual(try send(g,swipe,"direction"),1)
        try send(g,swipe,"setDirection:",4 | 8)
        XCTAssertEqual(try send(g,swipe,"direction"),12)
        XCTAssertThrowsError(try send(g,swipe,"setDirection:",16))
        XCTAssertEqual(try send(g,swipe,"direction"),12)
        XCTAssertThrowsError(try send(g,tap,"setDirection:",2))
        XCTAssertFalse(try g.sendGuestTap(swipe))
    }

    private func location(_ g:UIKitGuest,_ source:Int,_ view:Int) throws -> [Double] {
        try send(g,source,"locationInView:",view)
        return g.cpu.fp.prefix(2).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
    }

    func testTapUsesVisibleAreaAndDeliversBothRegisteredActions() throws {
        let (g,panel,parent,view,tap) = try fixture()
        let label = try XCTUnwrap(g.snapshot().screen?.labels.first(where:{ $0.button == tap }))
        XCTAssertEqual(label.background,"clearColor")
        XCTAssertTrue(label.text.isEmpty)
        XCTAssertEqual(label.rect,[28,100,100,40])
        XCTAssertEqual(label.visibleRect,[40,100,88,35])
        _ = try g.tap(tap)
        XCTAssertEqual(try g.cpu.read(panel+8,8),tap)
        XCTAssertEqual(try g.cpu.read(panel+16,8),3)
        XCTAssertEqual(try g.cpu.read(panel+24,8),1)
        XCTAssertEqual(try send(g,tap,"state"),0)
        XCTAssertEqual(try location(g,tap,view),[56,17.5])
        XCTAssertEqual(try location(g,tap,parent),[44,27.5])
        XCTAssertEqual(try location(g,tap,0),[84,117.5])
    }

    func testDelegateMayRejectTouchBeforeAction() throws {
        let (g,panel,_,view,tap) = try fixture()
        try send(g,tap,"setDelegate:",panel)
        _ = try g.tap(tap)
        let touch = try g.cpu.read(panel+32,8)
        XCTAssertEqual(g.type(touch),"UITouch")
        XCTAssertEqual(try send(g,touch,"view"),view)
        XCTAssertEqual(try location(g,touch,view),[56,17.5])
        XCTAssertEqual(try g.cpu.read(panel+8,8),0)
        XCTAssertEqual(try g.cpu.read(panel+24,8),0)
    }

    func testRejectsDisabledHiddenDetachedAndMultiTapRecognizers() throws {
        let (g,panel,parent,view,tap) = try fixture()
        for (receiver,selector,disabled,enabled) in [
            (tap,"setEnabled:",0,1),(tap,"setNumberOfTapsRequired:",2,1),
            (tap,"setNumberOfTouchesRequired:",2,1),(parent,"setUserInteractionEnabled:",0,1),
            (parent,"setHidden:",1,0)] {
            try send(g,receiver,selector,disabled)
            XCTAssertThrowsError(try g.tap(tap))
            try send(g,receiver,selector,enabled)
        }
        try send(g,view,"removeGestureRecognizer:",tap)
        XCTAssertThrowsError(try g.tap(tap))
        XCTAssertEqual(try g.cpu.read(panel+8,8),0)
    }
}
