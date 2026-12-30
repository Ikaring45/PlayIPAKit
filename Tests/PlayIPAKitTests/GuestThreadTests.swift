import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestThreadTests: XCTestCase {
    private let entry = 4096

    private func guest(_ code:[UInt32],imports:[String] = []) throws -> UIKitGuest {
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        let size = code.count*4
        g.image.segments.append((entry,32,size))
        g.image.sections["__text"] = (entry,size)
        for (index,name) in imports.enumerated() { g.image.imports[entry+size+4*index] = name }
        return g
    }

    private func pthread(_ g:UIKitGuest,_ operation:String,_ arguments:Int...) throws -> Int {
        for (i,value) in arguments.enumerated() { g.cpu.x[i] = value }
        try g.dispatch("_pthread_" + operation)
        return g.cpu.x[0]
    }

    private func create(_ g:UIKitGuest,_ argument:Int) throws -> Int {
        let slot = try g.cpu.reserve(16)
        try g.cpu.write(slot,-1,8)
        try g.cpu.write(slot+8,0x1234,8)
        XCTAssertEqual(try pthread(g,"create",slot,0,entry,argument),0)
        let child = try g.cpu.read(slot,8)
        XCTAssertNotEqual(child,0)
        XCTAssertEqual(try g.cpu.read(slot+8,8),0x1234)
        return child
    }

    private func join(_ g:UIKitGuest,_ child:Int) throws -> Int {
        let slot = try g.cpu.reserve(16)
        try g.cpu.write(slot+8,0x5678,8)
        XCTAssertEqual(try pthread(g,"join",child,slot),0)
        XCTAssertEqual(try g.cpu.read(slot+8,8),0x5678)
        return try g.cpu.read(slot,8)
    }

    func testFoundationConditionWakesWorkersOnlyAfterUnlock() throws {
        // Retain the condition in x19. Workers call lock, wait, unlock and
        // return the condition pointer. Unlock checks the reacquired owner.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0x94000008,0xaa1303e0,
            0x94000007,0xaa1303e0,0x94000006,0xaa1303e0,
            0xa8c17bf3,0xd65f03c0
        ],imports:["_objc_msgSend$lock","_objc_msgSend$wait","_objc_msgSend$unlock"])
        let condition = try g.make("NSCondition")
        func call(_ selector:String) throws {
            _ = try g.foundation(selector,condition,"NSCondition",0)
        }
        XCTAssertThrowsError(try call("unlock"))
        XCTAssertThrowsError(try call("wait"))
        let a = try create(g,condition)
        XCTAssertTrue(try g.runWorker())
        let b = try create(g,condition)
        XCTAssertTrue(try g.runWorker())
        XCTAssertEqual(g.scheduler.conditions[condition]?.count,2)
        try call("lock")
        try call("signal")
        XCTAssertEqual(g.scheduler.conditions[condition]?.count,1)
        XCTAssertEqual(try g.runWorker(),false)
        try call("unlock")
        XCTAssertEqual(try join(g,a),condition)
        try call("lock")
        try call("broadcast")
        XCTAssertEqual(g.scheduler.conditions[condition]?.count,0)
        try call("unlock")
        XCTAssertEqual(try join(g,b),condition)
        XCTAssertEqual(g.recursiveLocks[condition],0)
    }

    func testGuestThreadArgumentsSharedWritesAndFullWidthReturnPointers() throws {
        // Load argument[0], write its successor into argument[1] and return &argument[1].
        let g = try guest([0xf9400009,0x91000529,0xf9000409,0x91002000,0xd65f03c0])
        let a = try g.cpu.reserve(16), b = try g.cpu.reserve(16)
        try g.cpu.write(a,0x100000010,8)
        try g.cpu.write(b,89,8)
        let first = try create(g,a), second = try create(g,b)
        XCTAssertNotEqual(first,second)
        let resultB = try join(g,second)
        let resultA = try join(g,first)
        XCTAssertEqual(resultA,a+8)
        XCTAssertEqual(resultB,b+8)
        XCTAssertEqual(try g.cpu.read(a+8,8),0x100000011)
        XCTAssertEqual(try g.cpu.read(b+8,8),90)
    }

    func testGuestThreadIdentityAndCallerStackAndRegisterIsolation() throws {
        // Save x19/LR, capture SP, pthread_self and pthread_main_np, clear v4,
        // then restore the child's frame and return the argument.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0x910003e9,0xf9000269,
            0x94000008,0xf9000660,0x94000007,0xf9000a60,
            0x4f00e404,0xaa1303e0,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_self","_pthread_main_np"])
        let cpu = g.cpu, argument = try cpu.reserve(24)
        let parent = try pthread(g,"self")
        XCTAssertEqual(try pthread(g,"main_np"),1)
        let sp = cpu.x[31]
        try cpu.write(sp-16,0x23456789,8)
        try cpu.write(sp-8,0x789abcde,8)
        try cpu.write(argument+16,-1,8)
        cpu.pc = 120
        cpu.x[19] = 321
        cpu.x[30] = 456
        cpu.fp[4] = 314
        cpu.fpHigh[4] = 159
        let child = try create(g,argument)
        XCTAssertEqual(try join(g,child),argument)
        let childSP = try cpu.read(argument,8)
        XCTAssertTrue(childSP != 0 && childSP & 15 == 0)
        XCTAssertNotEqual(child,parent)
        XCTAssertEqual(try cpu.read(argument+8,8),child)
        XCTAssertEqual(try cpu.read(argument+16,8),0)
        XCTAssertEqual(cpu.x[31],sp)
        XCTAssertEqual(try cpu.read(sp-16,8),0x23456789)
        XCTAssertEqual(try cpu.read(sp-8,8),0x789abcde)
        XCTAssertEqual(cpu.pc,120)
        XCTAssertEqual(cpu.x[19],321)
        XCTAssertEqual(cpu.x[30],456)
        XCTAssertEqual(cpu.fp[4],314)
        XCTAssertEqual(cpu.fpHigh[4],159)
        XCTAssertEqual(try pthread(g,"self"),parent)
        XCTAssertEqual(try pthread(g,"main_np"),1)
    }

    func testGuestThreadSharesTLSKeyButStartsWithIndependentValue() throws {
        // Read and record the initial value, set a child-specific pointer,
        // record the status, and return pthread_getspecific(key).
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400260,0x9400000a,0xf9000660,
            0xf9400260,0xf9400a61,0x94000007,0xf9000e60,
            0xf9400260,0x94000003,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_getspecific","_pthread_setspecific"])
        let cpu = g.cpu, argument = try cpu.reserve(32)
        let parentValue = try cpu.reserve(8), childValue = try cpu.reserve(8)
        XCTAssertEqual(try pthread(g,"key_create",argument,0),0)
        let key = try cpu.read(argument,8)
        XCTAssertEqual(try pthread(g,"setspecific",key,parentValue),0)
        try cpu.write(argument+8,-1,8)
        try cpu.write(argument+16,childValue,8)
        try cpu.write(argument+24,-1,8)
        let child = try create(g,argument)
        XCTAssertEqual(try join(g,child),childValue)
        XCTAssertEqual(try cpu.read(argument+8,8),0)
        XCTAssertEqual(try cpu.read(argument+24,8),0)
        XCTAssertEqual(try pthread(g,"getspecific",key),parentValue)
        XCTAssertEqual(try pthread(g,"key_delete",key),0)
    }

    func testGuestThreadKeyDestructorRunsOnceWithChildValue() throws {
        let g = try guest([
            // Tail-call pthread_setspecific(argument[0], argument[1]).
            0xf9400401,0xf9400000,0x14000005,
            // Destructor at entry+12 increments the supplied counter.
            0xf9400009,0x91000529,0xf9000009,0xd65f03c0
        ],imports:["_pthread_setspecific"])
        let cpu = g.cpu, argument = try cpu.reserve(32)
        let childCounter = argument+16, parentCounter = argument+24
        XCTAssertEqual(try pthread(g,"key_create",argument,entry+12),0)
        let key = try cpu.read(argument,8)
        try cpu.write(argument+8,childCounter,8)
        XCTAssertEqual(try pthread(g,"setspecific",key,parentCounter),0)
        let child = try create(g,argument)
        XCTAssertEqual(try join(g,child),0)
        XCTAssertEqual(try cpu.read(childCounter,8),1)
        XCTAssertEqual(try cpu.read(parentCounter,8),0)
        XCTAssertEqual(try pthread(g,"getspecific",key),parentCounter)
        XCTAssertEqual(try pthread(g,"key_delete",key),0)
    }

    func testGuestPthreadExitReturnsPointerWithoutFallingThrough() throws {
        // pthread_exit(argument+8) must skip the store and ordinary return.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0x91002000,0x94000005,
            0xf9000260,0xd2800000,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_exit"])
        let argument = try g.cpu.reserve(16)
        try g.cpu.write(argument,77,8)
        let child = try create(g,argument)
        XCTAssertEqual(try join(g,child),argument+8)
        XCTAssertEqual(try g.cpu.read(argument,8),77)
    }

    private func waitingGuest(_ wait:String) throws -> UIKitGuest {
        // x19 points into the parent's stack: semaphore, progress, wait result.
        // Increment progress once before waiting, then save the return status
        // and increment again using the value the parent left while suspended.
        try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400669,0x91000529,0xf9000669,
            0xf9400260,0x92800001,0x94000008,
            0xf9000a60,0xf9400669,0x91000529,0xf9000669,
            0xaa1303e0,0xa8c17bf3,0xd65f03c0
        ],imports:[wait])
    }

    func testParentInterpreterSchedulesTwoComputeBoundChildrenBeforeJoining() throws {
        // Each child decrements x9 in a flags-dependent loop, stores zero
        // through x0, then returns. The parent executes no scheduling calls.
        let worker:[UInt32] = [0xd2817709,0xf1000529,0x54ffffe1,0xf9000009,0xd65f03c0]
        let g = try guest(worker + [UInt32](repeating:0xd503201f,count:4200) + [0xd65f03c0])
        let a = try g.cpu.reserve(16)
        try g.cpu.write(a,-1,8)
        try g.cpu.write(a+8,-1,8)
        let first = try create(g,a), second = try create(g,a+8)
        try g.cpu.execute(entry+worker.count*4,call:g.dispatch)
        XCTAssertTrue((g.scheduler.workers[first]?.slices ?? 0) > 1)
        XCTAssertTrue((g.scheduler.workers[second]?.slices ?? 0) > 0)
        XCTAssertEqual(try g.cpu.read(a,8),-1)
        XCTAssertEqual(try join(g,first),a)
        XCTAssertEqual(try join(g,second),a+8)
        XCTAssertEqual(try g.cpu.read(a,8),0)
        XCTAssertEqual(try g.cpu.read(a+8,8),0)
    }

    func testThreadSelectorPassesReceiverSelectorAndObjectToARM64() throws {
        for (background,wait) in [(false,false),(true,false),(false,true),(true,true)] {
            // str x1,[x0,#16] / str x2,[x0,#24] / ret
            let g = try guest([0xf9000801,0xf9000c02,0xd65f03c0])
            let target = try g.make("Consumer"), token = try g.make("NSObject")
            g.argv = g.cpu.x[31]
            g.initializedClasses.insert(8320) // No +initialize method in this fixture.
            g.classes[8320] = "Consumer"
            g.classIDs["Consumer"] = 8320
            g.addedMethods["Consumer"] = ["consume:":entry]
            let sel = try g.registerSelector("consume:")
            _ = try g.foundation("mainThread",0,"NSThread",0)
            let thread = g.cpu.x[0]
            g.inBackgroundBlock = background
            g.currentQueue = background ? 5000 : 0
            g.cpu.x[0] = target
            g.cpu.x[1] = try g.registerSelector("performSelector:onThread:withObject:waitUntilDone:")
            g.cpu.x[2] = sel
            g.cpu.x[3] = thread
            g.cpu.x[4] = token
            g.cpu.x[5] = wait ? 1 : 0
            try g.dispatch("_objc_msgSend")
            XCTAssertEqual(g.pendingWorkCount,wait ? 0 : 1)
            XCTAssertEqual(try g.cpu.read(target+24,8),wait ? token : 0)
            try g.drainBlocks()
            XCTAssertEqual(try g.cpu.read(target+16,8),sel)
            XCTAssertEqual(try g.cpu.read(target+24,8),token)
            XCTAssertEqual(g.inBackgroundBlock,background)
            XCTAssertThrowsError(try g.performOnThread(target,selector:sel,thread:0,object:token,wait:false))
        }
    }

    func testOnlyAnIdleMainQueueCanReleaseAWaiter() throws {
        for background in [false,true] {
            let g = try guest([0xd65f03c0]), cpu = g.cpu
            let block = try cpu.reserve(64)
            try cpu.write(block+16,entry,8)
            try cpu.write(block+24,block+40,8)
            try cpu.write(block+48,40,8)
            g.image.imports[8192] = "__dispatch_main_q"
            try g.dispatch("_dispatch_group_create")
            let group = cpu.x[0]
            cpu.x[1] = 8192
            cpu.x[2] = block
            try g.dispatch("_dispatch_group_async")
            g.inBackgroundBlock = background
            g.currentQueue = background ? 5000 : 0
            cpu.x[0] = group
            cpu.x[1] = -1
            if background {
                try g.dispatch("_dispatch_group_wait")
                XCTAssertEqual(g.groups[group],0)
                XCTAssertEqual(g.pendingWorkCount,0)
            } else {
                XCTAssertThrowsError(try g.dispatch("_dispatch_group_wait"))
                XCTAssertEqual(g.groups[group],1)
                XCTAssertEqual(g.pendingWorkCount,1)
            }
            XCTAssertEqual(g.inBackgroundBlock,background)
            XCTAssertEqual(g.currentQueue,background ? 5000 : 0)
        }
    }

    func testBlockedCallbacksReleaseOnlyConcurrentQueues() throws {
        for variant in ["serial","global","concurrent","qos"] {
            let g = try guest([0xd65f03c0]), cpu = g.cpu
            let attr = 8200
            g.image.imports[attr] = "__dispatch_queue_attr_concurrent"
            if variant == "global" {
                cpu.x[0] = 17
                try g.dispatch("_dispatch_get_global_queue")
            } else {
                cpu.x[0] = attr
                if variant == "qos" {
                    cpu.x[1] = 17
                    try g.dispatch("_dispatch_queue_attr_make_with_qos_class")
                }
                cpu.x[1] = variant == "serial" ? 0 : cpu.x[0]
                cpu.x[0] = 0
                try g.dispatch("_dispatch_queue_create")
            }
            let queue = cpu.x[0], block = try cpu.reserve(64)
            try cpu.write(block+16,entry,8)
            try cpu.write(block+24,block+40,8)
            try cpu.write(block+48,40,8)
            try g.dispatch("_dispatch_group_create")
            let group = cpu.x[0]
            cpu.x[1] = queue
            cpu.x[2] = block
            try g.dispatch("_dispatch_group_async")
            g.currentQueue = queue
            g.inBackgroundBlock = true
            cpu.x[0] = group
            cpu.x[1] = -1
            if variant == "serial" {
                XCTAssertThrowsError(try g.dispatch("_dispatch_group_wait"))
                XCTAssertEqual(g.groups[group],1)
                XCTAssertEqual(g.pendingWorkCount,1)
            } else {
                try g.dispatch("_dispatch_group_wait")
                XCTAssertEqual(cpu.x[0],0)
                XCTAssertEqual(g.groups[group],0)
                XCTAssertEqual(g.pendingWorkCount,0)
            }
            XCTAssertEqual(g.currentQueue,queue)
        }
    }

    func testDispatchGroupWaitRunsChildAndHandlesDeadlines() throws {
        let g = try guest([0x14000001],imports:["_dispatch_group_leave"])
        try g.dispatch("_dispatch_group_create")
        let group = g.cpu.x[0]
        func wait(_ deadline:Int) throws -> Int {
            g.cpu.x[0] = group
            g.cpu.x[1] = deadline
            try g.dispatch("_dispatch_group_wait")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try wait(0),0)
        g.cpu.x[0] = group
        try g.dispatch("_dispatch_group_enter")
        XCTAssertEqual(try wait(0),1)
        let deadline = g.scheduler.now + 30_000_000_000
        XCTAssertEqual(try wait(deadline),1)
        XCTAssertGreaterThanOrEqual(g.scheduler.now,deadline)
        XCTAssertThrowsError(try wait(-1))
        let child = try create(g,group)
        XCTAssertEqual(try wait(-1),0)
        _ = try join(g,child)
        XCTAssertEqual(g.groups[group],0)
    }

    func testDispatchGroupReuseDoesNotRecaptureReleasedWorker() throws {
        let g = try guest([0xf9400401,0xf9400000,0x14000001],imports:["_dispatch_group_wait"])
        try g.dispatch("_dispatch_group_create")
        let group = g.cpu.x[0], arg = try g.cpu.reserve(16)
        try g.cpu.write(arg,group,8)
        try g.cpu.write(arg+8,-1,8)
        try g.dispatch("_dispatch_group_enter")
        let child = try create(g,arg)
        XCTAssertTrue(try g.runWorker())
        XCTAssertNotNil(g.scheduler.workers[child]?.wait)
        g.cpu.x[0] = group
        try g.dispatch("_dispatch_group_leave")
        g.cpu.x[0] = group
        try g.dispatch("_dispatch_group_enter")
        XCTAssertEqual(try join(g,child),0)
        XCTAssertEqual(g.groups[group],1)
    }

    func testJoinAdvancesIdleGuestToChildSemaphoreTimeout() throws {
        // child reads the semaphore and absolute timeout, tail-calls wait.
        let g = try guest([0xf9400401,0xf9400000,0x14000001],imports:["_dispatch_semaphore_wait"])
        let arg = try g.cpu.reserve(16)
        g.cpu.x[0] = 0
        try g.dispatch("_dispatch_semaphore_create")
        let sem = g.cpu.x[0], deadline = g.scheduler.now + 30_000_000_000
        try g.cpu.write(arg,sem,8)
        try g.cpu.write(arg+8,deadline,8)
        let child = try create(g,arg)
        XCTAssertEqual(try join(g,child),1)
        XCTAssertTrue(g.scheduler.now >= deadline)
        g.cpu.x[0] = sem
        try g.dispatch("_dispatch_semaphore_signal")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestThreadRejectsBadAttributesAndReclaimsDetachedStack() throws {
        let g = try guest([0xd65f03c0])
        let slot = try g.cpu.reserve(8), attr = try g.cpu.reserve(64)
        XCTAssertEqual(try pthread(g,"create",slot,attr,entry,0),22)
        XCTAssertEqual(try pthread(g,"create",slot,0,entry+4,0),22)
        XCTAssertEqual(g.scheduler.stackBytes,0)
        XCTAssertEqual(try pthread(g,"attr_init",attr),0)
        XCTAssertEqual(try pthread(g,"attr_setdetachstate",attr,2),0)
        XCTAssertEqual(try pthread(g,"create",slot,attr,entry,0),0)
        let handle = try g.cpu.read(slot,8)
        XCTAssertEqual(try pthread(g,"join",handle,0),22)
        XCTAssertTrue(try g.runWorker())
        XCTAssertEqual(g.scheduler.stackBytes,0)
        XCTAssertEqual(try pthread(g,"join",handle,0),3)
    }

    func testMachSemaphoreResumesChildAtInstructionAfterWait() throws {
        let g = try waitingGuest("_semaphore_wait"), cpu = g.cpu
        let sp = cpu.x[31], argument = sp-32
        cpu.x[31] = argument
        defer { cpu.x[31] = sp }
        try cpu.write(argument,0,8)
        try cpu.write(argument+8,0,8)
        try cpu.write(argument+16,-1,8)
        cpu.x[0] = g.guestTask.name
        cpu.x[1] = argument
        cpu.x[2] = 0
        cpu.x[3] = 0
        try g.dispatch("_semaphore_create")
        XCTAssertEqual(cpu.x[0],0)
        let port = try cpu.read(argument,4)
        let child = try create(g,argument)
        XCTAssertTrue(try g.runWorker())
        XCTAssertTrue(g.scheduler.workers[child]?.wait != nil)
        XCTAssertEqual(try cpu.read(argument+8,8),1)
        XCTAssertEqual(try cpu.read(argument+16,8),-1)
        XCTAssertEqual(try g.runWorker(),false)
        try cpu.write(argument+8,40,8)
        cpu.x[0] = port
        try g.dispatch("_semaphore_signal")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertTrue(try g.runWorker())
        XCTAssertEqual(try cpu.read(argument+8,8),41)
        XCTAssertEqual(try cpu.read(argument+16,8),0)
        XCTAssertEqual(try join(g,child),argument)
        XCTAssertEqual(cpu.x[31],argument)
        cpu.x[0] = port
        cpu.x[1] = 0
        try g.dispatch("_semaphore_timedwait")
        XCTAssertEqual(cpu.x[0],49)
    }

    func testTwoParkedDispatchWorkersWakeInSignalOrder() throws {
        let g = try waitingGuest("_dispatch_semaphore_wait"), cpu = g.cpu
        let sp = cpu.x[31], a = sp-64, b = sp-32
        cpu.x[31] = a
        defer { cpu.x[31] = sp }
        for argument in [a,b] {
            cpu.x[0] = 0
            try g.dispatch("_dispatch_semaphore_create")
            try cpu.write(argument,cpu.x[0],8)
            try cpu.write(argument+8,0,8)
            try cpu.write(argument+16,-1,8)
        }
        let first = try create(g,a), second = try create(g,b)
        XCTAssertTrue(try g.runWorker())
        XCTAssertTrue(try g.runWorker())
        for (child,argument) in [(first,a),(second,b)] {
            XCTAssertTrue(g.scheduler.workers[child]?.wait != nil)
            XCTAssertEqual(try cpu.read(argument+8,8),1)
            XCTAssertEqual(try cpu.read(argument+16,8),-1)
        }
        func wake(_ argument:Int) throws {
            cpu.x[0] = try cpu.read(argument,8)
            try g.dispatch("_dispatch_semaphore_signal")
            XCTAssertTrue(cpu.x[0] != 0)
            XCTAssertTrue(try g.runWorker())
            XCTAssertEqual(try cpu.read(argument+8,8),2)
            XCTAssertEqual(try cpu.read(argument+16,8),0)
        }
        try wake(b)
        XCTAssertEqual(try join(g,second),b)
        XCTAssertTrue(g.scheduler.workers[first]?.wait != nil)
        XCTAssertEqual(try cpu.read(a+8,8),1)
        XCTAssertEqual(try cpu.read(a+16,8),-1)
        try wake(a)
        XCTAssertEqual(try join(g,first),a)
        XCTAssertEqual(try cpu.read(b+8,8),2)
        XCTAssertEqual(cpu.x[31],a)
    }

    func testContendedGuestMutexParksUntilOwnerUnlocks() throws {
        // Record trylock, lock and unlock statuses at offsets 8, 16 and 24.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400260,0x9400000b,0xf9000660,
            0xf9400260,0x94000009,0xf9000a60,
            0xf9400260,0x94000007,0xf9000e60,
            0xaa1303e0,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_mutex_trylock","_pthread_mutex_lock","_pthread_mutex_unlock"])
        let cpu = g.cpu, mutex = try cpu.reserve(64), argument = try cpu.reserve(32)
        try cpu.write(argument,mutex,8)
        for offset in [8,16,24] { try cpu.write(argument+offset,-1,8) }
        XCTAssertEqual(try pthread(g,"mutex_init",mutex,0),0)
        XCTAssertEqual(try pthread(g,"mutex_lock",mutex),0)
        let child = try create(g,argument)
        XCTAssertTrue(try g.runWorker())
        XCTAssertTrue(g.scheduler.workers[child]?.wait != nil)
        XCTAssertEqual(try cpu.read(argument+8,8),16)
        XCTAssertEqual(try cpu.read(argument+16,8),-1)
        XCTAssertEqual(try g.runWorker(),false)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        XCTAssertEqual(try join(g,child),argument)
        XCTAssertEqual(try cpu.read(argument+16,8),0)
        XCTAssertEqual(try cpu.read(argument+24,8),0)
        XCTAssertEqual(try pthread(g,"mutex_trylock",mutex),0)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),0)
    }

    private func conditionFixture(_ g:UIKitGuest) throws -> (Int,Int,Int) {
        let mutex = try g.cpu.reserve(64), condition = try g.cpu.reserve(64)
        let argument = try g.cpu.reserve(40)
        try g.cpu.write(argument,mutex,8)
        try g.cpu.write(argument+8,condition,8)
        for offset in [16,24,32] { try g.cpu.write(argument+offset,-1,8) }
        XCTAssertEqual(try pthread(g,"mutex_init",mutex,0),0)
        XCTAssertEqual(try pthread(g,"cond_init",condition,0),0)
        return (mutex,condition,argument)
    }

    func testRelativeConditionTimeoutAndInvalidTimespecKeepMutexOwnership() throws {
        let g = try guest([0xd65f03c0])
        let (mutex,condition,_) = try conditionFixture(g)
        let duration = try g.cpu.reserve(16)
        for (nanoseconds,expected) in [(0,60),(-1,22),(1_000_000_000,22)] {
            try g.cpu.write(duration,0,8)
            try g.cpu.write(duration+8,nanoseconds,8)
            XCTAssertEqual(try pthread(g,"mutex_lock",mutex),0)
            XCTAssertEqual(try pthread(g,"cond_timedwait_relative_np",condition,mutex,duration),expected)
            XCTAssertEqual(g.scheduler.mutexOwner[mutex],g.threadID)
            XCTAssertEqual(g.mutexDepth[mutex],1)
            XCTAssertEqual(g.scheduler.conditions[condition]?.count ?? 0,0)
            XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        }
        XCTAssertEqual(try pthread(g,"cond_destroy",condition),0)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),0)
    }

    func testRelativeConditionWorkerWaitsForSignalAndMutexReacquisition() throws {
        // Lock, wait with the timespec pointer at +16, save the result at
        // +24 and return the result of unlocking the reacquired mutex.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400260,0x9400000a,
            0xf9400660,0xf9400261,0xf9400a62,0x94000007,
            0xf9000e60,0xf9400260,0x94000005,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_mutex_lock","_pthread_cond_timedwait_relative_np","_pthread_mutex_unlock"])
        let (mutex,condition,argument) = try conditionFixture(g)
        let duration = try g.cpu.reserve(16)
        try g.cpu.write(duration,60,8)
        try g.cpu.write(duration+8,0,8)
        try g.cpu.write(argument+16,duration,8)
        let child = try create(g,argument)
        XCTAssertTrue(try g.runWorker())
        XCTAssertTrue(g.scheduler.workers[child]?.wait != nil)
        XCTAssertEqual(try pthread(g,"mutex_trylock",mutex),0)
        XCTAssertEqual(try pthread(g,"cond_signal",condition),0)
        XCTAssertFalse(try g.runWorker())
        XCTAssertEqual(try g.cpu.read(argument+24,8),-1)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        XCTAssertEqual(try join(g,child),0)
        XCTAssertEqual(try g.cpu.read(argument+24,8),0)
        XCTAssertEqual(try pthread(g,"cond_destroy",condition),0)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),0)
    }

    func testSignalledConditionReacquiresMutexBeforeReturning() throws {
        // Lock, wait on the condition, then yield while owning the mutex so
        // the parent can test ownership before the worker unlocks and exits.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400260,0x9400000d,0xf9000a60,
            0xf9400660,0xf9400261,0x9400000a,0xf9000e60,0x94000009,
            0xf9400260,0x94000008,0xf9001260,
            0xaa1303e0,0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_mutex_lock","_pthread_cond_wait","_pthread_yield_np","_pthread_mutex_unlock"])
        let (mutex,condition,argument) = try conditionFixture(g)
        let child = try create(g,argument)
        XCTAssertTrue(try g.runWorker())
        XCTAssertTrue(g.scheduler.workers[child]?.wait != nil)
        XCTAssertEqual(try g.cpu.read(argument+16,8),0)
        XCTAssertEqual(try pthread(g,"cond_destroy",condition),16)
        XCTAssertEqual(try pthread(g,"mutex_trylock",mutex),0)
        XCTAssertEqual(try pthread(g,"cond_signal",condition),0)
        XCTAssertEqual(try g.runWorker(),false)
        XCTAssertEqual(try g.cpu.read(argument+24,8),-1)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        XCTAssertTrue(try g.runWorker())
        XCTAssertEqual(try g.cpu.read(argument+24,8),0)
        XCTAssertEqual(try g.cpu.read(argument+32,8),-1)
        XCTAssertEqual(try pthread(g,"mutex_trylock",mutex),16)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),1)
        XCTAssertEqual(try join(g,child),argument)
        XCTAssertEqual(try g.cpu.read(argument+32,8),0)
        XCTAssertEqual(try pthread(g,"cond_destroy",condition),0)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),0)
    }

    func testChildCannotWaitOnOrUnlockParentsMutex() throws {
        // The child attempts both operations without acquiring the mutex.
        let g = try guest([
            0xa9bf7bf3,0xaa0003f3,0xf9400660,0xf9400261,0x94000007,
            0xf9000a60,0xf9400260,0x94000005,0xf9000e60,
            0xa8c17bf3,0xd65f03c0
        ],imports:["_pthread_cond_wait","_pthread_mutex_unlock"])
        let (mutex,condition,argument) = try conditionFixture(g)
        XCTAssertEqual(try pthread(g,"mutex_lock",mutex),0)
        let child = try create(g,argument)
        XCTAssertEqual(try join(g,child),1)
        XCTAssertEqual(try g.cpu.read(argument+16,8),1)
        XCTAssertEqual(try g.cpu.read(argument+24,8),1)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),16)
        XCTAssertEqual(try pthread(g,"mutex_unlock",mutex),0)
        XCTAssertEqual(try pthread(g,"cond_destroy",condition),0)
        XCTAssertEqual(try pthread(g,"mutex_destroy",mutex),0)
    }
}
