import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestGraphicsTests:XCTestCase {
    private func example(_ instruction:UInt32 = 0xd65f03c0) throws -> (UIKitGuest,Int) {
        var code = Data(count:32)
        withUnsafeBytes(of:instruction.littleEndian) { code.append(contentsOf:$0) }
        let guest = try UIKitGuest(MachImage(code))
        guest.image.segments.append((4096,32,4))
        let block = try guest.cpu.reserve(32)
        try guest.cpu.write(block+16,4096,8)
        return (guest,block)
    }

    private func makeRenderer(_ g:UIKitGuest,size:[Double],format:Int) throws -> Int {
        let ref = try g.make("UIGraphicsImageRenderer")
        for (i,v) in size.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
        g.cpu.x[0] = ref
        g.cpu.x[2] = format
        try g.dispatch("_objc_msgSend$initWithSize:format:")
        return g.cpu.x[0]
    }

    func testScaleAndOpaqueSettingsAreCapturedAtInit() throws {
        let (g,block) = try example()
        let kind = "UIGraphicsImageRendererFormat"
        XCTAssertTrue(try g.foundation("defaultFormat",0,kind,0))
        let format = g.cpu.x[0]
        g.cpu.fp[0] = Int(2.0.bitPattern)
        XCTAssertTrue(try g.foundation("setScale:",format,kind,0))
        XCTAssertTrue(try g.foundation("setOpaque:",format,kind,1))
        let ref = try makeRenderer(g,size:[2,1],format:format)
        g.cpu.fp[0] = Int(3.0.bitPattern)
        XCTAssertTrue(try g.foundation("setScale:",format,kind,0))
        XCTAssertTrue(try g.foundation("setOpaque:",format,kind,0))
        for _ in 0..<2 {
            g.cpu.x[0] = ref
            g.cpu.x[2] = block
            try g.dispatch("_objc_msgSend$imageWithActions:")
            let picture = try XCTUnwrap(g.pictures[g.cpu.x[0]])
            XCTAssertEqual(picture.scale,2)
            let pixels = try XCTUnwrap(GuestRaster(png:picture.bytes))
            XCTAssertEqual(pixels.width,4)
            XCTAssertEqual(pixels.height,2)
            XCTAssertEqual(pixels.pixels,Array(repeating:[UInt8(0),0,0,255],count:8).flatMap{$0})
            try g.dispatch("_UIGraphicsGetCurrentContext")
            XCTAssertEqual(g.cpu.x[0],0)
        }
    }

    func testBadSizeAndActionCannotProduceAnImage() throws {
        let (g,block) = try example(0)
        for value in [0,-1,Double.infinity,Double.nan,Double.greatestFiniteMagnitude,5000] {
            XCTAssertThrowsError(try makeRenderer(g,size:[value,3],format:0))
        }
        XCTAssertThrowsError(try makeRenderer(g,size:[1000,1000],format:0))
        let ref = try makeRenderer(g,size:[1,1],format:0)
        g.cpu.x[0] = ref
        g.cpu.x[2] = block
        XCTAssertThrowsError(try g.dispatch("_objc_msgSend$imageWithActions:"))
        XCTAssertTrue(g.pictures.isEmpty)
        XCTAssertTrue(g.artwork.active.isEmpty)
        XCTAssertEqual(g.cpu.x[0],ref)
    }

    func testUIKitCTMIndirectResultTracksScaleTranslationAndRestore() throws {
        let (g,_) = try example()
        let cpu = g.cpu, result = try g.cpu.reserve(64)+8
        cpu.x[0] = 0
        cpu.fp[0] = Int(9.0.bitPattern)
        cpu.fp[1] = Int(7.0.bitPattern)
        cpu.fp[2] = Int(2.0.bitPattern)
        try g.dispatch("_UIGraphicsBeginImageContextWithOptions")
        try g.dispatch("_UIGraphicsGetCurrentContext")
        let context = cpu.x[0]
        func call(_ symbol:String) throws {
            cpu.x[0] = context
            try g.dispatch(symbol)
        }
        func matrix() throws -> [Double] {
            // ARM64 returns the six CGFloat values in the buffer passed in x8.
            for i in -1...6 { try cpu.write(result+i*8,0x5a5a,8) }
            cpu.x[8] = result
            try call("_CGContextGetCTM")
            XCTAssertEqual(try cpu.read(result-8,8),0x5a5a)
            XCTAssertEqual(try cpu.read(result+48,8),0x5a5a)
            return try (0..<6).map { i in
                Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(result+i*8,8)))
            }
        }
        let initial:[Double] = [2,0,0,-2,0,14]
        XCTAssertEqual(try matrix(),initial)
        try call("_CGContextSaveGState")
        cpu.fp[0] = Int(1.5.bitPattern)
        cpu.fp[1] = Int(0.5.bitPattern)
        try call("_CGContextScaleCTM")
        XCTAssertEqual(try matrix(),[3,0,0,-1,0,14])
        cpu.fp[0] = Int(truncatingIfNeeded:(-2.0).bitPattern)
        cpu.fp[1] = Int(3.0.bitPattern)
        try call("_CGContextTranslateCTM")
        XCTAssertEqual(try matrix(),[3,0,0,-1,-6,11])
        try call("_CGContextRestoreGState")
        XCTAssertEqual(try matrix(),initial)
        try g.dispatch("_UIGraphicsEndImageContext")
    }

    func testContextNestingAndMasking() throws {
        let (g,_) = try example()
        func start() throws -> Int {
            g.cpu.fp[0] = Int(2.0.bitPattern)
            g.cpu.fp[1] = Int(1.0.bitPattern)
            g.cpu.fp[2] = Int(1.0.bitPattern)
            g.cpu.x[0] = 0
            try g.dispatch("_UIGraphicsBeginImageContextWithOptions")
            try g.dispatch("_UIGraphicsGetCurrentContext")
            return g.cpu.x[0]
        }
        let outer = try start()
        let inner = try start()
        XCTAssertTrue(inner != outer)
        try g.dispatch("_UIGraphicsEndImageContext")
        try g.dispatch("_UIGraphicsGetCurrentContext")
        XCTAssertEqual(g.cpu.x[0],outer)
        let red = try g.make("redColor")
        XCTAssertTrue(try g.foundation("setFill",red,"redColor",0))
        let blue = try g.make("blueColor")
        XCTAssertTrue(try g.foundation("setStroke",blue,"blueColor",0))
        let canvas = try XCTUnwrap(g.artwork.active.last)
        XCTAssertEqual(canvas.state.fill,[255,0,0,255])
        XCTAssertEqual(canvas.state.stroke,[0,0,255,255])
        g.cpu.x[0] = outer
        try g.dispatch("_CGContextSaveGState")
        XCTAssertTrue(try g.foundation("set",red,"redColor",0))
        XCTAssertEqual(canvas.state.stroke,canvas.state.fill)
        g.cpu.x[0] = outer
        try g.dispatch("_CGContextRestoreGState")
        XCTAssertEqual(canvas.state.stroke,[0,0,255,255])
        g.cpu.fp[0] = 0
        g.cpu.fp[1] = 0
        g.cpu.fp[2] = Int(2.0.bitPattern)
        g.cpu.fp[3] = Int(1.0.bitPattern)
        try g.dispatch("_UIRectFill")
        var source = try XCTUnwrap(GuestRaster(width:2,height:1))
        source.pixels = [0,0,0,128, 0,0,0,0]
        let mask = try g.registerPicture(source,scale:1)
        g.cpu.fp[4] = Int(0.5.bitPattern)
        XCTAssertTrue(try g.foundation("drawInRect:blendMode:alpha:",mask,"UIImage",22))
        try g.dispatch("_UIGraphicsGetImageFromCurrentImageContext")
        let output = try XCTUnwrap(g.pictures[g.cpu.x[0]])
        XCTAssertEqual(GuestRaster(png:output.bytes)?.pixels,[255,0,0,64, 0,0,0,0])
        try g.dispatch("_UIGraphicsEndImageContext")
        XCTAssertThrowsError(try g.dispatch("_UIGraphicsEndImageContext"))
    }

    func testClipAndCoverageForFlippedMask() throws {
        var mask = try XCTUnwrap(GuestRaster(width:1,height:2))
        mask.pixels = [255,0,0,0, 255,0,0,255]
        var coverage = try XCTUnwrap(GuestRaster(width:1,height:2))
        coverage.draw(mask,rect:[0,0,1,2],alpha:1,flipY:true)
        XCTAssertEqual(coverage.pixels,[255,0,0,255, 0,0,0,0])
        var canvas = try XCTUnwrap(GuestRaster(width:1,height:2))
        canvas.draw(mask,rect:[0.5,0,1,2],alpha:1,flipY:true,mask:[128,0],antialias:true)
        XCTAssertEqual(canvas.pixels,[255,0,0,64, 0,0,0,0])
    }

    func testAnimatedImageFreezesFrameListAndLoops() throws {
        let (g,_) = try example()
        let images = try g.make("NSMutableArray")
        var refs = [Int]()
        for value:UInt8 in [10,20,30] {
            var raster = try XCTUnwrap(GuestRaster(width:1,height:1))
            raster.pixels = [0,0,0,value]
            refs.append(try g.registerPicture(raster,scale:1))
        }
        g.collection.arrays[images] = refs
        g.cpu.fp[0] = Int(0.75.bitPattern)
        XCTAssertTrue(try g.foundation("animatedImageWithImages:duration:",0,"UIImage",images))
        let ref = g.cpu.x[0]
        g.collection.arrays[images] = []
        let animated = try XCTUnwrap(g.pictures[ref])
        XCTAssertEqual(animated.frames.count,3)
        XCTAssertEqual(animated.frameIndex(elapsed:0.249),0)
        XCTAssertEqual(animated.frameIndex(elapsed:0.25),1)
        XCTAssertEqual(animated.frameIndex(elapsed:0.5),2)
        XCTAssertEqual(animated.frameIndex(elapsed:0.75),0)
        XCTAssertEqual(animated.frameIndex(elapsed:1.25),2)
        XCTAssertTrue(try g.foundation("images",ref,"UIImage",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],refs)
        XCTAssertTrue(try g.foundation("animatedImageWithImages:duration:",0,"UIImage",images))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testTintPreservesCoverageAndOriginal() throws {
        let (g,_) = try example()
        var source = try XCTUnwrap(GuestRaster(width:1,height:1))
        source.pixels = [0,0,0,128]
        let ref = try g.registerPicture(source,scale:1)
        let color = try g.make("UIColor")
        g.collection.rgba[color] = [1,0.5,0,0.5]
        XCTAssertTrue(try g.foundation("imageWithTintColor:",ref,"UIImage",color))
        let result = try XCTUnwrap(g.pictures[g.cpu.x[0]])
        XCTAssertEqual(GuestRaster(png:result.bytes)?.pixels,[255,128,0,64])
        XCTAssertEqual(g.pictures[ref]?.bytes,source.png())
    }
}
