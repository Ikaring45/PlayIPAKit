import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestWindowResolutionTests: XCTestCase {
    private func window(_ g:UIKitGuest,_ view:Int) throws -> Int {
        g.cpu.x[0] = view
        try g.dispatch("_objc_msgSend$window")
        return g.cpu.x[0]
    }

    func testCurrentRootAndDescendantsFollowAttachment() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let host = try g.make("UIWindow"), owner = try g.make("UIViewController")
        let root = try g.make("UIView"), child = try g.make("UIView"), label = try g.make("UILabel")
        g.visible = host
        g.attributes[host] = ["setRootViewController:":owner]
        g.attributes[owner] = ["view":root,"rootWindow":host]
        try g.attachView(child,to:root)
        try g.attachView(label,to:child)
        XCTAssertEqual(try window(g,host),host)
        XCTAssertEqual(try window(g,root),host)
        XCTAssertEqual(try window(g,label),host)
        g.detachView(child)
        XCTAssertEqual(try window(g,label),0)
        try g.attachView(child,to:root)
        g.attributes[host]?["setRootViewController:"] = nil
        XCTAssertEqual(try window(g,label),0)
        XCTAssertEqual(try window(g,root),0)
    }

    func testExplicitSuperviewAndStoredDelegatePropertyTakePrecedence() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = try g.make("UIWindow"), second = try g.make("UIWindow")
        let root = try g.make("UIView"), child = try g.make("UIView")
        let owner = try g.make("UIViewController"), delegate = try g.make("NSObject")
        g.visible = first
        g.attributes[first] = ["setRootViewController:":owner]
        g.attributes[owner] = ["view":root] // Storyboard root without a back pointer.
        try g.attachView(child,to:root)
        XCTAssertEqual(try window(g,child),first)
        try g.attachView(root,to:second)
        XCTAssertEqual(try window(g,child),second)
        g.attributes[delegate] = ["setWindow:":second]
        XCTAssertEqual(try window(g,delegate),second)
        g.attributes[delegate]?["setWindow:"] = 0
        XCTAssertEqual(try window(g,delegate),0)
    }

    func testWindowSubclassIsResolvedByAncestryAndCyclesAreBounded() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let panel = try g.make("Overlay"), child = try g.make("UIView")
        g.classes[4096] = "Overlay"
        g.classIDs["Overlay"] = 4096
        g.image.relocated[4104] = 8192
        g.image.imports[8192] = "_OBJC_CLASS_$_UIWindow"
        try g.attachView(child,to:panel)
        XCTAssertEqual(try g.windowForView(panel),panel)
        XCTAssertEqual(try window(g,child),panel)
        XCTAssertEqual(try g.windowForView(g.make("UnrelatedWindow")),0)
        g.attributes[child]?["superview"] = child
        XCTAssertThrowsError(try g.windowForView(child))
        g.image.relocated[4104] = 4096
        XCTAssertThrowsError(try g.windowForView(panel))
    }

    func testRemovingTouchUpInsideRequiresMatchingTargetActionAndEvents() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton"), target = try g.make("NSObject"), other = try g.make("NSObject")
        let tap = try g.registerSelector("tap:"), cancel = try g.registerSelector("cancel:")
        let touchUpInside = 1 << 6
        func send(_ name:String,_ receiver:Int,_ action:Int,_ events:Int) throws {
            g.cpu.x[0] = button
            g.cpu.x[1] = try g.registerSelector(name+"Target:action:forControlEvents:")
            g.cpu.x[2] = receiver
            g.cpu.x[3] = action
            g.cpu.x[4] = events
            try g.dispatch("_objc_msgSend")
        }
        try send("add",target,tap,touchUpInside)
        for (receiver,action,mask) in [(other,tap,touchUpInside),(target,cancel,touchUpInside),
                                       (target,tap,1),(0,0,0),(0,cancel,touchUpInside),(other,0,touchUpInside)] {
            try send("remove",receiver,action,mask)
            XCTAssertEqual(g.actions[button]?.target,target)
            XCTAssertEqual(g.actions[button]?.selector,"tap:")
        }
        for (receiver,action,mask) in [(target,tap,touchUpInside),(0,tap,touchUpInside),
                                       (target,0,touchUpInside | 1),(0,0,0xffffffff)] {
            try send("add",target,tap,touchUpInside)
            XCTAssertNotNil(g.actions[button])
            try send("remove",receiver,action,mask)
            XCTAssertNil(g.actions[button])
            try send("remove",receiver,action,mask)
            XCTAssertNil(g.actions[button])
        }
    }

    func testListViewSubclassesUseSuperFrameInitializerAndSetter() throws {
        for superclass in ["UICollectionView","UITableView"] {
            let g = try UIKitGuest(MachImage(Data(count:32)))
            let list = try g.make("CustomList")
            g.classes[4096] = "CustomList"
            g.classIDs["CustomList"] = 4096
            g.image.relocated[4104] = 8192
            g.image.imports[8192] = "_OBJC_CLASS_$_"+superclass
            let receiver = try g.cpu.reserve(16)
            try g.cpu.write(receiver,list,8)
            try g.cpu.write(receiver+8,4096,8)
            func sendSuper(_ selector:String,_ frame:[Double]) throws {
                g.cpu.x[0] = receiver
                g.cpu.x[1] = try g.registerSelector(selector)
                for (i,value) in frame.enumerated() {
                    g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
                }
                try g.dispatch("_objc_msgSendSuper2")
                XCTAssertEqual(g.viewFrames[list],frame,superclass+" "+selector)
            }
            try sendSuper("initWithFrame:",[0,0,0,0])
            XCTAssertEqual(g.cpu.x[0],list,superclass)
            try sendSuper("setFrame:",[3.5,8,300,64.5])
            XCTAssertNil(g.viewFrames[receiver])
        }
    }
}
