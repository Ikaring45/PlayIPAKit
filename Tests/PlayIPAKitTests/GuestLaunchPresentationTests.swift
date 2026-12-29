import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLaunchPresentationTests: XCTestCase {
    private func fixture() throws -> (guest:UIKitGuest,window:Int,root:Int,view:Int,box:Int,label:Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let window = try g.make("UIWindow"), root = try g.make("UIViewController")
        let view = try g.make("UIView"), box = try g.make("UIView"), label = try g.make("UILabel")
        g.visible = window
        g.attributes[window] = ["setRootViewController:":root]
        g.attributes[root] = ["view":view]
        g.viewFrames[window] = [0,0,160,120]
        g.viewFrames[view] = [0,0,160,120]
        g.viewFrames[box] = [10,20,90,44]
        var row = GuestLabel()
        row.rect = [4,5,60,20]
        row.text = "Received"
        g.labels[label] = row
        try g.attachView(box,to:view)
        try g.attachView(label,to:box)
        g.launchUI.active = true
        return (g,window,root,view,box,label)
    }

    func testAttachedTextIsPresentedOncePerTurn() throws {
        let (g,window,root,view,_,label) = try fixture()
        g.launchUI.active = false
        try g.presentLaunchTurn()
        XCTAssertNil(g.launchUI.last)
        g.launchUI.active = true
        g.cpu.steps = 100
        try g.presentLaunchTurn()
        let last = try XCTUnwrap(g.launchUI.last)
        XCTAssertEqual(last.window,window)
        XCTAssertEqual(last.root,root)
        XCTAssertEqual(last.view,view)
        let screen = try XCTUnwrap(last.frame.screen)
        XCTAssertEqual(screen.labels.map { $0.text },["Received"])
        XCTAssertEqual(screen.labels.first?.visibleRect,[14,25,60,20])
        XCTAssertFalse(g.launchUI.presenting)
        g.labels[label]?.text = "New data"
        g.cpu.steps += 1
        try g.presentLaunchTurn()
        XCTAssertEqual(g.launchUI.last?.frame.screen?.labels.first?.text,"Received")
        g.cpu.steps += 250_000
        try g.presentLaunchTurn()
        XCTAssertEqual(g.launchUI.last?.frame.screen?.labels.first?.text,"New data")
        XCTAssertEqual(last.frame.screen?.labels.first?.text,"Received")
    }

    func testHiddenDetachedEmptyAndTransparentContentDoNotPublish() throws {
        for condition in ["window","ancestor","label","detached","empty","transparent","zeroWidth"] {
            let (g,window,_,_,box,label) = try fixture()
            switch condition {
            case "window": g.attributes[window]?["setHidden:"] = 1
            case "ancestor": g.attributes[box]?["setHidden:"] = 1
            case "label": g.attributes[label]?["setHidden:"] = 1
            case "detached": g.detachView(box)
            case "empty": g.labels[label]?.text = ""
            case "transparent": g.attributes[box]?["alpha"] = 0
            case "zeroWidth": g.labels[label]?.rect[2] = 0
            default: XCTFail(condition)
            }
            try g.presentLaunchTurn()
            XCTAssertNil(g.launchUI.last,condition)
            XCTAssertNil(g.stoppedLaunchFrame(Stop("later error")),condition)
        }
    }

    func testClippingAndWindowBoundsRequireActualOverlap() throws {
        // Off the right edge of a 160-point window, but still on a 390-point canvas.
        let (g,_,_,_,box,label) = try fixture()
        g.labels[label]?.rect[0] = 150
        try g.presentLaunchTurn()
        XCTAssertNil(g.launchUI.last)
        g.attributes[box]?["clip"] = 1
        g.labels[label]?.rect[0] = 90
        g.cpu.steps += 250_000
        try g.presentLaunchTurn()
        XCTAssertNil(g.launchUI.last)
        g.labels[label]?.rect[0] = 89
        g.cpu.steps += 250_000
        try g.presentLaunchTurn()
        XCTAssertEqual(g.launchUI.last?.frame.screen?.labels.first?.visibleRect,[99,25,1,20])
    }

    func testStaleWindowRootOrViewCannotBeReturnedOnFailure() throws {
        let (g,window,root,view,_,_) = try fixture()
        try g.presentLaunchTurn()
        let error = Stop("failed launch")
        XCTAssertNotNil(g.stoppedLaunchFrame(error))
        let replacement = try g.make("UIViewController")
        g.attributes[replacement] = ["view":view]
        g.attributes[window]?["setRootViewController:"] = replacement
        XCTAssertNil(g.stoppedLaunchFrame(error))
        g.attributes[window]?["setRootViewController:"] = root
        g.attributes[root]?["view"] = try g.make("UIView")
        XCTAssertNil(g.stoppedLaunchFrame(error))
        g.attributes[root]?["view"] = view
        g.attributes[window]?["setHidden:"] = 1
        XCTAssertNil(g.stoppedLaunchFrame(error))
        g.attributes[window]?["setHidden:"] = 0
        g.visible = try g.make("UIWindow")
        g.attributes[g.visible] = ["setRootViewController:":root]
        XCTAssertNil(g.stoppedLaunchFrame(error))
    }

    func testUnloadedOverlayCannotEraseTheLastCommittedKeyWindowFrame() throws {
        let (g,window,_,_,_,_) = try fixture()
        try g.showGuestWindow(window,makeKey:true)
        try g.presentLaunchTurn()
        let panel = try g.make("UIWindow"), owner = try g.make("UIViewController")
        g.attributes[panel] = ["setRootViewController:":owner]
        try g.showGuestWindow(panel,makeKey:false)
        let error = Stop("before overlay presentation")
        XCTAssertEqual(g.visible,panel)
        XCTAssertEqual(g.stoppedLaunchFrame(error)?.screen?.labels.first?.text,"Received")
        g.attributes[owner] = ["view":try g.make("UIView")]
        XCTAssertNil(g.stoppedLaunchFrame(error))
        g.attributes[owner] = nil
        try g.showGuestWindow(panel,makeKey:true)
        XCTAssertNil(g.stoppedLaunchFrame(error))
        try g.setGuestHidden(window,1)
        XCTAssertNil(g.stoppedLaunchFrame(error))
    }

    func testStoppedFramePreservesLastPresentationAndDropsRunnableState() throws {
        let (g,_,_,_,_,label) = try fixture()
        g.cpu.steps = 123
        try g.presentLaunchTurn()
        defer { g.launchUI.last = nil }
        g.launchUI.last?.frame.timedWork = true
        g.launchUI.last?.frame.pendingTasks = 3
        g.launchUI.last?.frame.session = GuestSession(g)
        g.cpu.steps = 910
        g.labels[label]?.text = "Incomplete"
        let frame = try XCTUnwrap(g.stoppedLaunchFrame(Stop("later failure")))
        XCTAssertEqual(frame.steps,123)
        XCTAssertEqual(frame.screen?.labels.first?.text,"Received")
        XCTAssertEqual(frame.stoppedReason,"later failure")
        XCTAssertEqual(frame.pendingTasks,0)
        XCTAssertFalse(frame.timedWork)
        XCTAssertNil(frame.session)
        XCTAssertNotNil(g.launchUI.last?.frame.session)
        XCTAssertNil(g.launchUI.last?.frame.stoppedReason)
    }
}
