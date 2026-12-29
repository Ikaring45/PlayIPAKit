import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLayerLayoutTests: XCTestCase {
    private func fixture(reenter:Bool = false) throws -> (UIKitGuest,Int,Int) {
        // Guest -layoutSublayers increments a counter on its receiver.
        var words:[UInt32] = [0xf9400408,0x91000508,0xf9000408]
        if reenter {
            // Save self and LR, invalidate self and request a nested layout.
            words += [0xa9bf7bf3,0xaa0003f3,0x94000005,0xaa1303e0,0x94000004,0xa8c17bf3]
        }
        words.append(0xd65f03c0)
        var bytes = Data(count:32)
        for word in words {
            withUnsafeBytes(of:word.littleEndian) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,words.count*4))
        g.image.imports[4136] = "_objc_msgSend$setNeedsLayout"
        g.image.imports[4140] = "_objc_msgSend$layoutIfNeeded"
        let view = try g.make("UIView")
        var budget = 32
        try g.applyFrame(view,"UIView",[0,0,320,80],0,&budget)
        try g.performLayout(view)
        XCTAssertNil(g.attributes[view]?["layer"])
        let backing = try g.backingLayer(view)
        g.objects[backing] = "CustomLayer"
        g.classes[8192] = "CustomLayer"
        g.classIDs["CustomLayer"] = 8192
        g.initializedClasses.insert(8192)
        g.image.imports[8304] = "_OBJC_CLASS_$_CALayer"
        g.image.relocated[8192+8] = 8304
        g.image.relocated[8192+32] = 9216
        g.image.relocated[9216+32] = 0
        g.addedMethods["CustomLayer"] = ["layoutSublayers":4096]
        return (g,view,backing)
    }

    func testBackingCreatedAfterLayoutReceivesInitialPassAndBoundsChanges() throws {
        let (g,view,backing) = try fixture()
        try g.performLayout(view,constraintsOnly:true)
        XCTAssertEqual(try g.cpu.read(backing+8,8),0)
        try g.performLayout(view)
        XCTAssertEqual(try g.backingLayer(view),backing)
        var budget = 32
        try g.applyFrame(view,"UIView",[4,16,320,80],0,&budget)
        try g.performLayout(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),1)
        try g.applyFrame(view,"UIView",[4,16,390,80],0,&budget)
        try g.applyFrame(view,"UIView",[4,16,390,191],0,&budget)
        try g.performLayout(view)
        try g.performLayout(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),2)
        for _ in 0..<3 { XCTAssertTrue(try g.foundation("setNeedsLayout",view,"UIView",0)) }
        try g.performLayout(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),3)
        try g.attachView(g.make("UIView"),to:view)
        try g.performLayout(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),4)
    }

    func testLayerInvalidationDuringItsLayoutWaitsForNextPass() throws {
        let (g,view,backing) = try fixture(reenter:true)
        for count in 1...2 {
            try g.performLayout(view)
            XCTAssertEqual(try g.cpu.read(backing+8,8),count)
            XCTAssertEqual(g.attributes[backing]?["layoutDirty"],1)
            XCTAssertTrue(g.layingOut.isEmpty)
        }
    }

    func testPresentedTurnDisplaysAttachedLayersAfterLayoutAndLeavesHiddenWorkQueued() throws {
        let (g,view,backing) = try fixture()
        g.addedMethods["CustomLayer"]?["display"] = 4096
        let hidden = try g.make("CALayer"), detached = try g.make("CALayer")
        XCTAssertTrue(try g.layerCall("addSublayer:",backing,"CALayer",hidden))
        g.attributes[hidden,default:[:]]["setHidden:"] = 1
        for id in [backing,hidden,detached] {
            XCTAssertTrue(try g.layerAnimationCall("setNeedsDisplay",id,0))
        }
        g.launchUI.presenting = true
        _ = try g.frameForView(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),2)
        XCTAssertEqual(g.dirtyDisplayLayers,[hidden,detached])
        g.attributes[hidden]?["setHidden:"] = 0
        _ = try g.frameForView(view)
        XCTAssertEqual(try g.cpu.read(backing+8,8),2)
        XCTAssertEqual(g.dirtyDisplayLayers,[detached])
    }

    func testBoundsRedrawOnlyWhenRequestedAndCoalesces() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UIView"), backing = try g.backingLayer(view)
        let standalone = try g.make("CALayer")
        var budget = 10
        for (object,layer) in [(view,backing),(standalone,standalone)] {
            let kind = g.type(object)
            try g.applyFrame(object,kind,[0,0,30,30],0,&budget)
            XCTAssertTrue(g.dirtyDisplayLayers.isEmpty)
            XCTAssertTrue(try g.layerCall("setNeedsDisplayOnBoundsChange:",layer,"CALayer",1))
            try g.applyFrame(object,kind,[10,8,30,30],0,&budget)
            XCTAssertTrue(g.dirtyDisplayLayers.isEmpty)
            try g.applyFrame(object,kind,[10,8,45,30],0,&budget)
            try g.applyFrame(object,kind,[10,8,45,50],0,&budget)
            XCTAssertEqual(g.dirtyDisplayLayers,[layer])
            try g.runLayerAnimations(now:0)
            XCTAssertTrue(g.dirtyDisplayLayers.isEmpty)
            for (i,v) in [1.0,0,45,50].enumerated() { g.cpu.fp[i] = Int(v.bitPattern) }
            try g.layerGeometry("setBounds:",layer)
            XCTAssertEqual(g.dirtyDisplayLayers,[layer])
            try g.runLayerAnimations(now:0)
            XCTAssertTrue(g.dirtyDisplayLayers.isEmpty)
        }
    }
}
