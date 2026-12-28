import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestRectAccessTests: XCTestCase {
    private func accessors(_ g:UIKitGuest,_ rect:[Double]) throws -> [Double] {
        let names = ["MinX","MinY","MidX","MidY","MaxX","MaxY","Width","Height"]
        return try names.map { name in
            for (i,value) in rect.enumerated() {
                g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            }
            try g.dispatch("_CGRectGet" + name)
            return Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0]))
        }
    }

    func testRectAccessorsStandardizeNegativeExtentsAndPreserveFractions() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let expected:[Double] = [10.5,-3.25,12.25,-2,14,-0.75,3.5,2.5]
        XCTAssertEqual(try accessors(g,[10.5,-3.25,3.5,2.5]),expected)
        XCTAssertEqual(try accessors(g,[14,-0.75,-3.5,-2.5]),expected)
        XCTAssertEqual(try accessors(g,[14,-3.25,-3.5,2.5]),expected)
        XCTAssertEqual(try accessors(g,[2,3,0,8]),[2,3,2,7,2,11,0,8])
    }

    func testDescendantAndTranslatedCoordinatesInSiblingViews() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), a = try g.make("UILabel"), b = try g.make("UIView")
        try g.attachView(a,to:root)
        try g.attachView(b,to:root)
        g.viewFrames[root] = [20,31,300,400]
        g.viewFrames[a] = [3,10,40,40]
        g.viewFrames[b] = [5,6,40,40]
        func send(_ selector:String,_ other:Int) throws -> Int {
            g.cpu.x[0] = a
            g.cpu.x[1] = try g.registerSelector(selector)
            g.cpu.x[2] = other
            try g.dispatch("_objc_msgSend")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send("isDescendantOfView:",a),1)
        XCTAssertEqual(try send("isDescendantOfView:",root),1)
        XCTAssertEqual(try send("isDescendantOfView:",b),0)
        for i in 0..<4 { g.cpu.fp[i] = Int(Double(i+1).bitPattern) }
        func rect() -> [Double] { g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) } }
        _ = try send("convertRect:toView:",b)
        XCTAssertEqual(rect(),[-1,6,3,4])
        _ = try send("convertRect:fromView:",b)
        XCTAssertEqual(rect(),[1,2,3,4])
        _ = try send("convertPoint:toView:",0)
        XCTAssertEqual(rect(),[24,43,3,4])
    }

    func testViewCenterUsesPointRegistersAndPreservesFrameSize() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UIView")
        g.viewFrames[view] = [10.5,-3.25,3.5,2.5]
        func send(_ selector:String) throws {
            g.cpu.x[0] = view
            g.cpu.x[1] = try g.registerSelector(selector)
            try g.dispatch("_objc_msgSend")
        }
        func center() throws -> [Double] {
            g.cpu.fp[0] = 0
            g.cpu.fp[1] = 0
            try send("center")
            return g.cpu.fp.prefix(2).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        XCTAssertEqual(try center(),[12.25,-2])
        g.cpu.fp[0] = Int(truncatingIfNeeded:(-4.25).bitPattern)
        g.cpu.fp[1] = Int(2.75.bitPattern)
        try send("setCenter:")
        XCTAssertEqual(g.viewFrames[view],[-6,1.5,3.5,2.5])
        XCTAssertEqual(try center(),[-4.25,2.75])
    }

    func testStandaloneLayerBoundsPositionAndAnchorRemainConsistent() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CALayer")
        func send(_ selector:String,_ values:[Double] = []) throws {
            g.cpu.x[0] = layer
            g.cpu.x[1] = try g.registerSelector(selector)
            for i in 0..<4 {
                g.cpu.fp[i] = i < values.count ? Int(truncatingIfNeeded:values[i].bitPattern) : 0
            }
            try g.dispatch("_objc_msgSend")
        }
        func get(_ selector:String,_ count:Int) throws -> [Double] {
            try send(selector)
            return g.cpu.fp.prefix(count).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        try send("setFrame:",[10,20,30,50])
        XCTAssertEqual(try get("position",2),[25,45])
        XCTAssertEqual(try get("anchorPoint",2),[0.5,0.5])
        try send("setBounds:",[1,2,20,10])
        XCTAssertEqual(try get("position",2),[25,45])
        XCTAssertEqual(try get("frame",4),[15,40,20,10])
        XCTAssertEqual(try get("bounds",4),[1,2,20,10])
        try send("setPosition:",[8,12])
        XCTAssertEqual(try get("bounds",4),[1,2,20,10])
        XCTAssertEqual(try get("frame",4),[-2,7,20,10])
        try send("setAnchorPoint:",[0.25,0.75])
        XCTAssertEqual(try get("bounds",4),[1,2,20,10])
        XCTAssertEqual(try get("frame",4),[3,4.5,20,10])
        XCTAssertThrowsError(try send("setBounds:",[9,8,7,.infinity]))
        XCTAssertEqual(try get("position",2),[8,12])
        XCTAssertEqual(try get("anchorPoint",2),[0.25,0.75])
        XCTAssertEqual(try get("bounds",4),[1,2,20,10])
        XCTAssertEqual(try get("frame",4),[3,4.5,20,10])
    }
}
