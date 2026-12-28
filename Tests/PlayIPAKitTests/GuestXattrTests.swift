import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestXattrTests: XCTestCase {
    private func call(_ g:UIKitGuest,_ symbol:String,_ value:Int = 0,_ size:Int = 0,
                      flags:Int = 0,position:Int = 0,path:String = "/App/tmp",
                      name:String = "test.binary") throws -> Int {
        let cpu = g.cpu
        cpu.x[0] = try g.registerSelector(path)
        cpu.x[1] = try g.registerSelector(name)
        cpu.x[2] = symbol == "_removexattr" ? flags : value
        cpu.x[3] = size
        cpu.x[4] = position
        cpu.x[5] = flags
        try g.dispatch(symbol)
        return cpu.x[0]
    }

    func testXattrSizeAndBinaryCopyRespectBufferBounds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let source = try cpu.reserve(8), output = try cpu.reserve(8)
        try cpu.write(source,0x12345678ff008000,8)
        XCTAssertEqual(try call(g,"_setxattr",source,4),0)
        try cpu.write(source,0,8)
        XCTAssertEqual(try call(g,"_setxattr",source,65537),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),34)
        XCTAssertEqual(try call(g,"_getxattr"),4)
        try cpu.write(output,-1,8)
        XCTAssertEqual(try call(g,"_getxattr",output,3),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),34)
        XCTAssertEqual(try cpu.read(output,8),-1)
        XCTAssertEqual(try call(g,"_getxattr",output,8),4)
        XCTAssertEqual(try cpu.read(output,4),0xff008000)
        XCTAssertEqual(try cpu.read(output+4,4),0xffffffff)
    }

    func testXattrCreateReplaceAndRemove() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let value = try cpu.reserve(8)
        try cpu.write(value,0x1234,2)
        XCTAssertEqual(try call(g,"_setxattr",value,1,flags:4),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),93)
        XCTAssertEqual(try call(g,"_setxattr",value,1,flags:2),0)
        XCTAssertEqual(try call(g,"_setxattr",value,2,flags:2),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),17)
        XCTAssertEqual(try call(g,"_getxattr"),1)
        XCTAssertEqual(try call(g,"_setxattr",value,2,flags:4),0)
        XCTAssertEqual(try call(g,"_setxattr",value,1,position:1),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),22)
        XCTAssertEqual(try call(g,"_getxattr"),2)
        XCTAssertEqual(try call(g,"_removexattr"),0)
        XCTAssertEqual(try call(g,"_getxattr"),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),93)
        XCTAssertEqual(try call(g,"_removexattr"),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),93)
    }

    func testXattrNamesPathsAndSessionsAreIndependent() throws {
        let first = try UIKitGuest(MachImage(Data(count:32)))
        let second = try UIKitGuest(MachImage(Data(count:32)))
        let value = try first.cpu.reserve(8)
        try first.cpu.write(value,7,1)
        XCTAssertEqual(try call(first,"_setxattr",value,1),0)
        XCTAssertEqual(try call(second,"_getxattr"),-1)
        XCTAssertEqual(try second.cpu.read(second.guestErrno,4),93)
        XCTAssertEqual(try call(first,"_getxattr",path:"/App/Documents"),-1)
        XCTAssertEqual(try first.cpu.read(first.guestErrno,4),93)
        XCTAssertEqual(try call(first,"_getxattr",name:"test.other"),-1)
        XCTAssertEqual(try first.cpu.read(first.guestErrno,4),93)
        XCTAssertEqual(try call(first,"_getxattr"),1)
    }
}
