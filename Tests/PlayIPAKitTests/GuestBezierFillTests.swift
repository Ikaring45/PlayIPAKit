import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestBezierFillTests:XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ selector:String,_ receiver:Int = 0,_ arg:Int = 0,
                      _ values:[Double] = []) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[1] = arg
        g.cpu.x[2] = arg
        for (i,v) in values.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
        try g.dispatch(selector.hasPrefix("_") ? selector : "_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func begin(_ width:Double,_ height:Double) throws -> (UIKitGuest,Int,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try call(g,"_UIGraphicsBeginImageContextWithOptions",0,0,[width,height,1])
        let ctx = try call(g,"_UIGraphicsGetCurrentContext")
        try call(g,"_CGContextSetRGBFillColor",ctx,0,[1,0,0,1])
        return (g,ctx,try g.make("UIBezierPath"))
    }

    private func finish(_ g:UIKitGuest) throws -> [UInt8] {
        let ref = try call(g,"_UIGraphicsGetImageFromCurrentImageContext")
        try call(g,"_UIGraphicsEndImageContext")
        let picture = try XCTUnwrap(g.pictures[ref])
        return try XCTUnwrap(GuestRaster(png:picture.bytes)).pixels
    }

    func testRoundedFillLeavesCornerUnpainted() throws {
        let (g,_,cls) = try begin(16,16)
        let path = try call(g,"bezierPathWithRoundedRect:cornerRadius:",cls,0,[0,0,16,16,8])
        try call(g,"fill",path)
        let pixels = try finish(g)
        XCTAssertEqual(pixels[3],0)
        XCTAssertEqual(pixels.last,0)
        let center = (8*16+8)*4
        XCTAssertEqual(Array(pixels[center..<(center+4)]),[255,0,0,255])
    }

    func testStrokePaintsRoundedBorderWithIndependentColor() throws {
        let (g,_,cls) = try begin(28,20)
        try call(g,"setStroke",g.make("blueColor"))
        let path = try call(g,"bezierPathWithRoundedRect:cornerRadius:",cls,0,[2,2,24,16,8])
        try call(g,"setLineWidth:",path,0,[2])
        try call(g,"stroke",path)
        let pixels = try finish(g)
        func pixel(_ x:Int,_ y:Int) -> [UInt8] {
            let offset = (y*28+x)*4
            return Array(pixels[offset..<(offset+4)])
        }
        XCTAssertEqual(pixel(14,1),[0,0,255,255])
        XCTAssertEqual(pixel(14,2),[0,0,255,255])
        XCTAssertEqual(pixel(14,3),[0,0,0,0])
        XCTAssertEqual(pixel(2,10),[0,0,255,255])
        XCTAssertEqual(pixel(2,2),[0,0,0,0])
        XCTAssertEqual(pixel(14,10),[0,0,0,0])
    }

    func testStrokeOverlapsCompositeOnceAndOpenEndsRespectCaps() throws {
        let (g,ctx,cls) = try begin(12,12)
        try call(g,"_CGContextSetAlpha",ctx,0,[0.5])
        let path = try call(g,"bezierPath",cls)
        try call(g,"moveToPoint:",path,0,[2,6])
        try call(g,"addLineToPoint:",path,0,[10,6])
        try call(g,"moveToPoint:",path,0,[6,2])
        try call(g,"addLineToPoint:",path,0,[6,10])
        try call(g,"setLineWidth:",path,0,[2])
        try call(g,"setLineCapStyle:",path,2)
        try call(g,"setUsesEvenOddFillRule:",path,1)
        try call(g,"strokeWithBlendMode:alpha:",path,0,[0.5])
        let pixels = try finish(g)
        func alpha(_ x:Int,_ y:Int) -> UInt8 { pixels[(y*12+x)*4+3] }
        XCTAssertEqual(alpha(1,5),64)
        XCTAssertEqual(alpha(0,5),0)
        XCTAssertEqual(alpha(5,5),64)
        XCTAssertEqual(alpha(10,6),64)
        XCTAssertEqual(alpha(8,4),0)
    }

    func testStrokeRejectsUnsupportedBlendAndOversizedWidth() throws {
        let (g,_,cls) = try begin(8,8)
        let path = try call(g,"bezierPathWithRect:",cls,0,[1,1,6,6])
        XCTAssertThrowsError(try call(g,"strokeWithBlendMode:alpha:",path,99,[1]))
        try call(g,"setLineWidth:",path,0,[Double.greatestFiniteMagnitude])
        XCTAssertThrowsError(try call(g,"stroke",path))
        XCTAssertTrue(try finish(g).allSatisfy { $0 == 0 })
    }

    func testSameWindingInnerRectOnlyCutsHoleForEvenOdd() throws {
        for rule in [0,1] {
            let (g,_,cls) = try begin(8,8)
            let outer = try call(g,"bezierPathWithRect:",cls,0,[0,0,8,8])
            let inner = try call(g,"bezierPathWithRect:",cls,0,[2,2,4,4])
            try call(g,"appendPath:",outer,inner)
            try call(g,"setUsesEvenOddFillRule:",outer,rule)
            try call(g,"fill",outer)
            let pixels = try finish(g)
            XCTAssertEqual(pixels[3],255)
            XCTAssertEqual(pixels[(4*8+4)*4+3],rule == 0 ? 255 : 0)
        }
    }

    func testTranslatedFillCombinesClipContextAndPathAlpha() throws {
        let (g,ctx,cls) = try begin(4,1)
        var mask = try XCTUnwrap(GuestRaster(width:4,height:1))
        mask.pixels = [0,0,0,255, 0,0,0,255, 0,0,0,0, 0,0,0,255]
        try call(g,"_CGContextClipToMask",ctx,g.registerPicture(mask,scale:1),[0,0,4,1])
        try call(g,"_CGContextTranslateCTM",ctx,0,[1,0])
        try call(g,"_CGContextSetAlpha",ctx,0,[0.5])
        let path = try call(g,"bezierPathWithRect:",cls,0,[0,0,2,1])
        try call(g,"fillWithBlendMode:alpha:",path,0,[0.5])
        let pixels = try finish(g)
        XCTAssertEqual(pixels,[0,0,0,0, 255,0,0,64, 0,0,0,0, 0,0,0,0])
    }

    func testClearBlendAffectsOnlyPathCoverage() throws {
        let (g,_,cls) = try begin(3,1)
        try call(g,"_UIRectFill",0,0,[0,0,3,1])
        let path = try call(g,"bezierPathWithRect:",cls,0,[1,0,1,1])
        try call(g,"fillWithBlendMode:alpha:",path,16,[1])
        let pixels = try finish(g)
        XCTAssertEqual(pixels,[255,0,0,255, 0,0,0,0, 255,0,0,255])
    }
}
