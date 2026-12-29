import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestChildPresentationTests:XCTestCase {
    private typealias Fixture = (g:UIKitGuest,root:Int,host:Int,child:Int,childView:Int,modal:Int)

    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0,
                      _ second:Int = 0,_ third:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        g.cpu.x[3] = second
        g.cpu.x[4] = third
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func fixture() throws -> Fixture {
        // The completion block increments a captured counter in guest memory.
        var bytes = Data(count:32)
        for var word:UInt32 in [0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0] {
            withUnsafeBytes(of:&word) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,20))
        g.image.imports[8192] = "__NSConcreteStackBlock"
        g.argv = g.cpu.x[31]
        let root = try g.make("UIViewController"), child = try g.make("UIViewController")
        let modal = try g.make("UIViewController"), host = try g.make("UIView")
        g.visible = try g.make("UIWindow")
        g.viewFrames[g.visible] = [0,0,320,480]
        try send(g,g.visible,"setRootViewController:",root)
        let rootView = try g.loadControllerView(root)
        try send(g,root,"addChildViewController:",child)
        let childView = try g.loadControllerView(child)
        g.viewFrames[host] = [10,20,300,400]
        g.viewFrames[childView] = [0,0,300,400]
        try g.attachView(host,to:rootView)
        try g.attachView(childView,to:host)
        try g.updateController()
        return (g,root,host,child,childView,modal)
    }

    private func block(_ g:UIKitGuest,_ counter:Int) throws -> Int {
        let ref = g.cpu.low+256, descriptor = try g.cpu.reserve(16)
        try g.cpu.write(descriptor+8,40,8)
        try g.cpu.write(ref,8192,8)
        try g.cpu.write(ref+16,4096,8)
        try g.cpu.write(ref+24,descriptor,8)
        try g.cpu.write(ref+32,counter,8)
        return ref
    }

    func testOnlyAttachedVisibleChildCanCoverTheFrontController() throws {
        let (g,root,host,child,childView,modal) = try fixture()
        try send(g,child,"presentViewController:animated:completion:",modal)
        let front = try g.presentationFront(root)
        XCTAssertEqual(front.controller,modal)
        XCTAssertEqual(front.depth,1)
        XCTAssertEqual(try send(g,child,"presentedViewController"),modal)
        XCTAssertEqual(try send(g,modal,"presentingViewController"),child)
        try send(g,host,"setHidden:",1)
        XCTAssertEqual(try g.presentationFront(root).controller,root)
        try send(g,host,"setHidden:",0)
        try send(g,childView,"setHidden:",1)
        XCTAssertEqual(try g.presentationFront(root).controller,root)
        try send(g,childView,"setHidden:",0)
        g.detachView(childView)
        XCTAssertEqual(try g.presentationFront(root).controller,root)
        let otherWindow = try g.make("UIWindow")
        try g.attachView(childView,to:otherWindow)
        XCTAssertEqual(try g.windowForView(childView),otherWindow)
        XCTAssertEqual(try g.presentationFront(root).controller,root)
        try g.attachView(childView,to:host)
        XCTAssertEqual(try g.presentationFront(root).controller,modal)
    }

    func testInteractionPublishesNewControllerBeforeQueuedWork() throws {
        let (g,_,_,child,_,modal) = try fixture()
        let counters = try g.cpu.reserve(16)
        try g.enqueueMainCompletion(block(g,counters))
        try send(g,child,"presentViewController:animated:completion:",modal,1,block(g,counters+8))
        let first = try GuestWorker.run(g) { try $0.finishInteraction() }
        XCTAssertEqual(g.navigation.current,modal)
        XCTAssertEqual(first.screen?.depth,1)
        XCTAssertTrue(first.timedWork)
        XCTAssertEqual(try g.cpu.read(counters,8),0)
        XCTAssertEqual(try g.cpu.read(counters+8,8),0)
        XCTAssertTrue(g.workIsDue(now:0))
        try g.cpu.beginUIEvent()
        try g.drainBlocks()
        XCTAssertFalse(g.workIsDue(now:0))
        XCTAssertEqual(try g.cpu.read(counters,8),1)
        XCTAssertEqual(try g.cpu.read(counters+8,8),1)
    }

    func testModalWindowAndCompletionsFollowCommittedTransitionsOnce() throws {
        let (g,root,_,child,_,modal) = try fixture()
        let counters = try g.cpu.reserve(16), show = try block(g,counters)
        try send(g,child,"presentViewController:animated:completion:",modal,1,show)
        XCTAssertTrue(g.pendingWindowTransition)
        let copy = try XCTUnwrap(g.navigation.completions.first?.block)
        XCTAssertTrue(g.isStableBlock(copy))
        try g.cpu.write(show+32,counters+8,8)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counters,8),0)
        try g.updateController()
        XCTAssertEqual(g.navigation.current,modal)
        XCTAssertEqual(g.navigation.depth,1)
        XCTAssertFalse(g.pendingWindowTransition)
        let view = try XCTUnwrap(g.attributes[modal]?["view"])
        XCTAssertEqual(g.viewFrames[view],[0,0,320,480])
        let content = try g.make("UICollectionView")
        g.viewFrames[content] = [0,24,320,456]
        try g.attachView(content,to:view)
        XCTAssertEqual(try g.windowForView(content),g.visible)
        XCTAssertTrue(try g.collectionIsOnScreen(content))
        try g.updateController()
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counters,8),1)
        XCTAssertEqual(try g.cpu.read(counters+8,8),0)
        XCTAssertFalse(g.isStableBlock(copy))

        try send(g,modal,"dismissViewControllerAnimated:completion:",1,block(g,counters+8))
        XCTAssertTrue(g.pendingWindowTransition)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counters+8,8),0)
        try g.updateController()
        try g.drainBlocks()
        try g.updateController()
        try g.drainBlocks()
        XCTAssertEqual(g.navigation.current,root)
        XCTAssertEqual(g.navigation.depth,0)
        XCTAssertEqual(try g.windowForView(content),0)
        XCTAssertFalse(try g.collectionIsOnScreen(content))
        XCTAssertEqual(try g.cpu.read(counters,8),1)
        XCTAssertEqual(try g.cpu.read(counters+8,8),1)
        XCTAssertTrue(g.navigation.completions.isEmpty)
    }

    func testPresentedNavigationStackCompletesWhenItsTopIsVisible() throws {
        let (g,root,_,child,_,modal) = try fixture()
        let nav = try g.make("UINavigationController"), counter = try g.cpu.reserve(16)
        try send(g,nav,"initWithRootViewController:",modal)
        try send(g,child,"presentViewController:animated:completion:",nav,0,block(g,counter))
        XCTAssertEqual(try g.presentationFront(root).controller,modal)
        try g.updateController()
        try g.drainBlocks()
        XCTAssertEqual(g.navigation.current,modal)
        XCTAssertEqual(try g.cpu.read(counter,8),1)
        try send(g,child,"dismissViewControllerAnimated:completion:")
        try g.updateController()
        try g.drainBlocks()
        XCTAssertEqual(g.navigation.current,root)
        XCTAssertEqual(try g.cpu.read(counter,8),1)
    }
}
