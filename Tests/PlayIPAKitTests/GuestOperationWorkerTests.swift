import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestOperationWorkerTests: XCTestCase {
    func testParkedOperationStaysCountedWhileMainQueueRuns() throws {
        let entry = 4096
        let code:[UInt32] = [
            // Save x19 and LR, increment the entry count and wait forever
            // on the semaphore captured at block offset 40.
            0xa9bf7bf3,0xf9401013,0xf9400269,0x91000529,
            0xf9000269,0xf9401400,0x92800001,0x9400000d,
            // Record the wait result and increment the return count.
            0xf9000660,0xf9400a69,0x91000529,0xf9000a69,
            0xa8c17bf3,0xd65f03c0,
            // The main operation records pthread_main_np() at state + 24.
            0xa9bf7bf3,0xf9401013,0x94000005,0xf9000e60,
            0xa8c17bf3,0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let size = code.count*4
        g.image.segments.append((entry,32,size))
        g.image.sections["__text"] = (entry,size)
        g.image.imports[entry+size] = "_dispatch_semaphore_wait"
        g.image.imports[entry+size+4] = "_pthread_main_np"
        g.argv = cpu.x[31]
        g.launchUI.active = true
        let queue = try g.make("NSOperationQueue")
        XCTAssertTrue(try g.foundation("mainQueue",0,"NSOperationQueue",0))
        let main = cpu.x[0]
        cpu.x[0] = 0
        try g.dispatch("_dispatch_semaphore_create")
        let gate = cpu.x[0], state = try cpu.reserve(32)
        try cpu.write(state+8,-1,8)
        func block(_ invoke:Int) throws -> Int {
            let address = try cpu.reserve(64)
            try cpu.write(address+16,invoke,8)
            try cpu.write(address+24,address+48,8)
            try cpu.write(address+32,state,8)
            try cpu.write(address+40,gate,8)
            try cpu.write(address+56,48,8)
            return address
        }

        try g.enqueueOperation(block(entry),queue:queue)
        try g.enqueueOperation(block(entry+56),queue:main)
        XCTAssertEqual(g.operationCount(queue),1)
        try g.drainBlocks()
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertEqual(g.operationCount(main),0)
        XCTAssertEqual(try cpu.read(state+24,8),1)
        let worker = try XCTUnwrap(g.scheduler.workers.values.first)
        XCTAssertNotNil(worker.wait)
        XCTAssertEqual(worker.dispatchBlock?.queue,queue)
        let copy = try XCTUnwrap(worker.dispatchBlock?.context)
        XCTAssertTrue(g.isStableBlock(copy))
        try g.drainBlocks()
        XCTAssertEqual(g.operationCount(queue),1)
        XCTAssertThrowsError(try g.configureOperationTarget(queue,0))
        XCTAssertEqual(try cpu.read(state,8),1)
        XCTAssertEqual(try cpu.read(state+8,8),-1)
        XCTAssertEqual(try cpu.read(state+16,8),0)

        cpu.x[0] = gate
        try g.dispatch("_dispatch_semaphore_signal")
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertEqual(g.operationCount(queue),1)
        for _ in 0..<2 {
            try g.drainBlocks()
            XCTAssertEqual(g.operationCount(queue),0)
            XCTAssertEqual(try cpu.read(state,8),1)
            XCTAssertEqual(try cpu.read(state+8,8),0)
            XCTAssertEqual(try cpu.read(state+16,8),1)
        }
        XCTAssertFalse(g.isStableBlock(copy))
        XCTAssertTrue(g.scheduler.workers.isEmpty)
        XCTAssertEqual(g.scheduler.stackBytes,0)
        XCTAssertNoThrow(try g.configureOperationTarget(queue,0))
    }
}
