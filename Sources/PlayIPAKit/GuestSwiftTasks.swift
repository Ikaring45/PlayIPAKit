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
        enum ContinuationState { case pending, awaited, resumed }
        var status = ContinuationState.pending
        var canThrow = false
        var record = 0, resumeEntry = 0, checked = 0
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
    var dataDictionary = 0, checkedDictionary = 0
    var classArrayTypes = [String:Int](), checkedClassArrayTypes = [String:Int]()
    var classArrayResults = Set<Int>()
    var tokens = [Int:(handle:Int,bytes:Int,metadata:Int)]()
    static let checkedInit = "_$sScC12continuation8functionScCyxq_GSccyxq_G_SStcfC"
    static let checkedError = "_$sScC6resume8throwingyq_n_tF"
    static let checkedResume = "_$sScC6resume9returningyxn_tF"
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

    // Dictionary values hold one storage reference, as does a checked
    // continuation. Only bind the exact symbolic references we understand.
    func taskDictionaryType(_ p:Int,length:Int) throws -> Int? {
        guard length == 11 || length == 23 else { return nil }
        let checked = length == 23
        let base = checked ? p &+ 4 : p
        func matches(_ at:Int,_ name:String) throws -> Bool {
            guard try image.load(at,1) == 2 else { return false }
            let field = at &+ 1, delta = Int(Int32(truncatingIfNeeded:try image.load(field,4)))
            return delta != 0 && image.imports[field &+ delta] == name
        }
        guard (try? image.load(base,4)) == 0x53794453, (try? image.load(base &+ 4,1)) == 83,
              (try? image.load(base &+ 10,1)) == 71,
              try matches(base &+ 5,"_$s10Foundation4DataVMn") else { return nil }
        if checked {
            guard (try? image.load(p,4)) == 0x79436353,
                  (try? image.load(p &+ 20,2)) == 0x705f, (try? image.load(p &+ 22,1)) == 71,
                  try matches(p &+ 15,"_$ss5ErrorMp") else { return nil }
        }
        let type = checked ? swiftTasks.checkedDictionary : swiftTasks.dataDictionary
        if type != 0 { return type }
        let storage = try make(checked ? "Swift.CheckedContinuation.Type" : "Swift.Dictionary.Type")
        try installReferenceTable(storage)
        try cpu.write(storage+8,0x200,8)
        if checked { swiftTasks.checkedDictionary = storage+8 }
        else { swiftTasks.dataDictionary = storage+8 }
        return storage+8
    }

    // [Objective-C class] has one storage word, regardless of element count.
    // Recognize only a complete array name or its nonthrowing continuation.
    func taskClassArrayType(_ p:Int,length:Int) throws -> Int? {
        guard (9...256).contains(length), p > 0, p <= Int.max-length,
              let prefix = try? image.load(p,4) else { return nil }
        let checked = prefix == 0x79436353 // ScCy
        let start = checked ? p+4 : p, count = checked ? length-10 : length
        guard count >= 9, (try? image.load(start,4)) == 0x53796153, // SayS
              let raw = try? image.string(image.offset(start),limit:count),
              raw.utf8.count == count, raw.hasPrefix("SaySo"), raw.hasSuffix("CG") else { return nil }
        let body = raw.utf8.dropFirst(5).dropLast(2)
        let digits = body.prefix { (48...57).contains($0) }
        let nameBytes = body.dropFirst(digits.count)
        guard !digits.isEmpty, digits.first != 48, !nameBytes.isEmpty,
              Int(String(decoding:digits,as:UTF8.self)) == nameBytes.count,
              nameBytes.allSatisfy({ $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        if checked {
            let suffix = start+count
            guard (try? image.load(suffix,1)) == 2, (try? image.load(suffix+5,1)) == 71,
                  let offset = try? image.load(suffix+1,4) else { return nil }
            let delta = Int(Int32(truncatingIfNeeded:offset))
            guard delta != 0, image.imports[(suffix+1) &+ delta] == "_$ss5NeverOMn" else { return nil }
        }
        if let result = checked ? swiftTasks.checkedClassArrayTypes[raw] : swiftTasks.classArrayTypes[raw] {
            return result
        }
        let backing = try make(checked ? "Swift.CheckedContinuation.Type" : "Swift.ClassArray.Type")
        try installReferenceTable(backing)
        try cpu.write(backing+8,0x200,8)
        if checked {
            swiftTasks.checkedClassArrayTypes[raw] = backing+8
        } else {
            swiftTasks.classArrayTypes[raw] = backing+8
            swiftTasks.classArrayResults.insert(backing+8)
        }
        return backing+8
    }

    private func taskResultSize(_ metadata:Int) throws -> Int {
        if swiftTasks.classArrayResults.contains(metadata) { return 8 }
        if metadata != 0 && metadata == swiftTasks.dataDictionary { return 8 }
        switch image.imports[metadata] {
        case "_$sytN": return 0
        case "_$sSbN": return 1
        case "_$sSiN","_$sSuN","_$ss5Int64VN","_$ss6UInt64VN": return 8
        case nil where image.imports[metadata &- 8] == "_$sytN": return 0
        default: throw Stop("未対応の Swift タスク結果型")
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
        let bytes = try taskResultSize(x[2])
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
        guard job.ready || job.completed || job.waitingOn != nil || job.status == .awaited else { throw Stop("Swift タスクが継続処理なしで終了しました") }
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

    // The Swift continuation is embedded in the caller's async frame. Both
    // paths return with x22 addressing this record; the caller pops the parent.
    private func startContinuation() throws {
        let job = try currentAsyncJob(), p = cpu.x[0]
        guard job.record == 0, cpu.x[1] & ~1 == 0, job.owns(p,bytes:64),
              try cpu.read(p,8) == cpu.x[22] else { throw Stop("未対応の Swift 継続フレームまたはフラグ") }
        let entry = try cpu.read(p+8,8)
        try checkTaskEntry(entry)
        for offset in [16,24,32,56] { try cpu.write(p+offset,0,8) }
        try cpu.write(p+48,job.executor,8)
        try cpu.write(job.handle+56,entry,8)
        try cpu.write(job.handle+64,p,8)
        job.canThrow = cpu.x[1] == 1
        job.record = p
        job.resumeEntry = entry
        job.status = .pending
        cpu.x[0] = job.handle
    }

    private func awaitContinuation() throws {
        let job = try currentAsyncJob(), p = cpu.x[0]
        guard job.record == p, p != 0, job.owns(p,bytes:64),
              try cpu.read(p,8) == cpu.x[22] else { throw Stop("Swift 継続の待機先が不正です") }
        switch job.status {
        case .pending:
            job.status = .awaited
            job.entry = job.resumeEntry
            job.context = p
            try cpu.write(p+24,1,8)
            cpu.continuation = 0
        case .resumed:
            job.record = 0
            cpu.x[22] = p
            cpu.continuation = job.resumeEntry
        case .awaited: throw Stop("Swift 継続の二重待機")
        }
    }

    private func resumeContinuation(_ handle:Int,checked:Int = 0,source:Int = 0,error:Int = 0) throws {
        guard let job = swiftTasks.jobs[handle], job.record != 0, job.status != .resumed,
              !job.completed, !job.ready, job.checked == checked else {
            throw Stop("Swift 継続の無効または二重の再開")
        }
        let p = job.record
        if error != 0 {
            guard job.canThrow, objects[error] != nil else { throw Stop("Swift 継続のエラー値が不正です") }
            try cpu.write(p+32,error,8)
        }
        if checked != 0 {
            guard let token = swiftTasks.tokens[checked], token.handle == handle else {
                throw Stop("Swift 継続の受け取り先が不正です")
            }
            if error == 0 && token.bytes > 0 {
                let dest = try cpu.read(p+40,8)
                guard job.owns(dest,bytes:token.bytes) ||
                      (dest == job.result && job.resultBytes == token.bytes) else {
                    throw Stop("Swift 継続の結果領域が不正です")
                }
                try cpu.write(dest,cpu.read(source,token.bytes),token.bytes)
            }
            try cpu.write(checked+16,0,8)
            swiftTasks.tokens[checked] = nil
            job.checked = 0
        }
        let wasWaiting = job.status == .awaited
        job.status = .resumed
        try cpu.write(p+24,2,8)
        if wasWaiting {
            job.record = 0
            try enqueueSwiftJob(job)
        }
    }

    // Resilient CheckedContinuation values are indirect on ARM64. At a
    // generic resume call x20 is the address of self, and x1 describes the
    // whole continuation. Match both the result type and the error type.
    private func checkedType(result:Int,throwing:Bool) -> Int? {
        if throwing {
            guard result != 0, result == swiftTasks.dataDictionary, swiftTasks.checkedDictionary != 0 else { return nil }
            return swiftTasks.checkedDictionary
        }
        guard let name = swiftTasks.classArrayTypes.first(where:{ $0.value == result })?.key else { return nil }
        return swiftTasks.checkedClassArrayTypes[name]
    }

    private func checkedReceiver(_ x:[Int]) throws -> Int {
        if let direct = swiftTasks.tokens[x[1]], direct.metadata == x[2] { return x[1] }
        if x[1] != 0, x[20] > 0, x[20] & 7 == 0,
           x[1] == swiftTasks.checkedDictionary || swiftTasks.checkedClassArrayTypes.values.contains(x[1]),
           let ref = try? cpu.read(x[20],8), let token = swiftTasks.tokens[ref],
           let job = swiftTasks.jobs[token.handle],
           checkedType(result:token.metadata,throwing:job.canThrow) == x[1] { return ref }
        throw Stop("CheckedContinuation の無効または二重の再開")
    }

    private func makeCheckedContinuation() throws {
        let x = cpu.x
        guard let job = swiftTasks.active, job.handle == x[0], job.record != 0,
              job.status == .pending, job.checked == 0,
              job.canThrow ? (x[4] != 0 && x[4] == ui.errorExistential) : image.imports[x[4]] == "_$ss5NeverON" else {
            throw Stop("未対応の CheckedContinuation")
        }
        let bytes = try taskResultSize(x[3])
        let ref = try make("Swift.CheckedContinuation")
        try cpu.write(ref+16,job.handle,8)
        try cpu.write(ref+24,x[1],8)
        try cpu.write(ref+32,x[2],8)
        job.checked = ref
        if x[8] != 0, checkedType(result:x[3],throwing:job.canThrow) != nil {
            let stackSlot = x[8] >= x[31] && x[8] >= cpu.low && x[8] <= cpu.low+cpu.stack.count-8
            guard x[8] & 7 == 0, job.owns(x[8],bytes:8) || stackSlot else {
                throw Stop("CheckedContinuation の間接戻り先が不正です")
            }
            try cpu.write(x[8],ref,8)
        }
        swiftTasks.tokens[ref] = (job.handle,bytes,x[3])
        cpu.x[0] = ref
    }

    func asyncCall(_ symbol:String) throws -> Bool {
        let x = cpu.x
        switch symbol {
        case "_swift_continuation_init":
            try startContinuation()
        case "_swift_continuation_await":
            try awaitContinuation()
        case "_swift_continuation_resume","_swift_continuation_throwingResume":
            try resumeContinuation(x[0])
        case "_swift_continuation_throwingResumeWithError":
            guard x[1] != 0 else { throw Stop("Swift 継続のエラー値がありません") }
            try resumeContinuation(x[0],error:x[1])
        case GuestSwiftTasks.checkedInit:
            try makeCheckedContinuation()
        case GuestSwiftTasks.checkedResume,GuestSwiftTasks.checkedError:
            let ref = try checkedReceiver(x)
            guard let token = swiftTasks.tokens[ref] else { throw Stop("無効な継続") }
            if symbol == GuestSwiftTasks.checkedError {
                let error = try cpu.read(x[0],8)
                guard error != 0 else { throw Stop("CheckedContinuation のエラー値がありません") }
                try resumeContinuation(token.handle,checked:ref,error:error)
            } else { try resumeContinuation(token.handle,checked:ref,source:x[0]) }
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
            guard job.record == 0, cpu.pc == swiftTasks.completion, x[22] == job.initial, job.allocations.isEmpty,
                  x[21] == 0 else { throw Stop("Swift タスクの終了状態が不正です") }
            try finishFuture(job)
            job.completed = true
            guestTask.endThread(job.handle)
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
