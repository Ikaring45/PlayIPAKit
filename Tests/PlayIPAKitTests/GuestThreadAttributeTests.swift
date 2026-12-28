import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestThreadAttributeTests: XCTestCase {
    private func call(_ g:UIKitGuest,_ name:String,_ pointer:Int,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = pointer
        g.cpu.x[1] = arg
        XCTAssertTrue(try g.threadAttributeCall("_pthread_attr_" + name))
        return g.cpu.x[0]
    }

    func testThreadAttributeDefaultsAndDarwinOutputWidths() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let p = cpu.low+64, out = try cpu.reserve(16)
        let defaults = try g.guestThreadAttributes(0)
        XCTAssertEqual(defaults.stack,524288)
        XCTAssertEqual(defaults.guardSize,16384)
        XCTAssertTrue(!defaults.detached)
        try cpu.write(p-8,0x1234,8)
        try cpu.write(p+64,0xabcd,8)
        XCTAssertEqual(try call(g,"init",p),0)
        XCTAssertEqual(try cpu.read(p,8),0x54484441)
        XCTAssertEqual(try cpu.read(p-8,8),0x1234)
        XCTAssertEqual(try cpu.read(p+64,8),0xabcd)
        for (name,expected,width) in [("getstacksize",524288,8),("getguardsize",16384,8),
                                      ("getscope",1,4),("getdetachstate",1,4)] {
            try cpu.write(out,-1,8)
            try cpu.write(out+width,0x7654,4)
            XCTAssertEqual(try call(g,name,p,out),0)
            XCTAssertEqual(try cpu.read(out,width),expected)
            XCTAssertEqual(try cpu.read(out+width,4),0x7654)
        }
    }

    func testThreadAttributeCopySurvivesDestroyAndKeepsRequestedSizes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let p = try cpu.reserve(64), copy = try cpu.reserve(64), out = try cpu.reserve(8)
        XCTAssertEqual(try call(g,"init",p),0)
        XCTAssertEqual(try call(g,"setscope",p,1),0)
        XCTAssertEqual(try call(g,"setdetachstate",p,1),0)
        XCTAssertEqual(try call(g,"setstacksize",p,1998848),0)
        XCTAssertEqual(try call(g,"setguardsize",p,1048576),0)
        for offset in stride(from:0,to:64,by:8) { try cpu.write(copy+offset,cpu.read(p+offset,8),8) }
        XCTAssertEqual(try call(g,"destroy",p),0)
        XCTAssertThrowsError(try g.guestThreadAttributes(p))
        XCTAssertEqual(try call(g,"destroy",p),22)
        XCTAssertEqual(try call(g,"getstacksize",p,out),22)
        XCTAssertEqual(try call(g,"getstacksize",copy,out),0)
        XCTAssertEqual(try cpu.read(out,8),1998848)
        XCTAssertEqual(try call(g,"getguardsize",copy,out),0)
        XCTAssertEqual(try cpu.read(out,8),1048576)
        XCTAssertTrue(try !g.guestThreadAttributes(copy).detached)
        XCTAssertEqual(try call(g,"setdetachstate",copy,2),0)
        XCTAssertEqual(try call(g,"getdetachstate",copy,out),0)
        XCTAssertEqual(try cpu.read(out,4),2)
        XCTAssertEqual(try call(g,"setguardsize",copy,0),0)
        XCTAssertEqual(try call(g,"setstacksize",copy,16384),0)
        let updated = try g.guestThreadAttributes(copy)
        XCTAssertEqual(updated.stack,16384)
        XCTAssertEqual(updated.guardSize,0)
        XCTAssertTrue(updated.detached)
        XCTAssertEqual(try call(g,"init",copy),0)
        XCTAssertEqual(try g.guestThreadAttributes(copy).guardSize,16384)
    }

    func testThreadAttributeInvalidRequestsDoNotChangeSettings() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let p = try cpu.reserve(64)
        XCTAssertThrowsError(try g.guestThreadAttributes(p))
        for address in [0,-8,Int.max,p+1,cpu.low+cpu.stack.count-56] {
            XCTAssertEqual(try call(g,"init",address),22)
        }
        XCTAssertEqual(try call(g,"init",p),0)
        XCTAssertEqual(try call(g,"setscope",p,2),45)
        XCTAssertEqual(try call(g,"setscope",p,0),22)
        XCTAssertEqual(try call(g,"getguardsize",p,0),22)
        XCTAssertEqual(try call(g,"setdetachstate",p,0),22)
        XCTAssertEqual(try call(g,"setdetachstate",p,3),22)
        XCTAssertEqual(try call(g,"setstacksize",p,0),22)
        for n in [4096,16385,-16384] {
            XCTAssertEqual(try call(g,"setstacksize",p,n),22)
            XCTAssertEqual(try call(g,"setguardsize",p,n),22)
        }
        let unchanged = try g.guestThreadAttributes(p)
        XCTAssertEqual(unchanged.stack,524288)
        XCTAssertEqual(unchanged.guardSize,16384)
        XCTAssertTrue(!unchanged.detached)
        try cpu.write(p+40,0,1)
        XCTAssertThrowsError(try g.guestThreadAttributes(p))
        cpu.x[0] = p
        XCTAssertTrue(try !g.threadAttributeCall("_pthread_attr_unknown"))
        XCTAssertEqual(cpu.x[0],p)
    }
}
