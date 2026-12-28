import Foundation

// Swift asynchronous entry points and continuations run as guest ARM64 code.
// Nothing here submits guest work to the host Swift runtime.
final class GuestSwiftTasks {
    final class Job {
        let handle:Int, initial:Int, size:Int, result:Int, resultBytes:Int, capture:Int, stackBase:Int
        var entry:Int, context:Int, executor:Int, priority:Int
        var allocations = [(base:Int,size:Int)]()
        var bindings = [(key:Int,value:Int)]()
        var started = false, ready = false, completed = false, cancelled = false
        var rootDepth = 0
        var waitingOn:Int?
        var waiters = [(handle:Int,destination:Int)]()

        init(handle:Int,entry:Int,initial:Int,size:Int,result:Int,resultBytes:Int,
             capture:Int,executor:Int,priority:Int,serial:Int) {
            self.handle = handle
            self.entry = entry
            self.initial = initial
            self.context = initial
            self.size = size
            self.result = result
            self.resultBytes = resultBytes
            self.capture = capture
            self.executor = executor
            self.priority = priority
            self.stackBase = 0x2000000000 + (serial << 24)
        }

        func ownsContext(_ p:Int) -> Bool {
            owns(p,bytes:16)
        }

        func owns(_ p:Int,bytes:Int) -> Bool {
            guard bytes == 1 || p & 7 == 0 else { return false }
            if p >= initial && p <= initial+size-bytes { return true }
            return allocations.contains { p >= $0.base && p <= $0.base+$0.size-bytes }
        }
    }
    var jobs = [Int:Job]()
    var active:Job?
    var completion = 0, mainAddress = 0, mainWitness = 0
    static let valueFunction = "_$sScTss5NeverORs_rlE5valuexvg"
    static let yieldFunction = "_$sScTss5NeverORszABRs_rlE5yieldyyYaFZ"
}

extension UIKitGuest {
    // The Tu variable is data. The code uses the second word as its async
    // context size before tail-calling the imported yield implementation.
    func installAsyncFunctions() throws {
        var descriptors = [String:Int]()
        var emptyTuple = 0
        let sizes = [GuestSwiftTasks.yieldFunction:80,GuestSwiftTasks.valueFunction:64]
        for (slot,symbol) in image.imports where image.relocated[slot] == slot {
            if symbol == "_$sytN" {
                // The Void address point is one word past the exported record.
                // Keep it distinct from an adjacent Bool or Int import.
                if emptyTuple == 0 {
                    emptyTuple = try cpu.reserve(128)
                    try cpu.write(emptyTuple,emptyTuple+32,8)
                    try cpu.write(emptyTuple+8,0x301,8)
                    try cpu.write(emptyTuple+32+72,1,8)
                    image.imports[emptyTuple+8] = symbol
                    image.imports[emptyTuple+32] = "_$sytWV"
                }
                image.relocated[slot] = emptyTuple
            } else if symbol.hasSuffix("Tu") {
                let name = String(symbol.dropLast(2))
                guard let size = sizes[name] else { continue }
                if descriptors[name] == nil {
                    let descriptor = try cpu.reserve(16)
                    try cpu.write(descriptor,8,4)
                    try cpu.write(descriptor+4,size,4)
                    image.imports[descriptor+8] = name
                    descriptors[name] = descriptor
                }
                image.relocated[slot] = descriptors[name]
            }
        }
    }

    private func checkTaskEntry(_ address:Int) throws {
        guard image.containsInstruction(address), image.imports[address] == nil else {
            throw Stop("Swift タスクの実行先が不正です")
        }
        _ = try image.load(address,4)
    }

    private func checkExecutor(_ id:Int,_ implementation:Int) throws {
        guard implementation == 0, id == 0 || id == ui.mainActor || ui.defaultActors.contains(id) else {
            throw Stop("未対応の Swift Executor")
        }
    }

    private func createSwiftTask() throws {
        let x = cpu.x, flags = x[0], options = x[1], descriptor = x[3]
        // Ordinary, enqueued, non-group async closures. Never treat a
        // synchronous operation, inline task or task group as a regular job.
        guard flags & ~0x9cff == 0, flags & 0x1000 != 0,
              swiftTasks.jobs.count < 256, pendingWorkCount < 256 else {
            throw Stop("未対応の Swift タスク作成フラグまたはタスク上限")
        }
        let bytes:Int
        let symbol = image.imports[x[2]]
        let isVoid = image.imports[x[2] &- 8] == "_$sytN"
        switch symbol {
        case "_$sytN": bytes = 0
        case "_$sSbN": bytes = 1
        case "_$sSiN","_$sSuN","_$ss5Int64VN","_$ss6UInt64VN": bytes = 8
        default:
            guard isVoid else { throw Stop("未対応の Swift タスク結果型") }
            bytes = 0
        }
        guard descriptor & 3 == 0, descriptor != 0,
              x[4] == 0 || objects[x[4]] != nil else { throw Stop("Swift タスクのクロージャが不正です") }
        let delta = Int(Int32(truncatingIfNeeded:try image.load(descriptor,4)))
        let entry = descriptor &+ delta, size = try image.load(descriptor &+ 4,4)
        guard delta != 0, (16...262144).contains(size) else { throw Stop("Swift タスクのフレームが不正です") }
        try checkTaskEntry(entry)
        var executor = 0
        if options != 0 {
            // InitialSerialExecutor record. Copy the pair now, while the
            // creator's stack still contains the option record.
            guard options & 7 == 0, try cpu.read(options,8) == 0, try cpu.read(options &+ 8,8) == 0 else {
                throw Stop("未対応の Swift タスクオプション")
            }
            executor = try cpu.read(options &+ 16,8)
            try checkExecutor(executor,cpu.read(options &+ 24,8))
        }
        if swiftTasks.completion == 0 {
            swiftTasks.completion = try cpu.reserve(16)
            image.imports[swiftTasks.completion] = "PlayIPA.asyncComplete"
        }
        let handle = try make("Swift.Task"), result = handle+256
        let context = try cpu.reserve(32+size)+32
        let priority = flags & 255
        let job = GuestSwiftTasks.Job(handle:handle,entry:entry,initial:context,size:size,
            result:result,resultBytes:bytes,capture:x[4],executor:executor,
            priority:priority == 0 ? swiftTasks.active?.priority ?? 21 : priority,serial:swiftTasks.jobs.count)
        if flags & 0x400 != 0, !taskBindings.isEmpty {
            // The supported TaskLocal values are a single guest word. Copy
            // their contents, never the caller's transient stack addresses.
            let storage = try cpu.reserve(taskBindings.count*8)
            for (i,binding) in taskBindings.enumerated() {
                let value = storage+i*8
                try cpu.write(value,cpu.read(binding.value,8),8)
                job.bindings.append((binding.key,value))
            }
        }
        try cpu.write(context-32,result,8)
        try cpu.write(context-24,entry,8)
        try cpu.write(context-16,x[4],8)
        try cpu.write(context+8,swiftTasks.completion,8)
        try cpu.write(handle+8,3,8)
        swiftTasks.jobs[handle] = job
        try enqueueSwiftJob(job)
        cpu.x[0] = handle
        cpu.x[1] = context
    }

    func runSwiftJob(_ handle:Int) throws {
        guard let job = swiftTasks.jobs[handle], job.ready, !job.completed else {
            throw Stop("Swift タスクの再開状態が不正です")
        }
        try checkExecutor(job.executor,0)
        let previous = swiftTasks.active
        let old = (threadValues,guestErrno,artwork.active)
        var registers = GuestCPU.Registers()
        registers.base = job.stackBase
        registers.pc = job.entry
        registers.x[31] = job.stackBase + 512*1024 - 256
        registers.x[22] = job.context
        if !job.started {
            registers.x[0] = job.result
            registers.x[20] = job.capture
        }
        // Async state lives in the context chain. A fresh native stack is
        // used on each resumption, never the previous job's saved machine SP.
        cpu.newStack(job.stackBase,size:512*1024)
        try cpu.exchange(&registers)
        swiftTasks.active = job
        swap(&taskBindings,&job.bindings)
        let main = job.executor != 0 && job.executor == ui.mainActor
        if !main { threadValues = [:]; guestErrno = 0; artwork.active = [] }
        job.ready = false
        job.started = true
        job.rootDepth = cpu.interpreterDepth+1
        var failure:Error?
        do { try cpu.resume(worker:false,call:dispatch) } catch { failure = error }
        try cpu.exchange(&registers)
        cpu.releaseStack(job.stackBase)
        if !main { (threadValues,guestErrno,artwork.active) = old }
        swap(&taskBindings,&job.bindings)
        swiftTasks.active = previous
        if let failure { throw failure }
        guard job.ready || job.completed || job.waitingOn != nil else { throw Stop("Swift タスクが継続処理なしで終了しました") }
    }

    private func currentAsyncJob() throws -> GuestSwiftTasks.Job {
        guard let job = swiftTasks.active, job.rootDepth == cpu.interpreterDepth,
              cpu.low == job.stackBase, !job.completed, !job.ready else {
            throw Stop("Swift タスク外からの中断または再開です")
        }
        return job
    }

    private func suspendJob(_ job:GuestSwiftTasks.Job,entry:Int,executor:Int) throws {
        try checkTaskEntry(entry)
        guard job.ownsContext(cpu.x[22]) else { throw Stop("Swift タスクの継続フレームが不正です") }
        job.entry = entry
        job.context = cpu.x[22]
        job.executor = executor
        try enqueueSwiftJob(job)
        cpu.continuation = 0
    }

    // swift_task_future_wait passes the result address, future, resume PC and
    // runtime scratch space. Keep the waiter list off the guest stack.
    private func waitForFuture(getter:Bool = false) throws {
        let job = try currentAsyncJob()
        let x = cpu.x
        guard let target = swiftTasks.jobs[x[1]], job.ownsContext(x[22]),
              getter || job.ownsContext(x[3]),
              target.resultBytes == 0 || job.owns(x[0],bytes:target.resultBytes) ||
              (x[0] == job.result && job.resultBytes == target.resultBytes) else {
            throw Stop("Swift タスクの待ち先または受け取り領域が不正です")
        }
        let resume = try getter ? cpu.read(x[22]+8,8) : x[2]
        try checkTaskEntry(resume)
        if target.completed {
            if target.resultBytes != 0 { try cpu.write(x[0],cpu.read(target.result,target.resultBytes),target.resultBytes) }
            cpu.continuation = resume
            return
        }
        var other = target
        for _ in 0...swiftTasks.jobs.count {
            guard other !== job else { throw Stop("Swift タスクの循環待機") }
            guard let handle = other.waitingOn, let next = swiftTasks.jobs[handle] else { break }
            other = next
        }
        job.entry = resume
        job.context = x[22]
        job.waitingOn = target.handle
        target.waiters.append((job.handle,x[0]))
        cpu.continuation = 0
    }

    private func finishFuture(_ job:GuestSwiftTasks.Job) throws {
        guard job.waiters.count <= 256-pendingWorkCount else { throw Stop("Swift タスクの再開数上限") }
        for waiter in job.waiters {
            guard let caller = swiftTasks.jobs[waiter.handle], caller.waitingOn == job.handle else {
                throw Stop("Swift タスクの待機状態が不正です")
            }
            if job.resultBytes != 0 { try cpu.write(waiter.destination,cpu.read(job.result,job.resultBytes),job.resultBytes) }
            caller.waitingOn = nil
            try enqueueSwiftJob(caller)
        }
        job.waiters.removeAll()
    }

    func asyncCall(_ symbol:String) throws -> Bool {
        let x = cpu.x
        switch symbol {
        case "_swift_task_create":
            try createSwiftTask()
        case "_swift_task_alloc":
            guard let job = swiftTasks.active, (0...262144).contains(x[0]), job.allocations.count < 512 else {
                throw Stop("Swift タスクの一時領域が不正です")
            }
            let p = try cpu.reserve(x[0])
            job.allocations.append((p,x[0]))
            cpu.x[0] = p
        case "_swift_task_dealloc":
            guard let job = swiftTasks.active, job.allocations.last?.base == x[0] else {
                throw Stop("Swift タスクの一時領域の解放順序が不正です")
            }
            try cpu.release(x[0])
            job.allocations.removeLast()
        case "_swift_task_getMainExecutor":
            if ui.mainActor == 0 { ui.mainActor = try make("Swift.MainActor") }
            cpu.x[0] = ui.mainActor
            cpu.x[1] = 0
        case GuestSwiftTasks.valueFunction:
            try waitForFuture(getter:true)
        case "_swift_task_future_wait":
            try waitForFuture()
        case "_swift_task_switch":
            let job = try currentAsyncJob()
            try checkExecutor(x[1],x[2])
            guard job.ownsContext(x[22]) else { throw Stop("Swift タスクの継続フレームが不正です") }
            if job.executor == x[1] {
                try checkTaskEntry(x[0])
                cpu.continuation = x[0]
            } else { try suspendJob(job,entry:x[0],executor:x[1]) }
        case GuestSwiftTasks.yieldFunction:
            let job = try currentAsyncJob()
            guard job.ownsContext(x[22]) else { throw Stop("Swift yield のフレームが不正です") }
            try suspendJob(job,entry:cpu.read(x[22]+8,8),executor:0)
        case "PlayIPA.asyncComplete":
            let job = try currentAsyncJob()
            guard cpu.pc == swiftTasks.completion, x[22] == job.initial, job.allocations.isEmpty,
                  x[21] == 0 else { throw Stop("Swift タスクの終了状態が不正です") }
            try finishFuture(job)
            job.completed = true
            cpu.continuation = 0
        case "_swift_task_getCurrent":
            cpu.x[0] = swiftTasks.active?.handle ?? 0
        case "_swift_task_getCurrentExecutor":
            cpu.x[0] = swiftTasks.active?.executor ?? (localThreadID == 1 ? ui.mainActor : 0)
            cpu.x[1] = 0
        case "_swift_task_getCurrentPriority":
            cpu.x[0] = swiftTasks.active?.priority ?? 21
        case "_swift_task_cancel","_swift_task_isCancelled","_swift_task_getPriority":
            guard let job = swiftTasks.jobs[x[0]] else { throw Stop("不明な Swift タスク") }
            if symbol == "_swift_task_cancel" { job.cancelled = true }
            cpu.x[0] = symbol == "_swift_task_getPriority" ? job.priority : (job.cancelled ? 1 : 0)
        default: return false
        }
        cpu.frameworkCalls[symbol,default:0] += 1
        return true
    }
}
