import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestRasterTests:XCTestCase {
    func testInterpolationQualitiesAndTransparentEdges() throws {
        var source = try XCTUnwrap(GuestRaster(width:2,height:1))
        source.pixels = [255,0,0,255, 0,255,255,0]
        for quality in 0...4 {
            var target = try XCTUnwrap(GuestRaster(width:4,height:1))
            target.draw(source,rect:[0,0,4,1],alpha:1,interpolation:quality)
            if quality < 2 {
                XCTAssertEqual(target.pixels,[255,0,0,255, 255,0,0,255, 0,0,0,0, 0,0,0,0])
            } else {
                // Fully transparent cyan must not tint partially visible red.
                XCTAssertEqual(target.pixels,[255,0,0,255, 255,0,0,191, 255,0,0,64, 0,0,0,0])
            }
        }
        var clipped = try XCTUnwrap(GuestRaster(width:2,height:1))
        clipped.draw(source,rect:[-1,0,4,1],alpha:0.5,blend:17,flipX:true,mask:[128,255],interpolation:3)
        XCTAssertEqual(clipped.pixels,[255,0,0,16, 255,0,0,96])
    }

    func testBilinearDownsamplingAndUnscaledCopy() throws {
        var source = try XCTUnwrap(GuestRaster(width:2,height:2))
        source.pixels = [255,0,0,255, 0,255,0,128, 0,0,255,0, 255,255,255,127]
        var small = try XCTUnwrap(GuestRaster(width:1,height:1))
        small.draw(source,rect:[0,0,1,1],alpha:1,interpolation:4)
        XCTAssertEqual(small.pixels,[191,128,64,128])

        var nearest = try XCTUnwrap(GuestRaster(width:2,height:2))
        var high = nearest
        let rect:[Double] = [0.25,0.25,2,2]
        nearest.draw(source,rect:rect,alpha:1,flipY:true)
        high.draw(source,rect:rect,alpha:1,flipY:true,interpolation:3)
        XCTAssertEqual(high.pixels,nearest.pixels)
    }

    func testStraightAlphaAndTransparentDestination() throws {
        var target = try XCTUnwrap(GuestRaster(width:2,height:1))
        target.pixels = [0,0,255,128, 255,255,255,0]
        var source = try XCTUnwrap(GuestRaster(width:1,height:1))
        source.pixels = [255,0,0,128]
        target.draw(source,rect:[0,0,2,1],alpha:0.5)
        XCTAssertEqual(target.pixels,[102,0,153,160, 255,0,0,64])
        source.pixels = [1,2,3,0]
        target.draw(source,rect:[0,0,2,1],alpha:1)
        XCTAssertEqual(target.pixels,[102,0,153,160, 255,0,0,64])
    }

    func testClippingKeepsSourceCoordinatesAndRowOrder() throws {
        var source = try XCTUnwrap(GuestRaster(width:2,height:2))
        source.pixels = [10,0,0,255, 20,0,0,255, 30,0,0,255, 40,0,0,255]
        var target = try XCTUnwrap(GuestRaster(width:3,height:2))
        target.draw(source,rect:[-2,0,4,2],alpha:2)
        XCTAssertEqual(target.pixels,[20,0,0,255, 20,0,0,255, 0,0,0,0,
                                      40,0,0,255, 40,0,0,255, 0,0,0,0])
        let previous = target.pixels
        let rects:[[Double]] = [[],[0,1,2],[0,0,-1,2],[0,0,1,0],[0,.infinity,1,1],
                                [.nan,0,1,1],[.greatestFiniteMagnitude,0,.greatestFiniteMagnitude,2]]
        for rect in rects { target.draw(source,rect:rect,alpha:1) }
        let alphas:[Double] = [0,-1,.nan,.infinity]
        for alpha in alphas { target.draw(source,rect:[0,0,2,2],alpha:alpha) }
        XCTAssertEqual(target.pixels,previous)
    }

    func testPNGReencodesExactRGBAIncludingInvisibleColors() throws {
        var image = try XCTUnwrap(GuestRaster(width:3,height:2))
        image.pixels = [1,2,3,0, 11,12,13,1, 21,22,23,255,
                        0,0,0,128, 255,255,255,253, 91,92,93,94]
        let encoded = try XCTUnwrap(image.png())
        XCTAssertEqual(Array(encoded.prefix(8)),[137,80,78,71,13,10,26,10])
        XCTAssertEqual(Array(encoded[24..<29]),[8,6,0,0,0])
        // Data slices may have a nonzero startIndex.
        let prefixed = Data([0,1,2]) + encoded
        let decoded = try XCTUnwrap(GuestRaster(png:prefixed.dropFirst(3)))
        XCTAssertEqual(decoded.width,3)
        XCTAssertEqual(decoded.height,2)
        XCTAssertEqual(decoded.pixels,image.pixels)
        var corrupt = encoded
        corrupt[42] ^= 1
        XCTAssertNil(GuestRaster(png:corrupt))
        XCTAssertNil(GuestRaster(png:encoded.dropLast()))
        XCTAssertNil(GuestRaster(png:encoded+Data([0])))
    }

    func testRGBAllFiltersSplitIDATAndTransparency() throws {
        // Independent 2x5 fixture with stored DEFLATE, filters 0...4 on
        // successive rows, and a single transparent RGB key (0,255,99).
        let encoded = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAAFCAIAAADg0arLAAAABnRSTlMAAAD/AGMEhQOeAAAABUlEQVR4AQEjAIL5iPQAAAApSURBVNz/AP8AARcqyAEA/2MAAfUC6lKqCwoAA5Le/7/BnAQDIi2beUzT0gyk1M3Z0AAAAABJRU5ErkJggg=="
        let png = try XCTUnwrap(Data(base64Encoded:encoded))
        let image = try XCTUnwrap(GuestRaster(png:png))
        XCTAssertEqual(image.width,2)
        XCTAssertEqual(image.height,5)
        XCTAssertEqual(image.pixels,[255,0,1,255, 23,42,200,255,
                                     0,255,99,0, 0,0,88,255,
                                     234,81,13,255, 11,10,88,255,
                                     7,6,5,255, 200,201,202,255,
                                     10,40,50,255, 99,66,22,255])
    }

    func testRejectUnsupportedOrInconsistentPNGsWithValidChunkChecksums() throws {
        let fixtures = [
            // Oversized IHDR, unsupported row filter, short and long scanlines.
            "iVBORw0KGgoAAAANSUhEUv////8AAAABCAYAAAAAXBbKAAAAEElEQVR4AQEFAPr/AP8AAP8FAAH/+lyI0QAAAABJRU5ErkJggg==",
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEElEQVR4AQEFAPr/Bf8AAP8FGQIEon4tNgAAAABJRU5ErkJggg==",
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC",
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEUlEQVR4AQEGAPn/AP8AAP8ABv8B/90/C6QAAAAASUVORK5CYII=",
            // Extra compressed-stream bytes, CgBI, interlacing.
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEUlEQVR4AQEFAPr/AP8AAP8FAAH//w4uvsoAAAAASUVORK5CYII=",
            "iVBORw0KGgoAAAAEQ2dCSVAAIAIr1bN/AAAADUlIRFIAAAABAAAAAQgGAAAAHxXEiQAAABBJREFUeAEBBQD6/wD/AAD/BQAB//pciNEAAAAASUVORK5CYII=",
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAFoEvQfAAAAEElEQVR4AQEFAPr/AP8AAP8FAAH/+lyI0QAAAABJRU5ErkJggg=="
        ]
        for (index,fixture) in fixtures.enumerated() {
            let data = try XCTUnwrap(Data(base64Encoded:fixture))
            XCTAssertNil(GuestRaster(png:data),"fixture \(index)")
        }
    }

    func testBoundsAndMalformedPixelArray() throws {
        XCTAssertNil(GuestRaster(width:0,height:1))
        XCTAssertNil(GuestRaster(width:1,height:-1))
        XCTAssertNil(GuestRaster(width:Int.max,height:Int.max))
        XCTAssertNil(GuestRaster(width:4097,height:1))
        XCTAssertNil(GuestRaster(width:4096,height:1025))
        var malformed = try XCTUnwrap(GuestRaster(width:1,height:1))
        malformed.pixels.removeLast()
        XCTAssertNil(malformed.png())
        var target = try XCTUnwrap(GuestRaster(width:1,height:1))
        target.draw(malformed,rect:[0,0,1,1],alpha:1)
        XCTAssertEqual(target.pixels,[0,0,0,0])
    }
}
