import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDispatchApplyTests:XCTestCase {
    func testWorkerApplyParksInSecondIterationAndRestoresOuterQueue() throws {
        // Outer block: load the captured state, apply three times, assert
        // the original queue and mark completion only after apply returns.
        let code:[UInt32] = [
            0xa9bf7bf3,0xf9401013,0xd2800060,0xf9401261,
            0xaa1303e2,0xf9400a63,0x94000019,0xf9400e60,
            0x94000018,0xd2800029,0xf9002669,0xa8c17bf3,0xd65f03c0,
            // Each invocation records its entry and index. Only index 1
            // waits. After waking, check the apply queue and count exits.
            0xa9bf7bf3,0xaa0003f3,0xf9401a69,0x91000529,
            0xf9001a69,0xf9002261,0xf100043f,0x54000081,
            0xf9401660,0x92800001,0x9400000a,0xf9401260,
            0x94000007,0xf9401e69,0x91000529,0xf9001e69,
            0xa8c17bf3,0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let entry = 4096, size = code.count*4
        for symbol in ["_dispatch_apply","_dispatch_apply_f"] {
            let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
            g.image.segments.append((entry,32,size))
            g.image.sections["__text"] = (entry,size)
            g.image.imports[entry+size] = symbol
            g.image.imports[entry+size+4] = "_dispatch_assert_queue"
            g.image.imports[entry+size+8] = "_dispatch_group_wait"
            g.launchUI.active = true
            g.argv = cpu.x[31]
            @discardableResult
            func call(_ name:String,_ args:Int...) throws -> Int {
                for (i,value) in args.enumerated() { cpu.x[i] = value }
                try g.dispatch("_dispatch_" + name)
                return cpu.x[0]
            }
            let outer = try call("queue_create",0,0), inner = try call("queue_create",0,0)
            let gate = try call("group_create"), tracked = try call("group_create")
            let state = try cpu.reserve(80), block = try cpu.reserve(64)
            try cpu.write(state+16,entry+13*4,8)
            try cpu.write(state+24,outer,8)
            try cpu.write(state+32,inner,8)
            try cpu.write(state+40,gate,8)
            try cpu.write(block+16,entry,8)
            try cpu.write(block+24,block+48,8)
            try cpu.write(block+32,state,8)
            try cpu.write(block+56,40,8)
            try call("group_enter",gate)
            try call("group_async",tracked,outer,block)
            for _ in 0..<2 {
                try g.drainBlocks()
                XCTAssertEqual(try cpu.read(state+48,8),2,symbol)
                XCTAssertEqual(try cpu.read(state+56,8),1,symbol)
                XCTAssertEqual(try cpu.read(state+64,8),1,symbol)
                XCTAssertEqual(try cpu.read(state+72,8),0,symbol)
                XCTAssertEqual(g.groups[tracked],1)
                XCTAssertEqual(g.scheduler.order.count,1)
                XCTAssertNil(g.scheduler.active)
                XCTAssertEqual(g.currentQueue,0)
            }
            try call("group_leave",gate)
            for _ in 0..<2 {
                try g.drainBlocks()
                XCTAssertEqual(try cpu.read(state+48,8),3,symbol)
                XCTAssertEqual(try cpu.read(state+56,8),3,symbol)
                XCTAssertEqual(try cpu.read(state+64,8),2,symbol)
                XCTAssertEqual(try cpu.read(state+72,8),1,symbol)
                XCTAssertEqual(g.groups[tracked],0)
                XCTAssertTrue(g.scheduler.workers.isEmpty)
                XCTAssertEqual(g.scheduler.stackBytes,0)
                XCTAssertEqual(g.currentQueue,0)
            }
        }
    }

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
