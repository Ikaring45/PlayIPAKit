import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDispatchWorkerTests: XCTestCase {
    private let entry = 4096, mainQueue = 8192

    private func guest() throws -> UIKitGuest {
        let code:[UInt32] = [
            // Save the return address on this worker's stack, count entries,
            // then wait forever on the group captured at block offset 40.
            0xa9bf7bf3,0xf9401013,0xf9400269,0x91000529,
            0xf9000269,0xf9401400,0x92800001,0x9400000e,
            // Store the wait result, assert our queue, count returns and pop.
            0xf9000660,0xf9401660,0x9400000c,0xf9400a69,
            0x91000529,0xf9000a69,0xa8c17bf3,0xd65f03c0,
            // A second block increments the counter captured at offset 32.
            0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        let size = code.count*4
        g.image.segments.append((entry,32,size))
        g.image.sections["__text"] = (entry,size)
        g.image.imports[entry+size] = "_dispatch_group_wait"
        g.image.imports[entry+size+4] = "_dispatch_assert_queue"
        g.image.imports[mainQueue] = "__dispatch_main_q"
        g.launchUI.active = true
        g.argv = g.cpu.x[31]
        return g
    }

    private func exerciseGroupWait(serial:Bool) throws {
        let g = try guest(), cpu = g.cpu
        @discardableResult
        func call(_ name:String,_ args:Int...) throws -> Int {
            for (i,value) in args.enumerated() { cpu.x[i] = value }
            try g.dispatch("_dispatch_" + name)
            return cpu.x[0]
        }
        let queue = try serial ? call("queue_create",0,0) : call("get_global_queue",17,0)
        let gate = try call("group_create"), tracked = try call("group_create")
        let state = try cpu.reserve(56)
        try cpu.write(state+8,-1,8)
        try cpu.write(state+40,queue,8)
        func block(_ offset:Int,waiting:Bool = false) throws -> Int {
            let address = try cpu.reserve(64)
            try cpu.write(address+16,waiting ? entry : entry+64,8)
            try cpu.write(address+24,address+48,8)
            try cpu.write(address+32,state+offset,8)
            try cpu.write(address+40,gate,8)
            try cpu.write(address+56,48,8)
            return address
        }
        try call("group_enter",gate)
        try call("group_async",tracked,queue,block(0,waiting:true))
        try call("async",queue,block(24))
        try call("group_notify",tracked,mainQueue,block(32))
        try call("async",mainQueue,block(48))

        for _ in 0..<2 {
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(state,8),1)
            XCTAssertEqual(try cpu.read(state+8,8),-1)
            XCTAssertEqual(try cpu.read(state+16,8),0)
            XCTAssertEqual(try cpu.read(state+24,8),serial ? 0 : 1)
            XCTAssertEqual(try cpu.read(state+32,8),0)
            XCTAssertEqual(try cpu.read(state+48,8),1)
            XCTAssertEqual(g.groups[tracked],1)
            XCTAssertEqual(g.scheduler.workers.count,1)
            XCTAssertEqual(g.scheduler.workers.values.first?.dispatchBlock?.queue,queue)
            XCTAssertNil(g.scheduler.active)
            XCTAssertEqual(g.currentQueue,0)
            XCTAssertFalse(g.inBackgroundBlock)
        }
        try call("group_leave",gate)
        for _ in 0..<2 {
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(state,8),1)
            XCTAssertEqual(try cpu.read(state+8,8),0)
            for offset in [16,24,32,48] {
                XCTAssertEqual(try cpu.read(state+offset,8),1)
            }
            XCTAssertEqual(g.groups[tracked],0)
            XCTAssertEqual(g.scheduler.stackBytes,0)
            XCTAssertTrue(g.scheduler.workers.isEmpty)
            XCTAssertTrue(g.scheduler.order.isEmpty)
            XCTAssertEqual(g.pendingWorkCount,0)
        }
    }

    func testParkedSerialBlockHoldsItsLaneUntilActualReturn() throws {
        try exerciseGroupWait(serial:true)
    }

    func testParkedGlobalBlockAllowsOtherWorkOnTheSameQueue() throws {
        try exerciseGroupWait(serial:false)
    }

    func testConditionWaitYieldsToMainAndReacquiresOnlyMatchingCondition() throws {
        // Save x19 and LR, send lockWhenCondition: to the captured lock, then
        // store _pthread_main_np() on the waiting block's return path.
        let words:[UInt32] = [0xa9bf7bf3,0xf9401013,0xf9401400,0xd2800022,0x94000006,
                              0x94000006,0xf9000260,0xa8c17bf3,0xd65f03c0,0xd503201f]
        let start = 16384, offset = 32
        var data = Data(count:offset)
        for word in words { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let lock = try g.make("NSConditionLock")
        g.attributes[lock] = ["condition":0]
        g.argv = cpu.x[31]
        g.launchUI.active = true
        g.image.segments.append((start,offset,40))
        g.image.sections["__text"] = (start,40)
        g.image.imports[start+40] = "_objc_msgSend$lockWhenCondition:"
        g.image.imports[start+44] = "_pthread_main_np"
        let block = try cpu.reserve(64), result = try cpu.reserve(8)
        try cpu.write(result,-1,8)
        try cpu.write(block+16,start,8)
        try cpu.write(block+24,block+48,8)
        try cpu.write(block+32,result,8)
        try cpu.write(block+40,lock,8)
        try cpu.write(block+56,48,8)
        cpu.x[0] = 17
        cpu.x[1] = 0
        try g.dispatch("_dispatch_get_global_queue")
        cpu.x[1] = block
        try g.dispatch("_dispatch_async")
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(result,8),-1)
        XCTAssertEqual(g.scheduler.order.count,1)
        XCTAssertEqual(g.localThreadID,1)
        for value in [2,1] {
            _ = try g.foundation("lock",lock,"NSConditionLock",0)
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(result,8),-1)
            _ = try g.foundation("unlockWithCondition:",lock,"NSConditionLock",value)
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(result,8),value == 1 ? 0 : -1)
        }
        XCTAssertEqual(g.attributes[lock]?["held"],1)
        XCTAssertTrue(g.scheduler.order.isEmpty)
    }
}
