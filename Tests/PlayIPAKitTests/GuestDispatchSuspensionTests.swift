import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDispatchSuspensionTests: XCTestCase {
    private let entry = 4096

    private func guest() throws -> UIKitGuest {
        // Increment the counter whose address is captured at block offset 32.
        let code:[UInt32] = [0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,code.count*4))
        g.image.sections["__text"] = (entry,code.count*4)
        g.argv = g.cpu.x[31]
        g.launchUI.active = true
        return g
    }

    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ args:Int...) throws -> Int {
        for (i,value) in args.enumerated() { g.cpu.x[i] = value }
        try g.dispatch("_dispatch_" + name)
        return g.cpu.x[0]
    }

    private func enqueueCounter(_ g:UIKitGuest,_ queue:Int) throws -> Int {
        let cpu = g.cpu, counter = try cpu.reserve(8)
        let block = try cpu.reserve(40), descriptor = try cpu.reserve(16)
        try cpu.write(descriptor+8,40,8)
        try cpu.write(block+16,entry,8)
        try cpu.write(block+24,descriptor,8)
        try cpu.write(block+32,counter,8)
        try call(g,"async",queue,block)
        return counter
    }

    func testNestedSuspensionRequiresMatchingResumesAndRejectsExtraResume() throws {
        let g = try guest(), queue = try call(g,"queue_create",0,0)
        try call(g,"suspend",queue)
        try call(g,"suspend",queue)
        let counter = try enqueueCounter(g,queue)
        for _ in 0..<2 {
            XCTAssertFalse(g.workIsDue(now:0))
            try g.drainBlocks()
            XCTAssertEqual(g.pendingWorkCount,1)
            XCTAssertEqual(try g.cpu.read(counter,8),0)
            try call(g,"resume",queue)
        }
        XCTAssertTrue(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),1)
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertThrowsError(try call(g,"resume",queue))
    }

    func testSuspendingTargetHoldsAlreadyQueuedChildWorkWithoutStallingOtherQueues() throws {
        let g = try guest()
        let parent = try call(g,"queue_create",0,0)
        let child = try call(g,"queue_create_with_target",0,0,parent)
        let other = try call(g,"queue_create",0,0)
        let held = try enqueueCounter(g,child)
        try call(g,"suspend",parent)
        let free = try enqueueCounter(g,other)
        XCTAssertTrue(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(held,8),0)
        XCTAssertEqual(try g.cpu.read(free,8),1)
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertFalse(g.workIsDue(now:0))
        try call(g,"resume",parent)
        XCTAssertTrue(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(held,8),1)
        XCTAssertEqual(try g.cpu.read(free,8),1)
        XCTAssertEqual(g.pendingWorkCount,0)
    }
}
