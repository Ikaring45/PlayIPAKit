import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDispatchDataTests:XCTestCase {
    func testDefaultCopiesAndMapsContiguousSnapshot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        func call(_ op:String,_ first:Int,_ second:Int,_ third:Int = 0) throws -> Int {
            cpu.x[0] = first; cpu.x[1] = second; cpu.x[2] = third; cpu.x[3] = 0
            try g.dispatch("_dispatch_data_"+op)
            return cpu.x[0]
        }
        let buf = try cpu.reserve(24)
        try cpu.write(buf,0x04030201,4)
        let source = try call("create",buf,4)
        try cpu.write(buf,0,4)
        let part = try call("create_subrange",source,1,9)
        XCTAssertEqual(g.collection.data[part],Data([2,3,4]))
        let combined = try call("create_concat",source,part)
        XCTAssertEqual(try call("get_size",combined,0),7)
        let mapped = try call("create_map",combined,buf+8,buf+16)
        let ptr = try cpu.read(buf+8,8)
        XCTAssertEqual(try cpu.read(buf+16,8),7)
        XCTAssertEqual(try (0..<7).map { try cpu.read(ptr+$0,1) },[1,2,3,4,2,3,4])
        XCTAssertEqual(g.collection.data[mapped],g.collection.data[combined])
        XCTAssertThrowsError(try call("create",buf,Int.max))
        XCTAssertThrowsError(try call("create",0,8))
        XCTAssertEqual(try call("get_size",call("create",0,0),0),0)
    }

    func testFreeDestructorConsumesGuestBufferAndApplyUsesGuestRegisters() throws {
        var data = Data(count:32)
        // Store the region start and size in captured slots and return true.
        for var word:UInt32 in [0xf9001003,0xf9001404,0x52800020,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        g.image.imports[8192] = "__dispatch_data_destructor_free"
        let buf = try cpu.reserve(16)
        try cpu.write(buf,12345,8)
        cpu.x[0] = buf; cpu.x[1] = 8; cpu.x[3] = 8192
        try g.dispatch("_dispatch_data_create")
        XCTAssertEqual(cpu.allocationSize(buf),0)
        let block = try cpu.reserve(64)
        try cpu.write(block+16,4096,8)
        cpu.x[1] = block
        try g.dispatch("_dispatch_data_apply")
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertEqual(try cpu.read(block+40,8),8)
        XCTAssertEqual(try cpu.read(cpu.read(block+32,8),8),12345)
    }
}
