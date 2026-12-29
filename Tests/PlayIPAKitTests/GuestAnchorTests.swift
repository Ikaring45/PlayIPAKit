import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAnchorTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ name:String,_ arg:Int = 0,_ a:Double = 0,_ b:Double = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        g.cpu.fp[0] = Int(truncatingIfNeeded:a.bitPattern)
        g.cpu.fp[1] = Int(truncatingIfNeeded:b.bitPattern)
        try g.dispatch("_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    func testDimensionsAndCenterAnchorsActivateTogether() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), view = try g.make("UIView")
        g.viewFrames[root] = [0,0,390,844]
        g.viewFrames[view] = [0,0,10,10]
        try g.attachView(view,to:root)
        let width = try send(g,view,"widthAnchor")
        XCTAssertEqual(try send(g,view,"widthAnchor"),width)
        let list = try g.make("NSArray")
        let w = try send(g,width,"constraintEqualToConstant:",0,200)
        let h = try send(g,send(g,view,"heightAnchor"),"constraintEqualToAnchor:multiplier:constant:",width,0.5,10)
        let x = try send(g,send(g,view,"centerXAnchor"),"constraintEqualToAnchor:",send(g,root,"centerXAnchor"))
        let y = try send(g,send(g,view,"centerYAnchor"),"constraintEqualToAnchor:constant:",send(g,root,"centerYAnchor"),-5)
        g.collection.arrays[list] = [w,h,x,y]
        try send(g,g.make("NSLayoutConstraint"),"activateConstraints:",list)
        try g.performLayout(root)
        XCTAssertEqual(g.viewFrames[view],[95,362,200,110])
        XCTAssertEqual(try send(g,w,"isActive"),1)
        try send(g,w,"setConstant:",0,100)
        try g.performLayout(root)
        XCTAssertEqual(g.viewFrames[view],[145,387,100,60])
    }

    func testInvalidDimensionsDoNotCreateRules() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), v = try g.make("UIView")
        let x = try send(g,v,"leadingAnchor"), y = try send(g,v,"topAnchor")
        XCTAssertThrowsError(try send(g,x,"constraintEqualToAnchor:",y))
        XCTAssertThrowsError(try send(g,send(g,v,"heightAnchor"),"constraintEqualToConstant:",0,.nan))
        XCTAssertTrue(g.constraints.rules.isEmpty)
    }

    func testControllerLayoutSurroundsDirtyViewOnlyOnce() throws {
        var data = Data(count:32)
        // Each callback appends one bit, 1 then 0, to a counter in its receiver.
        for var word:UInt32 in [0xf9400408,0x8b080108,0x91000508,0xf9000408,0xd65f03c0,
                                0xf9400408,0x8b080108,0xf9000408,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,36))
        let owner = try g.make("LayoutController"), view = try g.make("UIView")
        g.classes[8192] = "LayoutController"
        g.classIDs["LayoutController"] = 8192
        g.addedMethods["LayoutController"] = ["viewWillLayoutSubviews":4096,"viewDidLayoutSubviews":4116]
        g.navigation.loaded.insert(owner)
        g.attributes[owner] = ["view":view]
        g.attributes[view] = ["layoutDirty":1,"controllerResponder":owner]
        try g.cpu.write(owner+8,0,8)
        try g.performLayout(view)
        try g.performLayout(view)
        XCTAssertEqual(try g.cpu.read(owner+8,8),2)
    }
}
