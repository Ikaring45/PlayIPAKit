import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPortTests: XCTestCase {
    private let send = 1 << 16, receive = 1 << 17

    private func call(_ g:UIKitGuest,_ operation:String,_ args:Int...) throws -> Int {
        for (i,value) in args.enumerated() { g.cpu.x[i] = value }
        try g.dispatch("_mach_port_" + operation)
        return g.cpu.x[0]
    }

    private func allocate(_ g:UIKitGuest) throws -> Int {
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,-1,8)
        XCTAssertEqual(try call(g,"allocate",g.guestTask.name,1,slot),0)
        let name = try g.cpu.read(slot,4)
        XCTAssertNotEqual(name,0)
        XCTAssertNotEqual(name,g.guestTask.name)
        XCTAssertEqual(try g.cpu.read(slot+4,4),0xffffffff)
        return name
    }

    private func rights(_ g:UIKitGuest,_ name:Int) throws -> Int {
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,-1,8)
        XCTAssertEqual(try call(g,"type",g.guestTask.name,name,slot),0)
        XCTAssertEqual(try g.cpu.read(slot+4,4),0xffffffff)
        return try g.cpu.read(slot,4) & (send | receive)
    }

    func testGuestPortReceiveAndSendLifetime() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let first = try allocate(g), second = try allocate(g)
        XCTAssertNotEqual(first,second)
        XCTAssertEqual(try rights(g,first),receive)
        XCTAssertEqual(try call(g,"insert_right",task,first,first,20),0)
        XCTAssertEqual(try rights(g,first),receive | send)
        XCTAssertEqual(try rights(g,second),receive)
        XCTAssertEqual(try call(g,"deallocate",task,first),0)
        XCTAssertEqual(try rights(g,first),receive)
        XCTAssertEqual(try call(g,"deallocate",task,first),17)
        XCTAssertEqual(try call(g,"destroy",task,first),0)
        let slot = try g.cpu.reserve(8)
        XCTAssertEqual(try call(g,"type",task,first,slot),15)
        XCTAssertEqual(try call(g,"destroy",task,first),15)
        XCTAssertEqual(try rights(g,second),receive)
    }

    func testGuestPortSendReferenceDeltas() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let name = try allocate(g)
        XCTAssertEqual(try call(g,"mod_refs",task,name,0,1),17)
        XCTAssertEqual(try call(g,"insert_right",task,name,name,20),0)
        XCTAssertEqual(try call(g,"mod_refs",task,name,0,1),0)
        XCTAssertEqual(try call(g,"deallocate",task,name),0)
        XCTAssertEqual(try rights(g,name),send | receive)
        // ARM64 passes a signed 32-bit delta in w3.
        XCTAssertEqual(try call(g,"mod_refs",task,name,0,0xffffffff),0)
        XCTAssertEqual(try rights(g,name),receive)
        XCTAssertEqual(try call(g,"mod_refs",task,name,0,-1),17)
    }

    func testGuestPortInvalidTaskAndMismatchedNamesDoNotMutateRights() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let first = try allocate(g), second = try allocate(g)
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,0x12345678,8)
        XCTAssertEqual(try call(g,"allocate",0,1,slot),4)
        XCTAssertEqual(try call(g,"type",0,first,slot),4)
        XCTAssertEqual(try g.cpu.read(slot,8),0x12345678)
        XCTAssertEqual(try call(g,"destroy",0,first),4)
        XCTAssertNotEqual(try call(g,"insert_right",task,first,second,20),0)
        XCTAssertEqual(try rights(g,first),receive)
        XCTAssertEqual(try rights(g,second),receive)
    }

    func testGuestPortNamespacesAreIndependent() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let other = try UIKitGuest(MachImage(Data(count:32)))
        let name = try allocate(g)
        XCTAssertEqual(try call(g,"insert_right",g.guestTask.name,name,name,20),0)
        let slot = try other.cpu.reserve(8)
        XCTAssertEqual(try call(other,"type",other.guestTask.name,name,slot),15)
        let local = try allocate(other)
        XCTAssertEqual(try rights(other,local),receive)
        XCTAssertEqual(try call(other,"destroy",other.guestTask.name,local),0)
        XCTAssertEqual(try rights(g,name),send | receive)
    }
}
