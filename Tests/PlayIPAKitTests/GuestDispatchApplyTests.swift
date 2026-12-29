import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDispatchApplyTests:XCTestCase {
    func testApplyInvokesEveryIndexBeforeReturningAndRestoresQueue() throws {
        var data = Data(count:32)
        // Increment the counter at +32 and store the index at +40.
        for var op:UInt32 in [0xf9401008,0x91000508,0xf9001008,0xf9001401,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,20))
        let block = try cpu.reserve(48)
        try cpu.write(block+16,4096,8)
        g.queues[42] = "worker"
        g.currentQueue = 13
        g.currentQueueLabel = "outer"
        for direct in [false,true] {
            try cpu.write(block+32,0,8)
            cpu.x[0] = 5
            cpu.x[1] = direct ? 0 : 42
            cpu.x[2] = block
            cpu.x[3] = 4096
            try g.dispatch(direct ? "_dispatch_apply_f" : "_dispatch_apply")
            XCTAssertEqual(try cpu.read(block+32,8),5)
            XCTAssertEqual(try cpu.read(block+40,8),4)
            XCTAssertEqual(g.currentQueue,13)
            XCTAssertEqual(g.currentQueueLabel,"outer")
        }
        cpu.x[0] = 0
        try g.dispatch("_dispatch_apply")
        XCTAssertEqual(try cpu.read(block+32,8),5)
        cpu.x[0] = 16385
        XCTAssertThrowsError(try g.dispatch("_dispatch_apply"))
        cpu.x[0] = 1
        cpu.x[1] = 42
        cpu.x[3] = 1234
        XCTAssertThrowsError(try g.dispatch("_dispatch_apply_f"))
        XCTAssertEqual(g.currentQueue,13)
        XCTAssertEqual(g.currentQueueLabel,"outer")
    }
}
