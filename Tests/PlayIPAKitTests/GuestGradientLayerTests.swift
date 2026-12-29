import XCTest
import Foundation
@testable import PlayIPAKit

final class GuestGradientLayerTests:XCTestCase {
    func testGradientLayerRetainsCoordinatesAndCopiesStops() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cls = 8192
        g.image.imports[cls] = "_OBJC_CLASS_$_CAGradientLayer"
        g.cpu.x[0] = cls
        try g.dispatch("_objc_msgSend$layer")
        let gradient = g.cpu.x[0]
        XCTAssertEqual(g.type(gradient),"CAGradientLayer")
        func send(_ message:String,_ arg:Int = 0) throws {
            XCTAssertTrue(try g.foundation(message,gradient,"CAGradientLayer",arg))
        }
        try send("endPoint")
        XCTAssertEqual(g.cpu.fp[0],Int(0.5.bitPattern))
        XCTAssertEqual(g.cpu.fp[1],Int(1.0.bitPattern))
        g.cpu.fp[0] = Int(0.25.bitPattern)
        g.cpu.fp[1] = Int(0.75.bitPattern)
        try send("setStartPoint:")
        try send("endPoint")
        try send("startPoint")
        XCTAssertEqual(g.cpu.fp[0],Int(0.25.bitPattern))
        XCTAssertEqual(g.cpu.fp[1],Int(0.75.bitPattern))
        let colors = try g.make("NSMutableArray"), red = try g.make("CGColor"), blue = try g.make("CGColor")
        g.collection.arrays[colors] = [red,blue]
        try send("setColors:",colors)
        g.collection.arrays[colors] = []
        try send("colors")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[red,blue])
        XCTAssertThrowsError(try g.foundation("setLocations:",gradient,"CAGradientLayer",g.cpu.x[0]))
        try send("setColors:")
        try send("colors")
        XCTAssertEqual(g.cpu.x[0],0)
        try send("setHidden:",1)
        try send("isHidden")
        XCTAssertEqual(g.cpu.x[0],1)
    }

    func testImageDirectionFlagDoesNotMutateOriginal() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let image = try g.make("UIImage")
        g.attributes[image] = ["renderingMode":2]
        XCTAssertTrue(try g.pictureCall("imageFlippedForRightToLeftLayoutDirection",image,"UIImage",0))
        let flipped = g.cpu.x[0]
        XCTAssertNotEqual(flipped,image)
        XCTAssertEqual(g.attributes[flipped]?["renderingMode"],2)
        for (id,expected) in [(image,0),(flipped,1)] {
            XCTAssertTrue(try g.pictureCall("flipsForRightToLeftLayoutDirection",id,"UIImage",0))
            XCTAssertEqual(g.cpu.x[0],expected)
        }
    }
}
