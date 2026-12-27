import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNavigationBarTests:XCTestCase {
    func testDynamicTypeStringMatchesGuestTrait() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let display = try g.make("UITraitCollection")
        XCTAssertTrue(try g.foundation("preferredContentSizeCategory",display,"UITraitCollection",0))
        let current = g.cpu.x[0]
        g.image.imports[7000] = "_UIContentSizeCategoryExtraSmall"
        g.image.imports[7008] = "_UIContentSizeCategoryLarge"
        g.image.imports[7016] = "_NSFontAttributeName"
        XCTAssertEqual(g.type(7000),"NSString")
        XCTAssertEqual(try g.text(7000),"UICTContentSizeCategoryXS")
        XCTAssertEqual(try g.text(7016),"NSFont")
        XCTAssertTrue(try g.foundation("isEqual:",current,"NSString",7008))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("isEqual:",current,"NSString",7000))
        XCTAssertEqual(g.cpu.x[0],0)
    }
    func testBarStyleDefaultsAndInstanceOverrides() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let bar = try g.make("UINavigationBar")
        let color = try g.make("UIColor")
        XCTAssertTrue(try g.foundation("appearance",0,"UINavigationBar",0))
        let proxy = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("setBarTintColor:",proxy,"UINavigationBar",color))
        XCTAssertTrue(try g.foundation("barTintColor",bar,"UINavigationBar",0))
        XCTAssertEqual(g.cpu.x[0],color)
        XCTAssertTrue(try g.foundation("setBarTintColor:",bar,"UINavigationBar",0))
        XCTAssertTrue(try g.foundation("barTintColor",bar,"UINavigationBar",0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("barTintColor",proxy,"UINavigationBar",0))
        XCTAssertEqual(g.cpu.x[0],color)
        XCTAssertTrue(try g.foundation("appearance",0,"UINavigationBar",0))
        XCTAssertEqual(g.cpu.x[0],proxy)
        let other = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertTrue(other.navigation.barProxies.isEmpty)
    }
    func testChildControllerOwnershipDoesNotAttachAView() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIViewController")
        let child = try g.make("UINavigationController")
        XCTAssertTrue(try g.foundation("addChildViewController:",root,"UIViewController",child))
        XCTAssertTrue(try g.foundation("parentViewController",child,"UINavigationController",0))
        XCTAssertEqual(g.cpu.x[0],root)
        XCTAssertNil(g.attributes[child]?["view"])
        XCTAssertTrue(try g.foundation("childViewControllers",root,"UIViewController",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[child])
        XCTAssertThrowsError(try g.foundation("addChildViewController:",child,"UINavigationController",root))
        XCTAssertThrowsError(try g.foundation("addChildViewController:",root,"UIViewController",child))
        XCTAssertTrue(try g.foundation("removeFromParentViewController",child,"UINavigationController",0))
        XCTAssertNil(g.navigation.containers[child])
        XCTAssertEqual(g.navigation.contained[root],[])
    }
    func testIndexedChildrenMoveAndPreserveParents() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UINavigationBar")
        let a = try g.make("UIView"), b = try g.make("UIView"), c = try g.make("UIView")
        try g.attachView(a,to:root)
        try g.attachView(b,to:root)
        func send(_ selector:String,_ ref:Int,_ argument:Int = 0) throws {
            g.cpu.x[0] = root
            g.cpu.x[2] = ref
            g.cpu.x[3] = argument
            try g.dispatch("_objc_msgSend$"+selector)
        }
        try send("insertSubview:atIndex:",c,0)
        XCTAssertEqual(g.children[root],[c,a,b])
        try send("insertSubview:aboveSubview:",c,a)
        XCTAssertEqual(g.children[root],[a,c,b])
        try send("sendSubviewToBack:",b)
        try send("exchangeSubviewAtIndex:withSubviewAtIndex:",0,1)
        XCTAssertEqual(g.children[root],[a,b,c])
        XCTAssertThrowsError(try send("insertSubview:atIndex:",b,9))
        XCTAssertThrowsError(try send("insertSubview:atIndex:",root,0))
        XCTAssertEqual(g.children[root],[a,b,c])
        try send("subviews",0)
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[a,b,c])
        XCTAssertEqual(g.attributes[c]?["superview"],root)
    }

    func testBarsAndStackDoNotShareStateAcrossControllers() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let nav = try g.make("UINavigationController"), other = try g.make("UINavigationController")
        func message(_ receiver:Int,_ selector:String,_ item:Int = 0) throws -> Int {
            let handled = try g.foundation(selector,receiver,"UINavigationController",item)
            XCTAssertTrue(handled)
            return g.cpu.x[0]
        }
        g.cpu.x[3] = 0
        XCTAssertEqual(try message(nav,"initWithNavigationBarClass:toolbarClass:"),nav)
        XCTAssertEqual(try message(other,"initWithNavigationBarClass:toolbarClass:"),other)
        let bar = try message(nav,"navigationBar")
        XCTAssertEqual(g.type(bar),"UINavigationBar")
        XCTAssertEqual(try message(nav,"navigationBar"),bar)
        let otherBar = try message(other,"navigationBar")
        XCTAssertTrue(bar != otherBar)
        let tools = try message(nav,"toolbar")
        XCTAssertEqual(g.type(tools),"UIToolbar")
        XCTAssertEqual(try message(nav,"isToolbarHidden"),1)
        _ = try message(nav,"setToolbarHidden:animated:",0)
        XCTAssertEqual(try message(nav,"isToolbarHidden"),0)
        XCTAssertEqual(try message(other,"isToolbarHidden"),1)
        let a = try g.make("UIViewController"), b = try g.make("UIViewController")
        g.cpu.x[3] = 2
        g.cpu.x[4] = 1
        XCTAssertTrue(try g.foundation("setBackgroundImage:forBarPosition:barMetrics:",bar,"UINavigationBar",a))
        g.cpu.x[3] = 1
        XCTAssertTrue(try g.foundation("backgroundImageForBarPosition:barMetrics:",bar,"UINavigationBar",2))
        XCTAssertEqual(g.cpu.x[0],a)
        XCTAssertTrue(try g.foundation("backgroundImageForBarPosition:barMetrics:",bar,"UINavigationBar",3))
        XCTAssertEqual(g.cpu.x[0],0)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [a,b]
        _ = try message(nav,"setViewControllers:",list)
        XCTAssertEqual(try g.navigation.front(nav),b)
        XCTAssertThrowsError(try message(other,"setViewControllers:",list))
        g.collection.arrays[list] = [a,a]
        XCTAssertThrowsError(try message(nav,"setViewControllers:",list))
        let saved = try message(nav,"viewControllers")
        XCTAssertEqual(g.collection.arrays[saved],[a,b])
        g.collection.arrays[list] = [b]
        _ = try message(nav,"setViewControllers:animated:",list)
        XCTAssertNil(g.navigation.parents[a])
        XCTAssertEqual(g.navigation.parents[b],nav)
    }
}
