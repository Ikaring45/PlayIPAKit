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

    private let dataFromObjC = "_$s10Foundation4DataV36_unconditionallyBridgeFromObjectiveCyACSo6NSDataCSgFZ"
    private let dataToObjC = "_$s10Foundation4DataV19_bridgeToObjectiveCSo6NSDataCyF"

    func testNullClassAndSingletonUseDistinctIdentity() throws {
        let g = try guest(), cls = entry+128, string = try g.make("NSString")
        g.image.imports[cls] = "_OBJC_CLASS_$_NSNull"
        g.stringValues[string] = "<null>"
        func send(_ receiver:Int,_ message:String,_ other:Int = 0) throws -> Int {
            g.cpu.x[0] = receiver
            g.cpu.x[2] = other
            try g.dispatch("_objc_msgSend$"+message)
            return g.cpu.x[0]
        }
        let value = try send(cls,"null")
        XCTAssertNotEqual(value,cls)
        XCTAssertNotEqual(value,0)
        XCTAssertEqual(try send(cls,"null"),value)
        for ref in [cls,value] {
            XCTAssertEqual(try send(ref,"isEqual:",ref),1)
            XCTAssertEqual(try send(ref,"isEqual:",string),0)
            XCTAssertEqual(try send(ref,"isEqual:",0),0)
            XCTAssertEqual(try send(ref,"hash"),ref)
        }
        XCTAssertEqual(try send(cls,"isEqual:",value),0)
        XCTAssertEqual(try send(value,"isEqual:",cls),0)
    }

    func testSwiftDataBridgeUsesInlineAndSliceLayouts() throws {
        let g = try guest(), cpu = g.cpu
        for length in [0,1,14,15,100] {
            let bytes = Data((0..<length).map { UInt8(0x80 + $0) })
            let object = try g.make("NSData")
            g.collection.data[object] = bytes
            for source in length == 0 ? [0,object] : [object] {
                cpu.x[0] = source
                try g.dispatch(dataFromObjC)
                let lo = cpu.x[0], hi = cpu.x[1]
                if length == 0 {
                    XCTAssertEqual(lo,0)
                    XCTAssertEqual(hi,(-1 << 62))
                } else if length <= 14 {
                    XCTAssertEqual(hi >> 48,length)
                    for i in bytes.indices {
                        let word = i < 8 ? lo : hi
                        XCTAssertEqual(UInt8(truncatingIfNeeded:word >> (8*(i % 8))),bytes[i])
                    }
                } else {
                    XCTAssertEqual(lo,length << 32)
                    XCTAssertEqual(hi >> 62,1)
                }
                try g.dispatch(dataToObjC)
                XCTAssertEqual(g.collection.data[cpu.x[0]],bytes)
            }
        }
    }

    func testSwiftDataBridgeSnapshotsMutableBytesAndValidatesSlices() throws {
        let g = try guest(), cpu = g.cpu, object = try g.make("NSMutableData")
        g.collection.data[object] = Data(count:32)
        XCTAssertTrue(try g.foundation("mutableBytes",object,"NSMutableData",0))
        let address = cpu.x[0]
        try cpu.write(address+4,0xa5,1)
        cpu.x[0] = object
        try g.dispatch(dataFromObjC)
        let storage = cpu.x[1]
        try cpu.write(address+4,0xff,1)
        func slice(_ start:Int,_ end:Int) throws -> Data {
            cpu.x[0] = start | (end << 32)
            cpu.x[1] = storage
            try g.dispatch(dataToObjC)
            return try XCTUnwrap(g.collection.data[cpu.x[0]])
        }
        XCTAssertThrowsError(try slice(4,33))
        XCTAssertThrowsError(try slice(9,8))
        XCTAssertEqual(try slice(4,6),Data([0xa5,0]))
    }

    func testAddAndSubtractWithCarryAcrossRegisterWidths() throws {
        let g = try guest([
            0xfa0b011f,0xd65f03c0, // sbcs xzr,x8,x11
            0x3a0b0100,0xd65f03c0, // adcs w0,w8,w11
            0x9a0b0100,0xd65f03c0, // adc x0,x8,x11
            0x5a0b0100,0xd65f03c0  // sbc w0,w8,w11
        ])
        let cpu = g.cpu, sp = cpu.x[31]
        func run(_ offset:Int,_ lhs:Int,_ rhs:Int,_ carry:Bool) throws -> Int {
            cpu.x[0] = 123
            cpu.x[8] = lhs
            cpu.x[11] = rhs
            cpu.carry = carry
            try cpu.execute(entry+offset,call:g.dispatch)
            XCTAssertEqual(cpu.x[31],sp)
            return cpu.x[0]
        }
        func flags() -> [Bool] { [cpu.negative,cpu.zero,cpu.carry,cpu.overflow] }
        XCTAssertEqual(try run(0,9,9,true),123)
        XCTAssertEqual(flags(),[false,true,true,false])
        XCTAssertEqual(try run(0,9,9,false),123)
        XCTAssertEqual(flags(),[true,false,false,false])
        XCTAssertEqual(try run(0,Int.min,0,false),123)
        XCTAssertEqual(flags(),[false,false,true,true])
        XCTAssertEqual(try run(8,0x7fffffff,0,true),0x80000000)
        XCTAssertEqual(flags(),[true,false,false,true])
        XCTAssertEqual(try run(8,-1,0,true),0)
        XCTAssertEqual(flags(),[false,true,true,false])
        XCTAssertEqual(try run(8,0x12345678,-1,true),0x12345678)
        XCTAssertEqual(flags(),[false,false,true,false])
        XCTAssertEqual(try run(16,Int.max,0,true),Int.min)
        XCTAssertEqual(flags(),[false,false,true,false])
        XCTAssertEqual(try run(24,0,0,false),0xffffffff)
        XCTAssertEqual(flags(),[false,false,false,false])
    }

    func testLibcxxOncePublishesAfterCallbackAndResetsAfterFailure() throws {
        // Increment the value at the opaque argument. The second entry
        // calls an unsupported import so the same flag can be retried.
        let g = try guest([0xf9400008,0x91000508,0xf9000008,0xd65f03c0,0x14000001])
        g.image.imports[entry+20] = "_test_unsupported_once_callback"
        let cpu = g.cpu, flag = try cpu.reserve(16), value = try cpu.reserve(8)
        func run(_ target:Int) throws {
            cpu.x[0] = flag
            cpu.x[1] = value
            cpu.x[2] = target
            try g.dispatch("__ZNSt3__111__call_onceERVmPvPFvS2_E")
        }
        XCTAssertThrowsError(try run(entry+1))
        XCTAssertThrowsError(try run(entry+16))
        XCTAssertEqual(try cpu.read(flag,8),0)
        XCTAssertEqual(try cpu.read(value,8),0)
        try run(entry)
        XCTAssertEqual(try cpu.read(flag,8),-1)
        try run(entry)
        XCTAssertEqual(try cpu.read(value,8),1)
        XCTAssertEqual(try cpu.read(flag+8,8),0)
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

    private func visibleLabel(_ g:UIKitGuest) throws -> Int {
        let controller = try g.make("UIViewController"), root = try g.make("UIView")
        let label = try g.make("UILabel")
        g.appMain = true
        g.visible = try g.make("UIWindow")
        g.navigation.current = controller
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":root]
        try g.attachView(label,to:root)
        var budget = 8
        try g.applyFrame(label,"UILabel",[8,10,100,30],0,&budget)
        g.labels[label]?.text = "Before"
        return label
    }

    func testMainGroupWaitRetainsThePresentedFrameAndResumesExactlyOnce() async throws {
        let g = try guest([
            // Save x19 and LR. Increment entered, wait forever for the group,
            // store the return status and increment resumed via saved x19.
            0xa9bf7bf3,0xf9401013,0xf9400269,0x91000529,0xf9000269,
            0xf9401400,0x92800001,0x9400000e,0xf9000660,
            0xf9400a69,0x91000529,0xf9000a69,0xa8c17bf3,0xd65f03c0,
            // Group member at +56. Its 700,002 instructions span multiple turns.
            0xf9401009,0xf1000529,0x54ffffe1,0xd65f03c0,
            // Main queue label setter at +72.
            0xf9401402,0xf9401000,0x14000002
        ])
        g.image.imports[entry+84] = "_dispatch_group_wait"
        g.image.imports[entry+88] = "_objc_msgSend$setText:"
        let label = try visibleLabel(g)
        let during = try g.make("NSString"), after = try g.make("NSString")
        g.stringValues[during] = "During"
        g.stringValues[after] = "After"
        let session = GuestSession(g)
        try enqueue(g,block(g,entry+68)) // Publish an initial frame.
        let initial = try await session.advanceIfDue()
        XCTAssertEqual(initial?.screen?.labels.first?.text,"Before")

        let cpu = g.cpu, state = try cpu.reserve(24)
        try cpu.write(state+8,99,8)
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        let lane = cpu.x[0]
        try g.dispatch("_dispatch_group_create")
        let group = cpu.x[0]
        try enqueue(g,block(g,entry+72,[label,during]))
        try enqueue(g,block(g,entry,[state,group]))
        try enqueue(g,block(g,entry+72,[label,after]))
        cpu.x[0] = group
        cpu.x[1] = lane
        cpu.x[2] = try block(g,entry+56,[350_000])
        try g.dispatch("_dispatch_group_async")

        var waitingTurns = 0
        let start = cpu.steps
        for _ in 0..<64 {
            let previous = cpu.steps
            let next = try await session.advanceIfDue()
            let frame = try XCTUnwrap(next)
            XCTAssertTrue(frame.session === session)
            XCTAssertNil(frame.stoppedReason)
            XCTAssertLessThanOrEqual(cpu.steps-previous,cpu.executionLimit)
            XCTAssertEqual(try cpu.read(state,8),1)
            if g.groups[group] == 1 {
                waitingTurns += 1
                XCTAssertTrue(frame.waitingForMain)
                XCTAssertTrue(frame.timedWork)
                XCTAssertEqual(frame.screen?.labels.first?.text,"Before")
                XCTAssertEqual(g.labels[label]?.text,"During")
                XCTAssertEqual(try cpu.read(state+8,8),99)
                XCTAssertEqual(try cpu.read(state+16,8),0)
            }
            if !frame.timedWork {
                XCTAssertEqual(frame.screen?.labels.first?.text,"After")
                break
            }
        }
        XCTAssertGreaterThanOrEqual(waitingTurns,2)
        XCTAssertEqual(g.groups[group],0)
        XCTAssertEqual(try cpu.read(state+8,8),0)
        XCTAssertEqual(try cpu.read(state+16,8),1)
        XCTAssertEqual(cpu.steps-start,700_002 + 15 + 2*4)
        XCTAssertTrue(g.scheduler.workers.isEmpty)
        XCTAssertEqual(g.pendingWorkCount,0)
        let idle = try await session.advanceIfDue()
        XCTAssertNil(idle)
    }

    func testMainGroupWaitPreservesJumpTargetAndOriginalDeadline() async throws {
        let g = try guest([
            // Save the block capture in x19. After longjmp skip the wait.
            0xa9bf7bf3,0xf9401013,0xaa1303e0,0x94000010,0xb5000100,
            0xf9400660,0xf9400a61,0x9400000d,0xf9000e60,
            0xaa1303e0,0xd28000e1,0x9400000a,0xf9001260,0xa8c17bf3,0xd65f03c0,
            // Unrelated work consumes the first turn without leaving the group.
            0xf9401009,0xf1000529,0x54ffffe1,0xd65f03c0
        ])
        g.image.imports[entry+76] = "_setjmp"
        g.image.imports[entry+80] = "_dispatch_group_wait"
        g.image.imports[entry+84] = "_longjmp"
        _ = try visibleLabel(g)
        let session = GuestSession(g,initial:try g.snapshot())
        let cpu = g.cpu, state = try cpu.reserve(40)
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        let lane = cpu.x[0]
        try g.dispatch("_dispatch_group_create")
        let group = cpu.x[0]
        try g.dispatch("_dispatch_group_enter")
        try cpu.write(state+8,group,8)
        try cpu.write(state+16,g.scheduler.now+60_000_000_000,8)
        try enqueue(g,block(g,entry,[state]))
        cpu.x[0] = lane
        cpu.x[1] = try block(g,entry+60,[150_000])
        try g.dispatch("_dispatch_async")

        let first = try await session.advanceIfDue()
        XCTAssertEqual(first?.waitingForMain,true)
        let steps = cpu.steps
        let held = try await session.tap(1234)
        XCTAssertEqual(held.steps,steps)
        XCTAssertEqual(cpu.steps,steps)
        XCTAssertEqual(try cpu.read(state+24,8),0)
        g.scheduler.timeOffset += 61_000_000_000
        let resumed = try await session.advanceIfDue()
        XCTAssertEqual(resumed?.waitingForMain,false)
        XCTAssertEqual(try cpu.read(state+24,8),1)
        XCTAssertEqual(try cpu.read(state+32,8),7)
        XCTAssertEqual(g.groups[group],1)
        XCTAssertTrue(g.scheduler.workers.isEmpty)
    }

    func testParkedMainRestartsTheLockOwnerBeforeOtherWork() async throws {
        let g = try guest([
            // Tail call the group wait from the main queue.
            0xf9401000,0x92800001,0x1400000e,
            // Hold an unfair lock across two frame boundaries.
            0xa9bf7bf3,0xf9401013,0xaa1303e0,0x9400000b,
            0xf9400669,0xf1000529,0x54ffffe1,
            0xaa1303e0,0x94000007,0xa8c17bf3,0xd65f03c0
        ])
        g.image.imports[entry+64] = "_dispatch_group_wait"
        g.image.imports[entry+68] = "_os_unfair_lock_lock"
        g.image.imports[entry+72] = "_os_unfair_lock_unlock"
        _ = try visibleLabel(g)
        let session = GuestSession(g,initial:try g.snapshot())
        let cpu = g.cpu, lock = try cpu.reserve(16)
        try cpu.write(lock+8,300_000,8)
        cpu.x[0] = 0
        cpu.x[1] = 0
        try g.dispatch("_dispatch_queue_create")
        let lane = cpu.x[0]
        try g.dispatch("_dispatch_group_create")
        let group = cpu.x[0]
        try enqueue(g,block(g,entry,[group]))
        cpu.x[0] = group
        cpu.x[1] = lane
        cpu.x[2] = try block(g,entry+12,[lock])
        try g.dispatch("_dispatch_group_async")
        for _ in 0..<2 {
            let frame = try await session.advanceIfDue()
            XCTAssertEqual(frame?.waitingForMain,true)
            let owner = try XCTUnwrap(g.scheduler.pinnedOwner)
            XCTAssertEqual(g.scheduler.order.first,owner)
            XCTAssertEqual(g.scheduler.mutexOwner[lock],owner)
            XCTAssertTrue(g.locks.contains(lock))
            XCTAssertEqual(g.groups[group],1)
        }
        let last = try await session.advanceIfDue()
        XCTAssertEqual(last?.waitingForMain,false)
        XCTAssertEqual(g.groups[group],0)
        XCTAssertNil(g.scheduler.pinnedOwner)
        XCTAssertNil(g.scheduler.mutexOwner[lock])
        XCTAssertFalse(g.locks.contains(lock))
        XCTAssertTrue(g.scheduler.workers.isEmpty)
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
        let label = try visibleLabel(g), text = try g.make("NSString")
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
