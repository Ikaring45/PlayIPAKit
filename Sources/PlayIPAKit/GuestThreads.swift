import Foundation

// A guest thread never owns a host thread. Its stack stays addressable when
// another ARM64 context is running. The image, object graph and heap are shared.
final class GuestThread {
    typealias Poll = (UIKitGuest) throws -> Int?
    let handle:Int, number:Int, base:Int, size:Int
    var detached:Bool
    var joining = false
    var result:Int?
    var registers = GuestCPU.Registers()
    var specific = [Int:Int]()
    var tlvHandlers = [(Int,Int)]()
    var bindings = [(key:Int,value:Int)]()
    var errnoSlot = 0
    var canvases = [GuestArtwork.Canvas]()
    var wait:Poll?
    var deadline = -1
    var slices = 0
    var pausedForFrame = false
    struct MessageBatch {
        let items:ArraySlice<Int>, selector:Int, argument:Int, link:Int
    }
    var messageBatches = [MessageBatch]()
    struct ApplyFrame {
        let count:Int, context:Int, entry:Int, link:Int
        let queue:Int, label:String, previous:Int, previousLabel:String
        var index = 0
    }
    var applyFrames = [ApplyFrame]()
    var dispatchBlock:UIKitGuest.WorkItem?

    init(_ handle:Int,_ number:Int,_ size:Int,_ detached:Bool) {
        self.handle = handle
        self.number = number
        self.size = size
        self.detached = detached
        base = 0x800000000 + (number << 24)
        registers.base = base
        registers.x[31] = base+size-256
    }
}

final class GuestCondition {
    var signalled = false
    var deadline = -1
}

final class GuestScheduler {
    var policies = [Int:(policy:Int,priority:Int)]()
    var active:GuestThread?
    var workers = [Int:GuestThread]()
    var order = [Int]()
    // The next frame must resume this critical section before running
    // any other guest code, even if its dispatch group has finished.
    var pinnedOwner:Int?
    var serial = 1
    var stackBytes = 0
    var mutexOwner = [Int:Int]()
    final class SharedMutex {
        var readers = Set<Int>()
        var writer:Int?
        var waiting = 0
    }
    var sharedMutexes = [Int:SharedMutex]()
    var needsPoll = false
    var nextApply = 0
    // Time advanced only while all runnable guest contexts are blocked.
    var timeOffset = 0
    var now:Int {
        min(Int.max-timeOffset,Int(clamping:DispatchTime.now().uptimeNanoseconds)) + timeOffset
    }
    var conditions = [Int:[GuestCondition]]()
    var names = [Int:String]()
}

extension UIKitGuest {
    var threadID:Int {
        if let thread = scheduler.active { return thread.handle }
        if let job = swiftTasks.active, inBackgroundBlock { return job.handle }
        return 1
    }
    var localThreadID:Int { scheduler.active?.handle ?? (inBackgroundBlock ? 0 : 1) }

    private func scheduleWorker() {
        if cpu.onThreadTick == nil {
            cpu.onThreadTick = { [weak self] in _ = try self?.runWorker(automatic:true) }
        }
        cpu.nextThreadTick = cpu.steps
    }

    private func hasWorkerCapacity(_ stack:Int) -> Bool {
        scheduler.stackBytes <= (48<<20)-stack &&
        scheduler.workers.count < 128 && scheduler.order.count + (scheduler.active == nil ? 0 : 1) < 32 &&
        scheduler.serial < 4096
    }

    private func allocateWorker(_ entry:Int,_ argument:Int,stack:Int,detached:Bool) throws -> GuestThread {
        let handle = try cpu.reserve(256)
        try cpu.write(handle,0x54485244,8)
        scheduler.serial += 1
        let thread = GuestThread(handle,scheduler.serial,stack,detached)
        thread.registers.pc = entry
        thread.registers.x[0] = argument
        cpu.newStack(thread.base,size:thread.size)
        scheduler.stackBytes += thread.size
        scheduler.workers[handle] = thread
        return thread
    }

    // Run the selected block immediately. A wait leaves its stack, queue and
    // return PC on the detached worker until a later scheduler turn.
    func startDispatchWorker(_ block:WorkItem) throws {
        let stack = 512<<10
        guard scheduler.active == nil, block.dispatchBlock, !block.main, block.entry != 0,
              image.containsInstruction(block.entry) || image.imports[block.entry] != nil else {
            throw Stop("非同期ブロックを開始できません")
        }
        guard hasWorkerCapacity(stack) else { throw Stop("非同期スレッドの上限") }
        let thread = try allocateWorker(block.entry,block.context,stack:stack,detached:true)
        thread.dispatchBlock = block
        if let argument = block.argument { thread.registers.x[1] = argument }
        if let pair = block.additional { thread.registers.x[2] = pair.0; thread.registers.x[3] = pair.1 }
        scheduler.order.insert(thread.handle,at:0)
        scheduleWorker()
        try runWorker()
    }

    private func createWorker() throws {
        let x = cpu.x
        guard x[0] != 0, image.containsInstruction(x[2]) else {
            cpu.x[0] = 22
            return
        }
        guard let options = try? guestThreadAttributes(x[1]) else { cpu.x[0] = 22; return }
        guard (16384...8<<20).contains(options.stack), (0...8<<20).contains(options.guardSize),
              hasWorkerCapacity(options.stack) else {
            cpu.x[0] = 35
            return
        }
        // Validate the output location before publishing any runnable work.
        try cpu.write(x[0],cpu.read(x[0],8),8)
        let thread = try allocateWorker(x[2],x[3],stack:options.stack,detached:options.detached)
        scheduler.order.append(thread.handle)
        try cpu.write(x[0],thread.handle,8)
        cpu.x[0] = 0
        scheduleWorker()
    }

    private func exchangeWorker(_ thread:GuestThread) throws {
        try cpu.exchange(&thread.registers)
        swap(&thread.specific,&threadValues)
        swap(&thread.bindings,&taskBindings)
        swap(&thread.errnoSlot,&guestErrno)
        swap(&thread.canvases,&artwork.active)
    }

    private func finishThreadKeys() throws {
        var count = 0
        while let (entry,value) = scheduler.active?.tlvHandlers.popLast() {
            guard count < 16384 else { throw Stop("スレッド終了処理の上限") }
            try runBlockHelper(entry,value,0)
            count += 1
        }
        for _ in 0..<4 {
            var called = false
            for key in threadValues.keys.sorted() {
                guard let entry = threadKeys[key], entry != 0, let value = threadValues[key], value != 0 else { continue }
                threadValues[key] = nil
                try runBlockHelper(entry,value,0)
                called = true
            }
            if !called { break }
        }
    }

    // Run at most one ready thread. A parked thread holds its return PC and
    // an operation that consumes a wake-up exactly once, without replaying a call.
    @discardableResult
    func runWorker(until sliceEnd:Int? = nil,automatic:Bool = false) throws -> Bool {
        guard scheduler.active == nil else { return false }
        defer { cpu.nextThreadTick = scheduler.order.isEmpty ? Int.max : cpu.steps+2048 }
        for _ in 0..<scheduler.order.count {
            let handle = scheduler.order.removeFirst()
            guard let thread = scheduler.workers[handle] else { continue }
            // A periodic tick during a main callback must not immediately
            // resume the long dispatch job that yielded space for it.
            // An explicit join, lock wait or frame drain can resume it.
            if automatic && (thread.pausedForFrame || (waitingForDisplayGroup && thread.dispatchBlock != nil)) {
                scheduler.order.append(handle)
                continue
            }
            if let owner = scheduler.pinnedOwner {
                guard handle == owner, thread.wait == nil else { throw Stop("待機中のロック所有者が不正です") }
                scheduler.pinnedOwner = nil
            }
            if let poll = thread.wait {
                guard let result = try poll(self) else {
                    scheduler.order.append(handle)
                    continue
                }
                thread.wait = nil
                thread.deadline = -1
                thread.registers.x[0] = result
            }
            let saved = (currentQueue,currentQueueLabel,inBackgroundBlock,swiftTasks.active)
            try exchangeWorker(thread)
            scheduler.active = thread
            swiftTasks.active = nil
            currentQueue = thread.applyFrames.last?.queue ?? thread.dispatchBlock?.queue ?? 0
            currentQueueLabel = thread.applyFrames.last?.label ?? thread.dispatchBlock?.label ?? "guest.pthread"
            inBackgroundBlock = true
            // Once there is a visible frame, pause long background callbacks
            // at the next frame boundary. A synchronous wait or a main-thread
            // tick must still make progress even after the boundary. The
            // worker retains its queue and stack until the actual return.
            if thread.dispatchBlock == nil {
                cpu.nextThreadTick = cpu.steps + 2048
            } else if thread.pausedForFrame && cpu.interpreterDepth > 0 {
                // A synchronous wait may depend on a different worker or on
                // a block still in the queue. Give both a turn before running
                // more of the already paused job.
                cpu.nextThreadTick = cpu.steps + 16_384
            } else if cpu.interpreterDepth == 0, let deadline = frameDeadline {
                let end = min(sliceEnd ?? deadline,deadline)
                cpu.nextThreadTick = end > cpu.steps ? end : cpu.steps + 2048
            } else {
                cpu.nextThreadTick = Int.max
            }
            thread.slices += 1
            var failure:Error?
            do {
                try cpu.resume(worker:true,call:dispatch)
                // A nested synchronous callback cannot park its Swift stack
                // to wait on a preempted dispatch worker. Give the owner of
                // an unfair lock short extensions to finish its critical
                // section. Never skip explicit waits or reset the event cap.
                while thread.dispatchBlock != nil, cpu.pc != 0, thread.wait == nil,
                      locks.contains(where:{ scheduler.mutexOwner[$0] == handle }) {
                    if cpu.interpreterDepth == 0, waitingForDisplayGroup, shouldPresentEvent {
                        scheduler.pinnedOwner = handle
                        break
                    }
                    cpu.nextThreadTick = cpu.steps + 2048
                    try cpu.resume(worker:true,call:dispatch)
                }
                thread.pausedForFrame = thread.dispatchBlock != nil && thread.wait == nil &&
                    cpu.pc != 0 && cpu.steps >= cpu.nextThreadTick && frameDeadline != nil
                if cpu.pc == 0 && thread.wait == nil {
                    thread.result = cpu.x[0]
                    if let block = thread.dispatchBlock { try dispatchCompleted(block) }
                    try finishThreadKeys()
                }
            } catch { failure = error }
            try exchangeWorker(thread)
            scheduler.active = nil
            (currentQueue,currentQueueLabel,inBackgroundBlock,swiftTasks.active) = saved
            if let failure {
                throw Stop("ゲストスレッド " + String(thread.number) + "・" + String(cpu.steps) +
                           " ステップ\n" + (failure.localizedDescription))
            }
            if thread.result != nil {
                if thread.joining { scheduler.needsPoll = true }
                tls[handle] = nil
                guestTask.endThread(handle)
                cpu.releaseStack(thread.base)
                scheduler.stackBytes -= thread.size
                thread.specific.removeAll()
                thread.canvases.removeAll()
                thread.bindings.removeAll()
                if thread.detached { scheduler.workers[handle] = nil }
            } else if scheduler.pinnedOwner == handle {
                scheduler.order.insert(handle,at:0)
            } else { scheduler.order.append(handle) }
            return true
        }
        scheduler.needsPoll = false
        return false
    }

    func workerDue(by tick:Int) -> Bool {
        if scheduler.order.isEmpty { return false }
        return scheduler.needsPoll || scheduler.order.contains { handle in
            guard let t = scheduler.workers[handle] else { return false }
            return t.wait == nil || (t.deadline != -1 && t.deadline <= tick)
        }
    }

    // Between worker quanta offer the queue one runnable item. Never sleep
    // the host or run a callback from a queue already on the waiting stack.
    final class WaitBudget {
        var remaining = 8192
        var idleBudget:Int?
    }
    func waitOnMain(deadline:Int = -1,budget:WaitBudget = WaitBudget(),until done:() -> Bool) throws {
        while budget.remaining > 0 {
            if done() { return }
            budget.remaining -= 1
            let ran = try runWorker()
            if done() { return }
            if hasQueueTimers {
                try dueWork(now:scheduler.now)
            }
            let before = cpu.steps, count = pendingWorkCount
            if count != 0 { try cooperate { done() || cpu.steps != before || pendingWorkCount != count } }
            if !ran && before == cpu.steps && count == pendingWorkCount {
                if done() { return }
                let now = scheduler.now
                var next = deadline > now ? deadline : nil
                for id in scheduler.order {
                    if let due = scheduler.workers[id]?.deadline, due > now {
                        next = min(next ?? due,due)
                    }
                }
                // A delayed signal may precede the timeout. Never sleep the
                // interpreter or fire an event past a pending timeout.
                if let queued = nextQueueDeadline, queued > now {
                    next = min(next ?? queued,queued)
                }
                // At an otherwise idle wait, admit up to one batch of held
                // completions. Retries submitted by those callbacks must not
                // turn an indefinite wait into an unbounded resubmit loop.
                if let due = nextDenialDeadline(), due < (next ?? Int.max) {
                    let available = budget.idleBudget ?? deferredTaskCount
                    if available > 0 {
                        budget.idleBudget = available-1
                        if due > now { scheduler.timeOffset += due-now }
                        resumeDeniedTasks()
                        continue
                    }
                }
                if let next { scheduler.timeOffset += next-now }
                else if !workerDue(by:now) { return }
            }
        }
        throw Stop("スレッド待機の実行上限")
    }

    func parkWorker(deadline:Int = -1,_ poll:@escaping GuestThread.Poll) throws {
        guard let thread = scheduler.active, cpu.atWorkerRoot, thread.wait == nil else {
            throw Stop("ネストしたコールバック内でスレッドが待機しました")
        }
        thread.deadline = deadline
        thread.wait = poll
        cpu.nextThreadTick = cpu.steps
    }

    private func joinWorker(_ handle:Int,_ output:Int) throws {
        if handle == threadID { cpu.x[0] = 11; return }
        guard let target = scheduler.workers[handle] else { cpu.x[0] = 3; return }
        guard !target.detached, !target.joining else { cpu.x[0] = 22; return }
        target.joining = true
        let done:GuestThread.Poll = { guest in
            guard let result = guest.scheduler.workers[handle]?.result else { return nil }
            if output != 0 { try guest.cpu.write(output,result,8) }
            guest.scheduler.workers[handle] = nil
            return 0
        }
        if scheduler.active != nil && target.result == nil {
            try parkWorker(done)
            return
        }
        if target.result == nil { try waitOnMain { target.result != nil } }
        guard target.result != nil else { throw Stop("pthread_join の終了待ちを解除できません") }
        cpu.x[0] = try done(self) ?? 3
    }

    // Each callback tries to complete the operation atomically. The ARM64
    // caller resumes at LR only after the result is available.
    func awaitThreadOperation(deadline:Int = -1,_ operation:@escaping GuestThread.Poll) throws {
        if let result = try operation(self) { cpu.x[0] = result; return }
        if scheduler.active != nil { try parkWorker(deadline:deadline,operation); return }
        var result:Int?
        var failure:Error?
        try waitOnMain(deadline:deadline) {
            if result != nil || failure != nil { return true }
            do { result = try operation(self) } catch { failure = error }
            return result != nil || failure != nil
        }
        if let failure { throw failure }
        guard let result else { throw Stop("スレッド間の待機を解除できません") }
        cpu.x[0] = result
    }

    func sharedMutexCall(_ symbol:String,_ id:Int) throws {
        let suffix = symbol.dropFirst("__ZNSt3__119__shared_mutex_base".count)
        guard id != 0 else { throw Stop("無効な共有 mutex") }
        if suffix == "C1Ev" || suffix == "C2Ev" {
            guard scheduler.sharedMutexes.count < 65536, scheduler.sharedMutexes[id] == nil else {
                throw Stop("共有 mutex の初期化エラー")
            }
            scheduler.sharedMutexes[id] = .init()
            return
        }
        guard let lock = scheduler.sharedMutexes[id] else { throw Stop("未初期化の共有 mutex") }
        let owner = threadID
        switch suffix {
        case "D1Ev","D2Ev":
            guard lock.writer == nil, lock.readers.isEmpty, lock.waiting == 0 else { throw Stop("使用中の共有 mutex") }
            scheduler.sharedMutexes[id] = nil
        case "6unlockEv":
            guard lock.writer == owner else { throw Stop("排他ロックの所有者が異なります") }
            lock.writer = nil
        case "13unlock_sharedEv":
            guard lock.readers.remove(owner) != nil else { throw Stop("共有ロックの所有者が異なります") }
        case "4lockEv","8try_lockEv","11lock_sharedEv","15try_lock_sharedEv":
            let read = suffix.hasSuffix("_sharedEv"), attempt = suffix.contains("try_")
            if lock.writer == owner || lock.readers.contains(owner) {
                if attempt { cpu.x[0] = 0; return }
                throw Stop("共有 mutex の再入")
            }
            lock.waiting += 1
            try awaitThreadOperation { _ in
                guard lock.writer == nil && (read || lock.readers.isEmpty) else {
                    if !attempt { return nil }
                    lock.waiting -= 1
                    return 0
                }
                lock.waiting -= 1
                if read { lock.readers.insert(owner) } else { lock.writer = owner }
                return attempt ? 1 : 0
            }
        default: throw Stop("未対応の共有 mutex 操作 " + symbol)
        }
    }

    func conditionCall(_ symbol:String,_ id:Int) throws {
        if !conditionVariables.contains(id) {
            guard id != 0, conditionVariables.count < 65536, try cpu.read(id,8) == 0x3cb0b1bb else {
                cpu.x[0] = 22
                return
            }
            conditionVariables.insert(id)
        }
        switch symbol {
        case "_pthread_cond_wait","_pthread_cond_timedwait_relative_np":
            let mutex = cpu.x[1], owner = threadID
            var deadline = -1
            if symbol == "_pthread_cond_timedwait_relative_np" {
                let time = cpu.x[2]
                guard time != 0 else { cpu.x[0] = 22; return }
                let seconds = try cpu.read(time,8), nanos = try cpu.read(time &+ 8,8)
                guard seconds >= 0, (0..<1_000_000_000).contains(nanos) else { cpu.x[0] = 22; return }
                let now = scheduler.now
                let available = Int.max - now
                deadline = nanos > available || seconds > (available - nanos) / 1_000_000_000
                    ? Int.max : now + seconds * 1_000_000_000 + nanos
            }
            guard mutexDepth[mutex] == 1, scheduler.mutexOwner[mutex] == owner else { cpu.x[0] = 1; return }
            let token = GuestCondition()
            token.deadline = deadline
            scheduler.conditions[id,default:[]].append(token)
            scheduler.mutexOwner[mutex] = nil
            mutexDepth[mutex] = 0
            scheduler.needsPoll = true
            try awaitThreadOperation(deadline:deadline) { guest in
                if !token.signalled {
                    guard token.deadline >= 0, guest.scheduler.now >= token.deadline else { return nil }
                    guest.scheduler.conditions[id]?.removeAll { $0 === token }
                }
                guard guest.mutexDepth[mutex] == 0 else { return nil }
                guest.scheduler.mutexOwner[mutex] = owner
                guest.mutexDepth[mutex] = 1
                return token.signalled ? 0 : 60
            }
        case "_pthread_cond_destroy":
            guard scheduler.conditions[id]?.isEmpty != false else { cpu.x[0] = 16; return }
            conditionVariables.remove(id)
            scheduler.conditions[id] = nil
            cpu.x[0] = 0
        default:
            notifyCondition(id,all:symbol == "_pthread_cond_broadcast")
            cpu.x[0] = 0
        }
    }

    private func notifyCondition(_ id:Int,all:Bool) {
        guard scheduler.conditions[id]?.isEmpty == false else { return }
        let now = scheduler.now
        while let token = scheduler.conditions[id]?.first {
            scheduler.conditions[id]?.removeFirst()
            if token.deadline >= 0 && now >= token.deadline { continue }
            token.signalled = true
            if !all { break }
        }
        scheduler.needsPoll = true
    }

    func foundationCondition(_ id:Int,_ selector:String) throws {
        let owner = threadID
        guard recursiveLocks[id] == 1, scheduler.mutexOwner[id] == owner else {
            throw Stop("NSCondition のロックを取得していません")
        }
        if selector == "wait" {
            // Enqueue before yielding. The waiter must reacquire the same
            // NSCondition lock before returning to its guest caller.
            let token = GuestCondition()
            scheduler.conditions[id,default:[]].append(token)
            try recursiveLock(id,lock:false,attempt:false,recursive:false)
            try awaitThreadOperation { guest in
                guard token.signalled, guest.recursiveLocks[id] == 0 else { return nil }
                guest.recursiveLocks[id] = 1
                guest.scheduler.mutexOwner[id] = owner
                return 0
            }
        } else {
            notifyCondition(id,all:selector == "broadcast")
            cpu.x[0] = 0
        }
    }

    func recursiveLock(_ id:Int,lock:Bool,attempt:Bool,recursive:Bool) throws {
        let owner = threadID, depth = recursiveLocks[id] ?? 0
        if !lock {
            guard depth > 0, scheduler.mutexOwner[id] == owner else { throw Stop("ロックの所有者が異なります") }
            recursiveLocks[id] = depth-1
            if depth == 1 {
                scheduler.mutexOwner[id] = nil
                scheduler.needsPoll = true
            }
            return
        }
        if depth > 0 && (!recursive || scheduler.mutexOwner[id] != owner) {
            if attempt { cpu.x[0] = 0; return }
            if scheduler.mutexOwner[id] == owner { throw Stop("ロックの再入") }
            try awaitThreadOperation { guest in
                guard guest.recursiveLocks[id] == 0 else { return nil }
                guest.recursiveLocks[id] = 1
                guest.scheduler.mutexOwner[id] = owner
                return 0
            }
            return
        }
        scheduler.mutexOwner[id] = owner
        recursiveLocks[id] = depth+1
        if attempt { cpu.x[0] = 1 }
    }

    func lockShared(_ id:Int,attempt:Bool) throws {
        let owner = threadID
        if attempt && locks.contains(id) { cpu.x[0] = 0; return }
        guard scheduler.mutexOwner[id] != owner else { throw Stop("同じスレッドによるロックの再入") }
        try awaitThreadOperation { guest in
            guard guest.locks.insert(id).inserted else { return nil }
            guest.scheduler.mutexOwner[id] = owner
            return attempt ? 1 : 0
        }
    }

    func unlockShared(_ id:Int) throws {
        guard scheduler.mutexOwner[id] == threadID, locks.remove(id) != nil else { throw Stop("ロックの所有者が異なります") }
        scheduler.mutexOwner[id] = nil
        scheduler.needsPoll = true
    }

    func guestThreadCall(_ symbol:String) throws -> Bool {
        let id = cpu.x[0]
        switch symbol {
        case "_pthread_create": try createWorker()
        case "_pthread_join": try joinWorker(id,cpu.x[1])
        case "_pthread_detach":
            guard let target = scheduler.workers[id] else { cpu.x[0] = 3; return true }
            guard !target.detached, !target.joining else { cpu.x[0] = 22; return true }
            target.detached = true
            if target.result != nil { scheduler.workers[id] = nil }
            cpu.x[0] = 0
        case "_pthread_exit":
            guard scheduler.active != nil, cpu.atWorkerRoot else { throw Stop("この位置での pthread_exit は未対応です") }
            cpu.continuation = 0
        case "_sched_yield","_pthread_yield_np":
            cpu.nextThreadTick = cpu.steps
            cpu.x[0] = 0
        case "_pthread_equal": cpu.x[0] = id == cpu.x[1] ? 1 : 0
        case "_pthread_getschedparam","_pthread_setschedparam":
            guard id == 1 || scheduler.workers[id] != nil else { cpu.x[0] = 3; return true }
            let policy = cpu.x[1], param = cpu.x[2]
            guard param != 0, policy != 0 else { cpu.x[0] = 22; return true }
            if symbol == "_pthread_getschedparam" {
                let state = scheduler.policies[id] ?? (policy:1,priority:31)
                try cpu.write(policy,state.policy,4)
                try cpu.write(param,state.priority,4)
            } else {
                let priority = Int(Int32(truncatingIfNeeded:try cpu.read(param,4)))
                guard (1...4).contains(policy), (0...63).contains(priority) else { cpu.x[0] = 22; return true }
                scheduler.policies[id] = (policy,priority)
            }
            cpu.x[0] = 0
        case "_pthread_mach_thread_np":
            guard id == threadID || id == 1 || scheduler.workers[id].map({ $0.result == nil }) == true else {
                cpu.x[0] = 0
                return true
            }
            cpu.x[0] = guestTask.threadPort(id,retaining:false)
        case "_pthread_from_mach_thread_np":
            cpu.x[0] = guestTask.ports[id & 0xffffffff]?.thread ?? 0
        case "_pthread_threadid_np":
            let ref = id == 0 ? threadID : id
            guard let number = ref == 1 ? 1 : scheduler.workers[ref]?.number else { cpu.x[0] = 3; return true }
            try cpu.write(cpu.x[1],number,8)
            cpu.x[0] = 0
        case "_pthread_get_stackaddr_np","_pthread_get_stacksize_np":
            if id == 1 { cpu.x[0] = symbol.hasSuffix("addr_np") ? 0x700080000 : 524288 }
            else if let t = scheduler.workers[id] { cpu.x[0] = symbol.hasSuffix("addr_np") ? t.base+t.size : t.size }
            else { cpu.x[0] = 0 }
        case "_pthread_setname_np":
            var bytes = [UInt8]()
            for i in 0..<64 {
                let b = try cpu.read(id &+ i,1)
                if b == 0 { break }
                bytes.append(UInt8(b))
            }
            guard bytes.count < 64, let name = String(bytes:bytes,encoding:.utf8) else { cpu.x[0] = 63; return true }
            scheduler.names[threadID] = name
            cpu.x[0] = 0
        case "_pthread_getname_np":
            let data = Array((scheduler.names[id] ?? "").utf8) + [UInt8(0)]
            guard data.count <= cpu.x[2] else { cpu.x[0] = 34; return true }
            for (i,byte) in data.enumerated() { try cpu.write(cpu.x[1] &+ i,Int(byte),1) }
            cpu.x[0] = 0
        default: return false
        }
        return true
    }
}
