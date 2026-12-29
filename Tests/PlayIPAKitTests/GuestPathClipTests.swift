import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPathClipTests: XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ receiver:Int = 0,_ arg:Int = 0,
                      _ numbers:[Double] = []) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[1] = arg
        g.cpu.x[2] = arg
        for (i,value) in numbers.enumerated() {
            g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
        }
        try g.dispatch(name.hasPrefix("_") ? name : "_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    private func begin(scale:Double = 1) throws -> (UIKitGuest,GuestArtwork.Canvas,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try call(g,"_UIGraphicsBeginImageContextWithOptions",0,0,[12/scale,12/scale,scale])
        return (g,try XCTUnwrap(g.artwork.active.last),try g.make("UIBezierPath"))
    }

    func testRoundedPathIntersectsExistingClipAndRestoresGraphicsState() throws {
        let (g,canvas,cls) = try begin()
        let ctx = canvas.context
        try call(g,"_CGContextClipToRect",ctx,0,[0,0,8,12])
        let oldMask = try XCTUnwrap(canvas.state.mask)
        try call(g,"_CGContextSaveGState",ctx)
        try call(g,"_CGContextSetAlpha",ctx,0,[0])
        let path = try call(g,"bezierPathWithRoundedRect:byRoundingCorners:cornerRadii:",
                            cls,15,[0,0,12,12,6,6])
        try call(g,"addClip",path)
        XCTAssertTrue(canvas.image.pixels.allSatisfy { $0 == 0 })
        let mask = try XCTUnwrap(canvas.state.mask)
        XCTAssertEqual(mask[0],0)
        XCTAssertEqual(mask[6*12+6],255)
        XCTAssertEqual(mask[6*12+9],0)
        XCTAssertTrue(mask.contains { $0 > 0 && $0 < 255 })
        try call(g,"_CGContextSetAlpha",ctx,0,[1])
        try call(g,"_CGContextFillRect",ctx,0,[0,0,12,12])
        XCTAssertEqual(mask.indices.map { canvas.image.pixels[$0*4+3] },mask)
        try call(g,"_CGContextRestoreGState",ctx)
        XCTAssertEqual(canvas.state.mask,oldMask)
    }

    func testEvenOddClipUsesScaledDevicePixelsAndUserSpaceBounds() throws {
        let (g,canvas,cls) = try begin(scale:2)
        try call(g,"_CGContextTranslateCTM",canvas.context,0,[1,0])
        let outer = try call(g,"bezierPathWithRect:",cls,0,[0,0,4,4])
        let inner = try call(g,"bezierPathWithRect:",cls,0,[1,1,2,2])
        try call(g,"appendPath:",outer,inner)
        try call(g,"setUsesEvenOddFillRule:",outer,1)
        try call(g,"addClip",outer)
        let mask = try XCTUnwrap(canvas.state.mask)
        XCTAssertEqual(mask[1],0)
        XCTAssertEqual(mask[2],255)
        XCTAssertEqual(mask[3*12+5],0)
        XCTAssertEqual(mask[7*12+9],255)
        XCTAssertEqual(mask[8*12+9],0)
        try call(g,"_CGContextGetClipBoundingBox",canvas.context)
        let bounds = g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        XCTAssertEqual(bounds,[0,0,4,4])
    }

    func testNestedFractionalCoverageMultiplies() throws {
        let (g,canvas,cls) = try begin()
        let left = try call(g,"bezierPathWithRect:",cls,0,[0.5,0,4,4])
        let top = try call(g,"bezierPathWithRect:",cls,0,[0,0.5,4,4])
        try call(g,"addClip",left)
        try call(g,"addClip",top)
        let mask = try XCTUnwrap(canvas.state.mask)
        XCTAssertEqual(mask[0],64)
        XCTAssertEqual(mask[1],128)
        XCTAssertEqual(mask[12],128)
        XCTAssertEqual(mask[13],255)
    }

    func testEmptyClipAndPixelBudget() throws {
        let (g,canvas,cls) = try begin()
        let empty = try call(g,"bezierPath",cls)
        g.artwork.remainingPixels = 143
        XCTAssertThrowsError(try call(g,"addClip",empty))
        XCTAssertNil(canvas.state.mask)
        g.artwork.remainingPixels = 144
        try call(g,"addClip",empty)
        XCTAssertEqual(g.artwork.remainingPixels,0)
        XCTAssertEqual(canvas.state.mask,[UInt8](repeating:0,count:144))
        try call(g,"_UIGraphicsEndImageContext")
        XCTAssertThrowsError(try call(g,"addClip",empty))
    }
}
