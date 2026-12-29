import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAffineTests: XCTestCase {
    private func bits(_ value:Double) -> Int { Int(truncatingIfNeeded:value.bitPattern) }
    private func number(_ value:Int) -> Double { Double(bitPattern:UInt64(truncatingIfNeeded:value)) }
    private func read(_ g:UIKitGuest,_ address:Int) throws -> [Double] {
        try (0..<6).map { number(try g.cpu.read(address+8*$0,8)) }
    }

    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ out:Int,_ first:Int = 0,_ second:Int = 0,
                      fp:[Double] = []) throws -> Int {
        g.cpu.x[0] = first
        g.cpu.x[1] = second
        g.cpu.x[8] = out
        for i in fp.indices {
            g.cpu.fp[i] = bits(fp[i])
            g.cpu.fpHigh[i] = -1
        }
        try g.dispatch("_CGAffineTransform"+name)
        return g.cpu.x[0]
    }

    private func apply(_ g:UIKitGuest,_ name:String,_ t:Int,_ values:[Double]) throws -> [Double] {
        g.cpu.x[0] = t
        g.cpu.x[8] = Int.max
        for i in values.indices {
            g.cpu.fp[i] = bits(values[i])
            g.cpu.fpHigh[i] = -1
        }
        try g.dispatch("_CG"+name+"ApplyAffineTransform")
        XCTAssertEqual(Array(g.cpu.fpHigh.prefix(values.count)),[Int](repeating:0,count:values.count))
        return g.cpu.fp.prefix(values.count).map(number)
    }

    func testIndirectComposeAndInPlaceInverse() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = g.cpu.x[31]-128, b = try g.cpu.reserve(48), c = try g.cpu.reserve(48)
        try g.cpu.write(a-8,101,8)
        try g.cpu.write(a+48,102,8)
        try call(g,"MakeTranslation",a,fp:[5,-3])
        try call(g,"MakeScale",b,fp:[2,4])
        XCTAssertEqual(try read(g,a),[1,0,0,1,5,-3])
        XCTAssertEqual(try g.cpu.read(a-8,8),101)
        XCTAssertEqual(try g.cpu.read(a+48,8),102)
        try call(g,"Concat",c,a,b)
        XCTAssertEqual(try read(g,c),[2,0,0,4,10,-12])
        try call(g,"Translate",b,b,fp:[5,-3])
        XCTAssertEqual(try call(g,"EqualToTransform",0,b,c),1)
        try call(g,"Scale",a,a,fp:[2,4])
        XCTAssertEqual(try read(g,a),[2,0,0,4,5,-3])
        XCTAssertEqual(try call(g,"EqualToTransform",0,a,c),0)
        try call(g,"Invert",c,c)
        XCTAssertEqual(try read(g,c),[0.5,0,0,0.25,-5,3])
        try call(g,"Concat",c,b,c)
        XCTAssertEqual(try call(g,"IsIdentity",0,c),1)
        try call(g,"MakeScale",a,fp:[0,2])
        try call(g,"Invert",c,a)
        XCTAssertEqual(try read(g,c),try read(g,a))
    }

    func testRotationPointSizeAndRectangleUseFloatingPointRegisters() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let t = try g.cpu.reserve(48)
        try call(g,"MakeRotation",t,fp:[Double.pi/2])
        let p = try apply(g,"Point",t,[2,3])
        XCTAssertEqual(p[0],-3,accuracy:1e-12)
        XCTAssertEqual(p[1],2,accuracy:1e-12)
        try call(g,"MakeTranslation",t,fp:[8,-2])
        try call(g,"Rotate",t,t,fp:[Double.pi/2])
        let rotated = try apply(g,"Point",t,[2,3])
        XCTAssertEqual(rotated[0],5,accuracy:1e-12)
        XCTAssertEqual(rotated[1],0,accuracy:1e-12)
        try call(g,"Make",t,fp:[1,2,-3,4,10,20])
        XCTAssertEqual(try apply(g,"Point",t,[2,3]),[3,36])
        XCTAssertEqual(try apply(g,"Size",t,[2,3]),[-7,16])
        XCTAssertEqual(try apply(g,"Rect",t,[1,2,3,4]),[-7,30,15,22])
        XCTAssertEqual(try apply(g,"Rect",t,[4,6,-3,-4]),[-7,30,15,22])
    }

    func testRejectsInvalidInputsAndPreservesOutputs() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let t = try g.cpu.reserve(48)
        try call(g,"MakeTranslation",t,fp:[1,2])
        let original = try read(g,t)
        XCTAssertThrowsError(try call(g,"MakeScale",0,fp:[1,1]))
        XCTAssertThrowsError(try call(g,"MakeScale",Int.max,fp:[1,1]))
        XCTAssertThrowsError(try call(g,"MakeRotation",t,fp:[.nan]))
        XCTAssertThrowsError(try call(g,"Translate",t,0,fp:[1,1]))
        XCTAssertThrowsError(try call(g,"Concat",t,t,Int.max))
        XCTAssertThrowsError(try call(g,"MakeTranslation",t+8,fp:[5,6]))
        XCTAssertThrowsError(try apply(g,"Rect",t,[1,.infinity,3,4]))
        XCTAssertEqual(try read(g,t),original)
        try g.cpu.write(t,bits(.infinity),8)
        XCTAssertThrowsError(try call(g,"IsIdentity",0,t))
        try call(g,"MakeScale",t,fp:[2,1])
        XCTAssertThrowsError(try call(g,"Scale",t,t,fp:[.greatestFiniteMagnitude,1]))
        XCTAssertEqual(try read(g,t),[2,0,0,1,0,0])
        let pages = try g.cpu.mapAnonymous(32768,3)
        let out = pages+16384-16
        try g.cpu.write(out,73,8)
        XCTAssertTrue(g.cpu.changeAnonymousPages(pages+16384,16384,1))
        XCTAssertThrowsError(try call(g,"MakeScale",out,fp:[2,1]))
        XCTAssertEqual(try g.cpu.read(out,8),73)
        XCTAssertFalse(try g.affineCall("_CGAffineTransformUnknown"))
    }
}
