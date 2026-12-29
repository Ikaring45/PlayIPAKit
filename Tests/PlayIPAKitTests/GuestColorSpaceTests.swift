import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestColorSpaceTests:XCTestCase {
    private func call(_ g:UIKitGuest,_ name:String,_ id:Int = 0,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[1] = arg
        try g.dispatch("_CGColor"+name)
        return g.cpu.x[0]
    }

    func testAbsentLayerColorsCompareWithoutCreatingAColor() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let color = try g.make("CGColor")
        g.collection.rgba[color] = [0,0,0,0]
        XCTAssertEqual(try call(g,"EqualToColor",0,0),1)
        XCTAssertEqual(try call(g,"EqualToColor",0,color),0)
        XCTAssertEqual(try call(g,"EqualToColor",color,0),0)
        XCTAssertEqual(try call(g,"EqualToColor",color,color),1)
        XCTAssertThrowsError(try call(g,"GetComponents",0))
        let layer = try g.make("CALayer")
        XCTAssertTrue(try g.layerCall("backgroundColor",layer,"CALayer",0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("colorWithCGColor:",0,"UIColor",g.cpu.x[0]))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertThrowsError(try g.foundation("colorWithCGColor:",0,"UIColor",layer))
    }

    func testDeviceSpacesRoundTripGuestComponentsAndAlphaCopies() throws {
        for gray in [false,true] {
            let g = try UIKitGuest(MachImage(Data(count:32)))
            let space = try call(g,gray ? "SpaceCreateDeviceGray" : "SpaceCreateDeviceRGB")
            XCTAssertEqual(try call(g,"SpaceGetModel",space),gray ? 0 : 1)
            XCTAssertEqual(try call(g,"SpaceGetNumberOfComponents",space),gray ? 1 : 3)
            XCTAssertEqual(try call(g,"SpaceRetain",space),space)
            let values = gray ? [0.25,0.5] : [0.25,0.75,1,0.5]
            let buffer = try g.cpu.reserve(values.count*8)
            for (i,value) in values.enumerated() {
                try g.cpu.write(buffer+8*i,Int(truncatingIfNeeded:value.bitPattern),8)
            }
            let color = try call(g,"Create",space,buffer)
            _ = try call(g,"SpaceRelease",space)
            try g.cpu.write(buffer,0,8)
            XCTAssertEqual(g.collection.rgba[color],gray ? [0.25,0.25,0.25,0.5] : values)
            XCTAssertEqual(try call(g,"GetColorSpace",color),space)
            XCTAssertEqual(try call(g,"GetNumberOfComponents",color),values.count)
            let components = try call(g,"GetComponents",color)
            XCTAssertEqual(try call(g,"GetComponents",color),components)
            for (i,value) in values.enumerated() {
                XCTAssertEqual(try g.cpu.read(components+8*i,8),Int(truncatingIfNeeded:value.bitPattern))
            }
            g.cpu.fp[0] = Int(truncatingIfNeeded:Double(0.125).bitPattern)
            let copy = try call(g,"CreateCopyWithAlpha",color)
            XCTAssertEqual(try call(g,"GetColorSpace",copy),space)
            XCTAssertEqual(g.collection.rgba[copy]?.last,0.125)
            XCTAssertEqual(g.collection.rgba[color]?.last,0.5)
            XCTAssertEqual(try call(g,"EqualToColor",color,copy),0)
            XCTAssertEqual(try call(g,"EqualToColor",color,call(g,"CreateCopy",color)),1)
        }
    }

    func testRejectsMalformedColorsAndUnrelatedObjects() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let space = try call(g,"SpaceCreateDeviceRGB")
        let components = try g.cpu.reserve(32)
        try g.cpu.write(components,Int(truncatingIfNeeded:Double.nan.bitPattern),8)
        XCTAssertThrowsError(try call(g,"Create",space,components))
        XCTAssertThrowsError(try call(g,"Create",space,0))
        XCTAssertThrowsError(try call(g,"SpaceGetModel",g.make("UIColor")))
        XCTAssertThrowsError(try call(g,"GetComponents",space))
    }
}
