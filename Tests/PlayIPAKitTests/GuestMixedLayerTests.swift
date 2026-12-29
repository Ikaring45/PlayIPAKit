import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestMixedLayerTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ target:Int,_ selector:String,_ child:Int = 0,_ index:Int = 0) throws -> Int {
        g.cpu.x[0] = target
        g.cpu.x[2] = child
        g.cpu.x[3] = index
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func layers(_ g:UIKitGuest,_ backing:Int) throws -> [Int] {
        let list = try send(g,backing,"sublayers")
        return g.collection.arrays[list] ?? []
    }

    func testViewAfterStandaloneLayerKeepsBothVisibleInOrder() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let layer = try g.make("CALayer"), title = try g.make("UILabel")
        g.viewFrames[root] = [0,0,120,50]
        g.viewFrames[layer] = [0,0,120,50]
        var bitmap = try XCTUnwrap(GuestRaster(width:1,height:1))
        bitmap.pixels = [100,120,140,255]
        let image = try g.registerPicture(bitmap,scale:1)
        try send(g,layer,"setContents:",image)
        let string = try g.make("NSString")
        g.stringValues[string] = "Caption"
        try send(g,title,"setText:",string)
        var budget = 8
        try g.applyFrame(title,"UILabel",[8,6,100,30],0,&budget)

        try send(g,backing,"insertSublayer:atIndex:",layer,0)
        try send(g,root,"insertSubview:atIndex:",title,1)
        let views = try send(g,root,"subviews")
        XCTAssertEqual(g.collection.arrays[views],[title])
        XCTAssertEqual(g.layerChildren[backing],[layer])
        XCTAssertEqual(g.attributes[title]?["superview"],root)
        XCTAssertEqual(g.attributes[layer]?["layerParent"],backing)
        let rows = try g.displayedLabels(in:root)
        XCTAssertEqual(rows.count,2)
        XCTAssertEqual(rows.first?.picture?.bytes,g.pictures[image]?.bytes)
        XCTAssertEqual(rows.last?.text,"Caption")
        XCTAssertEqual(rows.last?.visibleRect,[8,6,100,30])
        let titleLayer = try g.backingLayer(title)
        XCTAssertEqual(try layers(g,backing),[layer,titleLayer])

        // The public layer order and the paint order must change together.
        try send(g,backing,"insertSublayer:atIndex:",layer,1)
        XCTAssertEqual(try layers(g,backing),[titleLayer,layer])
        let foreground = try g.displayedLabels(in:root)
        XCTAssertEqual(foreground.first?.text,"Caption")
        XCTAssertEqual(foreground.last?.picture?.bytes,g.pictures[image]?.bytes)
        try send(g,root,"bringSubviewToFront:",title)
        XCTAssertEqual(try layers(g,backing),[layer,titleLayer])
        XCTAssertEqual(try g.displayedLabels(in:root).last?.text,"Caption")
    }

    func testSiblingMovesPreserveTheGapsBetweenIndependentLayers() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let a = try g.make("CALayer"), b = try g.make("CALayer")
        let x = try g.make("UIView"), y = try g.make("UIView"), z = try g.make("UIView")
        let lx = try g.backingLayer(x), ly = try g.backingLayer(y), lz = try g.backingLayer(z)
        try send(g,backing,"addSublayer:",a)
        try send(g,root,"addSubview:",x)
        try send(g,backing,"addSublayer:",b)
        try send(g,root,"addSubview:",y)
        try send(g,root,"insertSubview:atIndex:",z,2)
        XCTAssertEqual(try layers(g,backing),[a,lx,lz,b,ly])
        try send(g,root,"insertSubview:belowSubview:",z,y)
        XCTAssertEqual(try layers(g,backing),[a,lx,b,lz,ly])
        try send(g,root,"insertSubview:aboveSubview:",y,x)
        XCTAssertEqual(try layers(g,backing),[a,lx,ly,b,lz])
        try send(g,root,"exchangeSubviewAtIndex:withSubviewAtIndex:",0,2)
        XCTAssertEqual(try layers(g,backing),[a,lz,ly,b,lx])
        try send(g,z,"removeFromSuperview")
        XCTAssertEqual(try layers(g,backing),[a,ly,b,lx])
        try send(g,root,"sendSubviewToBack:",x)
        XCTAssertEqual(try layers(g,backing),[lx,a,ly,b])
        XCTAssertEqual(g.children[root],[x,y])
    }

    func testLayerAfterViewAndMixedBoundsDoNotReparentOnFailure() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let child = try g.make("UIView"), layer = try g.make("CALayer")
        try send(g,root,"insertSubview:atIndex:",child,0)
        try send(g,backing,"insertSublayer:atIndex:",layer,1)
        let donor = try g.make("UIView"), otherBacking = try g.backingLayer(donor)
        let otherView = try g.make("UIView"), otherLayer = try g.make("CALayer")
        try send(g,donor,"addSubview:",otherView)
        try send(g,otherBacking,"addSublayer:",otherLayer)
        for index in [-1,3] {
            XCTAssertThrowsError(try send(g,root,"insertSubview:atIndex:",otherView,index))
            XCTAssertThrowsError(try send(g,backing,"insertSublayer:atIndex:",otherLayer,index))
        }
        XCTAssertEqual(g.children[root],[child])
        XCTAssertEqual(g.layerChildren[backing],[layer])
        XCTAssertEqual(g.children[donor],[otherView])
        XCTAssertEqual(g.layerChildren[otherBacking],[otherLayer])
        XCTAssertEqual(g.attributes[otherView]?["superview"],donor)
        XCTAssertEqual(g.attributes[otherLayer]?["layerParent"],otherBacking)

        try send(g,root,"insertSubview:atIndex:",otherView,2)
        try send(g,backing,"insertSublayer:atIndex:",otherLayer,3)
        XCTAssertEqual(g.children[root],[child,otherView])
        XCTAssertEqual(g.layerChildren[backing],[layer,otherLayer])
        XCTAssertTrue(g.children[donor]?.isEmpty == true)
        XCTAssertTrue(g.layerChildren[otherBacking]?.isEmpty == true)
    }

    func testPureHierarchiesRejectOnePastTheInsertionLimit() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), parent = try g.make("CALayer")
        let view = try g.make("UIView"), layer = try g.make("CALayer")
        let extraView = try g.make("UIView"), extraLayer = try g.make("CALayer")
        try send(g,root,"insertSubview:atIndex:",view,0)
        try send(g,parent,"insertSublayer:atIndex:",layer,0)
        XCTAssertThrowsError(try send(g,root,"insertSubview:atIndex:",extraView,2))
        XCTAssertThrowsError(try send(g,parent,"insertSublayer:atIndex:",extraLayer,2))
        XCTAssertEqual(g.children[root],[view])
        XCTAssertEqual(g.layerChildren[parent],[layer])
        XCTAssertNil(g.attributes[extraView]?["superview"])
        XCTAssertNil(g.attributes[extraLayer]?["layerParent"])
    }
}
