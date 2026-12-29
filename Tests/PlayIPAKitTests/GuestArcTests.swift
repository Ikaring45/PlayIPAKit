import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestArcTests: XCTestCase {
    private let create = "bezierPathWithArcCenter:radius:startAngle:endAngle:clockwise:"
    private let append = "addArcWithCenter:radius:startAngle:endAngle:clockwise:"

    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ id:Int,_ values:[Double] = [],
                      clockwise:Bool = true) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = clockwise ? 1 : 0
        for (i,value) in values.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        try g.dispatch(name.hasPrefix("_") ? name : "_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    func testDirectionSelectsShortOrLongSweepInUIKitCoordinates() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cls = try g.make("UIBezierPath")
        let args = [20.0,16,8,0,Double.pi/2]
        let short = try call(g,create,cls,args)
        let long = try call(g,create,cls,args,clockwise:false)
        let quarter = try XCTUnwrap(g.paths.elements[short])
        XCTAssertEqual(quarter.first,.move(CGPoint(x:28,y:16)))
        XCTAssertEqual(quarter.count,2)
        guard case let .cubic(c1,c2,end)? = quarter.last else { return XCTFail("Expected a cubic arc") }
        XCTAssertEqual(c1.x,28,accuracy:0.00001)
        XCTAssertGreaterThan(c1.y,16)
        XCTAssertGreaterThan(c2.x,20)
        XCTAssertEqual(c2.y,24,accuracy:0.00001)
        XCTAssertEqual(end.x,20,accuracy:0.00001)
        XCTAssertEqual(end.y,24,accuracy:0.00001)
        for (path,expected) in [(short,[20.0,16,8,8]),(long,[12.0,8,16,16])] {
            try call(g,"bounds",path)
            for (i,value) in expected.enumerated() {
                let actual = Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[i]))
                XCTAssertEqual(actual,value,accuracy:0.00001)
            }
        }
    }

    func testAppendConnectsExistingPointAndRejectsInvalidArcsAtomically() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let path = try call(g,"bezierPath",g.make("UIBezierPath"))
        try call(g,"moveToPoint:",path,[2,3])
        let snapshot = try call(g,"CGPath",path)
        try call(g,append,path,[10,12,4,0,Double.pi/2])
        let commands = try XCTUnwrap(g.paths.elements[path])
        XCTAssertEqual(Array(commands.prefix(2)),[.move(CGPoint(x:2,y:3)),.line(CGPoint(x:14,y:12))])
        XCTAssertEqual(g.paths.elements[snapshot],[.move(CGPoint(x:2,y:3))])
        let invalidArcs:[[Double]] = [[10,12,-1,0,1],[.nan,12,4,0,1],[10,12,4,0,.infinity]]
        for invalid in invalidArcs {
            XCTAssertThrowsError(try call(g,append,path,invalid))
            XCTAssertEqual(g.paths.elements[path],commands)
        }
    }

    func testFullTurnProducesClosedGeometryAndVisibleFill() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let path = try call(g,"bezierPath",g.make("UIBezierPath"))
        try call(g,append,path,[10,10,8,0,2*Double.pi])
        let commands = try XCTUnwrap(g.paths.elements[path])
        XCTAssertEqual(commands.first,.move(CGPoint(x:18,y:10)))
        guard case let .cubic(_,_,end)? = commands.last else { return XCTFail("Expected a full turn") }
        XCTAssertEqual(end,CGPoint(x:18,y:10))
        try call(g,"_UIGraphicsBeginImageContextWithOptions",0,[20,20,1])
        try call(g,"fill",path)
        let image = try XCTUnwrap(g.artwork.active.last).image
        XCTAssertEqual(image.pixels[3],0)
        XCTAssertEqual(image.pixels[(10*20+10)*4+3],255)
        try call(g,"_UIGraphicsEndImageContext",0)
    }
}
