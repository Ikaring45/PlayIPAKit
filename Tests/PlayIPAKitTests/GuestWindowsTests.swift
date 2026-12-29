import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestWindowsTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ name:String,_ argument:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[1] = try g.registerSelector(name)
        g.cpu.x[2] = argument
        try g.dispatch("_objc_msgSend")
        return g.cpu.x[0]
    }

    func testNonKeyOverlayLeavesMainHierarchyAttachedAndRestoresController() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let app = try g.make("UIApplication"), scene = try g.make("UIWindowScene")
        let main = try g.make("UIWindow"), overlay = try g.make("UIWindow")
        let owner = try g.make("UIViewController"), splash = try g.make("UIViewController")
        let label = try g.make("UILabel")
        g.connectedScene = scene
        try send(g,main,"setRootViewController:",owner)
        try send(g,main,"makeKeyAndVisible")
        try g.updateController()
        let view = try XCTUnwrap(g.attributes[owner]?["view"])
        try g.attachView(label,to:view)
        XCTAssertEqual(g.navigation.current,owner)
        try send(g,overlay,"setRootViewController:",splash)
        try send(g,overlay,"setHidden:",0)
        try g.updateController()
        XCTAssertEqual(g.visible,overlay)
        XCTAssertEqual(g.navigation.current,splash)
        XCTAssertEqual(try send(g,scene,"keyWindow"),main)
        XCTAssertEqual(try send(g,app,"keyWindow"),main)
        XCTAssertEqual(try send(g,main,"isKeyWindow"),1)
        XCTAssertEqual(try send(g,overlay,"isKeyWindow"),0)
        XCTAssertEqual(try g.windowForView(label),main)
        let array = try send(g,app,"windows")
        XCTAssertEqual(g.collection.arrays[array],[main,overlay])
        try send(g,overlay,"setHidden:",1)
        XCTAssertTrue(g.pendingWindowTransition)
        XCTAssertTrue(g.workIsDue(now:0))
        try g.updateController()
        XCTAssertFalse(g.pendingWindowTransition)
        XCTAssertEqual(g.visible,main)
        XCTAssertEqual(g.navigation.current,owner)
        XCTAssertEqual(g.attributes[owner]?["view"],view)
        XCTAssertEqual(try g.windowForView(label),main)
        XCTAssertEqual(try send(g,overlay,"isHidden"),1)
        try send(g,main,"setHidden:",1)
        XCTAssertEqual(g.visible,0)
        XCTAssertEqual(g.guestKeyWindow,0)
    }

    func testFadedOverlayExposesMainWithoutChangingKeyWindow() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let main = try g.make("UIWindow"), overlay = try g.make("UIWindow")
        try send(g,main,"makeKeyAndVisible")
        try send(g,overlay,"setHidden:",0)
        XCTAssertEqual(g.visible,overlay)
        g.cpu.fp[0] = 0
        try send(g,overlay,"setAlpha:")
        XCTAssertEqual(g.visible,main)
        XCTAssertEqual(g.guestKeyWindow,main)
        XCTAssertEqual(try send(g,overlay,"isHidden"),0)
        g.cpu.fp[0] = Int(0.8.bitPattern)
        try send(g,overlay,"setAlpha:")
        XCTAssertEqual(g.visible,overlay)
        XCTAssertEqual(g.guestKeyWindow,main)
    }

    func testRepeatedShowAndOutOfOrderDismissalDoNotResurrectWindows() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("UIWindow"), b = try g.make("UIWindow"), c = try g.make("UIWindow")
        g.visible = a // Installed directly by a storyboard.
        try send(g,b,"makeKeyAndVisible")
        try send(g,c,"makeKeyAndVisible")
        try send(g,b,"setHidden:",0)
        XCTAssertEqual(g.visible,c)
        XCTAssertEqual(g.shownGuestWindows,[a,b,c])
        try send(g,b,"setHidden:",1)
        try send(g,c,"setHidden:",1)
        XCTAssertEqual(g.visible,a)
        XCTAssertEqual(g.guestKeyWindow,a)
        try send(g,b,"makeKeyAndVisible")
        XCTAssertEqual(try send(g,b,"isHidden"),0)
        XCTAssertEqual(g.guestKeyWindow,b)
        try send(g,b,"setHidden:",1)
        XCTAssertEqual(g.shownGuestWindows,[a])
    }

    func testWindowLevelChangesReorderOnlyTheDisplayedWindow() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let main = try g.make("UIWindow"), overlay = try g.make("UIWindow")
        try send(g,main,"makeKeyAndVisible")
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double(-1).bitPattern)
        try send(g,overlay,"setWindowLevel:")
        try send(g,overlay,"setHidden:",0)
        XCTAssertEqual(g.visible,main)
        g.cpu.fp[0] = Int(1.0.bitPattern)
        try send(g,overlay,"setWindowLevel:")
        XCTAssertEqual(g.visible,overlay)
        XCTAssertEqual(g.guestKeyWindow,main)
        try send(g,main,"setHidden:",1)
        XCTAssertEqual(g.visible,overlay)
        XCTAssertEqual(g.guestKeyWindow,0)
        try send(g,overlay,"setHidden:",1)
        XCTAssertEqual(g.visible,0)
    }

    func testOnlyAWindowOrSubclassCanChangeVisibilityOrder() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let panel = try g.make("Panel"), fake = try g.make("UnrelatedWindow")
        g.classes[4096] = "Panel"
        g.classIDs["Panel"] = 4096
        g.image.relocated[4104] = 8192
        g.image.imports[8192] = "_OBJC_CLASS_$_UIWindow"
        try g.setGuestHidden(panel,0)
        try g.setGuestHidden(fake,0)
        XCTAssertEqual(g.shownGuestWindows,[panel])
        XCTAssertEqual(g.visible,panel)
        try g.setGuestHidden(panel,1)
        XCTAssertEqual(g.visible,0)
    }
}
