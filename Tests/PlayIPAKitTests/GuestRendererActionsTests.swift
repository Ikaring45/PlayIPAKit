import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestRendererActionsTests:XCTestCase {
    private let actions = "_objc_msgSend$runDrawingActions:completionActions:error:"

    private func floats(_ g:UIKitGuest,_ values:[Double]) {
        for (i,value) in values.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
    }

    private func fixture() throws -> (UIKitGuest,Int,Int,Int) {
        // Save the context (x1) in each block's capture area. The first block
        // fills a rect. The second reads currentImage and saves it at +40.
        let code:[UInt32] = [
            0xf9001001,0xa9bf7bf3,0xaa0103e0,0x9400000b,0xa8c17bf3,0xd65f03c0,
            0xf9001001,0xa9bf7bf3,0xaa0003f3,0xaa0103e0,0x94000005,0xf9001660,0xa8c17bf3,0xd65f03c0
        ]
        var bytes = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { bytes.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,code.count*4))
        g.image.imports[4096+56] = "_objc_msgSend$fillRect:"
        g.image.imports[4096+60] = "_objc_msgSend$currentImage"
        g.image.imports[4096+64] = "_UIGraphicsBeginImageContext"
        let draw = try g.cpu.reserve(48), finish = try g.cpu.reserve(48)
        try g.cpu.write(draw+16,4096,8)
        try g.cpu.write(finish+16,4096+24,8)
        let renderer = try g.make("UIGraphicsImageRenderer")
        g.cpu.x[0] = renderer
        floats(g,[2,1])
        try g.dispatch("_objc_msgSend$initWithSize:")
        return (g,renderer,draw,finish)
    }

    func testCompletionReadsDrawnImageFromSameContext() throws {
        let (g,renderer,draw,finish) = try fixture()
        let error = try g.cpu.reserve(8)
        try g.cpu.write(error,123,8)
        g.cpu.x[0] = renderer
        g.cpu.x[2] = draw
        g.cpu.x[3] = finish
        g.cpu.x[4] = error
        floats(g,[0,0,1,1])
        try g.dispatch(actions)
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertEqual(try g.cpu.read(error,8),0)
        let context = try g.cpu.read(draw+32,8)
        XCTAssertNotEqual(context,0)
        XCTAssertEqual(try g.cpu.read(finish+32,8),context)
        XCTAssertTrue(g.artwork.active.isEmpty)
        XCTAssertEqual(g.pictures.count,1)
        let image = try g.cpu.read(finish+40,8)
        let picture = try XCTUnwrap(g.pictures[image])
        let raster = try XCTUnwrap(GuestRaster(png:picture.bytes))
        XCTAssertEqual(raster.width,6)
        XCTAssertEqual(raster.height,3)
        XCTAssertEqual(raster.pixels[3],255)
        XCTAssertEqual(raster.pixels.last,0)
        g.cpu.x[0] = context
        XCTAssertThrowsError(try g.dispatch("_objc_msgSend$currentImage"))
    }

    func testMissingCompletionDoesNotAllocateImageAndNestedFailureRestoresOuterContext() throws {
        let (g,renderer,draw,finish) = try fixture()
        floats(g,[1,1])
        try g.dispatch("_UIGraphicsBeginImageContext")
        let outer = try XCTUnwrap(g.artwork.active.last)
        g.cpu.x[0] = renderer
        g.cpu.x[2] = draw
        g.cpu.x[3] = 0
        g.cpu.x[4] = 0
        floats(g,[0,0,1,1])
        try g.dispatch(actions)
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(g.artwork.active.last === outer)
        XCTAssertTrue(g.pictures.isEmpty)
        // Leave an extra legacy context open during completion.
        try g.cpu.write(finish+16,4096+64,8)
        g.cpu.x[0] = renderer
        g.cpu.x[3] = finish
        floats(g,[1,1,1,1])
        XCTAssertThrowsError(try g.dispatch(actions))
        XCTAssertEqual(g.artwork.active.count,1)
        XCTAssertTrue(g.artwork.active.last === outer)
        try g.dispatch("_UIGraphicsEndImageContext")
    }

    func testImageRendererFormatCapturesSourceScaleIndependently() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let raster = try XCTUnwrap(GuestRaster(width:2,height:2))
        let image = try g.registerPicture(raster,scale:2)
        g.cpu.x[0] = image
        try g.dispatch("_objc_msgSend$imageRendererFormat")
        let first = g.cpu.x[0]
        XCTAssertEqual(g.artwork.formats[first]?.scale,2)
        XCTAssertEqual(g.artwork.formats[first]?.opaque,false)
        floats(g,[1])
        try g.dispatch("_objc_msgSend$setScale:")
        g.cpu.x[0] = image
        try g.dispatch("_objc_msgSend$imageRendererFormat")
        XCTAssertNotEqual(first,g.cpu.x[0])
        XCTAssertEqual(g.artwork.formats[g.cpu.x[0]]?.scale,2)
    }

    func testFillComponentsFollowSavedColorSpace() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        floats(g,[2,1])
        try g.dispatch("_UIGraphicsBeginImageContext")
        let canvas = try XCTUnwrap(g.artwork.active.last)
        let p = try cpu.reserve(32)
        func call(_ name:String,_ value:Int = 0) throws {
            cpu.x[0] = canvas.context
            cpu.x[1] = value
            try g.dispatch("_CGContext"+name)
        }
        for (i,value) in [0.5,0.25,1.0,1.0].enumerated() {
            try cpu.write(p+i*8,Int(truncatingIfNeeded:value.bitPattern),8)
        }
        try g.dispatch("_CGColorSpaceCreateDeviceRGB")
        try call("SetFillColorSpace",cpu.x[0])
        try call("SetFillColor",p)
        XCTAssertEqual(canvas.state.fill,[128,64,255,255])
        try call("SaveGState")
        try g.dispatch("_CGColorSpaceCreateDeviceGray")
        try call("SetFillColorSpace",cpu.x[0])
        XCTAssertEqual(canvas.state.fill,[0,0,0,255])
        try call("SetFillColor",p)
        XCTAssertEqual(canvas.state.fill,[128,128,128,64])
        try call("RestoreGState")
        try call("SetFillColor",p)
        floats(g,[0,0,2,1])
        try call("FillRect")
        XCTAssertEqual(canvas.image.pixels,[128,64,255,255,128,64,255,255])
        try cpu.write(p+24,Int(truncatingIfNeeded:Double.nan.bitPattern),8)
        XCTAssertThrowsError(try call("SetFillColor",p))
        XCTAssertThrowsError(try call("SetFillColorSpace",0))
        XCTAssertThrowsError(try call("SetFillColor",0))
        try g.dispatch("_UIGraphicsEndImageContext")
    }

    func testClipBoundingBoxUsesCurrentTransformAndPixelScale() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        floats(g,[12,8,2])
        g.cpu.x[0] = 0
        try g.dispatch("_UIGraphicsBeginImageContextWithOptions")
        try g.dispatch("_UIGraphicsGetCurrentContext")
        func bounds() throws -> [Double] {
            try g.dispatch("_CGContextGetClipBoundingBox")
            return (0..<4).map { Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[$0])) }
        }
        XCTAssertEqual(try bounds(),[0,0,12,8])
        floats(g,[1.5,2,5,3])
        try g.dispatch("_CGContextClipToRect")
        XCTAssertEqual(try bounds(),[1.5,2,5,3])
        try g.dispatch("_CGContextSaveGState")
        floats(g,[0.5,8])
        try g.dispatch("_CGContextTranslateCTM")
        floats(g,[2,-1])
        try g.dispatch("_CGContextScaleCTM")
        XCTAssertEqual(try bounds(),[0.5,3,2.5,3])
        floats(g,[8,8,2,2])
        try g.dispatch("_CGContextClipToRect")
        XCTAssertEqual(try bounds(),[0,0,0,0])
        try g.dispatch("_CGContextRestoreGState")
        XCTAssertEqual(try bounds(),[1.5,2,5,3])
        try g.dispatch("_UIGraphicsEndImageContext")
    }

    func testRectClipIntersectsPreviousClipAndRestoresState() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        floats(g,[5,1])
        try g.dispatch("_UIGraphicsBeginImageContext")
        try g.dispatch("_UIGraphicsGetCurrentContext")
        let canvas = try XCTUnwrap(g.artwork.active.last)
        floats(g,[1,0,3,1])
        try g.dispatch("_CGContextClipToRect")
        try g.dispatch("_CGContextSaveGState")
        floats(g,[2,0])
        try g.dispatch("_CGContextTranslateCTM")
        floats(g,[0,0,3,1])
        try g.dispatch("_CGContextClipToRect")
        floats(g,[-2,0,5,1])
        try g.dispatch("_CGContextFillRect")
        XCTAssertEqual((0..<5).map { canvas.image.pixels[$0*4+3] },[0,0,255,255,0])
        try g.dispatch("_CGContextRestoreGState")
        XCTAssertEqual(canvas.state.mask,[0,255,255,255,0])
        try g.dispatch("_UIGraphicsEndImageContext")
    }
}
