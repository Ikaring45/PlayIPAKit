import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestEmbeddedNavigationTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ name:String,_ value:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = value
        g.cpu.x[3] = 0
        try g.dispatch("_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    private func fixture() throws -> (UIKitGuest,Int,Int,Int,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), host = try g.make("UIView")
        let nav = try g.make("UINavigationController"), top = try g.make("UIViewController")
        try send(g,nav,"initWithRootViewController:",top)
        try send(g,nav,"setView:",host)
        g.viewFrames[host] = [10,20,320,600]
        try g.attachView(host,to:root)
        return (g,root,host,nav,top)
    }

    func testEmbeddedTopBecomesVisibleWithoutChangingNavigationFront() throws {
        let (g,root,host,nav,top) = try fixture()
        let window = try g.make("UIWindow"), rootController = try g.make("UIViewController")
        g.visible = window
        try send(g,window,"setRootViewController:",rootController)
        try send(g,rootController,"setView:",root)
        try send(g,rootController,"addChildViewController:",nav)
        let overlay = try g.make("UIView")
        try g.attachView(overlay,to:host)
        let content = try g.loadControllerView(top), label = try g.make("UILabel")
        g.labels[label] = GuestLabel(text:"Article",rect:[2,3,110,24])
        try g.attachView(label,to:content)
        let frame = try g.frameForView(root)
        XCTAssertEqual(g.children[host],[content,overlay])
        XCTAssertEqual(g.viewFrames[content],[0,0,320,600])
        XCTAssertEqual(try g.windowForView(label),window)
        XCTAssertEqual(frame.screen?.labels.first?.text,"Article")
        XCTAssertEqual(frame.screen?.labels.first?.rect,[12,23,110,24])
        XCTAssertEqual(g.navigation.current,0)
        XCTAssertEqual(try g.navigation.front(rootController),rootController)
        var budget = 32
        try g.applyFrame(host,"UIView",[11,6,240,460],0,&budget)
        try g.performLayout(root)
        XCTAssertEqual(g.viewFrames[content],[0,0,240,460])
        XCTAssertEqual(g.children[host],[content,overlay])
    }

    func testPushAndPopReplaceOnlyLoadedTopViews() throws {
        let (g,root,host,nav,top) = try fixture()
        try g.performLayout(root)
        XCTAssertNil(g.attributes[top]?["view"])
        XCTAssertFalse(g.navigation.loaded.contains(top))
        let initial = try g.loadControllerView(top)
        try g.performLayout(root)
        XCTAssertEqual(g.children[host],[initial])
        let next = try g.make("UIViewController")
        try send(g,nav,"pushViewController:animated:",next)
        try g.performLayout(root)
        XCTAssertNil(g.attributes[initial]?["superview"])
        XCTAssertNil(g.attributes[next]?["view"])
        let pushed = try g.loadControllerView(next)
        try g.performLayout(root)
        XCTAssertEqual(g.children[host],[pushed])
        XCTAssertEqual(try send(g,nav,"popViewControllerAnimated:"),next)
        try g.performLayout(root)
        XCTAssertEqual(g.children[host],[initial])
        XCTAssertNil(g.attributes[pushed]?["superview"])
        let empty = try g.make("NSArray")
        g.collection.arrays[empty] = []
        try send(g,nav,"setViewControllers:",empty)
        try g.performLayout(root)
        XCTAssertEqual(g.children[host],[])
    }

    func testReplacingHostAndChildViewLeavesGuestOwnedContentAlone() throws {
        let (g,root,host,nav,top) = try fixture()
        let content = try g.loadControllerView(top)
        try g.performLayout(root)
        let replacement = try g.make("UIView")
        try send(g,top,"setView:",replacement)
        try g.performLayout(root)
        XCTAssertNil(g.attributes[content]?["superview"])
        XCTAssertEqual(g.children[host],[replacement])
        let newHost = try g.make("UIView")
        g.viewFrames[newHost] = [0,0,200,100]
        try g.attachView(newHost,to:root)
        try send(g,nav,"setView:",newHost)
        try g.performLayout(root)
        XCTAssertEqual(g.children[host],[])
        XCTAssertEqual(g.children[newHost],[replacement])
        let elsewhere = try g.make("UIView")
        try g.attachView(replacement,to:elsewhere)
        try g.performLayout(root)
        XCTAssertEqual(g.attributes[replacement]?["superview"],elsewhere)
        try send(g,nav,"setView:",0)
        XCTAssertEqual(g.children[elsewhere],[replacement])
    }

    func testWindowRootStackAndUnrelatedContainmentRemainSeparate() throws {
        let (g,root,host,nav,top) = try fixture()
        let window = try g.make("UIWindow")
        g.visible = window
        try send(g,window,"setRootViewController:",nav)
        let content = try g.loadControllerView(top)
        try g.performLayout(root)
        XCTAssertNil(g.attributes[content]?["superview"])
        XCTAssertEqual(try g.navigation.front(nav),top)
        let child = try g.make("UIViewController")
        try send(g,top,"addChildViewController:",child)
        let other = try g.loadControllerView(child)
        try g.performLayout(host)
        XCTAssertNil(g.attributes[other]?["superview"])
    }

    func testAppearanceLoadsOnlyTheVisibleEmbeddedTopAndPreservesOverlays() throws {
        let (g,root,host,nav,first) = try fixture()
        let window = try g.make("UIWindow"), owner = try g.make("UIViewController")
        let top = try g.make("UIViewController"), overlay = try g.make("UIView")
        try send(g,nav,"pushViewController:animated:",top)
        try g.attachView(overlay,to:host)
        g.visible = window
        g.attributes[window] = ["setRootViewController:":owner]
        g.attributes[owner] = ["view":root]
        g.attributes[host,default:[:]]["setHidden:"] = 1
        try g.updateController()
        XCTAssertNil(g.attributes[top]?["view"])
        g.attributes[host]?["setHidden:"] = 0
        try g.updateController()
        let content = try XCTUnwrap(g.attributes[top]?["view"])
        XCTAssertNil(g.attributes[first]?["view"])
        XCTAssertEqual(g.children[host],[content,overlay])
        XCTAssertEqual(g.viewFrames[content],[0,0,320,600])
        XCTAssertEqual(g.navigation.current,owner)
        try g.updateController()
        XCTAssertEqual(g.children[host],[content,overlay])
        g.attributes[content,default:[:]]["layoutDirty"] = 0
        try send(g,top,"setNeedsStatusBarAppearanceUpdate")
        XCTAssertEqual(g.attributes[content]?["layoutDirty"],1)
    }

    func testNamedColorExposesStableCGColorWithoutChangingDisplayName() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let blue = try g.make("blueColor")
        g.namedColors.insert(blue)
        let ref = try send(g,blue,"CGColor")
        XCTAssertEqual(g.type(ref),"CGColor")
        XCTAssertEqual(g.collection.rgba[ref],[0,0,1,1])
        XCTAssertEqual(try send(g,blue,"CGColor"),ref)
        XCTAssertEqual(try g.displayColor(blue),"blueColor")
        g.cpu.fp[0] = Int(Double(0.25).bitPattern)
        let faded = try send(g,blue,"colorWithAlphaComponent:")
        XCTAssertEqual(g.collection.rgba[faded],[0,0,1,0.25])
        XCTAssertEqual(g.collection.rgba[ref],[0,0,1,1])
    }

    func testViewColorsCompareComponentsAndNamesWithoutRunningProviders() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = try g.make("UIColor"), second = try g.make("UIColor")
        let cg = try g.make("CGColor")
        for color in [first,second,cg] { g.collection.rgba[color] = [0.1,0.2,0.3,0.4] }
        XCTAssertEqual(try send(g,first,"isEqual:",second),1)
        XCTAssertEqual(try send(g,first,"hash"),try send(g,second,"hash"))
        XCTAssertEqual(try send(g,first,"isEqual:",cg),0)
        g.collection.rgba[second]?[3] = 1
        XCTAssertEqual(try send(g,first,"isEqual:",second),0)
        let named = try g.make("systemBlueColor"), alias = try g.make("systemBlueColor")
        g.namedColors.formUnion([named,alias])
        XCTAssertEqual(try send(g,named,"isEqual:",alias),1)
        XCTAssertEqual(try send(g,named,"hash"),try send(g,alias,"hash"))
        for color in [first,second] { g.attributes[color] = ["provider":4096,"context":8192] }
        XCTAssertEqual(try send(g,first,"isEqual:",first),1)
        XCTAssertEqual(try send(g,first,"isEqual:",second),0)
        XCTAssertEqual(try send(g,first,"hash"),first)
    }

    func testNextResponderFollowsTheLoadedViewAndReleasesThePreviousOne() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let window = try g.make("UIWindow"), owner = try g.make("UIViewController")
        let embedded = try g.make("UIViewController")
        g.application = try g.make("UIApplication")
        XCTAssertEqual(try send(g,owner,"nextResponder"),0)
        XCTAssertNil(g.attributes[owner]?["view"])
        try send(g,window,"setRootViewController:",owner)
        let root = try g.loadControllerView(owner)
        let content = try g.loadControllerView(embedded)
        try g.attachView(content,to:root)
        XCTAssertEqual(try send(g,content,"nextResponder"),embedded)
        XCTAssertEqual(try send(g,embedded,"nextResponder"),root)
        XCTAssertEqual(try send(g,root,"nextResponder"),owner)
        XCTAssertEqual(try send(g,owner,"nextResponder"),window)
        XCTAssertEqual(try send(g,window,"nextResponder"),g.application)
        let other = try g.make("UIView")
        try send(g,embedded,"setView:",other)
        XCTAssertEqual(try send(g,content,"nextResponder"),root)
        XCTAssertEqual(try send(g,other,"nextResponder"),embedded)
        XCTAssertEqual(try send(g,embedded,"nextResponder"),0)
        try send(g,embedded,"setView:",0)
        XCTAssertEqual(try send(g,other,"nextResponder"),0)
    }

    func testCollectionViewInheritsDirectionAndKeepsSemanticOverrides() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let parent = try g.make("UIView"), list = try g.make("UICollectionView")
        let setter = "setSemanticContentAttribute:", effective = "effectiveUserInterfaceLayoutDirection"
        try g.attachView(list,to:parent)
        try send(g,parent,setter,4)
        XCTAssertEqual(try send(g,list,"semanticContentAttribute"),0)
        XCTAssertEqual(try send(g,list,effective),1)
        for semantic in 1...3 {
            try send(g,list,setter,semantic)
            XCTAssertEqual(try send(g,list,effective),0)
            XCTAssertEqual(try send(g,list,"semanticContentAttribute"),semantic)
        }
        XCTAssertThrowsError(try send(g,list,setter,5))
        try send(g,list,setter,0)
        XCTAssertEqual(try send(g,list,effective),1)
        g.detachView(list)
        XCTAssertEqual(try send(g,list,effective),0)
        let selector = "userInterfaceLayoutDirectionForSemanticContentAttribute:relativeToLayoutDirection:"
        g.cpu.x[3] = 1
        XCTAssertTrue(try g.foundation(selector,parent,"UIView",0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation(selector,parent,"UIView",3))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testCoordinatorMethodsTakePrecedenceOverTheUIKitStack() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let owner = try g.make("Coordinator")
        let cls = 8192
        g.initializedClasses.insert(cls)
        g.classes[cls] = "Coordinator"
        g.classIDs["Coordinator"] = cls
        let selectors = ["rootViewController","setRootViewController:","navigationController",
                         "topViewController","visibleViewController","pushViewController:animated:"]
        for (i,name) in selectors.enumerated() {
            let entry = 16384 + i*4
            g.addedMethods["Coordinator",default:[:]][name] = entry
            g.cpu.continuation = nil
            try send(g,owner,name,12288)
            XCTAssertEqual(g.cpu.continuation,entry)
            XCTAssertNil(g.navigation.stacks[owner])
            XCTAssertNil(g.attributes[owner]?["setRootViewController:"])
        }
    }
}
