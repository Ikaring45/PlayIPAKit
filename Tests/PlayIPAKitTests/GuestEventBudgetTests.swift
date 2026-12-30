import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestEventBudgetTests: XCTestCase {
    private let entry = 4096, queue = 8192

    private func guest(_ code:[UInt32] = []) throws -> UIKitGuest {
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        if !code.isEmpty {
            g.image.segments.append((entry,32,code.count*4))
            g.image.sections["__text"] = (entry,code.count*4)
        }
        g.image.imports[queue] = "__dispatch_main_q"
        g.argv = g.cpu.x[31]
        return g
    }

    private func block(_ g:UIKitGuest,_ invoke:Int,_ captures:[Int] = []) throws -> Int {
        let size = 32 + 8*captures.count
        let address = try g.cpu.reserve(size), descriptor = try g.cpu.reserve(16)
        try g.cpu.write(descriptor+8,size,8)
        try g.cpu.write(address+16,invoke,8)
        try g.cpu.write(address+24,descriptor,8)
        for (i,value) in captures.enumerated() { try g.cpu.write(address+32+i*8,value,8) }
        return address
    }

    private func enqueue(_ g:UIKitGuest,_ handler:Int) throws {
        g.cpu.x[0] = queue
        g.cpu.x[1] = handler
        try g.dispatch("_dispatch_async")
    }

    func testBusyWorkerLeavesRoomForAnIndependentMainQueueBlock() throws {
        // Load a countdown from the block and loop until zero. A separate
        // callback crosses the 2,048-step automatic tick and then increments
        // a counter. The tick must not run the paused worker to completion.
        let g = try guest([
            0xf9401009,0xf1000529,0x54ffffe1,0xd65f03c0,
            0xf9401409,0xf1000529,0x54ffffe1,
            0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0
        ])
        let cpu = g.cpu, counter = try cpu.reserve(16)
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = try g.make("UIViewController")
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        cpu.x[1] = try block(g,entry,[230_000])
        try g.dispatch("_dispatch_async")
        cpu.steps = cpu.executionLimit/2 - 1
        try g.drainBlocks()
        XCTAssertEqual(g.scheduler.order.count,1)
        try enqueue(g,block(g,entry+16,[counter,2_000]))
        try cpu.beginUIEvent()
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(counter,8),1)
        XCTAssertEqual(g.scheduler.order.count,1)
        XCTAssertEqual(g.pendingWorkCount,0)
        for _ in 0..<2 {
            try cpu.beginUIEvent()
            try g.drainBlocks()
        }
        XCTAssertTrue(g.scheduler.workers.isEmpty)
        XCTAssertEqual(try cpu.read(counter,8),1)
    }

    func testThreadHardwareConcurrencyAgreesWithGuestProcessInfo() throws {
        let g = try guest()
        let info = try g.make("NSProcessInfo")
        g.cpu.x[0] = -1
        try g.dispatch("__ZNSt3__16thread20hardware_concurrencyEv")
        let concurrency = g.cpu.x[0]
        XCTAssertEqual(concurrency,1)
        for name in ["activeProcessorCount","processorCount"] {
            g.cpu.x[0] = info
            XCTAssertTrue(try g.foundation(name,info,"NSProcessInfo",0))
            XCTAssertEqual(g.cpu.x[0],concurrency)
        }
    }

    func testSynchronousGroupWaitDoesNotDrainAnUnrelatedPausedWorker() throws {
        // The first block has several frames of work left. The group only
        // needs the independent block at entry+16 to run and return.
        let g = try guest([0xf9401009,0xf1000529,0x54ffffe1,0xd65f03c0,0xd65f03c0])
        let cpu = g.cpu
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = try g.make("UIViewController")
        g.image.imports[entry+20] = "_dispatch_group_wait"
        func makeQueue() throws -> Int {
            cpu.x[0] = 0
            cpu.x[1] = 0
            try g.dispatch("_dispatch_queue_create")
            return cpu.x[0]
        }
        let slow = try makeQueue(), fast = try makeQueue()
        cpu.x[0] = slow
        cpu.x[1] = try block(g,entry,[300_000])
        try g.dispatch("_dispatch_async")
        cpu.steps = cpu.executionLimit/2 - 1
        try g.drainBlocks()
        XCTAssertEqual(g.scheduler.order.count,1)
        try cpu.beginUIEvent()
        try g.dispatch("_dispatch_group_create")
        let group = cpu.x[0]
        cpu.x[1] = fast
        cpu.x[2] = try block(g,entry+16)
        try g.dispatch("_dispatch_group_async")
        cpu.x[0] = group
        cpu.x[1] = -1
        try cpu.execute(entry+20,call:g.dispatch)
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(g.groups[group],0)
        XCTAssertTrue(g.scheduler.workers.values.first?.pausedForFrame == true)
        XCTAssertLessThan(cpu.steps-cpu.eventStart,20_000)
        for _ in 0..<3 {
            try cpu.beginUIEvent()
            try g.drainBlocks()
        }
        XCTAssertTrue(g.scheduler.workers.isEmpty)
    }

    func testDispatchResumesAtFrameBoundaryBeforeReleasingItsSerialQueue() throws {
        // Increment the captured counter twice. The first frame ends after
        // the first store. A second block records when it receives the lane.
        let g = try guest([
            0xf9401008,0xf9400109,0x91000529,0xf9000109,
            0x91000529,0xf9000109,0xd65f03c0,
            0xf9401008,0xf9400109,0xf9000509,0xd65f03c0
        ])
        let cpu = g.cpu, counter = try cpu.reserve(16)
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = try g.make("UIViewController")
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        let lane = cpu.x[0]
        for offset in [0,28] {
            cpu.x[0] = lane
            cpu.x[1] = try block(g,entry+offset,[counter])
            try g.dispatch("_dispatch_async")
        }
        cpu.steps = cpu.executionLimit/2 - 4
        try g.drainBlocks()
        XCTAssertTrue(g.shouldPresentEvent)
        XCTAssertEqual(try cpu.read(counter,8),1)
        XCTAssertEqual(try cpu.read(counter+8,8),0)
        XCTAssertEqual(g.scheduler.workers.values.first?.registers.pc,entry+16)
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertTrue(g.hasTimedWork)
        try cpu.beginUIEvent()
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(counter,8),2)
        XCTAssertEqual(try cpu.read(counter+8,8),2)
        XCTAssertTrue(g.scheduler.workers.isEmpty)
        XCTAssertEqual(g.scheduler.stackBytes,0)
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testFrameBoundaryInsideDispatchLockFinishesCriticalSection() throws {
        // Save the block's captured lock in x19, lock and unlock it, return.
        let g = try guest([
            0xa9bf7bf3,0xf9401013,0xaa1303e0,0x94000005,
            0xaa1303e0,0x94000004,0xa8c17bf3,0xd65f03c0
        ])
        let cpu = g.cpu, lock = try cpu.reserve(16)
        g.image.imports[entry+32] = "_os_unfair_lock_lock"
        g.image.imports[entry+36] = "_os_unfair_lock_unlock"
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = try g.make("UIViewController")
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        cpu.x[1] = try block(g,entry,[lock])
        try g.dispatch("_dispatch_async")
        // The fifth instruction enters the critical section.
        cpu.steps = cpu.executionLimit/2 - 5
        try g.drainBlocks()
        XCTAssertGreaterThan(cpu.steps,cpu.executionLimit/2)
        XCTAssertTrue(g.shouldPresentEvent)
        XCTAssertTrue(g.scheduler.workers.isEmpty)
        XCTAssertNil(g.scheduler.mutexOwner[lock])
        XCTAssertFalse(g.locks.contains(lock))
        XCTAssertEqual(cpu.eventStart,0)
    }

    func testConditionWaitCanResumeASignallerThatAlreadyLeftItsQueue() throws {
        // Save x19 and LR, lock the captured condition and release it with 1.
        let g = try guest([
            0xa9bf7bf3,0xf9401013,0xaa1303e0,0x94000005,
            0xaa1303e0,0xd2800022,0xa8c17bf3,0x14000002
        ])
        let cpu = g.cpu, lock = try g.make("NSConditionLock")
        g.attributes[lock] = ["condition":0]
        g.image.imports[entry+32] = "_objc_msgSend$lock"
        g.image.imports[entry+36] = "_objc_msgSend$unlockWithCondition:"
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = try g.make("UIViewController")
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        cpu.x[1] = try block(g,entry,[lock])
        try g.dispatch("_dispatch_async")
        cpu.steps = cpu.executionLimit/2 - 2
        try g.drainBlocks()
        XCTAssertTrue(g.shouldPresentEvent)
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertEqual(g.scheduler.order.count,1)
        XCTAssertEqual(g.attributes[lock]?["condition"],0)
        try cpu.beginUIEvent()
        XCTAssertTrue(try g.foundation("lockWhenCondition:",lock,"NSConditionLock",1))
        XCTAssertEqual(g.attributes[lock]?["condition"],1)
        XCTAssertEqual(g.attributes[lock]?["held"],1)
        XCTAssertTrue(g.scheduler.workers.isEmpty)
    }

    func testHostEventRenewsTheBudgetWithoutResettingLifetimeSteps() throws {
        let g = try guest([0xd65f03c0]) // ret
        let cpu = g.cpu
        cpu.startupSteps = 91
        cpu.steps = cpu.startupSteps + cpu.executionLimit - 1
        try cpu.execute(entry,call:g.dispatch)
        let boundary = cpu.steps
        XCTAssertEqual(boundary,cpu.startupSteps + cpu.executionLimit)
        try cpu.beginUIEvent()
        try cpu.execute(entry,call:g.dispatch)
        XCTAssertEqual(cpu.eventStart,boundary)
        XCTAssertEqual(cpu.steps,boundary+1)
        XCTAssertEqual(cpu.startupSteps,91)
    }

    func testStartupNestedCallbackAndWorkerCannotRenewTheBudget() throws {
        let g = try guest(), cpu = g.cpu
        cpu.steps = 101
        cpu.startup = true
        XCTAssertThrowsError(try cpu.beginUIEvent())
        cpu.startup = false
        g.image.imports[entry] = "_test_callback"
        try cpu.execute(entry) { _ in
            XCTAssertThrowsError(try cpu.beginUIEvent())
        }
        var worker = GuestCPU.Registers()
        worker.base = cpu.low + (1 << 24)
        cpu.newStack(worker.base,size:16384)
        try cpu.exchange(&worker)
        XCTAssertThrowsError(try cpu.beginUIEvent())
        try cpu.exchange(&worker)
        cpu.releaseStack(worker.base)
        XCTAssertEqual(cpu.eventStart,0)
        try cpu.beginUIEvent()
        XCTAssertEqual(cpu.eventStart,102)
    }

    func testRunawayDispatchCallbackStillHitsTheHardLimit() throws {
        let g = try guest([0x14000000]) // b .
        let cpu = g.cpu
        cpu.steps = 120
        try cpu.beginUIEvent()
        try enqueue(g,block(g,entry))
        // Start near the boundary so the runaway loop takes only a few steps.
        cpu.steps += cpu.executionLimit - 4
        XCTAssertThrowsError(try g.drainBlocks()) { error in
            XCTAssertTrue(error.localizedDescription.contains(String(cpu.executionLimit)))
        }
        XCTAssertEqual(cpu.steps,cpu.eventStart + cpu.executionLimit + 1)
        XCTAssertEqual(cpu.interpreterDepth,0)
    }

    func testLaunchYieldsOnlyAfterAVisibleFrameIsAvailable() throws {
        let g = try guest(), cpu = g.cpu
        let window = try g.make("UIWindow"), root = try g.make("UIViewController")
        let view = try g.make("UIView")
        g.appMain = true
        g.visible = window
        cpu.startupSteps = 73
        cpu.steps = cpu.startupSteps + cpu.executionLimit/2
        XCTAssertFalse(g.shouldPresentEvent)
        g.launchUI.last = (window,root,view,Frame(value:0,steps:cpu.steps,pixels:Data()))
        XCTAssertTrue(g.shouldPresentEvent)
        g.visible = 0
        XCTAssertFalse(g.shouldPresentEvent)
        g.visible = window
        try cpu.beginUIEvent()
        XCTAssertFalse(g.shouldPresentEvent)
    }

    func testResubmittedMainQueueWorkPublishesOnTheNextSessionTurn() async throws {
        // The producer submits a second block. The consumer sends setText:
        // to its captured label, making its execution visible in the frame.
        let g = try guest([
            0xf9401401,0xf9401000,0x14000004,
            0xf9401402,0xf9401000,0x14000002
        ])
        g.image.imports[entry+24] = "_dispatch_async"
        g.image.imports[entry+28] = "_objc_msgSend$setText:"
        let controller = try g.make("UIViewController"), root = try g.make("UIView")
        let label = try g.make("UILabel"), text = try g.make("NSString")
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = controller
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":root]
        try g.attachView(label,to:root)
        var budget = 8
        try g.applyFrame(label,"UILabel",[8,10,100,30],0,&budget)
        g.labels[label]?.text = "Before"
        g.stringValues[text] = "After"
        let consumer = try block(g,entry+12,[label,text])
        try enqueue(g,block(g,entry,[queue,consumer]))
        g.cpu.steps = g.cpu.executionLimit/2 - 1
        XCTAssertFalse(g.shouldPresentEvent)
        try g.drainBlocks()
        XCTAssertTrue(g.shouldPresentEvent)
        XCTAssertEqual(g.pendingWorkCount,1)
        try g.drainBlocks()
        let before = try g.snapshot()
        XCTAssertEqual(before.screen?.labels.first?.text,"Before")
        XCTAssertTrue(before.timedWork)

        let session = GuestSession(g)
        let next = try await session.advanceIfDue()
        let after = try XCTUnwrap(next)
        XCTAssertEqual(after.screen?.labels.first?.text,"After")
        XCTAssertGreaterThan(after.steps,before.steps)
        XCTAssertFalse(after.timedWork)
        XCTAssertNil(after.stoppedReason)
        XCTAssertTrue(after.session === session)
        let idle = try await session.advanceIfDue()
        XCTAssertNil(idle)
    }
}
