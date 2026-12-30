import Foundation
import Dispatch
#if canImport(Darwin)
import Darwin
#endif

struct GuestLabel {
    var vector:GuestVector?
    var video:GuestVideo?
    var picture:GuestPicture?
    var buttonBackground:GuestPicture?
    var imageMode = 0
    var button: Int?
    // Keep the full content geometry separate from the intersection so that
    // clipping a label never recenters its text or changes layout equations.
    var accessibilityHidden = false
    var accessibilityLabel:String?
    var opacity = 1.0
    var lines = 1, lineBreakMode = 4
    var adjustsFontSize = false, minimumScale = 0.0
    var clipRect: [Double]?
    static func intersection(_ a:[Double],_ b:[Double]) -> [Double] {
        let x = max(a[0],b[0]), y = max(a[1],b[1])
        return [x,y,max(0,min(a[0]+a[2],b[0]+b[2])-x),max(0,min(a[1]+a[3],b[1]+b[3])-y)]
    }
    var visibleRect:[Double] { clipRect.map { Self.intersection(rect,$0) } ?? rect }
    var hasVisibleArea:Bool {
        let area = visibleRect
        return area[2] > 0 && area[3] > 0
    }
    func acceptsInput(_ id:Int) -> Bool {
        guard button == id, opacity > 0, hasVisibleArea else { return false }
        let area = Self.intersection(visibleRect,[0,0,390,844])
        return area[2] > 0 && area[3] > 0
    }
    var contentInsets = [0.0,0.0,0.0,0.0]
    var fontSize = 17.0, bold = false
    var background = "clearColor"
    var text = "", color = "blackColor", alignment = 0
    var rect = [0.0,0.0,390.0,844.0]
}
struct GuestScreen {
    var depth = 0
    var layout: ConstraintLayout?
    func rectangles(width:Double, height:Double) throws -> [[Double]] {
        let frames = labels.map { $0.rect }
        return try layout?.solve(width:width,height:height,frames:frames) ?? frames
    }
    var background = "whiteColor"
    var labels = [GuestLabel]()
}

final class UIKitGuest {
    let image: MachImage
    let cpu: GuestCPU
    let ui = SwiftUIRuntime()
    var stringValues = [Int:String]()
    var processInfo = 0, notificationCenter = 0, application = 0
    var collection = Collections()
    var network = GuestHTTPAccess(allowedHosts:[])
    var assetSessions = [String:Int]()
    var paymentQueue = 0
    var transactionObservers = [Int]()
    var interfaceLists = Set<Int>()
    var pictures = [Int:GuestPicture]()
    var pictureLayouts = [Int:PictureLayout]()
    var namedImages = [String:Int]()
    var namedColors = Set<Int>()
    var catalogs = [String:GuestCatalog]()
    var attemptedCatalogs = Set<String>()
    var audio = GuestAudio()
    var artwork = GuestArtwork()
    var paths = GuestPathStore()
    var layerChildren = [Int:[Int]]()
    var layingOut = Set<Int>()
    var launchUI = GuestLaunchPresentation()
    let sql = GuestSQLite()
    let managed = GuestManagedData()
    var guestTask = GuestTask()
    var runtimeClassNames = [String:Int]()
    var classicLocaleStorage = 0, classicCharFacet = 0
    struct Observer {
        let activities:Int, repeats:Bool, order:Int, callback:Int, context:Int
        var block = false
    }
    var observers = [Int:Observer]()
    var loopObservers = [Int:[Int]]()
    func notifyRunLoop(_ activity:Int) throws {
        if activity == 4 { try runTimers(now:Date().timeIntervalSinceReferenceDate) }
        guard let main = loops[1] else { return }
        let registers = cpu.x
        defer { cpu.x = registers }
        if activity == 4 { try runLoopSources() }
        let entries = loopObservers[main,default:[]].sorted { (observers[$0]?.order ?? 0) < (observers[$1]?.order ?? 0) }
        for id in entries {
            guard let observer = observers[id], observer.activities & activity != 0 else { continue }
            if !observer.repeats {
                observers.removeValue(forKey:id)
                loopObservers[main]?.removeAll { $0 == id }
            }
            if observer.block {
                try runBlockHelper(observer.callback,observer.context,id,activity)
                if !observer.repeats { try releaseCopiedBlock(observer.context) }
                continue
            }
            cpu.x[31] = argv
            cpu.x[0] = id
            cpu.x[1] = activity
            cpu.x[2] = observer.context
            try cpu.execute(observer.callback,call:dispatch)
        }
    }
    var loops = [Int:Int]()
    var loopSources = [Int:LoopSource]()
    var transactionCompletions = [LayerTransaction]()
    var layerTransactions = [Int:[LayerTransaction]]()
    var dirtyDisplayLayers = Set<Int>()
    var layerAnimations = [Int:GuestLayerAnimation]()
    var timers = [Int:GuestTimer]()
    var runLoopObjects = [Int:Int]()
    var tls = [Int:Int]()
    var threads = [Int:Int]()
    var exceptionMessages = [Int:String]()
    var initializing = Set<Int>()
    var exitHandlers = [(Int,Int)]()
    private var logBuffer:Int?
    var monitors = [Int:Int]()
    var locks = Set<Int>()
    var dispatchMetadata = [String:Int]()
    var pressureSources = Set<Int>()
    var flowRects = [Int:[Int:[Double]]]()
    var mainOperationQueue = 0
    private var executingOperations = [Int:Int]()
    private func activeOperations(_ queue:Int) -> Int {
        scheduler.workers.values.reduce(executingOperations[queue] ?? 0) { count, thread in
            count + (thread.result == nil && thread.dispatchBlock?.queue == queue ? 1 : 0)
        }
    }
    func operationCount(_ queue:Int) -> Int {
        let held = deniedTasks.reduce(0) { $0 + ($1.queue == queue ? 1 : 0) }
        return pendingBlocks.reduce(activeOperations(queue) + held) { $0 + ($1.queue == queue ? 1 : 0) }
    }
    func configureOperationTarget(_ queue:Int,_ target:Int) throws {
        guard queue != mainOperationQueue, queue != currentQueue,
              operationCount(queue) == 0,
              target == 0 || type(target) == "OS_dispatch_queue" || image.imports[target] == "__dispatch_main_q"
        else { throw Stop("操作キューの実行先を変更できません") }
        attributes[queue,default:[:]]["target"] = target == 0 ? nil : target
    }

    private func operationRoute(_ queue:Int,_ fallback:String) -> (main:Bool,label:String) {
        let target = attributes[queue]?["target"] ?? 0
        let main = queue == mainOperationQueue || image.imports[target] == "__dispatch_main_q"
        return (main,queues[target] ?? queues[queue] ?? (main ? "com.apple.main-thread" : fallback))
    }

    func enqueueDataTask(_ task:Int,queue:Int) throws {
        if pendingBlocks.contains(where:{ $0.entry == 0 && $0.context == task }) { return }
        guard pendingBlocks.count < 256 else { throw Stop("データタスクの上限") }
        let route = operationRoute(queue,"guest.url")
        pendingBlocks.append(.init(0,task,route.main,route.label,nil,nil,queue))
    }
    // Repeated policy denials can resubmit from the completion callback.
    // Keep the original task and block for a later run-loop turn. Nested
    // group waits fast-forward dispatch timers, so do not use dueWork().
    private var deniedTasks = [WorkItem]()
    private var denialBurst = 4
    private var denialDeadline = 0
    private var denialDelay = 250_000_000
    func postponeDeniedTask(_ task:Int,queue:Int) throws -> Bool {
        // A CLI or SwiftUI frame has no UIKit timer loop to resume a task.
        guard appMain, ui.conformance == nil else { return false }
        if denialBurst > 0 { denialBurst -= 1; return false }
        guard deniedTasks.count < 256 else { throw Stop("通信エラー待機の上限") }
        let route = operationRoute(queue,"guest.url")
        deniedTasks.append(.init(0,task,route.main,route.label,nil,nil,queue))
        if denialDeadline == 0 { denialDeadline = min(Int.max-denialDelay,scheduler.now)+denialDelay }
        return true
    }
    // When a group has no other runnable work, its last member may be
    // waiting for a denied task's completion on a background queue.
    var deferredTaskCount:Int { deniedTasks.count }
    func nextDenialDeadline() -> Int? {
        guard !deniedTasks.isEmpty, pendingBlocks.count < 256 else { return nil }
        return deniedTasks.contains { attributes[$0.context]?["state"] == 2 } ? scheduler.now : denialDeadline
    }
    func resumeDeniedTasks() {
        guard !deniedTasks.isEmpty else { return }
        let now = scheduler.now
        var remaining = [WorkItem]()
        for item in deniedTasks {
            let cancelled = attributes[item.context]?["state"] == 2
            if pendingBlocks.count < 256 && (cancelled || now >= denialDeadline) {
                pendingBlocks.append(item)
                if !cancelled {
                    denialDelay = min(2_000_000_000,denialDelay*2)
                    denialDeadline = min(Int.max-denialDelay,now)+denialDelay
                }
            } else { remaining.append(item) }
        }
        deniedTasks = remaining
    }
    // A post returns only after every observer has run. Workers must yield
    // their own ARM64 context while the selected queues process the blocks.
    func deliverQueuedNotifications(_ calls:[(block:Int,queue:Int)],_ note:Int) throws {
        guard !calls.isEmpty, calls.count <= 256 - pendingBlocks.count else { throw Stop("通知の操作キュー上限") }
        let fence = try cpu.reserve(8)
        groups[fence] = calls.count
        for (block,queue) in calls {
            let route = operationRoute(queue,"guest.operation")
            pendingBlocks.append(.init(try cpu.read(block &+ 16,8),block,route.main,route.label,
                                       fence,note,queue,releaseAfterCall:true))
        }
        if scheduler.active != nil {
            // The last leaveGroup must wake a worker even if no timer is pending.
            groupRounds[fence] = GroupRound()
            try parkWorker { guest in
                guard guest.groups[fence] == 0 else { return nil }
                guest.groups[fence] = nil
                try guest.cpu.release(fence)
                return 0
            }
        } else {
            try waitOnMain { self.groups[fence] == 0 }
            guard groups[fence] == 0 else { throw Stop("通知の同期実行が完了しません") }
            groups[fence] = nil
            try cpu.release(fence)
        }
    }

    func enqueueOperation(_ handler:Int,queue:Int,argument:Int? = nil, additional:(Int,Int)? = nil) throws {
        guard pendingBlocks.count < 256 else { throw Stop("操作キューの上限") }
        let (entry,copy) = try copyGuestBlock(handler)
        let route = operationRoute(queue,"guest.operation")
        pendingBlocks.append(.init(entry,copy,route.main,route.label,nil,argument,queue,releaseAfterCall:true,additional:additional,dispatchBlock:true))
    }
    func submitBlockOperation(_ operation:Int,to queue:Int) throws {
        guard objects[operation] == "NSBlockOperation", let state = attributes[operation],
              let copy = state["executionBlock"], let entry = state["entry"],
              state["submitted"] == nil else { throw Stop("操作が不正または登録済みです") }
        guard pendingBlocks.count < 256 else { throw Stop("操作キューの上限") }
        let route = operationRoute(queue,"guest.operation")
        // Transfer the block's existing ownership to the work item.
        var item = WorkItem(entry,copy,route.main,route.label,nil,nil,queue,releaseAfterCall:true,dispatchBlock:true)
        item.operationID = operation
        let priority = state["priority"] ?? 0
        let index = pendingBlocks.firstIndex { existing in
            existing.queue == queue && (attributes[existing.operationID]?["priority"] ?? 0) < priority
        } ?? pendingBlocks.endIndex
        pendingBlocks.insert(item,at:index)
        attributes[operation]?["submitted"] = queue
        attributes[operation]?["executionBlock"] = nil
    }

    private func beginBlockOperation(_ item:WorkItem) throws -> Bool {
        let id = item.operationID
        guard id != 0 else { return true }
        if attributes[id]?["cancelled"] == 1 {
            try releaseCopiedBlock(item.context)
            attributes[id]?["finished"] = 1
            return false
        }
        attributes[id]?["executing"] = 1
        return true
    }

    private func finishBlockOperation(_ item:WorkItem) {
        guard item.operationID != 0 else { return }
        attributes[item.operationID]?["executing"] = nil
        attributes[item.operationID]?["finished"] = 1
    }
    var currentQueue = 0
    var queueSpecific = [Int:[Int:Int]]()
    var currentQueueLabel = "com.apple.main-thread"
    var inBackgroundBlock = false
    private var byrefCounts = [Int:Int]()
    private var blockCounts = [Int:Int]()
    // Foundation containers live for the guest session. Keep a single
    // additional owner for each heap block retained in those containers.
    private var collectionBlocks = Set<Int>()
    @discardableResult
    func collectionElement(_ ref:Int) -> Int {
        if let count = blockCounts[ref], collectionBlocks.insert(ref).inserted {
            blockCounts[ref] = count+1
        }
        return ref
    }
    func isStableBlock(_ ref:Int) -> Bool {
        blockCounts[ref] != nil || image.imports[ref] == "__NSConcreteGlobalBlock"
    }

    func releaseCopiedBlock(_ block:Int) throws {
        guard let count = blockCounts[block] else { return }
        if count > 1 { blockCounts[block] = count-1; return }
        blockCounts[block] = nil
        if try cpu.read(block+8,4) & (1<<25) != 0 {
            let descriptor = try cpu.read(block+24,8)
            try runBlockHelper(cpu.read(descriptor &+ 24,8),block,0)
        }
        try cpu.release(block)
    }
    private var localCFNotificationCenter = 0
    private var darwinCFNotificationCenter = 0
    private var cfObservers = [(center:Int,observer:Int,entry:Int,name:String?,sender:Int)]()
    private var copyDepth = 0

    @discardableResult
    func runBlockHelper(_ entry:Int,_ dest:Int,_ source:Int,_ argument:Int = 0,_ fourth:Int = 0,_ fifth:Int = 0,
                        captureSize:((Double,Double) -> Void)? = nil) throws -> Int {
        guard entry != 0, copyDepth < 16 else { throw Stop("ブロックのコピー処理上限") }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh, pc = cpu.pc, resume = cpu.continuation
        let flags = (cpu.zero,cpu.negative,cpu.carry,cpu.overflow)
        copyDepth += 1
        defer {
            copyDepth -= 1
            cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high; cpu.pc = pc; cpu.continuation = resume
            (cpu.zero,cpu.negative,cpu.carry,cpu.overflow) = flags
        }
        cpu.continuation = nil
        cpu.x[0] = dest
        cpu.x[1] = source
        cpu.x[2] = argument
        cpu.x[3] = fourth
        cpu.x[4] = fifth
        try cpu.execute(entry,call:dispatch)
        captureSize?(Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])),
                     Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1])))
        return cpu.x[0]
    }

    private func assignBlockField(_ dest:Int,source:Int,flags:Int) throws {
        // Captured objects live for the guest session. A captured __block
        // variable instead needs one forwarding cell shared by all copies.
        var value = source
        if source != 0, flags & 128 == 0 {
            switch flags & 15 {
            case 3: break
            case 7: value = try copyGuestBlock(source).1
            case 8:
                value = try cpu.read(source &+ 8,8)
                if let count = byrefCounts[value] {
                    byrefCounts[value] = count+1
                } else {
                    let size = try cpu.read(source &+ 20,4)
                    let options = try cpu.read(source &+ 16,4)
                    let helpers = options & (1<<25) != 0
                    guard value == source, ((helpers ? 40 : 24)...4096).contains(size) else { throw Stop("不正な __block 変数") }
                    value = try cpu.reserve(size)
                    for i in stride(from:0,to:size,by:8) {
                        let width = min(size-i,8)
                        try cpu.write(value+i,cpu.read(source &+ i,width),width)
                    }
                    try cpu.write(value+8,value,8)
                    try cpu.write(source &+ 8,value,8)
                    byrefCounts[value] = 2
                    if helpers { try runBlockHelper(cpu.read(value+24,8),value,source) }
                }
            default: throw Stop("未対応のブロックフィールド")
            }
        }
        try cpu.write(dest,value,8)
    }

    private func disposeBlockField(_ field:Int,flags:Int) throws {
        guard field != 0, flags & 128 == 0 else { return }
        if flags & 15 == 7 { try releaseCopiedBlock(field); return }
        guard flags & 15 == 8 else { return }
        let cell = try cpu.read(field &+ 8,8)
        guard let count = byrefCounts[cell] else { return } // Never escaped its stack frame.
        if count > 1 { byrefCounts[cell] = count-1; return }
        byrefCounts[cell] = nil
        if try cpu.read(cell+16,4) & (1<<25) != 0 {
            try runBlockHelper(cpu.read(cell+32,8),cell,0)
        }
        try cpu.release(cell)
    }

    func copyGuestBlock(_ block:Int) throws -> (Int,Int) {
        let entry = try cpu.read(block &+ 16,8)
        if let count = blockCounts[block] {
            blockCounts[block] = count+1
            return (entry,block)
        }
        let descriptor = try cpu.read(block &+ 24,8)
        let size = try cpu.read(descriptor &+ 8,8)
        guard entry != 0, (32...4096).contains(size) else { throw Stop("未対応の非同期ブロック") }
        let copy = try cpu.reserve(size)
        for i in stride(from:0,to:size,by:8) {
            let width = min(8,size-i)
            try cpu.write(copy+i,cpu.read(block &+ i,width),width)
        }
        if try cpu.read(block &+ 8,4) & (1<<25) != 0 {
            try runBlockHelper(cpu.read(descriptor &+ 16,8),copy,block)
        }
        blockCounts[copy] = 1
        return (entry,copy)
    }
    struct WorkItem {
        let dispatchBlock:Bool
        var operationID = 0
        let entry:Int, context:Int, main:Bool, label:String
        let group:Int?, argument:Int?, queue:Int, releaseAfterCall:Bool
        let additional:(Int,Int)?
        init(_ entry:Int,_ context:Int,_ main:Bool,_ label:String,_ group:Int?,_ argument:Int?,_ queue:Int,
             releaseAfterCall:Bool = false, additional:(Int,Int)? = nil, dispatchBlock:Bool = false) {
            self.dispatchBlock = dispatchBlock
            self.additional = additional
            self.entry = entry; self.context = context; self.main = main; self.label = label
            self.group = group; self.argument = argument; self.queue = queue
            self.releaseAfterCall = releaseAfterCall
        }
    }
    let swiftTasks = GuestSwiftTasks()
    func enqueueSwiftJob(_ job:GuestSwiftTasks.Job) throws {
        guard !job.ready, !job.completed, pendingBlocks.count < 256 else {
            throw Stop("Swift タスクの二重登録またはキュー上限")
        }
        let main = job.executor != 0 && job.executor == ui.mainActor
        let queue = try main ? swiftMainQueue() : (job.executor == 0 ? job.handle : job.executor)
        let label = main ? "com.apple.main-thread" : "guest.swift"
        job.ready = true
        pendingBlocks.append(.init(0,job.handle,main,label,nil,nil,queue))
    }
    private var pendingBlocks = [WorkItem]()
    // A suspended asynchronous block still occupies each serial queue on
    // its target chain. Work on unrelated queues can continue normally.
    private var occupiedDispatchQueues = Set<Int>()
    private func dispatchPath(_ queue:Int) -> [Int]? {
        var path = [Int](), ref = queue
        while ref != 0 {
            guard path.count < 32, !path.contains(ref) else { return nil }
            path.append(ref)
            ref = attributes[ref]?["target"] ?? 0
        }
        return path
    }
    private func availableDispatch(_ item:WorkItem) -> Bool {
        if objects[item.queue] == "NSOperationQueue" {
            if attributes[item.queue]?["suspended"] == 1 { return false }
            let limit = attributes[item.queue]?["limit"] ?? -1
            if limit > 0 && activeOperations(item.queue) >= limit { return false }
        }
        guard let path = dispatchPath(item.queue) else { return false }
        return !path.contains { occupiedDispatchQueues.contains($0) || dispatchPaused($0) }
    }
    private func dispatchPaused(_ queue:Int) -> Bool {
        (attributes[queue]?["suspendCount"] ?? 0) > 0 || attributes[queue]?["inactive"] == 1
    }
    private func requireActiveDispatchPath(_ queue:Int) throws {
        guard let path = dispatchPath(queue), !path.contains(where:dispatchPaused) else {
            throw Stop("停止中または循環したキューへの同期処理")
        }
    }
    private var hasRunnableBlocks:Bool {
        pendingBlocks.contains(where:availableDispatch)
    }
    private func startBackgroundBlock(_ block:WorkItem) throws -> Bool {
        guard block.dispatchBlock, !block.main, (launchUI.active || navigation.current != 0), scheduler.active == nil else { return false }
        guard let path = dispatchPath(block.queue) else { throw Stop("キュー参照の循環または深さ上限") }
        if path.contains(where:{ image.imports[$0] == "__dispatch_main_q" }) { return false }
        let lanes = path.filter { !queueIsConcurrent($0) }
        occupiedDispatchQueues.formUnion(lanes)
        do { try startDispatchWorker(block) }
        catch {
            occupiedDispatchQueues.subtract(lanes)
            throw error
        }
        return true
    }
    func dispatchCompleted(_ block:WorkItem) throws {
        finishBlockOperation(block)
        if block.releaseAfterCall { try releaseCopiedBlock(block.context) }
        if let group = block.group { try leaveGroup(group) }
        if let path = dispatchPath(block.queue) {
            occupiedDispatchQueues.subtract(path.filter { !queueIsConcurrent($0) })
        }
    }
    var animationsEnabled = true
    var animationDuration = 0.0
    func enqueueAnimationCompletion(_ handler:Int) throws {
        try enqueueMainCompletion(handler,argument:1)
    }
    func enqueueMainCompletion(_ handler:Int,argument:Int? = nil) throws {
        guard pendingBlocks.count < 256 else { throw Stop("メインキューの完了処理上限") }
        let queue = try swiftMainQueue()
        let (entry,copy) = try copyGuestBlock(handler)
        pendingBlocks.append(.init(entry,copy,true,"com.apple.main-thread",nil,argument,queue,releaseAfterCall:true))
    }
    private var delayed = [(deadline:Int,item:WorkItem)]()
    var timerSources = Set<Int>()
    var hasQueueTimers:Bool { !delayed.isEmpty || !timerSources.isEmpty }
    var pendingWorkCount:Int { pendingBlocks.count }
    var nextQueueDeadline:Int? {
        var next = delayed.filter { !$0.item.main }.map { $0.deadline }.min()
        for id in timerSources where timerDue(id,by:Int.max) {
            if let state = attributes[id], let deadline = state["deadline"],
               image.imports[state["queue"] ?? 0] != "__dispatch_main_q" {
                next = min(next ?? deadline,deadline)
            }
        }
        return next
    }
    private func timerDue(_ source:Int,by tick:Int) -> Bool {
        guard let state = attributes[source], state["depth"] == 0, state["handler"] != nil,
              let deadline = state["deadline"] else { return false }
        return deadline <= tick
    }
    // A main-queue callback can hide an overlay after the lifecycle pass.
    // Schedule another turn even if no timer or block remains to drive it.
    var pendingWindowTransition:Bool {
        guard navigation.current != 0, visible != 0, let root = attributes[visible]?["setRootViewController:"], root != 0 else { return false }
        return (try? presentationFront(root).controller) != navigation.current
    }
    private var needsNextFrame:Bool { hasRunnableBlocks || hasTimedWork || pendingWindowTransition }
    var hasTimedWork:Bool { hasReadyTransaction || mainSourceDue || hasLayerAnimationWork || !deniedTasks.isEmpty || workerDue(by:Int.max) || !delayed.isEmpty || timerSources.contains { timerDue($0,by:Int.max) } || timers.values.contains { $0.loop != nil && $0.loop == runLoopObjects[1] } }
    func workIsDue(now:Double) -> Bool {
        if hasReadyTransaction || mainSourceDue || pendingWindowTransition || layerAnimationDue(now:now) { return true }
        let tick = scheduler.now
        if !deniedTasks.isEmpty && (tick >= denialDeadline || deniedTasks.contains { attributes[$0.context]?["state"] == 2 }) { return true }
        return hasRunnableBlocks || workerDue(by:tick) || delayed.contains { $0.deadline <= tick } || timerSources.contains { timerDue($0,by:tick) } ||
            timers.values.contains { $0.loop != nil && $0.loop == runLoopObjects[1] && $0.deadline <= now }
    }
    func dueWork(now:Int) throws {
        for source in timerSources.sorted() where timerDue(source,by:now) {
            guard let state = attributes[source], let handler = state["handler"], let queue = state["queue"],
                  let deadline = state["deadline"], let interval = state["interval"],
                  pendingBlocks.count < 256 else { throw Stop("タイマーキューの上限") }
            let elapsed = now - deadline
            if interval > 0 {
                let (next,overflow) = now.addingReportingOverflow(interval - elapsed % interval)
                attributes[source]?["deadline"] = overflow ? nil : next
                attributes[source]?["data"] = min(Int.max-1,elapsed/interval)+1
            } else {
                attributes[source]?["deadline"] = nil
                attributes[source]?["data"] = 1
            }
            pendingBlocks.append(.init(try cpu.read(handler+16,8),handler,image.imports[queue] == "__dispatch_main_q",
                                  queues[queue] ?? "guest.timer",nil,nil,queue))
        }
        let ready = delayed.filter { $0.deadline <= now }
        guard pendingBlocks.count + ready.count <= 256 else { throw Stop("キュー上限") }
        delayed.removeAll { $0.deadline <= now }
        pendingBlocks.append(contentsOf:ready.sorted { $0.deadline < $1.deadline }.map { $0.item })
    }
    // SC callbacks receive (target, flags, info), not a block context.
    func scheduleReachability(_ id:Int) throws {
        pendingBlocks.removeAll { $0.context == id }
        guard let state = attributes[id], let entry = state["reachHandler"],
              let queue = state["reachQueue"] ?? state["reachLoop"] else { return }
        guard pendingBlocks.count < 256 else { throw Stop("通信状態通知の上限") }
        let main = image.imports[queue] == "__dispatch_main_q" || queue == loops[1]
        pendingBlocks.append(.init(entry,id,main,queues[queue] ?? "guest.reachability",nil,state["routeFlags"] ?? 0,queue))
    }
    private var pathUpdates = [Int:Int]()
    func enqueuePathUpdate(_ block:Int,path:Int,queue:Int,monitor:Int) throws {
        guard pendingBlocks.count < 256 else { throw Stop("ネットワーク状態通知の上限") }
        let entry = try cpu.read(block &+ 16,8)
        pathUpdates[block] = monitor
        pendingBlocks.append(.init(entry,block,image.imports[queue] == "__dispatch_main_q",queues[queue] ?? "guest.path",nil,path,queue))
    }
    private var notifications = [Int:[WorkItem]]()
    func enqueueCallback(_ handler:Int,argument:Int) throws {
        guard pendingBlocks.count < 256 else { throw Stop("コールバック上限") }
        let (entry,copy) = try copyGuestBlock(handler)
        pendingBlocks.append(.init(entry,copy,false,"guest.callback",nil,argument,0))
    }
    // Waiters belong to the current round. Re-entering the same group after
    // it reaches zero must not put already released waiters back to sleep.
    private final class GroupRound { var completedAt:Int? }
    private var groupRounds = [Int:GroupRound]()
    func performOnThread(_ receiver:Int,selector:Int,thread:Int,object:Int,wait:Bool) throws {
        let name = try selectorName(selector)
        guard let destination = threads.first(where:{ $0.value == thread })?.key,
              let cls = classIDs[type(receiver)],
              let entry = try inheritedMethod(cls,name,isClass:classes[receiver] != nil) else {
            throw Stop("スレッドか実行先を解決できません " + name)
        }
        if wait && destination == localThreadID {
            _ = try runBlockHelper(entry,receiver,selector,object)
            cpu.x[0] = 0
            return
        }
        guard destination == 1 || destination == 0, pendingBlocks.count < 256 else {
            throw Stop("未対応のスレッドへの転送またはキュー上限")
        }
        let main = destination == 1
        let queue = main ? (image.imports.first(where:{ $0.value == "__dispatch_main_q" })?.key ?? 0) : 0
        let group = try wait ? make("OS_dispatch_group") : nil
        if let group { groups[group] = 1 }
        pendingBlocks.append(.init(entry,receiver,main,main ? "com.apple.main-thread" : "guest.thread",
                                   group,selector,queue,additional:(object,0)))
        cpu.x[0] = 0
        if let group { try waitForGroup(group,deadline:-1) }
    }

    // Only an outer, regular main-queue block entered by the display pump
    // can be suspended. Nested calls still have Swift frames to unwind.
    private final class MainTurn {
        let block:WorkItem, previous:Int, afterUpdate:Bool
        var registers = GuestCPU.Registers()
        var poll:((UIKitGuest) -> Int?)?
        var deadline = -1
        var budget = WaitBudget()
        init(_ block:WorkItem,_ previous:Int,_ afterUpdate:Bool) {
            self.block = block; self.previous = previous; self.afterUpdate = afterUpdate
        }
    }
    private var mainTurn:MainTurn?
    fileprivate var mainParked:Bool { mainTurn != nil }
    var waitingForDisplayGroup:Bool { mainTurn?.poll != nil }
    private func waitForGroup(_ id:Int,deadline:Int,allowPause:Bool = false) throws {
        if groups[id] == 0 { cpu.x[0] = 0; return }
        guard deadline >= -1 else { throw Stop("未対応のグループ待機時刻") }
        if deadline != -1 && deadline <= scheduler.now { cpu.x[0] = 1; return }
        let round = groupRounds[id] ?? GroupRound()
        groupRounds[id] = round
        func result(_ guest:UIKitGuest) -> Int? {
            if let end = round.completedAt { return deadline == -1 || end < deadline ? 0 : 1 }
            return deadline != -1 && guest.scheduler.now >= deadline ? 1 : nil
        }
        if scheduler.active != nil {
            try parkWorker(deadline:deadline,result)
            return
        }
        if allowPause, let turn = mainTurn, cpu.interpreterDepth == 1, waitDepth == 0,
           !inBackgroundBlock, currentQueue == turn.block.queue, frameDeadline != nil,
           image.imports[cpu.pc] == "_dispatch_group_wait" {
            turn.poll = result
            turn.deadline = deadline
            turn.budget = WaitBudget()
            cpu.pauseMain = true
            return
        }
        try waitOnMain(deadline:deadline) { result(self) != nil }
        guard let status = result(self) else { throw Stop("グループ待機を解除できません") }
        cpu.x[0] = status
    }
    private func leaveGroup(_ id:Int) throws {
        guard let count = groups[id], count > 0 else { throw Stop("不正なグループ退出") }
        groups[id] = count-1
        if count == 1, let round = groupRounds.removeValue(forKey:id) {
            round.completedAt = scheduler.now
            scheduler.needsPoll = true
        }
        if count == 1, let waiting = notifications.removeValue(forKey:id) {
            guard pendingBlocks.count + waiting.count <= 256 else { throw Stop("キュー上限") }
            pendingBlocks.append(contentsOf:waiting)
        }
    }
    var frameDeadline:Int? {
        guard appMain, visible != 0, navigation.current != 0 || launchUI.last != nil else { return nil }
        return max(cpu.eventStart,cpu.startupSteps) + min(1_000_000,cpu.executionLimit/2)
    }
    var shouldPresentEvent:Bool {
        guard let deadline = frameDeadline else { return false }
        return cpu.steps >= deadline
    }

    // Return false while the main queue is still waiting. Cooperate from
    // depth zero so newly dispatched workers also respect the frame deadline.
    private func driveMain(_ turn:MainTurn) throws -> Bool {
        mainTurn = turn
        defer {
            cpu.pauseMain = false
            if turn.poll != nil { cpu.exchangeRegisters(&turn.registers) }
            else { mainTurn = nil }
        }
        while true {
            if let poll = turn.poll {
                try waitOnMain(deadline:turn.deadline,budget:turn.budget) {
                    self.shouldPresentEvent || (self.scheduler.pinnedOwner == nil && poll(self) != nil)
                }
                if scheduler.pinnedOwner != nil { return false }
                guard let status = poll(self) else {
                    if shouldPresentEvent { return false }
                    throw Stop("グループ待機を解除できません")
                }
                cpu.x[0] = status
                turn.poll = nil
            }
            cpu.pauseMain = false
            try cpu.resume(worker:false,mainBlock:true,call:dispatch)
            if turn.poll == nil { return true }
        }
    }

    private func restoreMain(_ turn:MainTurn) throws {
        let previous = (currentQueue,currentQueueLabel,inBackgroundBlock)
        let saved = (cpu.x,cpu.fp,cpu.fpHigh)
        defer {
            (currentQueue,currentQueueLabel,inBackgroundBlock) = previous
            (cpu.x,cpu.fp,cpu.fpHigh) = saved
        }
        let block = turn.block
        currentQueue = block.queue; currentQueueLabel = block.label
        inBackgroundBlock = false
        cpu.exchangeRegisters(&turn.registers)
        if try driveMain(turn) {
            finishBlockOperation(block)
            if block.releaseAfterCall { try releaseCopiedBlock(block.context) }
            if let group = block.group { try leaveGroup(group) }
            try presentLaunchTurn()
        }
    }

    func drainBlocks(beforeDisplay:Bool = false,interactive:Bool = false,
                     displayTurn:(previous:Int,afterUpdate:Bool)? = nil) throws {
        try flushTransactionCompletions()
        if beforeDisplay && pendingWindowTransition { return }
        if shouldPresentEvent { return }
        // A large background decode can be ready on every frame. Reserve a
        // quarter of this turn for ready callbacks, without giving a paused
        // serial queue to another item or shortening synchronous waits.
        var workerDeadline:Int?
        if !scheduler.order.isEmpty, let deadline = frameDeadline, hasRunnableBlocks {
            workerDeadline = deadline - (deadline - cpu.steps) / 4
        }
        for _ in 0..<scheduler.order.count {
            if let end = workerDeadline, cpu.steps >= end { break }
            if try !runWorker(until:workerDeadline) { break }
            if shouldPresentEvent { return }
        }
        if !delayed.isEmpty || !timerSources.isEmpty { try dueWork(now:scheduler.now) }
        resumeDeniedTasks()
        // Sample pressure against the guest heap quota, not the host process.
        let percent = cpu.heap.count*100/cpu.heapLimit
        let event = percent >= 95 ? 4 : (percent >= 80 ? 2 : 1)
        for source in pressureSources.sorted() {
            guard let state = attributes[source], state["depth"] == 0, state["data"] != event else { continue }
            attributes[source]?["data"] = event
            guard let mask = state["mask"], mask & event != 0, let block = state["handler"],
                  let queue = state["queue"], pendingBlocks.count < 256 else { continue }
            let entry = try cpu.read(block+16,8)
            pendingBlocks.append(.init(entry,block,image.imports[queue] == "__dispatch_main_q",queues[queue] ?? "guest.pressure",nil,nil,queue))
        }
        guard !pendingBlocks.isEmpty else { return }
        let originalLabel = currentQueueLabel, originalQueue = currentQueue, old = inBackgroundBlock
        defer { inBackgroundBlock = old; currentQueueLabel = originalLabel; currentQueue = originalQueue }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh
        defer { cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high }
        var index = 0, allowTask = true
        while !pendingBlocks.isEmpty {
            if shouldPresentEvent || (beforeDisplay && pendingWindowTransition) { break }
            // An active scene can resume the queue after an appearance or a
            // frame. Do not starve those events when blocks submit more work.
            if index >= 256 {
                if launchUI.active || (appMain && visible != 0) { break }
                throw Stop("非同期処理の上限")
            }
            // Offer a generic Swift executor a turn between dispatch callbacks.
            // Jobs for MainActor stay in FIFO order with the main queue.
            let position = allowTask ? pendingBlocks.firstIndex {
                !$0.main && $0.entry == 0 && swiftTasks.jobs[$0.context] != nil && availableDispatch($0)
            } : nil
            // Give input a short main-queue turn without changing FIFO order
            // within a queue. Resume the normal executor policy after eight calls.
            let input = interactive && index < 8 ? pendingBlocks.firstIndex { $0.main && availableDispatch($0) } : nil
            guard let selected = input ?? position ?? pendingBlocks.firstIndex(where:availableDispatch) else { break }
            let block = pendingBlocks.remove(at:selected)
            allowTask = block.entry != 0 || swiftTasks.jobs[block.context] == nil
            index += 1
            if let monitor = pathUpdates.removeValue(forKey:block.context),
               attributes[monitor]?["cancelled"] == 1 { continue }
            cpu.x[31] = argv
            currentQueue = block.queue
            currentQueueLabel = block.label
            inBackgroundBlock = !block.main
            cpu.x[0] = block.context
            if let argument = block.argument { cpu.x[1] = argument }
            if let pair = block.additional { cpu.x[2] = pair.0; cpu.x[3] = pair.1 }
            if attributes[block.context]?["reachHandler"] == block.entry {
                cpu.x[2] = attributes[block.context]?["reachInfo"] ?? 0
            }
            do {
                if try !beginBlockOperation(block) { continue }
                if try startBackgroundBlock(block) { continue }
                let operation = type(block.queue) == "NSOperationQueue"
                if operation { executingOperations[block.queue,default:0] += 1 }
                defer { if operation { executingOperations[block.queue,default:0] -= 1 } }
                if block.entry == 0 && swiftTasks.jobs[block.context] != nil {
                    try runSwiftJob(block.context)
                } else if block.entry == 0 && type(block.context) == "NSURLSessionDataTask" {
                    try completeDataTask(block.context)
                } else if block.entry == 0 && type(block.context) == "AVAssetDownloadURLSession" {
                    try completeAssetInvalidation(block.context)
                } else if let phase = displayTurn, block.main, block.dispatchBlock,
                          block.entry != 0, !operation, block.operationID == 0, cpu.interpreterDepth == 0,
                          frameDeadline != nil {
                    cpu.pc = block.entry
                    cpu.x[30] = 0
                    let turn = MainTurn(block,phase.previous,phase.afterUpdate)
                    if try !driveMain(turn) { return }
                } else { try cpu.execute(block.entry,call:dispatch) }
                finishBlockOperation(block)
                if block.releaseAfterCall {
                    try releaseCopiedBlock(block.context)
                }
                if let group = block.group { try leaveGroup(group) }
                if block.main { try presentLaunchTurn() }
            }
            catch let error as Stop {
                throw Stop("非同期処理 \(index)・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
            }
        }
    }

    private var waitingQueues = Set<Int>()
    private var waitDepth = 0
    private var waitingOnMain = false
    private func queueIsConcurrent(_ queue:Int) -> Bool {
        if objects[queue] == "NSOperationQueue" { return queue != mainOperationQueue && attributes[queue]?["limit"] != 1 }
        if globalsByPriority.values.contains(queue) { return true }
        return (attributes[queue]?["flags"] ?? 0) & 1 != 0 && queues[queue] != nil
    }
    // Yield to the oldest eligible callback without re-entering a paused
    // serial queue. A main-thread waiter cannot run its own main queue.
    func cooperateUntilSignalled(_ object:Int,condition:Int) throws {
        // The signalling block may have already left the queue and be
        // waiting for a worker turn following a frame boundary.
        try waitOnMain {
            attributes[object]?["held"] != 1 && (attributes[object]?["condition"] ?? 0) == condition
        }
    }

    func cooperate(until done:() -> Bool) throws {
        let caller = currentQueue, label = currentQueueLabel, background = inBackgroundBlock
        // Queue zero can represent the main thread or a system completion.
        let waitingID = caller == 0 && background ? -2 : caller
        // A blocked callback occupies a serial lane, but a global or
        // concurrent queue can still run another callback that releases it.
        let exclusive = !queueIsConcurrent(caller)
        guard waitDepth < 8, !exclusive || waitingQueues.insert(waitingID).inserted else {
            throw Stop("キューの循環待機または深さ上限")
        }
        waitDepth += 1
        let mainOccupied = waitingOnMain
        if !background { waitingOnMain = true }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh, pc = cpu.pc
        let flags = (cpu.zero,cpu.negative,cpu.carry,cpu.overflow)
        let bindings = taskBindings, keys = threadValues, job = swiftTasks.active
        swiftTasks.active = nil
        defer { swiftTasks.active = job }
        defer {
            waitDepth -= 1
            waitingOnMain = mainOccupied
            if exclusive { waitingQueues.remove(waitingID) }
            currentQueue = caller; currentQueueLabel = label; inBackgroundBlock = background
            taskBindings = bindings; threadValues = keys.filter { threadKeys[$0.key] != nil }
            cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high; cpu.pc = pc
            (cpu.zero,cpu.negative,cpu.carry,cpu.overflow) = flags
        }
        func runnable(_ item:WorkItem) -> Bool {
            guard availableDispatch(item) else { return false }
            if item.main { return !waitingOnMain }
            if item.queue == 0 { return !waitingQueues.contains(-2) }
            var queue = item.queue
            for _ in 0..<32 {
                if waitingQueues.contains(queue) || image.imports[queue] == "__dispatch_main_q" { return false }
                guard let target = attributes[queue]?["target"], target != 0 else { return true }
                queue = target
            }
            return false
        }
        guard registers[31] > cpu.low+4096, registers[31] <= cpu.low+cpu.stack.count else {
            throw Stop("キュー待機中のスタック上限")
        }
        for consumed in 0...256 {
            if done() { return }
            guard let index = pendingBlocks.firstIndex(where:runnable) else { break }
            let queue = pendingBlocks[index].queue
            guard consumed < 256 else { throw Stop("待機中の非同期処理の上限") }
            let item = pendingBlocks.remove(at:index)
            if let monitor = pathUpdates.removeValue(forKey:item.context),
               attributes[monitor]?["cancelled"] == 1 { continue }
            currentQueue = queue
            currentQueueLabel = item.label
            inBackgroundBlock = !item.main
            taskBindings = []
            threadValues = [:]
            cpu.x = Array(repeating:0,count:32)
            cpu.fp = cpu.x; cpu.fpHigh = cpu.x
            cpu.x[31] = (registers[31]-256) & ~15
            cpu.x[0] = item.context
            cpu.x[1] = item.argument ?? 0
            if let pair = item.additional { cpu.x[2] = pair.0; cpu.x[3] = pair.1 }
            if attributes[item.context]?["reachHandler"] == item.entry {
                cpu.x[2] = attributes[item.context]?["reachInfo"] ?? 0
            }
            do {
                if try !beginBlockOperation(item) { continue }
                if try startBackgroundBlock(item) { continue }
                let operation = type(queue) == "NSOperationQueue"
                if operation { executingOperations[queue,default:0] += 1 }
                defer { if operation { executingOperations[queue,default:0] -= 1 } }
                if item.entry == 0 && swiftTasks.jobs[item.context] != nil {
                    try runSwiftJob(item.context)
                } else if item.entry == 0 && type(item.context) == "NSURLSessionDataTask" {
                    try completeDataTask(item.context)
                } else if item.entry == 0 && type(item.context) == "AVAssetDownloadURLSession" {
                    try completeAssetInvalidation(item.context)
                } else { try cpu.execute(item.entry,call:dispatch) }
                finishBlockOperation(item)
                if item.releaseAfterCall { try releaseCopiedBlock(item.context) }
                if let group = item.group { try leaveGroup(group) }
                if item.main { try presentLaunchTurn() }
            } catch let error as Stop {
                throw Stop("条件待機中の非同期処理・" + (error.errorDescription ?? "未対応"))
            }
        }
    }
    var semaphores = [Int:GuestSemaphore]()
    var groups = [Int:Int]()
    let scheduler = GuestScheduler()
    var taskDefaults = [Int:Int]()
    var taskBindings = [(key:Int,value:Int)]()
    var threadKeys = [Int:Int]()
    var threadValues = [Int:Int]()
    var conditionVariables = Set<Int>()
    private var initializingOnce = [Int:Int]()
    var mutexDepth = [Int:Int]()
    private var mutexAttributes = [Int:Int]()
    private var recursiveMutexes = Set<Int>()
    private var checkedMutexes = Set<Int>()
    var recursiveLocks = [Int:Int]()
    var globalsByPriority = [Int:Int]()
    var queues = [Int:String]()
    var sceneRole = 0, connectedScene = 0
    var background = BackgroundState()
    var observation = GuestObservation()
    var archives = GuestArchives()
    var applicationState = 1
    var classIDs = [String:Int]()
    var classes = [Int:String]()
    var categories = [String:[Int]]()
    var addedMethods = [String:[String:Int]]()
    var addedReturnTypes = [String:[String:Character]]()
    var methodTypes = [Int:Int]()
    var protocolIDs = [String:Int]()
    var metaOwners = [Int:Int]()
    var methodHandles = [Int:(key:Int,entry:Int)]()
    var initializedClasses = Set<Int>()
    var initializationDepth = 0
    var originalKeys = [Int:[String:Int]]()
    var blockMethods = [Int:(entry:Int,block:Int)]()
    var resolving = Set<String>()
    var selectors = [Int:String]()
    var objects = [Int:String]()
    // Property offsets belong to the original allocation even if the
    // receiver's runtime class changes during initialization.
    private var propertyStorage = [Int:Int]()
    private func hasPropertySlot(_ ref:Int,_ offset:Int) -> Bool {
        guard objects[ref] != nil, let bytes = propertyStorage[ref] else { return false }
        return offset >= 0 && offset <= bytes-8
    }
    var associations = [Int:[Int:Int]]()
    var attributes = [Int:[String:Int]]()
    var children = [Int:[Int]]()
    var constraints = GuestConstraints()
    var appearance = GuestAppearance()
    var textInput = GuestTextInput()
    var gestures = [Int:[Int]]()
    var interactions = [Int:[Int]]()
    var gestureTargets = [Int:[(target:Int,action:String)]]()
    var viewFrames = [Int:[Double]]()
    var labels = [Int:GuestLabel]()
    var delegate = 0, visible = 0, appMain = false
    var guestWindows = GuestWindows()
    var actions = [Int:(target:Int, selector:String)]()
    var layout: ConstraintLayout?
    var navigation = GuestNavigation()
    private var imagePathPointers = [Int:Int]()
    private func guestImagePath(_ base:Int) throws -> Int {
        if let pointer = imagePathPointers[base] { return pointer }
        guard let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty,
              !executable.contains("/"), !executable.utf8.contains(0) else { return 0 }
        let component:String
        if base == image.base { component = executable }
        else if let name = image.modules[base] { component = "Frameworks/" + name }
        else { return 0 }
        let bytes = ("/App/" + executable + ".app/" + component).utf8CString
        guard bytes.count <= 4096 else { throw Stop("イメージのパス上限") }
        let pointer = try cpu.reserve(bytes.count)
        for (i,c) in bytes.enumerated() { try cpu.write(pointer+i,Int(c),1) }
        imagePathPointers[base] = pointer
        return pointer
    }
    private var randSeed = 1
    var argv = 0, guestErrno = 0
    var descriptors = [Int:GuestDescriptor]()
    var virtualCF = GuestCoreFoundation()
    var pendingOutlets = [(Int,String,Int)]()

    var localized:[String:Any]?
    var localizedInfo = 0
    let info:[String:Any]
    var mainBundle = 0, infoDictionary = 0
    init(_ image: MachImage,info:[String:Any] = [:]) {
        self.info = info
        self.image = image
        cpu = GuestCPU(image)
    }

    func make(_ type: String) throws -> Int {
        guard objects.count < cpu.handleLimit else { throw Stop("オブジェクト数超過") }
        let size:Int
        if let cls = classIDs[type] {
            // instanceSize includes realized superclass growth. Give known
            // small records a 256-byte floor for bridge bookkeeping and keep
            // the conservative slot for classes without a usable declaration.
            let bytes = try instanceSize(cls)
            size = bytes < 16 ? 512 : max(256,(bytes+15) & ~15)
        } else {
            // Only compact built-in types whose payload lives in the bridge.
            // Fast enumeration exposes an eight-byte mutation word at +128.
            switch type {
            case "NSDictionary","NSMutableDictionary","NSArray","NSMutableArray",
                 "NSSet","NSMutableSet","NSOrderedSet","NSMutableOrderedSet": size = 160
            case "NSString","NSNumber","UIColor","NSLock","UITraitCollection": size = 128
            default: size = 512
            }
        }
        let next = try size > 512 ? cpu.reserve(size) : cpu.allocate(size)
        objects[next] = type
        propertyStorage[next] = size
        return next
    }
    // Constant floating point NSNumber records use the word after the isa.
    // Check both the section and record alignment before reading that word.
    func constantFloatingValue(_ id:Int) -> Double? {
        let isDouble:Bool
        if let section = image.sections["__objc_doubleobj"], id >= section.address,
           id <= section.address + section.size - 16, (id-section.address) % 16 == 0 { isDouble = true }
        else if let section = image.sections["__objc_floatobj"], id >= section.address,
                id <= section.address + section.size - 16, (id-section.address) % 16 == 0 { isDouble = false }
        else { return nil }
        guard let bits = try? image.load(id+8) else { return nil }
        if let value = collection.floating[id] { return value }
        let value = isDouble ? Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                             : Double(Float(bitPattern:UInt32(truncatingIfNeeded:bits)))
        collection.floating[id] = value
        collection.numbers[id] = NSNumber(value:value).intValue
        collection.numberTypes[id] = isDouble ? 100 : 102
        return value
    }
    private static func collectionElementName(_ symbol:String) -> String? {
        switch symbol {
        case "_UICollectionElementKindSectionHeader", "_UICollectionElementKindSectionFooter":
            return String(symbol.dropFirst())
        default: return nil
        }
    }
    func type(_ id: Int) -> String {
        if constantFloatingValue(id) != nil { return "NSNumber" }
        if let section = image.sections["__objc_intobj"], id >= section.address,
           id <= section.address + section.size - 24, (id-section.address) % 24 == 0 { return "NSNumber" }
        if let section = image.sections["__objc_arrayobj"], id >= section.address,
           id <= section.address + section.size - 24, (id-section.address) % 24 == 0 { return "NSConstantArray" }
        if let section = image.sections["__objc_dictobj"], id >= section.address,
           id <= section.address + section.size - 40, (id-section.address) % 40 == 0 { return "NSConstantDictionary" }
        if let section = image.sections["__cfstring"], id >= section.address,
           id < section.address + section.size, (id-section.address) % 32 == 0 { return "NSString" }
        if let name = objects[id] ?? classes[id] { return name }
        if let symbol = image.imports[id] {
            switch symbol {
            case let value where Self.collectionElementName(value) != nil || Self.layerStrings[value] != nil || audioConstant(value) != nil || Self.typographyConstant(value) != nil || Self.fileSystemConstant(value) != nil || Self.keychainConstant(value) != nil || Self.errorConstant(value) != nil: return "NSString"
            case "___kCFBooleanTrue","___kCFBooleanFalse": return "NSNumber"
            case "___NSArray0__struct","___NSArray0__": return "NSArray"
            case "___NSDictionary0__struct","___NSDictionary0__": return "NSDictionary"
            case "___NSSet0__struct","___NSSet0__": return "NSSet"
            default: break
            }
        }
        if let symbol = image.imports[id], symbol.hasPrefix("_OBJC_CLASS_$_") {
            return String(symbol.dropFirst("_OBJC_CLASS_$_".count))
        }
        return "?"
    }
    func ro(_ id: Int) throws -> Int { try image.load(id &+ 32) & ~7 }
    func method(_ id: Int, _ selector: String) throws -> Int? {
        let name = type(id)
        if let imp = addedMethods[name]?[selector] { return imp }
        for list in (categories[name] ?? []).reversed() {
            if let imp = try lookupMethod(list,selector) { return imp }
        }
        guard image.imports[id]?.hasPrefix("_OBJC_CLASS_$_") != true else { return nil }
        return try lookupMethod(image.load(ro(id) &+ 32) & ~3,selector)
    }
    func copyMethods(_ cls:Int,_ outCount:Int) throws -> Int {
        let owner = metaOwners[cls] ?? cls
        guard let name = classes[owner] else {
            if outCount != 0 { try cpu.write(outCount,0,4) }
            return 0
        }
        var lists = Array((categories[(owner == cls ? "" : "+") + name] ?? []).reversed())
        lists.append(try image.load(ro(cls) &+ 32) & ~3)
        var handles = [Int]()
        for list in lists where list != 0 {
            _ = try scanMethods(list,nil) { pointer in
                guard handles.count < 65536 else { throw Stop("メソッド列挙上限") }
                handles.append(pointer)
            }
        }
        if outCount != 0 { try cpu.write(outCount,handles.count,4) }
        guard !handles.isEmpty else { return 0 }
        let result = try cpu.reserve(8*(handles.count+1))
        for (i,h) in handles.enumerated() { try cpu.write(result+8*i,h,8) }
        return result
    }
    // Cache individual immutable image lists, not a class's effective method.
    // Added/replaced methods and categories still take precedence at each send.
    private struct MethodLookup:Hashable {
        let list:Int
        let selector:String
    }
    private var methodCache = [MethodLookup:(entry:Int?,name:Int)]()

    func lookupMethod(_ list:Int,_ selector:String) throws -> Int? {
        if list == 0 { return nil }
        let key = MethodLookup(list:list,selector:selector)
        if let hit = methodCache[key] {
            // scanMethods sets _cmd on a hit and leaves it untouched on a miss.
            if hit.entry != nil { cpu.x[1] = hit.name }
            return hit.entry
        }
        let entry = try scanMethods(list,selector) { _ in }
        if methodCache.count < 32_768, selector.utf8.count <= 128 {
            methodCache[key] = (entry,entry == nil ? 0 : cpu.x[1])
        }
        return entry
    }
    private func scanMethods(_ list:Int,_ selector:String?,_ emit:(Int) throws -> Void) throws -> Int? {
        if list == 0 { return nil }
        let flags = try image.load(list,4), count = try image.load(list &+ 4,4)
        let relative = flags & 0x80000000 != 0, step = flags & 0xfffc
        guard count <= 16384, step >= (relative ? 12 : 24) else { throw Stop("メソッド一覧不正") }
        func relativeAddress(_ a: Int) throws -> Int {
            a &+ Int(Int32(truncatingIfNeeded: try image.load(a,4)))
        }
        for i in 0..<count {
            let p = list &+ 8 &+ (i*step)
            var key = try relative ? relativeAddress(p) : image.load(p)
            if relative && flags & 0x40000000 == 0 { key = try image.load(key) }
            let name = try image.cString(key)
            if selector == nil || name == selector {
                selectors[key] = name
                let imp = try relative ? relativeAddress(p &+ 8) : image.load(p &+ 16)
                methodHandles[p] = (key,imp)
                methodTypes[p] = try relative ? relativeAddress(p &+ 4) : image.load(p &+ 8)
                if selector == nil { try emit(p); continue }
                cpu.x[1] = key
                return imp
            }
        }
        return nil
    }
    static let contentSizes = [
        "ExtraSmall":"XS", "Small":"S", "Medium":"M", "Large":"L", "ExtraLarge":"XL",
        "ExtraExtraLarge":"XXL", "ExtraExtraExtraLarge":"XXXL", "AccessibilityMedium":"AccessibilityM",
        "AccessibilityLarge":"AccessibilityL", "AccessibilityExtraLarge":"AccessibilityXL",
        "AccessibilityExtraExtraLarge":"AccessibilityXXL","AccessibilityExtraExtraExtraLarge":"AccessibilityXXXL"
    ]

    static func typographyConstant(_ symbol:String) -> String? {
        if symbol.hasPrefix("_UIFontTextStyle") {
            let style = String(symbol.dropFirst("_UIFontTextStyle".count))
            switch style {
            case "LargeTitle","Title1","Title2","Title3","Headline","Subheadline",
                 "Body","Callout","Footnote","Caption1","Caption2":
                return "UICTFontTextStyle" + style
            default: return nil
            }
        }
        if symbol.hasPrefix("_UIContentSizeCategory"),
           let suffix = contentSizes[String(symbol.dropFirst("_UIContentSizeCategory".count))] {
            return "UICTContentSizeCategory"+suffix
        }
        switch symbol {
        case "_UIFontSlantTrait": return "NSCTFontSlantTrait"
        case "_UIFontWidthTrait": return "NSCTFontWidthTrait"
        case "_UIFontWeightTrait": return "NSCTFontWeightTrait"
        case "_UIFontSymbolicTrait": return "NSCTFontSymbolicTrait"
        case "_UIFontDescriptorFamilyAttribute": return "NSFontFamilyAttribute"
        case "_UIFontDescriptorSizeAttribute": return "NSFontSizeAttribute"
        case "_UIFontDescriptorTraitsAttribute": return "NSFontTraitsAttribute"
        case "_UIFontDescriptorNameAttribute": return "NSFontNameAttribute"
        case "_kCTFontVariationAttribute": return "NSCTFontVariationAttribute"
        // Core Text and Foundation share several attributed-string keys.
        // Other keys must retain distinct identities when a range is copied
        // or a discontinuous attribute is removed during truncation.
        case "_kCTSuperscriptAttributeName": return "NSSuperscript"
        case "_kCTGlyphInfoAttributeName": return "NSGlyphInfo"
        case "_kCTRunDelegateAttributeName": return "CTRunDelegate"
        case "_kCTRubyAnnotationAttributeName": return "CTRubyAnnotation"
        case "_kCTBaselineClassAttributeName": return "CTBaselineClass"
        case "_kCTBaselineInfoAttributeName": return "CTBaselineInfo"
        case "_kCTBaselineReferenceInfoAttributeName": return "CTBaselineReferenceInfo"
        case "_kCTCharacterShapeAttributeName": return "CTCharacterShape"
        case "_kCTForegroundColorFromContextAttributeName": return "CTForegroundColorFromContext"
        case "_kCTLanguageAttributeName","_NSLanguageIdentifierAttributeName": return "NSLanguage"
        case "_NSAttachmentAttributeName","_NSAdaptiveImageGlyphAttributeName","_NSLinkAttributeName",
             "_NSVerticalGlyphFormAttributeName","_NSExpansionAttributeName","_NSObliquenessAttributeName",
             "_NSTextEffectAttributeName","_NSStrikethroughColorAttributeName","_NSStrikethroughStyleAttributeName":
            return String(symbol.dropFirst().dropLast("AttributeName".count))
        case "_NSLigatureAttributeName","_kCTLigatureAttributeName": return "NSLigature"
        case "_NSWritingDirectionAttributeName","_kCTWritingDirectionAttributeName": return "NSWritingDirection"
        case "_NSUnderlineStyleAttributeName","_kCTUnderlineStyleAttributeName": return "NSUnderline"
        case "_NSUnderlineColorAttributeName","_kCTUnderlineColorAttributeName": return "NSUnderlineColor"
        case "_NSStrokeColorAttributeName","_kCTStrokeColorAttributeName": return "NSStrokeColor"
        case "_NSStrokeWidthAttributeName","_kCTStrokeWidthAttributeName": return "NSStrokeWidth"
        case "_NSFontAttributeName","_kCTFontAttributeName": return "NSFont"
        case "_NSForegroundColorAttributeName","_kCTForegroundColorAttributeName": return "NSColor"
        case "_NSBackgroundColorAttributeName","_kCTBackgroundColorAttributeName": return "NSBackgroundColor"
        case "_NSKernAttributeName","_kCTKernAttributeName": return "NSKern"
        case "_NSParagraphStyleAttributeName","_kCTParagraphStyleAttributeName": return "NSParagraphStyle"
        case "_NSBaselineOffsetAttributeName": return "NSBaselineOffset"
        case "_NSShadowAttributeName": return "NSShadow"
        default: return nil
        }
    }

    func text(_ id: Int) throws -> String {
        if id == 0 { return "" }
        if let s = stringValues[id] { return s }
        if let symbol = image.imports[id], let reason = Self.collectionElementName(symbol) ?? Self.errorConstant(symbol) { return reason }
        if let symbol = image.imports[id], let value = Self.layerStrings[symbol] ?? audioConstant(symbol) ?? Self.typographyConstant(symbol) ?? Self.fileSystemConstant(symbol) ?? Self.keychainConstant(symbol) { return value }
        if let s = objects[id] { return s }
        let chars = try image.load(id &+ 16), length = try image.load(id &+ 24)
        guard (0...8192).contains(length) else { throw Stop("NSString サイズ超過") }
        if try image.load(id &+ 8,4) & 16 != 0 {
            let units = try (0..<length).map { UInt16(try image.load(chars &+ (2*$0),2)) }
            return String(decoding: units, as: UTF16.self)
        }
        return try image.string(image.offset(chars),limit:length)
    }

    func encodeString(_ string:String) throws -> (Int,Int) {
        guard string.utf8.count <= 65536 else { throw Stop("Swift 文字列が大きすぎます") }
        let bytes = Array(string.utf8)
        var lo = 0, hi = 0
        if bytes.count <= 15 {
            hi = ((bytes.allSatisfy { $0 < 128 } ? 0xe0 : 0xa0) | bytes.count) << 56
            for (i,byte) in bytes.enumerated() {
                if i < 8 { lo |= Int(byte) << (8*i) }
                else { hi |= Int(byte) << (8*(i-8)) }
            }
        } else {
            lo = bytes.count
            hi = try make("NSString")
            stringValues[hi] = string
        }
        return (lo,hi)
    }

    func swiftString(_ lo: Int, _ hi: Int) throws -> String {
        if let value = stringValues[hi] { return value }
        if let value = objects[hi] { return value }
        if hi & (1<<61) != 0 {
            let count = hi>>56 & 15
            let bytes = (0..<count).map { i in UInt8(truncatingIfNeeded: (i < 8 ? lo : hi) >> (8*(i%8))) }
            return String(decoding:bytes,as:UTF8.self)
        }
        let length = lo & 0xffffffffffff
        guard length <= 65536 else { throw Stop("Swift 文字列が大きすぎます") }
        let address = (hi & 0x0fffffffffffffff) + 32
        return try image.string(image.offset(address),limit:length)
    }

    func conforms(_ id:Int, to target:Int) throws -> Bool {
        try guestConforms(id,to:target)
    }

    private func responds(_ id:Int,_ key:Int, instance:Bool = false) throws -> Bool {
        guard id != 0, key != 0 else { return false }
        let selector = try selectorName(key)
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        var cls = classIDs[type(id)] ?? 0
        for _ in 0..<64 {
            guard classes[cls] != nil else { break }
            let receiver = try instance || classes[id] == nil ? cls : image.load(cls)
            if try method(receiver,selector) != nil { return true }
            cls = try image.load(cls &+ 8)
        }
        let base = cls == 0 ? type(id) : type(cls)
        let classMessage = !instance && (classes[id] != nil || image.imports[id]?.hasPrefix("_OBJC_CLASS_$_") == true)
        if try externalCategory(base,selector,isClass:classMessage) != nil { return true }
        if !classMessage {
            if base == "UNNotificationSettings", Self.guestNotificationSettings[selector] != nil { return true }
            if base == "UNUserNotificationCenter", ["getNotificationSettingsWithCompletionHandler:",
                "getDeliveredNotificationsWithCompletionHandler:", "getPendingNotificationRequestsWithCompletionHandler:",
                "removeAllDeliveredNotifications", "removeAllPendingNotificationRequests",
                "removeDeliveredNotificationsWithIdentifiers:", "removePendingNotificationRequestsWithIdentifiers:"].contains(selector) { return true }
            if ["NSDictionary","NSMutableDictionary"].contains(base),
               ["keysSortedByValueUsingSelector:","keysOfEntriesPassingTest:",
                "keysOfEntriesWithOptions:passingTest:"].contains(selector) { return true }
        }
        if type(id) == "NSNumber", instance || image.imports[id] == nil {
            if ["charValue","unsignedCharValue","shortValue","unsignedShortValue",
                "intValue","unsignedIntValue","boolValue","integerValue","unsignedIntegerValue",
                "longValue","unsignedLongValue","longLongValue","unsignedLongLongValue","floatValue",
                "doubleValue","stringValue","objCType","isEqualToNumber:","isEqual:","copy","copyWithZone:"].contains(selector) {
                return true
            }
        }
        return ["init","class","description","isKindOfClass:","isMemberOfClass:","respondsToSelector:","conformsToProtocol:"].contains(selector)
    }

    private static let foundationParents = [
        "NSURLSessionDataTask":"NSURLSessionTask","NSHTTPURLResponse":"NSURLResponse",
        "AVAssetDownloadURLSession":"NSURLSession",
        "NSMutableOrderedSet":"NSOrderedSet","NSCountedSet":"NSMutableSet",
        "NSMutableDictionary":"NSDictionary","NSMutableArray":"NSArray","NSMutableData":"NSData",
        "NSMutableAttributedString":"NSAttributedString","NSMutableParagraphStyle":"NSParagraphStyle",
        "NSMutableCharacterSet":"NSCharacterSet",
        "NSMutableIndexSet":"NSIndexSet","NSMutableString":"NSString","NSMutableSet":"NSSet","NSMutableURLRequest":"NSURLRequest"
    ]

    static let externalParents = foundationParents.merging([
        "UITextField":"UIControl","UISearchTextField":"UITextField","UISearchBar":"UIView",
        "NSLayoutDimension":"NSLayoutAnchor","NSLayoutXAxisAnchor":"NSLayoutAnchor","NSLayoutYAxisAnchor":"NSLayoutAnchor",
        "CABasicAnimation":"CAPropertyAnimation","CAPropertyAnimation":"CAAnimation",
        "CAAnimation":"NSObject","CAMediaTimingFunction":"NSObject",
        "CAShapeLayer":"CALayer","CAGradientLayer":"CALayer","UIWindowScene":"UIScene","UIButton":"UIControl","UIControl":"UIView",
        "UIActivityIndicatorView":"UIView","UILabel":"UIView","UIWindow":"UIView","UIView":"UIResponder","UIImageView":"UIView",
        "UIScrollView":"UIView","UINavigationBar":"UIView","UIToolbar":"UIView",
        "UIViewController":"UIResponder","UINavigationController":"UIViewController",
        "UITabBarController":"UIViewController","UITableViewController":"UIViewController",
        "UICollectionViewController":"UIViewController","UICollectionView":"UIScrollView",
        "UICollectionViewCompositionalLayout":"UICollectionViewLayout",
        "UICollectionViewFlowLayout":"UICollectionViewLayout","UICollectionViewLayout":"NSObject",
        "UICollectionViewCell":"UICollectionReusableView","UICollectionReusableView":"UIView",
        "UICollectionViewLayoutAttributes":"NSObject","UICollectionViewLayoutInvalidationContext":"NSObject",
        "UICollectionViewFlowLayoutInvalidationContext":"UICollectionViewLayoutInvalidationContext",
        "UITableView":"UIScrollView","UIResponder":"NSObject","CALayer":"NSObject"
    ]) { existing,_ in existing }

    // Imported classes have no in-image superclass pointer. Continue through
    // the known UIKit hierarchy when looking up guest-supplied categories.
    func externalCategory(_ start:String,_ selector:String,isClass:Bool) throws -> Int? {
        var current:String? = start
        while let owner = current {
            let category = (isClass ? "+" : "") + owner
            for list in (categories[category] ?? []).reversed() {
                if let imp = try lookupMethod(list,selector) { return imp }
            }
            current = Self.externalParents[owner]
        }
        return nil
    }

    func matches(_ id:Int, _ target:Int) throws -> Bool {
        guard id != 0, target != 0 else { return false }
        let expected = type(target)
        guard expected != "?" else { return false }
        var actual = isStableBlock(id) ? "NSBlock" : (namedColors.contains(id) ? "UIColor" : type(id))
        for _ in 0..<64 {
            if actual == expected { return true }
            if let cls = classIDs[actual] {
                let parent = try image.load(cls &+ 8)
                if parent == target { return true }
                actual = type(parent)
            } else if let parent = Self.externalParents[actual] { actual = parent }
            else { return actual != "?" && expected == "NSObject" }
        }
        throw Stop("クラス継承の上限")
    }

    // A non-fragile subclass may have been built against a shorter parent.
    // Reserve the realized parent size before any subclass or tail storage.
    private var realizedSizes = [Int:Int]()
    func instanceSize(_ cls:Int) throws -> Int {
        var hierarchy = [Int]()
        var current = cls
        while classes[current] != nil && realizedSizes[current] == nil {
            guard hierarchy.count < 64 else { throw Stop("クラス継承の上限") }
            hierarchy.append(current)
            current = try image.load(current &+ 8)
        }
        var size = realizedSizes[current] ?? 0
        for item in hierarchy.reversed() {
            let record = try ro(item)
            let start = try image.load(record &+ 4,4)
            let end = try image.load(record &+ 8,4)
            guard start <= end, end <= 1048576 else { throw Stop("インスタンスサイズ不正") }
            var slide = max(0,size-start)
            if slide != 0, end > start {
                let list = try image.load(record &+ 48)
                if list != 0 {
                    let stride = try image.load(list,4), count = try image.load(list &+ 4,4)
                    guard (32...256).contains(stride), count <= 4096 else { throw Stop("ivar テーブルが不正です") }
                    var offsets = [(Int,Int)](), alignment = 1
                    for i in 0..<count {
                        let field = list &+ (8 + i*stride)
                        let address = try image.load(field)
                        if address == 0 { continue }
                        guard let section = image.sections["__objc_ivar"], address >= section.address,
                              address <= section.address+section.size-4 else { throw Stop("ivar 参照が範囲外です") }
                        let original = try image.load(address,4), exponent = try image.load(field &+ 24,4)
                        guard original >= start && original < end, exponent <= 16 || exponent == 0xffffffff else {
                            throw Stop("ivar の位置またはアラインメントが不正です")
                        }
                        alignment = max(alignment,exponent == 0xffffffff ? 8 : 1 << exponent)
                        offsets.append((address,original))
                    }
                    slide = (slide+alignment-1) & ~(alignment-1)
                    for (slot,original) in offsets { cpu.ivarOffsets[slot] = original+slide }
                }
            }
            size = end + slide
            guard size <= 1048576 else { throw Stop("インスタンスサイズ上限") }
            realizedSizes[item] = size
        }
        return (max(8,size)+7) & ~7
    }

    // Once guest implementations have been exhausted, continue lookup across
    // the UIKit classes that are represented by imports rather than records.
    func inheritedUIKit(_ selector:String,_ object:Int,_ start:String,_ arg:Int) throws -> Bool {
        var kind = start
        for _ in 0..<16 {
            guard kind.hasPrefix("UI") || (kind == "NSObject" && (selector == "isEqual:" || selector == "hash")) else { return false }
            if try foundation(selector,object,kind,arg) { return true }
            guard let parent = Self.externalParents[kind] else { return false }
            kind = parent
        }
        throw Stop("UIKit の継承上限")
    }

    func inheritedMethod(_ cls:Int,_ name:String,isClass:Bool) throws -> Int? {
        var cur = cls
        for _ in 0..<64 {
            let owner = type(cur)
            guard classes[cur] != nil else { return try externalCategory(owner,name,isClass:isClass) }
            if cur != cls {
                let key = (isClass ? "+" : "") + owner
                for list in (categories[key] ?? []).reversed() {
                    if let entry = try lookupMethod(list,name) { return entry }
                }
            }
            if let entry = try method(isClass ? image.load(cur) : cur,name) { return entry }
            cur = try image.load(cur+8)
        }
        throw Stop("メソッドの継承上限")
    }

    func objectProperty(_ object:Int,key:String) throws -> Int {
        if let record = managed.records[object] { return try managedField(record,key) }
        let name = type(object)
        let continuation = cpu.continuation
        defer { cpu.continuation = continuation }
        guard !key.isEmpty, !key.contains(":"), key.utf8.count < 256, initializationDepth < 32,
              let cls = classIDs[name] else { throw Stop("未対応の KVC 参照 " + name) }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh, pc = cpu.pc
        let flags = (cpu.zero,cpu.negative,cpu.carry,cpu.overflow)
        initializationDepth += 1
        defer {
            initializationDepth -= 1
            cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high; cpu.pc = pc
            (cpu.zero,cpu.negative,cpu.carry,cpu.overflow) = flags
        }
        let suffix = key.prefix(1).uppercased() + key.dropFirst()
        for selector in ["get"+suffix,key,"is"+suffix,"_"+key] {
            if let entry = try inheritedMethod(cls,selector,isClass:false) ?? resolveInstance(cls,selector) {
                let code:Character?
                if addedMethods[name]?[selector] == entry {
                    code = addedReturnTypes[name]?[selector]
                    cpu.x[1] = try registerSelector(selector)
                } else if let record = methodHandles.first(where:{ $0.value.entry == entry && $0.value.key == cpu.x[1] }),
                          let encoding = methodTypes[record.key] {
                    code = try image.cString(encoding).first
                } else { code = nil }
                guard let code, "@BcCsSiIlLqQfd".contains(code) else { throw Stop("未対応の KVC 戻り値です") }
                cpu.x[0] = object
                cpu.continuation = nil
                try cpu.execute(entry,call:dispatch)
                if code == "@" { return cpu.x[0] }
                let ref = try make("NSNumber")
                let value = cpu.x[0]
                collection.numberTypes[ref] = code.asciiValue
                switch code {
                case "f","d":
                    let scalar = code == "f" ? Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))) :
                        Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                    collection.floating[ref] = scalar
                    collection.numbers[ref] = NSNumber(value:scalar).intValue
                case "B","C": collection.numbers[ref] = value & 255
                case "c": collection.numbers[ref] = Int(Int8(truncatingIfNeeded:value))
                case "S": collection.numbers[ref] = value & 65535
                case "s": collection.numbers[ref] = Int(Int16(truncatingIfNeeded:value))
                case "I": collection.numbers[ref] = value & 0xffffffff
                case "i": collection.numbers[ref] = Int(Int32(truncatingIfNeeded:value))
                default: collection.numbers[ref] = value
                }
                return ref
            }
        }
        throw Stop("KVC アクセサーがありません " + name + "." + key)
    }

    // ObjC++ runs each declaring class's constructor before -init.
    private func constructFields(_ object:Int,of cls:Int) throws {
        // Swift dispatch loads the class metadata from the instance's first word.
        // The stable Swift ABI flag lives in bit 1 of class_data_bits_t.
        if ui.specializations.contains(cls) {
            try cpu.write(object,cls,8)
        } else if classes[cls] != nil, try image.load(cls &+ 32) & 2 != 0 {
            try cpu.write(object,cls,8)
            // Swift subclasses of NSObject can enter a failable Swift init
            // via objc_alloc. Only the ordinary pointer alignment is modeled.
            ui.classAllocations[object] = (cls,try instanceSize(cls),7)
            ui.nativeCounts[object] = 1
        }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh, pc = cpu.pc
        let flags = (cpu.zero,cpu.negative,cpu.carry,cpu.overflow)
        defer {
            cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high; cpu.pc = pc
            (cpu.zero,cpu.negative,cpu.carry,cpu.overflow) = flags
        }
        var chain = [Int]()
        var current = cls
        while classes[current] != nil {
            guard chain.count < 64 else { throw Stop("クラス継承の上限") }
            chain.append(current)
            current = try image.load(current &+ 8)
        }
        for item in chain.reversed() {
            let flags = try image.load(ro(item),4)
            guard flags & 4 != 0, let entry = try method(item,".cxx_construct") else { continue }
            guard initializationDepth < 32 else { throw Stop("C++ 初期化の深さ上限") }
            initializationDepth += 1
            defer { initializationDepth -= 1 }
            cpu.x[0] = object
            try cpu.execute(entry,call:dispatch)
            guard cpu.x[0] == object else { throw Stop("C++ フィールドの初期化失敗") }
        }
    }

    // UIView selects a backing class on the guest metaclass. Preserve the
    // caller's selector around the nested Objective-C lookups.
    func makeViewLayer(_ view:Int) throws -> Int {
        let x = cpu.x, continuation = cpu.continuation
        defer { cpu.x = x; cpu.continuation = continuation }
        guard let cls = classIDs[type(view)],
              let getter = try inheritedMethod(cls,"layerClass",isClass:true) else { return try make("CALayer") }
        let target = try runBlockHelper(getter,cls,cpu.x[1])
        var parent = target
        for _ in 0..<64 {
            guard classes[parent] != nil else { break }
            parent = try image.load(parent &+ 8)
        }
        guard type(parent) == "CALayer" || type(parent) == "AVPlayerLayer" else { throw Stop("未対応のビュー用レイヤー " + type(target)) }
        if target == parent { return try make(type(parent)) }
        try initializeClass(target)
        cpu.continuation = nil
        try allocateGuest(type(target),initialize:true)
        var layer = cpu.x[0]
        if let entry = cpu.continuation { layer = try runBlockHelper(entry,layer,cpu.x[1]) }
        guard objects[layer] != nil else { throw Stop("レイヤーの初期化失敗") }
        return layer
    }

    func navigationComponent(_ cls:Int,base:String) throws -> Int {
        if cls == 0 || type(cls) == base { return try make(base) }
        guard classes[cls] != nil else { throw Stop("未対応のナビゲーション部品 " + type(cls)) }
        var current = cls
        for _ in 0..<64 {
            guard classes[current] != nil else { break }
            current = try image.load(current &+ 8)
        }
        guard type(current) == base else { throw Stop("ナビゲーション部品の親クラスが不正です") }
        try initializeClass(cls)
        let ref = try make(type(cls))
        try constructFields(ref,of:cls)
        if let imp = try inheritedMethod(cls,"initWithFrame:",isClass:false) {
            let saved = cpu.fp, high = cpu.fpHigh
            defer { cpu.fp = saved; cpu.fpHigh = high }
            for i in 0..<4 { cpu.fp[i] = 0; cpu.fpHigh[i] = 0 }
            return try runBlockHelper(imp,ref,registerSelector("initWithFrame:"))
        }
        return ref
    }

    // UIView's convenience initializer dispatches to the subclass's
    // designated frame initializer. CGRect.zero occupies d0 through d3.
    func defaultInitializer(_ cls:Int) throws -> Int? {
        if let entry = try inheritedMethod(cls,"init",isClass:false) { return entry }
        var parent = cls
        for _ in 0..<64 {
            guard classes[parent] != nil else { break }
            parent = try image.load(parent &+ 8)
        }
        guard type(parent) == "UIView",
              let entry = try inheritedMethod(cls,"initWithFrame:",isClass:false) else { return nil }
        for i in 0..<4 { cpu.fp[i] = 0; cpu.fpHigh[i] = 0 }
        return entry
    }

    private func allocateGuest(_ kind:String,initialize:Bool,zone:Int = 0) throws {
        guard let cls = classIDs[kind] else {
            cpu.x[0] = try make(kind)
            if initialize && ["NSUUID","NSData","NSMutableData","NSURLComponents","NSManagedObjectContext","NSFetchRequest"].contains(kind) { _ = try foundation("init",cpu.x[0],kind,0) }
            return
        }
        if let entry = try inheritedMethod(cls,"allocWithZone:",isClass:true) {
            guard initializationDepth < 32 else { throw Stop("オブジェクト確保の深さ上限") }
            initializationDepth += 1
            defer { initializationDepth -= 1 }
            let saved = cpu.x, pc = cpu.pc
            cpu.x[0] = cls
            cpu.x[2] = zone
            try cpu.execute(entry,call:dispatch)
            let object = cpu.x[0]
            cpu.x = saved
            cpu.pc = pc
            cpu.x[0] = object
        } else {
            let object = try make(kind)
            try constructFields(object,of:cls)
            cpu.x[0] = object
        }
        if initialize && cpu.x[0] != 0 { cpu.continuation = try defaultInitializer(cls) }
    }

    // Darwin LP64 NXArchInfo for the interpreter's generic ARM64 CPU.
    // The structure and both NUL-terminated strings live in guest memory.
    private var localArchInfo = 0
    private func arm64ArchInfo() throws -> Int {
        if localArchInfo != 0 { return localArchInfo }
        let p = try cpu.reserve(48)
        try cpu.write(p,p+32,8)
        try cpu.write(p+8,0x0100000c,4) // CPU_TYPE_ARM64
        try cpu.write(p+12,0,4) // CPU_SUBTYPE_ARM64_ALL
        try cpu.write(p+16,1,4) // NX_LittleEndian
        try cpu.write(p+24,p+40,8)
        for (offset,string) in [(32,"arm64"),(40,"ARM64")] {
            for (index,byte) in string.utf8CString.enumerated() {
                try cpu.write(p+offset+index,Int(byte),1)
            }
        }
        localArchInfo = p
        return p
    }
    private var registeredSelectors = [String:Int]()
    private var selectorNames = [Int:String]()
    func selectorName(_ address:Int) throws -> String {
        try selectorNames[address] ?? image.cString(address)
    }
    func registerSelector(_ name:String) throws -> Int {
        if let known = registeredSelectors[name] { return known }
        let bytes = name.utf8CString
        guard bytes.count <= 4097, !name.utf8.contains(0), registeredSelectors.count < 4096,
              cpu.remainingTransfer >= bytes.count else { throw Stop("セレクター登録上限") }
        let slot = try cpu.reserve(bytes.count)
        for (i,byte) in bytes.enumerated() { try cpu.write(slot+i,Int(byte),1) }
        cpu.remainingTransfer -= bytes.count
        registeredSelectors[name] = slot
        selectorNames[slot] = name
        return slot
    }
    func runtimeName(_ id:Int) throws -> String {
        var name = [UInt8]()
        for i in 0...4096 {
            let c = try cpu.read(id &+ i,1)
            if c == 0 { break }
            guard i < 4096 else { throw Stop("クラス名上限") }
            name.append(UInt8(c))
        }
        return String(decoding:name,as:UTF8.self)
    }
    func copyGuestObject(_ ref:Int) throws -> Int {
        if ref == 0 { return 0 }
        if blockCounts[ref] != nil || (ref >= cpu.low && ref < cpu.low + cpu.stack.count) {
            return try copyGuestBlock(ref).1
        }
        let name = type(ref)
        if name == "?" { return ref }
        let saved = cpu.x, pc = cpu.pc
        defer { cpu.x = saved; cpu.pc = pc }
        cpu.x[0] = ref
        cpu.x[2] = 0
        if try foundation("copyWithZone:",ref,name,0) { return cpu.x[0] }
        if let cls = classIDs[name] {
            for selector in ["copy","copyWithZone:"] {
                if let imp = try inheritedMethod(cls,selector,isClass:false) {
                    return try runBlockHelper(imp,ref,registerSelector(selector))
                }
            }
        }
        throw Stop("未対応のオブジェクトコピー " + name)
    }

    // Match bytes, including invalid UTF-8. Prefix fallback keeps repeated
    // matches linear, and never reads beyond the terminator of either input.
    private func guestSubstring(_ base:Int,_ needle:Int) throws -> Int {
        func byte(_ address:Int) throws -> UInt8 {
            guard cpu.remainingTransfer > 0 else { throw Stop("部分文字列の検索上限") }
            cpu.remainingTransfer -= 1
            return UInt8(try cpu.read(address,1))
        }
        var pattern = [UInt8](), prefix = [Int]()
        while true {
            let next = try byte(needle &+ pattern.count)
            if next == 0 { break }
            guard pattern.count < 1<<20 else { throw Stop("部分文字列の長さ上限") }
            var n = prefix.last ?? 0
            while n > 0 && pattern[n] != next { n = prefix[n-1] }
            if !pattern.isEmpty && pattern[n] == next { n += 1 }
            pattern.append(next)
            prefix.append(n)
        }
        if pattern.isEmpty { return base }
        var n = 0, index = 0
        while true {
            let next = try byte(base &+ index)
            if next == 0 { return 0 }
            while n > 0 && pattern[n] != next { n = prefix[n-1] }
            if pattern[n] == next { n += 1 }
            index += 1
            if n == pattern.count { return base &+ (index-n) }
        }
    }

    static let swiftQueueAsync = "_$sSo17OS_dispatch_queueC8DispatchE5async5group3qos5flags7executeySo0a1_b1_F0CSg_AC0D3QoSVAC0D13WorkItemFlagsVyyXBtF"

    // Give every apply invocation a guest return address so a wait can
    // suspend the worker without unwinding a host iteration loop.
    private func resumeDispatchApply() throws {
        guard cpu.atWorkerRoot, let worker = scheduler.active, var frame = worker.applyFrames.popLast() else {
            throw Stop("dispatch_apply の再開位置が不正です")
        }
        if frame.index == frame.count {
            currentQueue = frame.previous
            currentQueueLabel = frame.previousLabel
            cpu.x[30] = frame.link
            return
        }
        currentQueue = frame.queue
        currentQueueLabel = frame.label
        cpu.x[0] = frame.context
        cpu.x[1] = frame.index
        cpu.x[30] = scheduler.nextApply
        cpu.continuation = frame.entry
        frame.index += 1
        worker.applyFrames.append(frame)
    }

    // Use a guest return address between receivers. A group wait in an
    // element method can then park its worker without suspending a Swift loop.
    func resumeArrayMessage() throws {
        guard cpu.atWorkerRoot, let worker = scheduler.active,
              let batch = worker.messageBatches.popLast(), let receiver = batch.items.first
        else { throw Stop("配列の再開位置が不正です") }
        cpu.x[0] = receiver
        cpu.x[1] = batch.selector
        cpu.x[2] = batch.argument
        if batch.items.count == 1 {
            cpu.x[30] = batch.link
        } else {
            worker.messageBatches.append(.init(items:batch.items.dropFirst(),selector:batch.selector,
                                               argument:batch.argument,link:batch.link))
            cpu.x[30] = collection.nextArrayMessage
        }
        cpu.continuation = collection.arrayMessageEntry
    }

    // Fast forwarding follows ordinary method lookup and dynamic resolution.
    // The forwarding hook returns a new receiver, never the message result.
    private func forwardGuestMessage(_ id:Int,_ cls:Int,_ selector:String,_ symbol:String) throws -> Bool {
        let hook = "forwardingTargetForSelector:"
        guard selector != hook else { return false }
        let original = cpu.x[1]
        cpu.x[1] = 0
        let entry = try inheritedMethod(cls,hook,isClass:false)
        let command = cpu.x[1]
        cpu.x[1] = original
        guard let entry else { return false }
        let key = "forward:" + String(id) + ":" + selector
        guard resolving.count < 12, resolving.insert(key).inserted else { throw Stop("メッセージ転送の循環または深さ上限") }
        defer { resolving.remove(key) }
        let sel = try symbol == "_objc_msgSend" ? original : registerSelector(selector)
        let hookSEL = try command == 0 ? registerSelector(hook) : command
        let target = try runBlockHelper(entry,id,hookSEL,sel)
        guard target != 0, target != id else { return false }
        cpu.x[0] = target
        cpu.x[1] = sel
        try dispatch("_objc_msgSend")
        return true
    }

    func dispatch(_ symbol: String) throws {
        if symbol.hasPrefix("_CFRunLoop"), try sourceCall(symbol) { return }
        if symbol.hasPrefix("_CFSet"), try cfSetCall(symbol) { return }
        if symbol.hasPrefix("_CT") || symbol.hasPrefix("_CFArrayGet"), try coreTextCall(symbol) { return }
        if symbol.hasPrefix("_CGPath"), try pathCall(symbol) { return }
        if symbol.hasPrefix("_CG"), try affineCall(symbol) { return }
        if symbol == "playipa.nextApply" {
            guard scheduler.nextApply != 0, cpu.pc == scheduler.nextApply else { throw Stop("dispatch_apply の戻り先が不正です") }
            try resumeDispatchApply()
            return
        }
        if symbol == "playipa.nextArrayMessage" {
            guard cpu.pc == collection.nextArrayMessage else { throw Stop("配列の戻り先が不正です") }
            try resumeArrayMessage()
            return
        }
        if symbol.hasPrefix("_CATransform3D"), try transform3DCall(symbol) { return }
        if symbol.hasPrefix("_sqlite3_") {
            try sql.call(String(symbol.dropFirst(9)),cpu)
            return
        }
        if symbol.hasPrefix("_pthread_") || symbol == "_sched_yield" {
            cpu.frameworkCalls[symbol,default:0] += 1
            if try threadAttributeCall(symbol) || guestThreadCall(symbol) { return }
        }
        let id = cpu.x[0], arg = cpu.x[2]
        let kind = type(id)
        if symbol.hasPrefix("_objc_msgSend") || symbol.hasPrefix("_objc_alloc") ||
           symbol == "_objc_opt_new" || symbol == "_objc_opt_class" {
            if let cls = classIDs[kind] { try initializeClass(cls) }
        }
        switch symbol {
        case "_CGRectEqualToRect","_CGSizeEqualToSize","_CGPointEqualToPoint","_UIEdgeInsetsEqualToEdgeInsets":
            let length = symbol == "_CGSizeEqualToSize" || symbol == "_CGPointEqualToPoint" ? 2 : 4
            func components(_ start:Int) -> [Double] {
                var values = cpu.fp[start..<(start+length)].map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
                if symbol == "_CGRectEqualToRect" {
                    for i in 0..<2 where values[i+2] < 0 {
                        values[i] += values[i+2]
                        values[i+2] = -values[i+2]
                    }
                }
                return values
            }
            cpu.x[0] = components(0) == components(length) ? 1 : 0
        case "_CGRectContainsRect","_CGRectIntersectsRect","_CGRectContainsPoint",
             "_CGRectIsEmpty","_CGRectIsNull","_CGRectIsInfinite","_CGRectIntersection","_CGRectUnion":
            let v = cpu.fp.prefix(8).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            let a = CGRect(x:v[0],y:v[1],width:v[2],height:v[3])
            let b = CGRect(x:v[4],y:v[5],width:v[6],height:v[7])
            switch symbol {
            case "_CGRectContainsRect": cpu.x[0] = a.contains(b) ? 1 : 0
            case "_CGRectIntersectsRect": cpu.x[0] = a.intersects(b) ? 1 : 0
            case "_CGRectContainsPoint": cpu.x[0] = a.contains(CGPoint(x:v[4],y:v[5])) ? 1 : 0
            case "_CGRectIsEmpty": cpu.x[0] = a.isEmpty ? 1 : 0
            case "_CGRectIsNull": cpu.x[0] = a.isNull ? 1 : 0
            case "_CGRectIsInfinite": cpu.x[0] = a.isInfinite ? 1 : 0
            default:
                let rect = symbol == "_CGRectIntersection" ? a.intersection(b) : a.union(b)
                for (i,n) in [rect.origin.x,rect.origin.y,rect.size.width,rect.size.height].enumerated() {
                    cpu.fp[i] = Int(truncatingIfNeeded:Double(n).bitPattern)
                    cpu.fpHigh[i] = 0
                }
            }
        case "_CGRectStandardize","_CGRectIntegral":
            for axis in 0..<2 {
                var origin = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis]))
                var length = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis+2]))
                if length < 0 { origin += length; length = -length }
                if symbol == "_CGRectIntegral", origin.isFinite, length.isFinite {
                    let limit = ceil(origin+length)
                    origin = floor(origin)
                    length = limit-origin
                }
                cpu.fp[axis] = Int(truncatingIfNeeded:origin.bitPattern)
                cpu.fp[axis+2] = Int(truncatingIfNeeded:length.bitPattern)
            }
        case "_CGRectInset","_CGRectOffset":
            let fields = cpu.fp.prefix(6).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            for axis in 0..<2 {
                let delta = fields[axis+4]
                let size = fields[axis+2]
                let inset = symbol == "_CGRectInset"
                let origin = fields[axis] + (inset ? min(0,size) : 0) + delta
                let extent = inset ? abs(size)-2*delta : size
                cpu.fp[axis] = Int(truncatingIfNeeded:origin.bitPattern)
                cpu.fp[axis+2] = Int(truncatingIfNeeded:extent.bitPattern)
                cpu.fpHigh[axis] = 0
                cpu.fpHigh[axis+2] = 0
            }
        case "_CGRectGetMinX","_CGRectGetMinY","_CGRectGetMaxX","_CGRectGetMaxY",
             "_CGRectGetMidX","_CGRectGetMidY","_CGRectGetWidth","_CGRectGetHeight":
            let axis = symbol.hasSuffix("Y") || symbol == "_CGRectGetHeight" ? 1 : 0
            let origin = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis]))
            let extent = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis+2]))
            let value:Double
            switch symbol {
            case "_CGRectGetMinX","_CGRectGetMinY": value = origin + min(0,extent)
            case "_CGRectGetMaxX","_CGRectGetMaxY": value = origin + max(0,extent)
            case "_CGRectGetMidX","_CGRectGetMidY": value = origin + extent/2
            default: value = abs(extent)
            }
            cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[0] = 0
        case "_UIGraphicsBeginImageContextWithOptions", "_UIGraphicsBeginImageContext",
             "_CGContextSetShouldAntialias", "_CGContextSetAllowsAntialiasing",
             "_CGContextSetInterpolationQuality", "_CGContextGetInterpolationQuality",
             "_CGContextSetTextPosition", "_CGContextGetTextPosition", "_CGContextSetTextMatrix", "_CGContextGetTextMatrix",
             "_CGContextGetCTM", "_CGContextTranslateCTM", "_CGContextScaleCTM", "_CGContextClipToMask", "_CGContextClipToRect", "_CGContextGetClipBoundingBox",
             "_CGContextDrawImage", "_CGImageGetWidth", "_CGImageGetHeight",
             "_CGContextSetRGBFillColor", "_CGContextSetGrayFillColor",
             "_CGContextSetFillColorSpace", "_CGContextSetFillColor",
             "_CGContextSetRGBStrokeColor", "_CGContextSetGrayStrokeColor", "_CGContextSetStrokeColorWithColor",
             "_UIGraphicsGetImageFromCurrentImageContext", "_UIGraphicsEndImageContext",
             "_UIRectFillUsingBlendMode", "_CGContextSetBlendMode",
             "_UIGraphicsGetCurrentContext", "_CGContextSetAlpha", "_CGContextSaveGState",
             "_CGContextRestoreGState", "_CGContextSetFillColorWithColor",
             "_CGContextFillRect", "_UIRectFill", "_UIImagePNGRepresentation":
            try graphicsFunction(symbol,id)
        case "_CGColorSpaceCreateDeviceRGB", "_CGColorSpaceCreateDeviceGray",
             "_CGColorSpaceRetain", "_CGColorSpaceRelease", "_CGColorSpaceGetModel",
             "_CGColorSpaceGetNumberOfComponents", "_CGColorCreate", "_CGColorCreateCopy",
             "_CGColorCreateCopyWithAlpha", "_CGColorGetComponents", "_CGColorGetNumberOfComponents",
             "_CGColorGetColorSpace", "_CGColorEqualToColor":
            try colorFunction(symbol,id)
        case "_CGColorGetAlpha":
            if id == 0 { cpu.fp[0] = 0 }
            else {
                guard type(id) == "CGColor", let rgba = collection.rgba[id] else { throw Stop("不明な CGColor") }
                cpu.fp[0] = Int(truncatingIfNeeded:rgba[3].bitPattern)
            }
            cpu.fpHigh[0] = 0
        case "_CGImageGetAlphaInfo","_CGImageGetColorSpace":
            guard pictures[id] != nil else { throw Stop("不明な CGImage") }
            // GuestRaster is straight RGBA, with alpha in the final component.
            if symbol == "_CGImageGetAlphaInfo" { cpu.x[0] = 3 }
            else if let space = attributes[id]?["imageColorSpace"] { cpu.x[0] = space }
            else {
                try colorFunction("_CGColorSpaceCreateDeviceRGB",0)
                attributes[id,default:[:]]["imageColorSpace"] = cpu.x[0]
            }
        case "_CGColorRetain", "_CGColorRelease":
            guard id == 0 || type(id) == "CGColor" else { throw Stop("不明な CGColor") }
        case "_objc_copyWeak","_objc_moveWeak","_swift_unknownObjectWeakCopyInit","_swift_unknownObjectWeakTakeInit",
             "_swift_unknownObjectWeakCopyAssign","_swift_unknownObjectWeakTakeAssign":
            try cpu.write(id,cpu.read(cpu.x[1],8),8)
            if id != cpu.x[1], symbol == "_objc_moveWeak" || symbol.hasSuffix("TakeInit") || symbol.hasSuffix("TakeAssign") {
                try cpu.write(cpu.x[1],0,8)
            }
        case "_objc_destroyWeak","_swift_unknownObjectWeakDestroy": try cpu.write(id,0,8)
        case "_objc_storeStrong", "_swift_unknownObjectWeakAssign", "_swift_unknownObjectWeakInit", "_objc_storeWeak", "_objc_initWeak":
            try cpu.write(id,cpu.x[1],8)
            if symbol.hasPrefix("_objc_") && symbol != "_objc_storeStrong" { cpu.x[0] = cpu.x[1] }
        case "_swift_unknownObjectWeakTakeStrong":
            cpu.x[0] = try cpu.read(id,8)
            try cpu.write(id,0,8)
        case "_swift_unknownObjectWeakLoadStrong", "_objc_loadWeakRetained", "_objc_loadWeak":
            cpu.x[0] = try cpu.read(id,8)
        case "_objc_setProperty_nonatomic_copy","_objc_setProperty_atomic_copy":
            let offset = cpu.x[3]
            guard hasPropertySlot(id,offset) else { throw Stop("コピー先の範囲外") }
            let copied = try copyGuestObject(arg)
            try cpu.write(id &+ offset,copied,8)
        case "_objc_setProperty_nonatomic","_objc_setProperty_atomic":
            guard hasPropertySlot(id,cpu.x[3]) else { throw Stop("オブジェクトの格納範囲外") }
            try cpu.write(id &+ cpu.x[3],arg,8)
        case "_objc_getProperty":
            guard hasPropertySlot(id,arg) else { throw Stop("オブジェクトの参照範囲外") }
            cpu.x[0] = try cpu.read(id &+ arg,8)
        case "_imp_implementationWithBlock":
            guard blockMethods.count < 4096 else { throw Stop("ブロックメソッドの上限") }
            let (entry,block) = try copyGuestBlock(id)
            let thunk = 0x500010000 + blockMethods.count*8
            image.imports[thunk] = "PlayIPA.blockMethod"
            blockMethods[thunk] = (entry,block)
            cpu.x[0] = thunk
        case "PlayIPA.blockMethod":
            guard let method = blockMethods[cpu.pc] else { throw Stop("ブロックメソッドがありません") }
            cpu.x[1] = id
            cpu.x[0] = method.block
            cpu.continuation = method.entry
        case "_class_addMethod","_class_replaceMethod":
            let name = try selectorName(cpu.x[1])
            guard id != 0, kind != "?", arg != 0 else { cpu.x[0] = 0; return }
            let old = try method(id,name)
            if symbol == "_class_addMethod" && old != nil { cpu.x[0] = 0; return }
            // A dynamically registered property can be read later through
            // KVC. Copy its return code while the caller owns the encoding.
            let encoding = cpu.x[3]
            addedReturnTypes[kind,default:[:]][name] = encoding == 0 ? nil : (try? runtimeName(encoding))?.first
            addedMethods[kind,default:[:]][name] = arg
            cpu.x[0] = symbol == "_class_addMethod" ? 1 : (old ?? 0)
        case "_class_getInstanceMethod", "_class_getClassMethod":
            let selector = try selectorName(cpu.x[1])
            var cls = id
            cpu.x[0] = 0
            for _ in 0..<64 {
                guard classes[cls] != nil || (symbol == "_class_getInstanceMethod" && type(cls) != "?") else { break }
                let receiver = try symbol == "_class_getInstanceMethod" ? cls : image.load(cls)
                if let imp = try method(receiver,selector) {
                    cpu.x[0] = methodHandles.first(where: { $0.value.entry == imp && $0.value.key == cpu.x[1] })?.key ?? 0
                    break
                }
                guard classes[cls] != nil else { break }
                cls = try image.load(cls &+ 8)
            }
        case "_CFNetworkCopySystemProxySettings":
            // This guest has no system proxy. Session overrides stay on the
            // corresponding NSURLSessionConfiguration and never affect others.
            let snapshot = try make("NSDictionary")
            collection.dictionaries[snapshot] = [:]
            cpu.x[0] = snapshot
        case "_CFDictionaryApplyFunction":
            guard let values = collection.dictionaries[id], cpu.x[1] != 0, initializationDepth < 32 else {
                throw Stop("CFDictionary の列挙範囲外")
            }
            let caller = cpu.x, pc = cpu.pc, callback = cpu.x[1]
            initializationDepth += 1
            defer { initializationDepth -= 1; cpu.x = caller; cpu.pc = pc }
            for (key,value) in values.sorted(by:{ $0.key < $1.key }) {
                guard let original = originalKeys[id]?[key] else { throw Stop("CFDictionary のキー参照がありません") }
                cpu.x[0] = original
                cpu.x[1] = value
                cpu.x[2] = arg
                try cpu.execute(callback,call:dispatch)
            }
        case "_CFDictionaryCreateMutableCopy","_CFDictionaryCreateCopy":
            let mutable = symbol == "_CFDictionaryCreateMutableCopy"
            let source = mutable ? arg : cpu.x[1]
            guard let values = collection.dictionaries[source], values.count <= cpu.objectLimit*8-collection.entries else { throw Stop("CFDictionary コピー上限") }
            collection.entries += values.count
            let dest = try make(mutable ? "NSMutableDictionary" : "NSDictionary")
            collection.dictionaries[dest] = values
            attributes[dest] = attributes[source]
            originalKeys[dest] = originalKeys[source]
            cpu.x[0] = dest
        case "_CFDictionaryCreateMutable":
            guard (0...65536).contains(cpu.x[1]) else { throw Stop("CFDictionary 容量上限") }
            let dictionary = try make("NSMutableDictionary")
            attributes[dictionary] = ["keyCallbacks":arg,"valueCallbacks":cpu.x[3]]
            collection.dictionaries[dictionary] = [:]
            cpu.x[0] = dictionary
        case "_CFDictionarySetValue","_CFDictionaryAddValue","_CFDictionaryReplaceValue",
             "_CFDictionaryRemoveValue","_CFDictionaryGetValue","_CFDictionaryGetValueIfPresent",
             "_CFDictionaryContainsKey","_CFDictionaryGetCount","_CFDictionaryRemoveAllValues":
            guard kind == "NSMutableDictionary" || kind == "NSDictionary" else { throw Stop("不明な CFDictionary") }
            if symbol == "_CFDictionaryGetCount" { cpu.x[0] = collection.dictionaries[id]?.count ?? 0; return }
            if symbol == "_CFDictionaryRemoveAllValues" { collection.dictionaries[id] = [:]; originalKeys[id] = nil; return }
            let k = cpu.x[1]
            let key:String
            if attributes[id]?["keyCallbacks"] == 0 { key = "p" + String(k) }
            else if type(k) == "NSString" { key = try "s" + text(k) }
            else if let n = collection.numbers[k] { key = "n" + String(n) }
            else { key = "p" + String(k) }
            let existing = collection.dictionaries[id]?[key]
            switch symbol {
            case "_CFDictionaryGetValue": cpu.x[0] = existing ?? 0
            case "_CFDictionaryGetValueIfPresent":
                if let existing, arg != 0 { try cpu.write(arg,existing,8) }
                cpu.x[0] = existing == nil ? 0 : 1
            case "_CFDictionaryContainsKey": cpu.x[0] = existing == nil ? 0 : 1
            case "_CFDictionaryRemoveValue": collection.dictionaries[id]?[key] = nil; originalKeys[id]?[key] = nil
            default:
                if symbol == "_CFDictionaryAddValue", existing != nil { return }
                if symbol == "_CFDictionaryReplaceValue", existing == nil { return }
                if existing == nil {
                    guard collection.entries < cpu.objectLimit*8 else { throw Stop("CFDictionary の上限") }
                    collection.entries += 1
                }
                originalKeys[id,default:[:]][key] = k
                collection.dictionaries[id,default:[:]][key] = arg
            }
        case "_CFHash":
            if kind == "NSString" || kind == "NSMutableString" || kind == "NSAttributedString" || kind == "NSMutableAttributedString" {
                cpu.x[0] = try text(id).hashValue
            }
            else if let number = collection.numbers[id] { cpu.x[0] = number.hashValue }
            else { cpu.x[0] = id }
        case "_CFEqual":
            let other = cpu.x[1]
            if id == other { cpu.x[0] = 1 }
            else if kind == "NSString" || kind == "NSMutableString", type(other) == "NSString" || type(other) == "NSMutableString" {
                cpu.x[0] = try text(id) == text(other) ? 1 : 0
            }
            else if let number = collection.numbers[id] { cpu.x[0] = collection.numbers[other] == number ? 1 : 0 }
            else { cpu.x[0] = 0 }
        case "_class_getInstanceSize","_NSAllocateObject","_class_createInstance":
            guard classes[id] != nil else { throw Stop("不明なクラスのサイズ") }
            let aligned = try instanceSize(id)
            if symbol == "_class_getInstanceSize" { cpu.x[0] = aligned; return }
            let extra = cpu.x[1]
            guard (0...1048576).contains(extra), objects.count < cpu.handleLimit else { throw Stop("追加領域の上限") }
            let instance = try cpu.reserve(max(512,aligned+extra))
            objects[instance] = kind
            propertyStorage[instance] = max(512,aligned+extra)
            try cpu.write(instance,id,8)
            try constructFields(instance,of:id)
            cpu.x[0] = instance
        case "_class_isMetaClass":
            cpu.x[0] = metaOwners[id] != nil || image.imports[id]?.hasPrefix("_OBJC_METACLASS_$_") == true ? 1 : 0
        case "_object_isClass":
            cpu.x[0] = classes[id] != nil || metaOwners[id] != nil || image.imports[id]?.hasPrefix("_OBJC_CLASS_$_") == true ||
                image.imports[id]?.hasPrefix("_OBJC_METACLASS_$_") == true ? 1 : 0
        case "_NSSearchPathForDirectoriesInDomains":
            let array = try make("NSArray")
            if cpu.x[1] & 1 != 0, let path = guestDirectory(id) {
                let directory = try make("NSString")
                stringValues[directory] = path
                collection.arrays[array] = [directory]
            } else { collection.arrays[array] = [] }
            cpu.x[0] = array
        case "_NSHomeDirectory", "_NSTemporaryDirectory":
            let directory = try make("NSString")
            stringValues[directory] = symbol == "_NSHomeDirectory" ? "/App" : "/App/tmp/"
            cpu.x[0] = directory
        case "_class_getSuperclass":
            if classes[id] != nil || metaOwners[id] != nil { cpu.x[0] = try image.load(id+8) }
            else if id == 0 || kind == "NSObject" { cpu.x[0] = 0 }
            else { throw Stop("未対応の親クラス " + kind) }
        case "_object_getClassName":
            let name = id == 0 ? "nil" : (metaOwners[id].flatMap { classes[$0] } ?? kind)
            guard name != "?" else { throw Stop("不明なゲストオブジェクトのクラス名") }
            if let known = runtimeClassNames[name] { cpu.x[0] = known; return }
            guard runtimeClassNames.count < 4096, name.utf8.count <= 4096 else {
                throw Stop("ゲストクラス名の上限")
            }
            let address = try cpu.reserve(name.utf8.count+1)
            for (i,b) in name.utf8.enumerated() { try cpu.write(address+i,Int(b),1) }
            runtimeClassNames[name] = address
            cpu.x[0] = address
        case "_object_getClass":
            if id == 0 { return }
            if classes[id] != nil || metaOwners[id] != nil { cpu.x[0] = try image.load(id) }
            else if let cls = classIDs[kind] { cpu.x[0] = cls }
            else { throw Stop("未対応の object_getClass " + kind) }
        case "_class_copyMethodList": cpu.x[0] = try copyMethods(id,cpu.x[1])
        case "_sel_registerName","_sel_getUid","_NSSelectorFromString":
            guard id != 0 else { return }
            cpu.x[0] = try registerSelector(symbol == "_NSSelectorFromString" ? text(id) : runtimeName(id))
        case "_sel_isEqual":
            let other = cpu.x[1]
            if id == other { cpu.x[0] = 1 }
            else if id == 0 || other == 0 { cpu.x[0] = 0 }
            else { cpu.x[0] = try selectorName(id) == selectorName(other) ? 1 : 0 }
        case "_NSStringFromSelector":
            guard id != 0 else { return }
            let result = try make("NSString")
            stringValues[result] = try selectorName(id)
            cpu.x[0] = result
        case "_sel_getName": break
        case "_method_getImplementation": cpu.x[0] = methodHandles[id]?.entry ?? 0
        case "_method_getTypeEncoding": cpu.x[0] = methodTypes[id] ?? 0
        case "_method_getName": cpu.x[0] = methodHandles[id]?.key ?? 0
        case "_objc_getAssociatedObject": cpu.x[0] = associations[id]?[cpu.x[1]] ?? 0
        case "_objc_removeAssociatedObjects": associations.removeValue(forKey:id)
        case "_objc_setAssociatedObject":
            let policy = cpu.x[3], key = cpu.x[1]
            guard [0,1,3,769,771].contains(policy) else { throw Stop("関連オブジェクトの保持方法が不正です") }
            let value = try (policy == 3 || policy == 771) ? copyGuestObject(arg) : arg
            associations[id,default:[:]][key] = value == 0 ? nil : value
        case "_swift_dynamicCastObjCProtocolConditional","_swift_dynamicCastObjCProtocolUnconditional":
            guard (1...32).contains(cpu.x[1]) else { throw Stop("未対応のプロトコル構成") }
            for i in 0..<cpu.x[1] {
                if try !conforms(id,to:cpu.read(arg &+ (8*i),8)) {
                    if symbol == "_swift_dynamicCastObjCProtocolUnconditional" {
                        throw Stop("Objective-C プロトコルへの強制変換に失敗しました " + type(id))
                    }
                    cpu.x[0] = 0
                    break
                }
            }
        case "_swift_dynamicCast":
            // Only reference payloads are supported. All references live
            // until the guest session ends, including consumed source values.
            let source = cpu.x[1], target = cpu.x[3], flags = cpu.x[4]
            if ui.errorExistential != 0, arg == ui.errorExistential {
                let ref = try cpu.read(source,8)
                guard let box = ui.errorBoxes[ref], flags & ~7 == 0 else { throw Stop("未対応の Swift エラー変換元") }
                if box.metadata == target {
                    try cpu.write(id,cpu.read(box.payload,8),8)
                    cpu.x[0] = 1
                } else if (try? image.load(target,8)) == 0x201, flags & 1 == 0 {
                    cpu.x[0] = 0
                } else { throw Stop("未対応の Swift エラー変換先") }
                return
            }
            let dynamic = try image.imports[arg] == "_$sypN" ? cpu.read(source &+ 24,8) : arg
            guard flags & ~15 == 0, dynamic != 0,
                  image.imports[dynamic] == "_$syXlN" || classes[dynamic] != nil ||
                  ui.bridgedClasses.values.contains(dynamic) || ui.existentialTypes.values.contains(dynamic) ||
                  ui.objcExistentials[dynamic] != nil || ui.constrainedTypes[dynamic] != nil
            else { throw Stop("未対応の Swift キャスト元") }
            let object = try cpu.read(source,8)
            guard object != 0, type(object) != "?" || isStableBlock(object) else { throw Stop("Swift キャスト元が無効です") }
            if target != 0, target == ui.stringArrayType {
                if let buffer = try importStringArray(object) {
                    try cpu.write(id,buffer,8)
                    cpu.x[0] = 1
                } else if flags & 1 != 0 { throw Stop("Swift の強制キャストに失敗しました") }
                else { cpu.x[0] = 0 }
                return
            }
            let success:Bool
            if let proto = ui.swiftProtocols[target] {
                let metadata = try guestObjectType(object)
                let witness = try classWitness(metadata:metadata,protocolDescriptor:proto.descriptor,prohibitIsolation:flags & 8 != 0)
                success = witness != 0
                if success {
                    if proto.classOnly { try cpu.write(id &+ 8,witness,8) }
                    else {
                        try cpu.write(id &+ 8,0,8)
                        try cpu.write(id &+ 16,0,8)
                        try cpu.write(id &+ 24,metadata,8)
                        try cpu.write(id &+ 32,witness,8)
                    }
                }
            } else if let spec = ui.constrainedTypes[target] {
                success = try matches(object,spec.superclass) && conforms(object,to:spec.proto)
            } else if let proto = ui.objcExistentials[target] ?? ui.existentialTypes.first(where:{ $0.value == target })?.key {
                success = try conforms(object,to:proto)
            } else if image.imports[target] == "_$syXlN" { success = true }
            else if classes[target] != nil || ui.bridgedClasses.values.contains(target) ||
                      image.imports[target]?.hasPrefix("_OBJC_CLASS_$_") == true {
                success = try matches(object,target)
            } else { throw Stop("未対応の Swift キャスト先") }
            if success { try cpu.write(id,object,8) }
            else if flags & 1 != 0 { throw Stop("Swift の強制キャストに失敗しました") }
            cpu.x[0] = success ? 1 : 0
        case "_swift_dynamicCastMetatype":
            let target = cpu.x[1]
            if let spec = ui.constrainedTypes[target] {
                cpu.x[0] = try matches(id,spec.superclass) && conforms(id,to:spec.proto) ? id : 0
            } else if let proto = ui.objcExistentials[target] ?? ui.existentialTypes.first(where:{ $0.value == target })?.key {
                cpu.x[0] = try conforms(id,to:proto) ? id : 0
            } else {
                cpu.x[0] = try matches(id,target) ? id : 0
            }
        case "_swift_dynamicCastObjCClass":
            cpu.x[0] = try matches(id,cpu.x[1]) ? id : 0
        case "_swift_dynamicCastClass":
            cpu.x[0] = kind == type(cpu.x[1]) ? id : 0
        case "_swift_getObjectType":
            cpu.x[0] = try guestObjectType(id)
        case "_objc_msgSendSuper2":
            let selector = try selectorName(cpu.x[1])
            let supplied = try cpu.read(id &+ 8,8)
            // The Swift bridge uses a guest witness table before its type.
            // Superclass lookup, however, starts at the original class record.
            let name = type(supplied)
            let current = ui.bridgedClasses[name] == supplied ? (classIDs[name] ?? supplied) : supplied
            let object = try cpu.read(id,8)
            if classes[current] != nil || metaOwners[current] != nil {
                var parent = try image.load(current+8)
                for _ in 0..<64 {
                    guard classes[parent] != nil || metaOwners[parent] != nil else { break }
                    if let imp = try method(parent,selector) {
                        cpu.x[0] = object
                        cpu.continuation = imp
                        return
                    }
                    parent = try image.load(parent+8)
                }
                cpu.x[0] = object
                if ["initWithFrame:","setFrame:"].contains(selector), ["UIView","UIWindow","UILabel","UIButton","UIControl",
                        "UIImageView","UIScrollView","UICollectionView","UITableView","UICollectionReusableView","UICollectionViewCell"].contains(type(parent)) {
                    try storeViewFrame(object,kind:type(parent))
                    return
                }
                if selector == "bounds" || selector == "frame", Self.externalParents[type(parent)] == "UIView" || type(parent) == "UIView" {
                    readViewFrame(object,bounds:selector == "bounds")
                    return
                }
                if selector == "center" || selector == "setCenter:", Self.externalParents[type(parent)] == "UIView" || type(parent) == "UIView" {
                    try viewCenter(object,kind:type(parent),setting:selector == "setCenter:")
                    return
                }
                if selector == "loadView", type(parent).hasSuffix("Controller") {
                    attributes[object,default:[:]]["view"] = try make("UIView")
                    return
                }
                if selector == "view", type(parent).hasSuffix("Controller") {
                    cpu.x[0] = try loadControllerView(object)
                    return
                }
                // A class-method super send starts at the lexical metaclass.
                // Guest overrides above have already had a chance to run.
                if selector == "initialize", metaOwners[current] != nil, classes[object] != nil,
                   image.imports[parent] == "_OBJC_METACLASS_$_NSObject" {
                    cpu.x[0] = 0
                    return
                }
                if metaOwners[current] != nil, selector == "resolveInstanceMethod:" || selector == "resolveClassMethod:" {
                    cpu.x[0] = 0
                    return
                }
                if type(parent) == "UINavigationController" || type(parent) == "UIViewController",
                   try routeNavigation(object,selector,arg) { return }
                if parent != 0, try foundation(selector,object,type(parent),arg) { return }
                if type(parent) == "NSObject", classes[current] != nil,
                   selector == "copy" || selector == "mutableCopy" {
                    // NSObject sends the zoned selector to self. Start lookup
                    // at the receiver again, even if a superclass sent copy.
                    cpu.x[1] = try registerSelector(selector + "WithZone:")
                    cpu.x[2] = 0
                    try dispatch("_objc_msgSend")
                    return
                }
                if let base = Self.externalParents[type(parent)], try inheritedUIKit(selector,object,base,arg) { return }
            }
            guard ["init","viewDidLoad","viewWillLayoutSubviews","viewDidLayoutSubviews","viewWillAppear:","viewDidAppear:","viewWillDisappear:","viewDidDisappear:"].contains(selector) else { throw Stop("未対応の super 呼び出し \(selector)") }
            cpu.x[0] = object
        case "_objc_opt_respondsToSelector":
            cpu.x[0] = try responds(id,cpu.x[1]) ? 1 : 0
        case "_objc_opt_isKindOfClass":
            cpu.x[0] = try matches(id,cpu.x[1]) ? 1 : 0
        case "_$s10Foundation4DataV36_unconditionallyBridgeFromObjectiveCyACSo6NSDataCSgFZ":
            let pair = try swiftDataWords(id)
            cpu.x[0] = pair.0
            cpu.x[1] = pair.1
        case "_$s10Foundation4DataV19_bridgeToObjectiveCSo6NSDataCyF":
            cpu.x[0] = try dataObject(from:id,high:cpu.x[1])
        case "_$sSa10FoundationE36_unconditionallyBridgeFromObjectiveCySayxGSo7NSArrayCSgFZ":
            cpu.x[0] = try importAnyArray(id,elementType:cpu.x[1])
        case "_$sSa10FoundationE19_bridgeToObjectiveCSo7NSArrayCyF":
            cpu.x[0] = try bridgeObjectArray(id)
        case "_swift_getObjCClassMetadata": cpu.x[0] = try importedClassMetadata(id)
        case "_swift_getObjCClassFromMetadata": cpu.x[0] = ui.importedClassForMetadata[id] ?? id
        case "_objc_opt_self", "_swift_bridgeObjectRetain",
             "_swift_beginAccess", "_swift_endAccess", "_swift_bridgeObjectRelease",
             "_swift_unknownObjectRetain", "_swift_unknownObjectRelease",
             "_swift_errorRetain", "_swift_errorRelease": break
        case "_swift_retain", "_swift_release":
            ui.updateNativeCount(id,by:symbol == "_swift_retain" ? 1 : -1)
        case "_swift_isEscapingClosureAtFileLocation":
            guard cpu.x[5] & 0xffffffff <= 1 else {
                throw Stop("Swift クロージャの検証方法を確認できません")
            }
            // Swift's escape check accepts a nil context for a closure with no captures.
            if id == 0 { cpu.x[0] = 0; break }
            guard let count = ui.nativeCounts[id], count > 0 else {
                throw Stop("Swift クロージャの参照数を確認できません")
            }
            cpu.x[0] = count > 1 ? 1 : 0
        case "_$ss11CommandLineO10unsafeArgvSpySpys4Int8VGSgGvgZ": cpu.x[0] = argv
        case "_$ss11CommandLineO4argcs5Int32VvgZ": cpu.x[0] = 1
        case "_$sSS10FoundationE36_unconditionallyBridgeFromObjectiveCySSSo8NSStringCSgFZ",
             "_$sSS10FoundationE34_conditionallyBridgeFromObjectiveC_6resultSbSo8NSStringC_SSSgztFZ":
            let string = try text(id)
            let (lo,hi) = try encodeString(string)
            if symbol.contains("34_conditionally") {
                try cpu.write(cpu.x[1],lo,8)
                try cpu.write(cpu.x[1] &+ 8,hi,8)
                cpu.x[0] = 1
            } else { cpu.x[0] = lo; cpu.x[1] = hi }
        case "_$sSD10FoundationE36_unconditionallyBridgeFromObjectiveCySDyxq_GSo12NSDictionaryCSgFZ":
            // Immutable NSDictionary views exported above retain their Swift
            // backing. Mutations in the guest always take the copy path.
            if id == 0 || collection.dictionaries[id]?.isEmpty == true {
                guard let empty = image.imports.first(where:{ $0.value == "__swiftEmptyDictionarySingleton" && $0.key >= cpu.heapBase })?.key
                else { throw Stop("空の Swift 辞書がありません") }
                cpu.x[0] = empty
            } else if image.imports[cpu.x[1]] == "_$sSSN", image.imports[arg] == "_$sypN",
                      ui.dictionarySources[id].flatMap({ ui.dictionaries[$0]?.layout }) != .stringAny {
                cpu.x[0] = try importStringDictionary(id)
            } else {
                guard let source = ui.dictionarySources[id], let info = ui.dictionaries[source],
                      image.imports[arg] == "_$sypN",
                      (info.layout == .nsStringKeyAny && ui.foreignTypes.values.contains(cpu.x[1])) ||
                      (info.layout == .stringAny && image.imports[cpu.x[1]] == "_$sSSN") else {
                    throw Stop("未対応の NSDictionary から Swift への変換")
                }
                _ = try checkedDictionary(source)
                cpu.x[0] = source
            }
        case "_$sSD10FoundationE19_bridgeToObjectiveCSo12NSDictionaryCyF":
            cpu.x[0] = try bridgeDictionary(id)
        case "_$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF":
            let result = try make("NSString")
            stringValues[result] = try swiftString(id,cpu.x[1])
            cpu.x[0] = result
        case "_CFNotificationCenterGetDarwinNotifyCenter":
            // Guest-only name-based events. Never subscribe to, forward to,
            // or synthesize a change in the host notification service.
            if darwinCFNotificationCenter == 0 { darwinCFNotificationCenter = try make("CFNotificationCenter") }
            cpu.x[0] = darwinCFNotificationCenter
        case "_CFNotificationCenterGetLocalCenter":
            if localCFNotificationCenter == 0 { localCFNotificationCenter = try make("CFNotificationCenter") }
            cpu.x[0] = localCFNotificationCenter
        case "_CFNotificationCenterAddObserver","_CFNotificationCenterRemoveObserver",
             "_CFNotificationCenterRemoveEveryObserver","_CFNotificationCenterPostNotification",
             "_CFNotificationCenterPostNotificationWithOptions":
            let darwin = id == darwinCFNotificationCenter
            guard id != 0, id == localCFNotificationCenter || darwin else { throw Stop("ゲスト外の通知センター") }
            let ref = cpu.x[1]
            func name(_ pointer:Int) throws -> String? {
                try pointer == 0 ? nil : guestStringKey(pointer)
            }
            switch symbol {
            case "_CFNotificationCenterAddObserver":
                guard arg != 0, cfObservers.count < 1024 else { throw Stop("CF 通知の登録上限または不正なコールバック") }
                let key = try name(cpu.x[3])
                guard !darwin || key != nil else { throw Stop("Darwin 通知名がありません") }
                cfObservers.append((id,ref,arg,key,darwin ? 0 : cpu.x[4]))
            case "_CFNotificationCenterRemoveEveryObserver":
                cfObservers.removeAll { $0.center == id && $0.observer == ref }
            case "_CFNotificationCenterRemoveObserver":
                let key = try name(arg), sender = darwin ? 0 : cpu.x[3]
                cfObservers.removeAll { $0.center == id && $0.observer == ref && (key == nil || key == $0.name) && (sender == 0 || sender == $0.sender) }
            default:
                guard let key = try name(ref) else { throw Stop("通知名がありません") }
                let info = darwin ? 0 : cpu.x[3], sender = darwin ? 0 : arg
                for observer in cfObservers where observer.center == id && (observer.name == nil || observer.name == key) &&
                                                     (observer.sender == 0 || observer.sender == sender) {
                    try runBlockHelper(observer.entry,id,observer.observer,ref,sender,info)
                }
            }
        case "_CFRunLoopObserverCreateWithHandler":
            guard cpu.x[4] != 0, observers.count < 256 else { throw Stop("RunLoop 登録上限") }
            let (entry,block) = try copyGuestBlock(cpu.x[4])
            let ref = try make("CFRunLoopObserver")
            observers[ref] = Observer(activities:cpu.x[1],repeats:arg != 0,order:cpu.x[3],callback:entry,context:block,block:true)
            cpu.x[0] = ref
        case "_CFRunLoopObserverIsValid": cpu.x[0] = observers[id] == nil ? 0 : 1
        case "_CFRunLoopObserverDoesRepeat": cpu.x[0] = observers[id]?.repeats == true ? 1 : 0
        case "_CFRunLoopObserverGetActivities": cpu.x[0] = observers[id]?.activities ?? 0
        case "_CFRunLoopObserverGetOrder": cpu.x[0] = observers[id]?.order ?? 0
        case "_CFRunLoopObserverCreate":
            guard cpu.x[4] != 0, observers.count < 256 else { throw Stop("RunLoop 登録上限") }
            let context = try cpu.x[5] == 0 ? 0 : cpu.read(cpu.x[5] &+ 8,8)
            let ref = try make("CFRunLoopObserver")
            observers[ref] = Observer(activities:cpu.x[1],repeats:arg != 0,order:cpu.x[3],callback:cpu.x[4],context:context)
            cpu.x[0] = ref
        case "_CFRunLoopAddObserver":
            guard loops.values.contains(id), observers[cpu.x[1]] != nil else { throw Stop("不明な RunLoop") }
            if !loopObservers[id,default:[]].contains(cpu.x[1]) { loopObservers[id,default:[]].append(cpu.x[1]) }
        case "_CFRunLoopRemoveObserver": loopObservers[id]?.removeAll { $0 == cpu.x[1] }
        case "_CFRunLoopObserverInvalidate":
            if let observer = observers.removeValue(forKey:id), observer.block { try releaseCopiedBlock(observer.context) }
            for loop in Array(loopObservers.keys) { loopObservers[loop]?.removeAll { $0 == id } }
        case "_CFRunLoopGetMain","_CFRunLoopGetCurrent":
            let main = symbol == "_CFRunLoopGetMain" ? 1 : localThreadID
            if loops[main] == nil { loops[main] = try make("CFRunLoop") }
            cpu.x[0] = loops[main] ?? 0
        case "_CFBundleGetMainBundle":
            _ = try foundation("mainBundle",0,"NSBundle",0)
        case "_CFBundleGetIdentifier","_CFBundleGetInfoDictionary","_CFBundleGetLocalInfoDictionary",
             "_CFBundleGetValueForInfoDictionaryKey","_CFBundleCopyBundleURL","_CFBundleCopyExecutableURL",
             "_CFBundleCopyResourcesDirectoryURL","_CFBundleCopyBundleLocalizations":
            guard mainBundle != 0, id == mainBundle else { throw Stop("メイン以外のバンドルは未対応です") }
            let selector:String
            var key = cpu.x[1]
            switch symbol {
            case "_CFBundleGetIdentifier": selector = "bundleIdentifier"
            case "_CFBundleGetInfoDictionary": selector = "infoDictionary"
            case "_CFBundleGetLocalInfoDictionary": selector = "localizedInfoDictionary"
            case "_CFBundleCopyBundleURL": selector = "bundleURL"
            case "_CFBundleCopyExecutableURL": selector = "executableURL"
            case "_CFBundleCopyResourcesDirectoryURL": selector = "resourceURL"
            case "_CFBundleCopyBundleLocalizations": selector = "localizations"
            default:
                selector = "objectForInfoDictionaryKey:"
                if let constant = image.imports[key], constant.hasPrefix("_kCFBundle"), constant.hasSuffix("Key") {
                    key = try make("NSString")
                    stringValues[key] = String(constant.dropFirst(2).dropLast(3))
                }
            }
            _ = try foundation(selector,id,"NSBundle",key)
        case "_CFStringCreateMutable","_CFStringCreateMutableCopy":
            let capacity = cpu.x[1]
            guard (0...65536).contains(capacity) else { throw Stop("可変文字列の上限") }
            let value = try symbol == "_CFStringCreateMutable" ? "" : text(arg)
            let result = try make("NSMutableString")
            stringValues[result] = value
            cpu.x[0] = result
        case "_CFStringAppend","_CFStringAppendCString","_CFStringAppendCharacters","_CFStringAppendFormat","_CFStringReplaceAll":
            guard kind == "NSMutableString" else { throw Stop("可変文字列ではありません") }
            let value:Int
            switch symbol {
            case "_CFStringAppendFormat":
                _ = try foundation("appendFormat:",id,kind,arg)
                return
            case "_CFStringAppendCString":
                try dispatch("_CFStringCreateWithCString")
                value = cpu.x[0]
                guard value != 0 else { throw Stop("不正な C 文字列") }
            case "_CFStringAppendCharacters":
                guard (0...8192).contains(arg) else { throw Stop("文字数の上限") }
                let source = cpu.x[1]
                let units = try (0..<arg).map { UInt16(try cpu.read(source &+ 2*$0,2)) }
                value = try make("NSString")
                stringValues[value] = String(decoding:units,as:UTF16.self)
            default: value = cpu.x[1]
            }
            _ = try foundation(symbol == "_CFStringReplaceAll" ? "setString:" : "appendString:",id,kind,value)
        case "_CFStringHasPrefix","_CFStringHasSuffix":
            let source = try text(id), other = try text(cpu.x[1])
            let matches = symbol == "_CFStringHasPrefix" ? source.hasPrefix(other) : source.hasSuffix(other)
            cpu.x[0] = matches ? 1 : 0
        case "_CFStringGetCharacterAtIndex":
            cpu.x[0] = try guestCharacter(id,at:cpu.x[1])
        case "_CFStringGetCharacters","_CFStringCreateWithSubstring":
            let substring = symbol == "_CFStringCreateWithSubstring"
            let source = try text(substring ? cpu.x[1] : id) as NSString
            let start = substring ? arg : cpu.x[1], count = substring ? cpu.x[3] : arg
            guard start >= 0, count >= 0, start <= source.length-count else { throw Stop("部分文字列の範囲外") }
            if substring {
                let result = try make("NSString")
                stringValues[result] = source.substring(with:NSRange(location:start,length:count))
                cpu.x[0] = result
            } else {
                guard count <= cpu.remainingTransfer/2 else { throw Stop("文字列の転送上限") }
                cpu.remainingTransfer -= 2*count
                for i in 0..<count { try cpu.write(cpu.x[3] &+ 2*i,Int(source.character(at:start+i)),2) }
            }
        case "_CFStringCompare","_CFStringFind":
            guard arg & ~0x1fd == 0 else { throw Stop("未対応の文字列比較オプション") }
            let source = try text(id) as NSString, query = try text(cpu.x[1])
            var options = NSString.CompareOptions(rawValue:UInt(arg & 0x1cd))
            if arg & 16 == 0 { options.insert(.literal) }
            let locale:Locale? = arg & 32 != 0 ? .current : nil
            let range = NSRange(location:0,length:source.length)
            if symbol == "_CFStringCompare" {
                cpu.x[0] = source.compare(query,options:options,range:range,locale:locale).rawValue
            } else {
                let found = source.range(of:query,options:options,range:range,locale:locale)
                cpu.x[0] = found.location == NSNotFound ? -1 : found.location
                cpu.x[1] = found.length
            }
        case "_CFStringCreateCopy":
            let original = cpu.x[1]
            if type(original) == "NSString" { cpu.x[0] = original }
            else {
                let copy = try make("NSString")
                stringValues[copy] = try text(original)
                cpu.x[0] = copy
            }
        case "_CFStringGetCString":
            let destination = cpu.x[1], code = cpu.x[3] & 0xffffffff
            guard code == 0x08000100 || code == 0x0600 else { throw Stop("未対応の CFString エンコード") }
            let saved = (cpu.x[3],cpu.x[4])
            defer { (cpu.x[3],cpu.x[4]) = saved }
            cpu.x[3] = arg
            cpu.x[4] = code == 0x0600 ? 1 : 4
            _ = try foundation("getCString:maxLength:encoding:",id,"NSString",destination)
        case "_CFStringGetMaximumSizeForEncoding":
            guard (0...1<<30).contains(id) else { cpu.x[0] = -1; return }
            switch cpu.x[1] & 0xffffffff {
            case 0x08000100: cpu.x[0] = id * 3
            case 0x0600: cpu.x[0] = id
            case 0x0100,0x14000100: cpu.x[0] = id * 2
            default: cpu.x[0] = -1
            }
        case "_CFURLCreateStringByReplacingPercentEscapes","_CFURLCreateStringByReplacingPercentEscapesUsingEncoding":
            guard !symbol.hasSuffix("UsingEncoding") || cpu.x[3] & 0xffffffff == 0x08000100 else {
                throw Stop("URL 文字列は UTF-8 のみ対応しています")
            }
            let source = cpu.x[1]
            if arg == 0 { cpu.x[0] = source; return }
            guard try text(arg).isEmpty else { throw Stop("URL の部分デコードは未対応です") }
            _ = try foundation("stringByRemovingPercentEncoding",source,"NSString",0)
        case "_CFStringCreateWithFormat","_CFStringCreateWithFormatAndArguments":
            guard cpu.x[1] == 0 else { throw Stop("CFString の書式オプションは未対応です") }
            if symbol.hasSuffix("AndArguments") {
                let target = try make("NSString")
                _ = try foundation("initWithFormat:arguments:",target,"NSString",arg)
            } else {
                _ = try foundation("stringWithFormat:",0,"NSString",arg)
            }
        case "_CFStringCreateWithCString","_CFStringCreateWithCStringNoCopy":
            let code = arg & 0xffffffff
            guard code == 0x08000100 || code == 0x0600 else { throw Stop("未対応の CFString エンコード") }
            let pointer = cpu.x[1], saved = cpu.x[3]
            defer { cpu.x[3] = saved }
            cpu.x[3] = code == 0x0600 ? 1 : 4
            _ = try foundation("stringWithCString:encoding:",0,"NSString",pointer)
        case "_CFStringCreateWithBytesNoCopy","_CFStringCreateWithBytes":
            guard (0...8192).contains(arg) else { throw Stop("CFString サイズ超過") }
            let encoding:String.Encoding
            switch cpu.x[3] & 0xffffffff {
            case 0x08000100: encoding = .utf8
            case 0x0600: encoding = .ascii
            case 0x0100,0x14000100: encoding = .utf16LittleEndian
            default: throw Stop("未対応の CFString エンコード")
            }
            let bytes = try (0..<arg).map { UInt8(try cpu.read(cpu.x[1] &+ $0,1)) }
            guard let string = String(bytes:bytes,encoding:encoding) else { cpu.x[0] = 0; return }
            let result = try make("NSString")
            stringValues[result] = string
            cpu.x[0] = result
        case "_CFStringGetCStringPtr":
            let encoding = cpu.x[1] & 0xffffffff
            let bytes = Array(try text(id).utf8)
            guard encoding == 0x08000100 || (encoding == 0x0600 && bytes.allSatisfy({ $0 < 128 })) else {
                cpu.x[0] = 0
                return
            }
            let address = try cpu.reserve(bytes.count + 1)
            for (index, byte) in bytes.enumerated() { try cpu.write(address + index, Int(byte), 1) }
            try cpu.write(address + bytes.count, 0, 1)
            cpu.x[0] = address
        case "_CFStringGetBytes": try guestStringBytes()
        case "_CFStringGetLength": cpu.x[0] = try text(id).utf16.count
        case "playipa.arrayRetain": cpu.x[0] = cpu.x[1]
        case "playipa.arrayRelease": break
        case "_CFAllocatorGetDefault", "_CFAllocatorGetContext", "_CFAllocatorCreate", "_CFGetAllocator", "_CFArrayCreate":
            try guestCFArray(symbol)
        case "_CFRelease", "_CFRetain": break
        case _ where symbol.hasPrefix("__ZNSt3__119__shared_weak_count"):
            try sharedCountCall(symbol,id)
        case "___dynamic_cast":
            cpu.x[0] = try dynamicGuestCast(id,cpu.x[1],cpu.x[2])
        case "_sigsetjmp","_siglongjmp","_setjmp","_longjmp","__setjmp","__longjmp":
            try cpu.jumpCall(symbol)
        case "_posix_memalign":
            // Return the error directly and leave the caller's pointer
            // untouched on failure. ARM64 pointers are eight bytes wide.
            let alignment = cpu.x[1], size = cpu.x[2]
            guard id != 0, alignment >= 8, alignment.nonzeroBitCount == 1 else {
                cpu.x[0] = 22
                return
            }
            guard let address = try? cpu.reserve(size,alignment:max(16,alignment)) else {
                cpu.x[0] = 12
                return
            }
            try cpu.write(id,address,8)
            cpu.x[0] = 0
        case "_malloc_size": cpu.x[0] = cpu.allocationSize(id)
        case "__Znwm","__Znam","_malloc": cpu.x[0] = try cpu.reserve(id)
        case "__ZnwmRKSt9nothrow_t","__ZnamRKSt9nothrow_t":
            cpu.x[0] = (try? cpu.reserve(id)) ?? 0
        case "__ZnwmSt11align_val_tRKSt9nothrow_t","__ZnamSt11align_val_tRKSt9nothrow_t":
            cpu.x[0] = (try? cpu.reserve(id,alignment:cpu.x[1])) ?? 0
        case "__ZdlPvRKSt9nothrow_t","__ZdaPvRKSt9nothrow_t",
             "__ZdlPvSt11align_val_tRKSt9nothrow_t","__ZdaPvSt11align_val_tRKSt9nothrow_t":
            try cpu.release(id)
        case "__ZnwmSt11align_val_t","__ZnamSt11align_val_t":
            cpu.x[0] = try cpu.reserve(id,alignment:cpu.x[1])
        case "__ZdlPvSt11align_val_t","__ZdaPvSt11align_val_t","__ZdlPvmSt11align_val_t","__ZdaPvmSt11align_val_t":
            try cpu.release(id)
        case "_realloc": cpu.x[0] = try cpu.resize(id,cpu.x[1])
        case "_reallocf":
            // BSD reallocf releases the original allocation on failure.
            do { cpu.x[0] = try cpu.resize(id,cpu.x[1]) }
            catch is Stop {
                try cpu.release(id)
                if guestErrno == 0 { guestErrno = try make("errno") }
                try cpu.write(guestErrno,12,4)
                cpu.x[0] = 0
            }
        case "_calloc":
            let (size,overflow) = id.multipliedReportingOverflow(by:cpu.x[1])
            guard !overflow, id >= 0, cpu.x[1] >= 0 else { throw Stop("無効な領域サイズ") }
            cpu.x[0] = try cpu.reserve(size)
        case "__ZdlPv","__ZdaPv","__ZdlPvm","__ZdaPvm","_free": try cpu.release(id)
        case "__ZNSt11logic_errorC2EPKc","__ZNSt11logic_errorC1EPKc",
             "__ZNSt13runtime_errorC2EPKc","__ZNSt13runtime_errorC1EPKc":
            exceptionMessages[id] = try image.cString(cpu.x[1])
        case "___cxa_allocate_exception":
            cpu.x[0] = try cpu.reserve(id)
        case "___cxa_free_exception":
            try cpu.release(id)
        case "___cxa_throw":
            let metadata = cpu.x[1]
            let name = image.imports[metadata] ?? (try? image.cString(image.load(metadata &+ 8))) ?? "unknown"
            throw Stop("C++ 例外のスタック巻き戻しは未対応です " + String(name.prefix(80)) + " " + String((exceptionMessages[id] ?? "").prefix(160)))
        case "___cxa_guard_acquire":
            if try cpu.read(id,1) != 0 { cpu.x[0] = 0 }
            else {
                guard initializing.insert(id).inserted else { throw Stop("静的初期化の再入") }
                cpu.x[0] = 1
            }
        case "___cxa_guard_release","___cxa_guard_abort":
            guard initializing.remove(id) != nil else { throw Stop("静的初期化の順序不正") }
            try cpu.write(id,symbol.hasSuffix("release") ? 1 : 0,1)
        case "___cxa_atexit","_atexit","__tlv_atexit":
            if symbol == "__tlv_atexit", let thread = scheduler.active {
                guard thread.tlvHandlers.count < 16384 else { throw Stop("スレッド終了処理の上限") }
                thread.tlvHandlers.append((id,cpu.x[1]))
                cpu.x[0] = 0
                return
            }
            guard exitHandlers.count < 16384 else { throw Stop("終了処理の上限") }
            exitHandlers.append((id,symbol == "_atexit" ? 0 : cpu.x[1]))
            cpu.x[0] = 0
        case "_objc_sync_enter","_objc_sync_exit":
            if id != 0 {
                let count = monitors[id,default:0] + (symbol.hasSuffix("enter") ? 1 : -1)
                guard count >= 0 else { throw Stop("未取得の同期モニター") }
                monitors[id] = count == 0 ? nil : count
            }
            cpu.x[0] = 0
        case "_mprotect","_madvise":
            let option = cpu.x[2] & 0xffffffff
            let code = symbol == "_mprotect" ? cpu.protectData(id,cpu.x[1],option) : cpu.adviseAnonymous(id,cpu.x[1],option)
            if code != 0 {
                if guestErrno == 0 { guestErrno = try make("errno") }
                try cpu.write(guestErrno,code,4)
            }
            cpu.x[0] = code == 0 ? 0 : -1
        case "_mmap":
            let length = cpu.x[1], prot = cpu.x[2] & 0xffffffff, flags = cpu.x[3] & 0xffffffff
            let fd = Int32(truncatingIfNeeded:cpu.x[4])
            // With MAP_FIXED excluded, a nonzero address is only a hint.
            // Select the next free guest pages regardless of the hint.
            guard length > 0, length <= 4<<20, [0,1,3].contains(prot),
                  flags & ~0x40 == 0x1002, fd == -1 || fd & 0x00ffffff == 0, cpu.x[5] == 0 else {
                throw Stop("未対応の mmap (size=\(length), prot=\(prot), flags=\(flags))")
            }
            cpu.x[0] = try cpu.mapAnonymous(length,prot)
        case "_munmap":
            guard cpu.changeAnonymousPages(id,cpu.x[1],-1) else { throw Stop("未対応の munmap 範囲") }
            cpu.x[0] = 0
        case "_getpagesize":
            cpu.x[0] = 16384
        case "__ZNSt3__16thread20hardware_concurrencyEv":
            // One virtual processor, as reported by guest NSProcessInfo.
            cpu.x[0] = 1
        case "_sysconf":
            // Darwin constants, describing the guest rather than the host.
            switch id {
            case 3: cpu.x[0] = 100
            case 29: cpu.x[0] = 16384
            case 57,58: cpu.x[0] = 1
            case 200: cpu.x[0] = cpu.heapLimit/16384
            default: throw Stop("未対応の sysconf 項目 " + String(id))
            }
        case "__ZNSt3__111__call_onceERVmPvPFvS2_E":
            // libc++ once_flag on the LP64 guest. The initializer takes
            // the opaque argument in x0, not the address of the flag.
            guard id != 0, id & 7 == 0 else { throw Stop("無効な once_flag") }
            let flag = try cpu.read(id,8)
            if flag == -1 { return }
            if let owner = initializingOnce[id] {
                guard owner != threadID else { throw Stop("call_once の再入") }
                try awaitThreadOperation { guest in
                    try guest.cpu.read(id,8) == -1 ? 0 : nil
                }
                return
            }
            let context = cpu.x[1], entry = cpu.x[2]
            guard flag == 0, entry & 3 == 0, image.containsInstruction(entry) else {
                throw Stop("call_once の状態または初期化関数が不正です")
            }
            try cpu.write(id,1,8)
            initializingOnce[id] = threadID
            defer { initializingOnce[id] = nil; scheduler.needsPoll = true }
            do {
                try runBlockHelper(entry,context,0)
                try cpu.write(id,-1,8)
            } catch {
                try cpu.write(id,0,8)
                throw error
            }
        case "_pthread_once":
            // Darwin LP64 control contains a signature followed by os_once_t.
            // Only publish completion after the guest callback returns.
            guard id != 0, id & 7 == 0 else { cpu.x[0] = 22; return }
            let signature = try cpu.read(id,8), state = try cpu.read(id &+ 8,8)
            if signature == 0x4f4e4345 && state == -1 { cpu.x[0] = 0; return }
            guard signature == 0x30b1bcba && state == 0 else { throw Stop("未対応の pthread_once 状態") }
            let entry = cpu.x[1]
            guard let text = image.sections["__text"], text.size >= 4, entry & 3 == 0,
                  entry >= text.address, entry <= text.address+text.size-4 else {
                throw Stop("pthread_once の初期化関数が不正です")
            }
            if let owner = initializingOnce[id] {
                guard owner != threadID else { throw Stop("pthread_once の再入") }
                try awaitThreadOperation { guest in
                    try guest.cpu.read(id &+ 8,8) == -1 ? 0 : nil
                }
                return
            }
            initializingOnce[id] = threadID
            defer { initializingOnce[id] = nil; scheduler.needsPoll = true }
            try runBlockHelper(entry,0,0)
            try cpu.write(id &+ 8,-1,8)
            try cpu.write(id,0x4f4e4345,8)
            cpu.x[0] = 0
        case "_pthread_cond_init":
            guard id != 0, cpu.x[1] == 0, conditionVariables.count < 65536 else { throw Stop("未対応の pthread_cond 属性") }
            conditionVariables.insert(id)
            cpu.x[0] = 0
        case "_pthread_cond_destroy","_pthread_cond_signal","_pthread_cond_broadcast","_pthread_cond_wait","_pthread_cond_timedwait_relative_np":
            try conditionCall(symbol,id)
        case "_pthread_mutexattr_init":
            guard id != 0 else { cpu.x[0] = 22; return }
            guard mutexAttributes.count < 4096 else { cpu.x[0] = 12; return }
            mutexAttributes[id] = 0
            cpu.x[0] = 0
        case "_pthread_mutexattr_destroy","_pthread_mutexattr_gettype","_pthread_mutexattr_settype":
            guard let value = mutexAttributes[id] else { cpu.x[0] = 22; return }
            if symbol == "_pthread_mutexattr_destroy" { mutexAttributes[id] = nil }
            else if symbol == "_pthread_mutexattr_gettype" {
                guard cpu.x[1] != 0 else { cpu.x[0] = 22; return }
                try cpu.write(cpu.x[1],value,4)
            } else {
                let requested = cpu.x[1] & 0xffffffff
                guard requested <= 2 else { cpu.x[0] = 22; return }
                mutexAttributes[id] = requested
            }
            cpu.x[0] = 0
        case "_pthread_mutex_init":
            guard id != 0, let mode = cpu.x[1] == 0 ? 0 : mutexAttributes[cpu.x[1]] else { cpu.x[0] = 22; return }
            guard mutexDepth.count < 65536 else { throw Stop("pthread_mutex 上限") }
            mutexDepth[id] = 0
            if mode == 2 { recursiveMutexes.insert(id) } else { recursiveMutexes.remove(id) }
            if mode == 1 { checkedMutexes.insert(id) } else { checkedMutexes.remove(id) }
            cpu.x[0] = 0
        case "_pthread_mutex_lock","_pthread_mutex_trylock","_pthread_mutex_unlock","_pthread_mutex_destroy":
            if mutexDepth[id] == nil, id != 0, mutexDepth.count < 65536 {
                // Darwin pthread_impl.h static initializers in guest memory.
                let signature = try cpu.read(id,8)
                switch signature {
                case 0x32aaaba7,0x32aaaba3: break
                case 0x32aaaba1: checkedMutexes.insert(id)
                case 0x32aaaba2: recursiveMutexes.insert(id)
                default:
                    // A readable but uninitialized mutex has no lock state.
                    // Return Darwin EINVAL; do not acquire or create it.
                    cpu.x[0] = 22
                    return
                }
                mutexDepth[id] = 0
            }
            guard let depth = mutexDepth[id] else { throw Stop("未登録の pthread_mutex") }
            switch symbol {
            case "_pthread_mutex_destroy":
                guard depth == 0 else { cpu.x[0] = 16; return }
                try cpu.write(id,0,8)
                mutexDepth[id] = nil
                scheduler.mutexOwner[id] = nil
                recursiveMutexes.remove(id)
                checkedMutexes.remove(id)
            case "_pthread_mutex_unlock":
                if depth == 0, checkedMutexes.contains(id) || recursiveMutexes.contains(id) { cpu.x[0] = 1; return }
                guard depth > 0 else { throw Stop("未取得の pthread_mutex") }
                guard scheduler.mutexOwner[id] == threadID else { cpu.x[0] = 1; return }
                mutexDepth[id] = depth-1
                if depth == 1 {
                    scheduler.mutexOwner[id] = nil
                    scheduler.needsPoll = true
                }
            default:
                let owner = threadID
                if depth > 0 && scheduler.mutexOwner[id] != owner {
                    if symbol == "_pthread_mutex_trylock" { cpu.x[0] = 16; return }
                    try awaitThreadOperation { guest in
                        guard guest.mutexDepth[id] == 0 else { return nil }
                        guest.scheduler.mutexOwner[id] = owner
                        guest.mutexDepth[id] = 1
                        return 0
                    }
                    return
                }
                if depth > 0 && !recursiveMutexes.contains(id) {
                    if symbol == "_pthread_mutex_trylock" { cpu.x[0] = 16; return }
                    if checkedMutexes.contains(id) { cpu.x[0] = 11; return }
                    throw Stop("pthread_mutex の再入")
                }
                scheduler.mutexOwner[id] = owner
                mutexDepth[id] = depth+1
            }
            cpu.x[0] = 0
        case "_pthread_main_np": cpu.x[0] = inBackgroundBlock ? 0 : 1
        case "_pthread_self": cpu.x[0] = threadID
        case "_pthread_key_create":
            guard let key = (1...1024).first(where:{ threadKeys[$0] == nil }) else { cpu.x[0] = 35; return }
            try cpu.write(id,key,8)
            threadKeys[key] = cpu.x[1]
            cpu.x[0] = 0
        case "_pthread_key_delete":
            cpu.x[0] = threadKeys.removeValue(forKey:id) == nil ? 22 : 0
            threadValues[id] = nil
            for t in scheduler.workers.values { t.specific[id] = nil }
        case "_pthread_setspecific":
            guard threadKeys[id] != nil else { cpu.x[0] = 22; return }
            threadValues[id] = cpu.x[1]
            cpu.x[0] = 0
        case "_pthread_getspecific":
            cpu.x[0] = threadValues[id] ?? 0
        case _ where symbol.hasPrefix("__ZNSt3__119__shared_mutex_base"):
            try sharedMutexCall(symbol,id)
        case "__ZNSt3__115recursive_mutexC1Ev","__ZNSt3__115recursive_mutexC2Ev":
            guard id != 0, recursiveLocks.count < 65536, recursiveLocks[id] == nil else { throw Stop("再帰 mutex の初期化エラー") }
            recursiveLocks[id] = 0
        case "__ZNSt3__115recursive_mutex4lockEv","__ZNSt3__115recursive_mutex8try_lockEv",
             "__ZNSt3__115recursive_mutex6unlockEv","__ZNSt3__115recursive_mutexD1Ev","__ZNSt3__115recursive_mutexD2Ev":
            guard let depth = recursiveLocks[id] else { throw Stop("未初期化の再帰 mutex") }
            if symbol.contains("D1") || symbol.contains("D2") {
                guard depth == 0 else { throw Stop("使用中の再帰 mutex") }
                recursiveLocks[id] = nil
            } else {
                try recursiveLock(id,lock:!symbol.contains("unlock"),attempt:symbol.contains("try_lock"),recursive:true)
            }
        case "__ZNSt3__15mutex4lockEv","__ZNSt3__15mutex8try_lockEv","__ZNSt3__15mutex6unlockEv",
             "__ZNSt3__15mutexD1Ev","__ZNSt3__15mutexD2Ev":
            if symbol.contains("unlock") {
                try unlockShared(id)
            } else if symbol.contains("D1") || symbol.contains("D2") {
                guard !locks.contains(id) else { throw Stop("使用中の mutex") }
            } else {
                try lockShared(id,attempt:symbol.contains("try_lock"))
            }
        case "_os_unfair_lock_assert_owner","_os_unfair_lock_assert_not_owner":
            guard id != 0, id & 3 == 0, (scheduler.mutexOwner[id] == threadID) == (symbol == "_os_unfair_lock_assert_owner") else {
                throw Stop("ゲストのロック所有状態が不一致")
            }
        case "_os_unfair_lock_lock", "_os_unfair_lock_trylock", "_os_unfair_lock_unlock":
            guard id != 0, id & 3 == 0 else { throw Stop("無効なロック") }
            if symbol == "_os_unfair_lock_unlock" {
                try unlockShared(id)
            } else { try lockShared(id,attempt:symbol == "_os_unfair_lock_trylock") }
        case "_semaphore_create","_semaphore_signal","_semaphore_wait","_semaphore_timedwait","_semaphore_destroy":
            try machSemaphoreCall(symbol)
        case "_dispatch_semaphore_create","_dispatch_semaphore_signal","_dispatch_semaphore_wait":
            try semaphoreCall(symbol,id,cpu.x[1])
        case "_dispatch_group_create":
            let group = try make("OS_dispatch_group")
            groups[group] = 0
            cpu.x[0] = group
        case "_dispatch_group_enter","_dispatch_group_leave","_dispatch_group_wait":
            guard let count = groups[id] else { throw Stop("不明なグループ") }
            if symbol == "_dispatch_group_wait" {
                try waitForGroup(id,deadline:cpu.x[1],allowPause:true)
            } else {
                if symbol.hasSuffix("enter") { groups[id] = count+1 }
                else { try leaveGroup(id) }
            }
        case "_dispatch_data_create", "_dispatch_data_get_size", "_dispatch_data_create_map",
             "_dispatch_data_create_subrange", "_dispatch_data_create_concat", "_dispatch_data_apply":
            try dispatchDataCall(symbol)
        case "_dispatch_get_global_queue":
            guard cpu.x[1] == 0 else { cpu.x[0] = 0; return }
            if let existing = globalsByPriority[id] { cpu.x[0] = existing }
            else {
                let queue = try make("OS_dispatch_queue")
                queues[queue] = "global.\(id)"
                globalsByPriority[id] = queue
                cpu.x[0] = queue
            }
        case "_dispatch_queue_attr_make_initially_inactive":
            let attr = try make("OS_dispatch_queue_attr")
            attributes[attr] = attributes[id] ?? [:]
            if image.imports[id] == "__dispatch_queue_attr_concurrent" { attributes[attr]?["flags"] = 1 }
            attributes[attr]?["inactive"] = 1
            cpu.x[0] = attr
        case "_dispatch_queue_attr_make_with_qos_class","_dispatch_queue_attr_make_with_autorelease_frequency":
            let attr = try make("OS_dispatch_queue_attr")
            attributes[attr] = attributes[id] ?? [:]
            if image.imports[id] == "__dispatch_queue_attr_concurrent" { attributes[attr]?["flags"] = 1 }
            attributes[attr]?[symbol] = cpu.x[1]
            if symbol.hasSuffix("qos_class") { attributes[attr]?["priority"] = arg }
            cpu.x[0] = attr
        case "_dispatch_queue_create","_dispatch_queue_create_with_target","_dispatch_queue_create_with_target$V2":
            let label = try id == 0 ? "" : runtimeName(id)
            let queue = try make("OS_dispatch_queue")
            attributes[queue] = attributes[cpu.x[1]] ?? [:]
            if image.imports[cpu.x[1]] == "__dispatch_queue_attr_concurrent" { attributes[queue]?["flags"] = 1 }
            if symbol != "_dispatch_queue_create" { attributes[queue]?["target"] = arg }
            queues[queue] = label
            cpu.x[0] = queue
        case "_dispatch_set_target_queue":
            guard queues[id] != nil, id != cpu.x[1], !occupiedDispatchQueues.contains(id) else { throw Stop("キュー参照不正") }
            attributes[id,default:[:]]["target"] = cpu.x[1]
        case "_dispatch_source_create":
            let timer = image.imports[id] == "__dispatch_source_type_timer"
            guard timer || image.imports[id] == "__dispatch_source_type_memorypressure" else {
                throw Stop("未対応のイベントソース " + (image.imports[id] ?? "?"))
            }
            let source = try make("OS_dispatch_source")
            if timer {
                guard timerSources.count < 256 else { throw Stop("タイマー数超過") }
                timerSources.insert(source)
            } else { pressureSources.insert(source) }
            attributes[source] = ["mask":arg,"queue":cpu.x[3],"depth":1,"data":timer ? 0 : 1]
            cpu.x[0] = source
        case "_dispatch_source_set_timer":
            guard timerSources.contains(id), cpu.x[1] >= -1, arg >= -1 else { throw Stop("未対応のタイマー時刻") }
            let start = cpu.x[1] == 0 ? scheduler.now : cpu.x[1]
            attributes[id]?["deadline"] = start == -1 ? nil : start
            attributes[id]?["interval"] = arg
            attributes[id]?["data"] = 0
        case "_dispatch_source_set_event_handler","_dispatch_source_set_cancel_handler":
            guard pressureSources.contains(id) || timerSources.contains(id) else { throw Stop("不明なイベントソース") }
            let block = cpu.x[1]
            let key = symbol.contains("cancel") ? "cancel" : "handler"
            attributes[id]?[key] = try block == 0 ? nil : copyGuestBlock(block).1
        case "_dispatch_source_get_data": cpu.x[0] = attributes[id]?["data"] ?? 0
        case "_dispatch_source_testcancel": cpu.x[0] = attributes[id]?["cancelled"] ?? 0
        case "_dispatch_source_cancel":
            if pressureSources.remove(id) != nil || timerSources.remove(id) != nil {
                attributes[id]?["cancelled"] = 1
                if let block = attributes[id]?["cancel"] { try enqueueCallback(block,argument:0) }
            }
        case "_dispatch_resume","_dispatch_suspend","_dispatch_activate":
            if queues[id] != nil, objects[id] == "OS_dispatch_queue" {
                // Suspending a queue holds future submissions, including work
                // targeting it through another queue. Running jobs keep their turn.
                if globalsByPriority.values.contains(id) { return }
                let count = attributes[id]?["suspendCount"] ?? 0
                switch symbol {
                case "_dispatch_suspend":
                    guard count < Int.max else { throw Stop("キューの停止回数上限") }
                    attributes[id,default:[:]]["suspendCount"] = count+1
                case "_dispatch_resume" where count > 0:
                    attributes[id]?["suspendCount"] = count-1
                case "_dispatch_activate": attributes[id]?["inactive"] = nil
                default:
                    guard attributes[id]?["inactive"] == 1 else { throw Stop("キューの再開回数超過") }
                    attributes[id]?["inactive"] = nil
                }
                return
            }
            guard pressureSources.contains(id) || timerSources.contains(id), let depth = attributes[id]?["depth"] else { throw Stop("不明なイベントソース") }
            let next = depth + (symbol == "_dispatch_suspend" ? 1 : -1)
            guard next >= 0 else { throw Stop("イベントソースの再開回数超過") }
            attributes[id]?["depth"] = next
        case "_dispatch_queue_set_specific":
            guard queues[id] != nil || image.imports[id] == "__dispatch_main_q", cpu.x[1] != 0,
                  (queueSpecific[id]?.count ?? 0) < 1024 else { throw Stop("キュー固有値の上限") }
            queueSpecific[id,default:[:]][cpu.x[1]] = arg == 0 ? nil : arg
        case "_dispatch_queue_get_specific":
            cpu.x[0] = queueSpecific[id]?[cpu.x[1]] ?? 0
        case "_dispatch_get_specific":
            var queue = currentQueue
            if queue == 0 && !inBackgroundBlock { queue = image.imports.first(where:{ $0.value == "__dispatch_main_q" })?.key ?? 0 }
            cpu.x[0] = 0
            for _ in 0..<64 {
                if let value = queueSpecific[queue]?[id] { cpu.x[0] = value; break }
                guard let target = attributes[queue]?["target"] else { break }
                queue = target
            }
        case "_dispatch_queue_get_label":
            guard let label = id == 0 ? currentQueueLabel : queues[id] else { throw Stop("未対応のキュー参照") }
            guard label.utf8.count < 512 else { throw Stop("キュー名の容量超過") }
            let storage = try make("Dispatch.Label")
            for (i,b) in label.utf8.enumerated() { try cpu.write(storage+i,Int(b),1) }
            cpu.x[0] = storage
        case "_dispatch_time":
            if id == -1 { cpu.x[0] = -1; return }
            guard id >= 0 else { throw Stop("未対応の Dispatch 時刻") }
            let base = id == 0 ? scheduler.now : id
            let (time,overflow) = base.addingReportingOverflow(cpu.x[1])
            cpu.x[0] = overflow ? -1 : max(1,time)
        case "_dispatch_after":
            let queue = cpu.x[1]
            guard id >= 0, delayed.count < 256,
                  queues[queue] != nil || image.imports[queue] == "__dispatch_main_q" else {
                throw Stop("未対応の遅延キューまたは時刻")
            }
            let (entry,copy) = try copyGuestBlock(arg)
            let item = WorkItem(entry,copy,image.imports[queue] == "__dispatch_main_q",
                                 queues[queue] ?? "com.apple.main-thread",nil,nil,queue)
            delayed.append((id,item))
        case "_dispatch_async","_dispatch_group_async","_dispatch_group_notify",Self.swiftQueueAsync:
            let swift = symbol == Self.swiftQueueAsync
            // Swift passes self in x20 and the escaping block after group,
            // QoS and flags. Only default scheduling is modeled.
            if swift {
                guard try cpu.read(cpu.x[1],8) == 0, try cpu.read(cpu.x[1] &+ 8,8) == 0,
                      try cpu.read(arg,8) == 0 else { throw Stop("未対応の Swift Dispatch オプション") }
            }
            let grouped = swift ? id != 0 : symbol != "_dispatch_async"
            let queue = swift ? cpu.x[20] : (grouped ? cpu.x[1] : id)
            guard pendingBlocks.count + notifications.values.reduce(0,{ $0 + $1.count }) < 256,
                  queues[queue] != nil || image.imports[queue] == "__dispatch_main_q" else {
                throw Stop("未対応の非同期キュー")
            }
            guard !grouped || groups[id] != nil else { throw Stop("不明なグループ") }
            let (entry,copy) = try copyGuestBlock(swift ? cpu.x[3] : (grouped ? arg : cpu.x[1]))
            let member = symbol == "_dispatch_group_async" || (swift && grouped)
            let item = WorkItem(entry,copy,image.imports[queue] == "__dispatch_main_q",
                                 queues[queue] ?? "com.apple.main-thread",member ? id : nil,nil,queue,
                                 releaseAfterCall:swift,dispatchBlock:!swift)
            if member { groups[id,default:0] += 1 }
            if symbol == "_dispatch_group_notify", groups[id] != 0 {
                notifications[id,default:[]].append(item)
            } else { pendingBlocks.append(item) }
        case "_dispatch_assert_queue","_dispatch_assert_queue$V2",
             "_dispatch_assert_queue_not","_dispatch_assert_queue_not$V2":
            let expected = !symbol.contains("_not")
            guard try matchesQueue(id) == expected else { throw Stop("Dispatch キューの実行条件が一致しません") }
        case "_dispatch_apply","_dispatch_apply_f":
            // Synchronous apply can execute serially. Keep automatic queues
            // on the calling worker and restore the outer queue on errors.
            let queue = cpu.x[1], context = cpu.x[2]
            guard (0...16384).contains(id), queue == 0 || queues[queue] != nil else {
                throw Stop("dispatch_apply のキューまたは反復数が不正です")
            }
            if id == 0 { return }
            let direct = symbol == "_dispatch_apply_f"
            guard direct || context != 0 else { throw Stop("無効な反復ブロック") }
            let entry = try direct ? cpu.x[3] : cpu.read(context &+ 16,8)
            guard entry != 0 else { throw Stop("無効な反復処理") }
            let previous = currentQueue, label = currentQueueLabel
            if queue != 0 { try requireActiveDispatchPath(queue) }
            if let worker = scheduler.active, cpu.atWorkerRoot {
                guard worker.applyFrames.count < 16 else { throw Stop("dispatch_apply の呼び出し階層上限") }
                if scheduler.nextApply == 0 {
                    let resume = try cpu.reserve(8)
                    image.imports[resume] = "playipa.nextApply"
                    scheduler.nextApply = resume
                }
                worker.applyFrames.append(.init(count:id,context:context,entry:entry,link:cpu.x[30],
                    queue:queue == 0 ? previous : queue,label:queue == 0 ? label : (queues[queue] ?? label),
                    previous:previous,previousLabel:label))
                try resumeDispatchApply()
                return
            }
            defer { currentQueue = previous; currentQueueLabel = label }
            if let name = queues[queue], queue != 0 {
                currentQueue = queue
                currentQueueLabel = name
            }
            for index in 0..<id { try runBlockHelper(entry,context,index) }
        case "_dispatch_sync","_dispatch_barrier_sync":
            guard queues[id] != nil else { throw Stop("未対応の同期キュー") }
            try requireActiveDispatchPath(id)
            let block = cpu.x[1]
            let entry = try cpu.read(block &+ 16,8)
            guard entry != 0 else { throw Stop("無効な同期ブロック") }
            guard initializationDepth < 32 else { throw Stop("同期キューの深さ上限") }
            let saved = cpu.x, pc = cpu.pc, label = currentQueueLabel, previous = currentQueue
            initializationDepth += 1
            defer {
                cpu.x = saved; cpu.pc = pc
                currentQueue = previous; currentQueueLabel = label
                initializationDepth -= 1
            }
            currentQueue = id
            currentQueueLabel = queues[id] ?? label
            cpu.x[0] = block
            try cpu.execute(entry,call:dispatch)
        case "__ZNSt3__16localeC1Ev","__ZNSt3__16localeC2Ev":
            try cpu.write(id,classicLocale(),8)
        case "__ZNSt3__16localeC1ERKS0_","__ZNSt3__16localeC2ERKS0_":
            try copyClassicLocale(from:cpu.x[1],to:id)
        case "__ZNSt3__16localeD1Ev","__ZNSt3__16localeD2Ev":
            guard try cpu.read(id,8) == classicLocale() else { throw Stop("未対応の C++ ロケール") }
            try cpu.write(id,0,8)
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEPKv":
            try putGuestInteger(id,cpu.x[1],"p")
        case let op where op.hasPrefix("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsE")
                && op.count == "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEi".count
                && "ijlmxy".contains(op.last ?? " "):
            try putGuestInteger(id,cpu.x[1],op.last ?? " ")
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE3putEc":
            try guestOutput(id,byte:cpu.x[1] & 255)
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE5flushEv":
            try guestOutput(id,byte:nil)
        case "std::basic_stringbuf<char>::xsputn":
            try streamPut(id,cpu.x[1],arg)
        case "__ZNKSt3__16locale9use_facetERNS0_2idE":
            cpu.x[0] = try guestLocaleFacet(id,cpu.x[1])
        case "std::ctype<char>::do_widen(char)":
            guard id != 0, id == classicCharFacet else { throw Stop("不正な C++ 文字変換") }
            cpu.x[0] = cpu.x[1] & 255
        case "__ZNKSt3__18ios_base6getlocEv":
            try copyClassicLocale(from:id &+ 48,to:cpu.x[8])
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryC1ERS3_",
             "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryC2ERS3_":
            try streamSentry(id,cpu.x[1],ending:false)
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryD1Ev",
             "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryD2Ev":
            try streamSentry(id,0,ending:true)
        case "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEED2Ev":
            // The base destructor installs the construction vptr pair.
            // The virtual basic_ios subobject is still alive at this point.
            let pair = cpu.x[1]
            let primary = try cpu.read(pair,8), secondary = try cpu.read(pair &+ 8,8)
            guard try cpu.read(primary &- 24,8) == 112,
                  try cpu.read(secondary &- 16,8) == -112 else { throw Stop("未対応の C++ 出力ストリーム破棄") }
            try cpu.write(id,primary,8)
            try cpu.write(id &+ 112,secondary,8)
        case "__ZNSt3__19basic_iosIcNS_11char_traitsIcEEED1Ev",
             "__ZNSt3__19basic_iosIcNS_11char_traitsIcEEED2Ev","__ZNSt3__18ios_baseD2Ev":
            guard try cpu.read(id &+ 48,8) == classicLocale(),
                  try cpu.read(id &+ 72,8) == 0, try cpu.read(id &+ 88,8) == 0,
                  try cpu.read(id &+ 112,8) == 0 else { throw Stop("未対応の C++ ストリーム破棄") }
            try cpu.write(id &+ 40,0,8)
            try cpu.write(id &+ 48,0,8)
        case "__ZNSt3__18ios_base5clearEj":
            let buffer = try cpu.read(id &+ 40,8)
            let state = (cpu.x[1] & 0xffffffff) | (buffer == 0 ? 1 : 0)
            let exceptions = try cpu.read(id &+ 36,4)
            try cpu.write(id &+ 32,state,4)
            if state & exceptions != 0 { throw Stop("ゲストの ios_base::failure") }
        case "__ZNSt3__18ios_base4initEPv":
            try initializeGuestStream(id,cpu.x[1])
        case "_vsnprintf","_snprintf":
            try formatGuestString(id,arg,symbol == "_vsnprintf" ? cpu.x[3] : cpu.x[31],capacity:cpu.x[1])
        case "_asprintf":
            try formatGuestString(id,cpu.x[1],cpu.x[31])
        case "__ZNSt3__112__next_primeEm":
            // libc++ hash-table bucket count, bounded by the guest allocation limit.
            guard (0...524288).contains(id) else { throw Stop("ハッシュ表のサイズ上限") }
            if id == 0 { return }
            var n = max(id,2)
            while true {
                var divisor = 2
                while divisor*divisor <= n && n % divisor != 0 { divisor += 1 }
                if divisor*divisor > n { cpu.x[0] = n; return }
                n += 1
            }
        case "_strdup","_strndup":
            let limit = symbol == "_strdup" ? UInt.max : UInt(bitPattern:cpu.x[1])
            var length = 0
            while UInt(length) < limit {
                guard length < 1<<20, length < cpu.remainingTransfer else { throw Stop("文字列複製上限") }
                if try cpu.read(id &+ length,1) == 0 { break }
                length += 1
            }
            cpu.remainingTransfer -= length
            let address = try cpu.reserve(length+1)
            for i in 0..<length { try cpu.write(address+i,cpu.read(id &+ i,1),1) }
            try cpu.write(address+length,0,1)
            cpu.x[0] = address
        case "_digittoint":
            let c = id & 0xffffffff
            if (48...57).contains(c) { cpu.x[0] = c-48 }
            else if (97...102).contains(c | 32) { cpu.x[0] = (c | 32)-87 }
            else { cpu.x[0] = 0 }
        case "_isalpha","_isalnum","_isupper","_islower","_isdigit","_isxdigit","_isspace","_isblank",
             "_isgraph","_isprint","_iscntrl","_ispunct","_isascii","_toupper","_tolower","___toupper","___tolower":
            // The guest's initial C locale classifies ASCII bytes.
            let c = id & 0xffffffff
            let upper = (65...90).contains(c), lower = (97...122).contains(c), digit = (48...57).contains(c)
            let match:Bool
            switch symbol {
            case "_toupper","___toupper": cpu.x[0] = lower ? c-32 : c; return
            case "_tolower","___tolower": cpu.x[0] = upper ? c+32 : c; return
            case "_isascii": match = c < 128
            case "_isalpha": match = upper || lower
            case "_isalnum": match = upper || lower || digit
            case "_isupper": match = upper
            case "_islower": match = lower
            case "_isdigit": match = digit
            case "_isxdigit": match = digit || (97...102).contains(c | 32)
            case "_isspace": match = (9...13).contains(c) || c == 32
            case "_isblank": match = c == 9 || c == 32
            case "_isgraph": match = (33...126).contains(c)
            case "_isprint": match = (32...126).contains(c)
            case "_iscntrl": match = c < 32 || c == 127
            default: match = (33...126).contains(c) && !upper && !lower && !digit
            }
            cpu.x[0] = match ? 1 : 0
        case "_strtok_r":
            // Maintain the caller's cursor and terminate each token in guest memory.
            let separators = cpu.x[1]
            var cursor = try id != 0 ? id : cpu.read(arg,8)
            guard cursor != 0 else { cpu.x[0] = 0; return }
            var delimiters = Set<Int>()
            for i in 0...1024 {
                let c = try cpu.read(separators &+ i,1)
                if c == 0 { break }
                guard i < 1024 else { throw Stop("区切り文字の上限") }
                delimiters.insert(c)
            }
            var start = 0
            for _ in 0..<min(65536,cpu.remainingTransfer) {
                cpu.remainingTransfer -= 1
                let c = try cpu.read(cursor,1)
                if c == 0 || (start != 0 && delimiters.contains(c)) {
                    if c != 0 { try cpu.write(cursor,0,1) }
                    try cpu.write(arg,c == 0 ? 0 : cursor &+ 1,8)
                    cpu.x[0] = start
                    return
                }
                if start == 0 && !delimiters.contains(c) { start = cursor }
                cursor &+= 1
            }
            throw Stop("文字列の分割上限")
        case "_strstr":
            cpu.x[0] = try guestSubstring(id,cpu.x[1])
        case "_memchr","_strchr","_strrchr":
            let bound = symbol == "_memchr" ? arg : Int.max
            guard bound >= 0 else { throw Stop("文字列範囲不正") }
            let needle = cpu.x[1] & 255
            cpu.x[0] = 0
            for i in 0..<bound {
                guard cpu.remainingTransfer > 0 else { throw Stop("検索上限") }
                cpu.remainingTransfer -= 1
                let byte = try cpu.read(id &+ i,1)
                if byte == needle {
                    cpu.x[0] = id &+ i
                    if symbol != "_strrchr" { break }
                }
                if byte == 0 && symbol != "_memchr" { break }
            }
        case "_strcmp","_strncmp","_memcmp","_strlen","_strnlen":
            let length = symbol == "_strlen" || symbol == "_strnlen"
            let bound = symbol == "_strcmp" || symbol == "_strlen" ? Int.max : (length ? cpu.x[1] : arg)
            guard bound >= 0 else { throw Stop("比較サイズ不正") }
            var index = 0, delta = 0
            while index < bound {
                guard cpu.remainingTransfer > 0 else { throw Stop("文字列比較上限") }
                cpu.remainingTransfer -= 1
                let left = try cpu.read(id &+ index,1)
                if !length {
                    delta = try left - cpu.read(cpu.x[1] &+ index,1)
                    if delta != 0 { break }
                }
                if symbol != "_memcmp" && left == 0 { break }
                index += 1
            }
            cpu.x[0] = length ? index : delta & 0xffffffff
        case "_strncpy","___strncpy_chk":
            guard arg >= 0, arg <= cpu.remainingTransfer,
                  symbol == "_strncpy" || UInt(bitPattern:cpu.x[3]) >= UInt(arg) else {
                throw Stop("ゲスト文字列のコピー上限")
            }
            cpu.remainingTransfer -= arg
            var ended = false
            for offset in 0..<arg {
                let byte = try ended ? 0 : cpu.read(cpu.x[1] &+ offset,1)
                ended = byte == 0
                try cpu.write(id &+ offset,byte,1)
            }
        case "_memset_pattern4","_memset_pattern8","_memset_pattern16":
            guard arg >= 0, arg <= cpu.remainingTransfer else { throw Stop("ゲストメモリ転送上限") }
            if arg == 0 { return }
            let width = symbol.hasSuffix("4") ? 4 : (symbol.hasSuffix("8") ? 8 : 16)
            let pattern = try (0..<width).map { try cpu.read(cpu.x[1] &+ $0,1) }
            cpu.remainingTransfer -= arg
            for i in 0..<arg { try cpu.write(id &+ i,pattern[i % width],1) }
        // Objective-C synthesized struct accessors transfer the whole value
        // in one guest dispatch. No thread switch occurs between bytes.
        case "_objc_copyStruct","_bzero","_memset","_memcpy","_memmove","___memcpy_chk","___memmove_chk","___memset_chk":
            let count = symbol == "_bzero" ? cpu.x[1] : arg
            guard (0...cpu.remainingTransfer).contains(count),
                  !symbol.hasSuffix("_chk") || UInt(bitPattern:cpu.x[3]) >= UInt(count) else {
                throw Stop("ゲストメモリ転送上限")
            }
            cpu.remainingTransfer -= count
            let source = cpu.x[1]
            let fill = symbol == "_bzero" || symbol.contains("memset")
            let byte = symbol == "_bzero" ? 0 : source & 255
            for i in 0..<count {
                let offset = !fill && id > source ? count-i-1 : i
                let value = try fill ? byte : cpu.read(source &+ offset,1)
                try cpu.write(id &+ offset,value,1)
            }
        case "_backtrace":
            // Return only guest return addresses, never the host stack.
            let limit = min(128,max(0,Int(Int32(truncatingIfNeeded:cpu.x[1]))))
            var fp = cpu.x[29], pc = cpu.x[30], count = 0
            while count < limit && pc != 0 {
                try cpu.write(id &+ (8*count),pc,8)
                count += 1
                guard fp >= cpu.low, fp <= cpu.low+cpu.stack.count-16, fp & 15 == 0 else { break }
                pc = try cpu.read(fp+8,8)
                let next = try cpu.read(fp,8)
                guard next > fp else { break }
                fp = next
            }
            cpu.x[0] = count
        case "_modf", "_modff":
            // Darwin arm64 passes the value in d0/s0 and the output pointer in x0.
            let single = symbol == "_modff"
            let value = single ? Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0])))
                : Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            let whole = value.rounded(.towardZero)
            let fraction = whole == value ? (value.sign == .minus ? -0.0 : 0.0) : value - whole
            try cpu.write(id,single ? Int(Float(whole).bitPattern) : Int(truncatingIfNeeded:whole.bitPattern),single ? 4 : 8)
            cpu.fp[0] = single ? Int(Float(fraction).bitPattern) : Int(truncatingIfNeeded:fraction.bitPattern)
            cpu.fpHigh[0] = 0
        case "_pow","_powf":
            if symbol == "_powf" {
                let base = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                let exponent = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[1]))
                cpu.fp[0] = Int(pow(base,exponent).bitPattern)
            } else {
                let base = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                let exponent = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1]))
                cpu.fp[0] = Int(truncatingIfNeeded:pow(base,exponent).bitPattern)
            }
            cpu.fpHigh[0] = 0
        case "___sincos_stret", "_sin", "_cos":
            let angle = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            cpu.fp[0] = Int(truncatingIfNeeded:(symbol == "_cos" ? cos(angle) : sin(angle)).bitPattern)
            cpu.fpHigh[0] = 0
            if symbol == "___sincos_stret" {
                cpu.fp[1] = Int(truncatingIfNeeded:cos(angle).bitPattern)
                cpu.fpHigh[1] = 0
            }
        case "_SecItemCopyMatching","_SecItemAdd","_SecItemUpdate","_SecItemDelete":
            // No keychain is available in this guest. Never inspect the
            // contents of the query, retain a value or contact the host.
            if symbol == "_SecItemCopyMatching" || symbol == "_SecItemAdd", cpu.x[1] != 0 {
                try cpu.write(cpu.x[1],0,8)
            }
            cpu.x[0] = Int(UInt32(bitPattern:-25291)) // errSecNotAvailable
        case "_NSLog","_NSLogv":
            // Resolve guest varargs, but never forward private strings to
            // the host console or interpret the format as a host va_list.
            if logBuffer == nil { logBuffer = try make("NSString") }
            guard let buffer = logBuffer else { throw Stop("ログ用メモリがありません") }
            let saved = cpu.x[3]
            defer { stringValues[buffer] = nil; cpu.x[3] = saved; cpu.x[0] = 0 }
            cpu.x[3] = symbol == "_NSLogv" ? cpu.x[1] : cpu.x[31]
            _ = try foundation("initWithFormat:arguments:",buffer,"NSString",id)
            cpu.frameworkCalls[symbol,default:0] += 1
        case "_os_log_create":
            let logger = try make("OS_os_log")
            attributes[logger] = ["subsystem":id,"category":cpu.x[1],"references":1]
            cpu.x[0] = logger
        case "_os_retain","_os_release":
            guard kind == "OS_os_log", let count = attributes[id]?["references"],
                  (1...Int(Int32.max)).contains(count) else { throw Stop("未対応の OS オブジェクト参照") }
            if symbol == "_os_release" && count == 1 { attributes[id] = nil }
            else { attributes[id]?["references"] = count + (symbol == "_os_retain" ? 1 : -1) }
        case "_os_log_type_enabled","_os_signpost_enabled":
            // Guest diagnostics are not routed into the host OS log.
            cpu.x[0] = 0
        case "__os_log_impl","__os_log_error_impl","__os_log_debug_impl","__os_log_fault_impl": break
        case let s where s.hasPrefix("__ZNSt3__19to_string"):
            let digits:String
            switch s.last {
            case "y","m": digits = String(UInt(bitPattern:id))
            case "x","l": digits = String(id)
            case "i": digits = String(Int32(truncatingIfNeeded:id))
            case "j": digits = String(UInt32(truncatingIfNeeded:id))
            default: throw Stop("未対応の数値変換")
            }
            let target = cpu.x[8]
            for (i,byte) in digits.utf8.enumerated() { try cpu.write(target &+ i,Int(byte),1) }
            try cpu.write(target &+ digits.utf8.count,0,1)
            try cpu.write(target &+ 23,digits.utf8.count,1)
        case "__ZNSt3__1plIcNS_11char_traitsIcEENS_9allocatorIcEEEENS_12basic_stringIT_T0_T1_EEPKS6_RKS9_":
            try cppConcatenate(id,cpu.x[1],cpu.x[8])
        case "__ZNKSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE7compareEPKc":
            try cppString("7compareEPKc")
        case "__ZNKSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE4findEcm":
            try cppString("4findEcm")
        case let s where s.hasPrefix("__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE"):
            try cppString(String(s.dropFirst("__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE".count)))
        case "__tlv_bootstrap":
            guard let descriptors = image.sections["__thread_vars"], id >= descriptors.address,
                  id <= descriptors.address + descriptors.size - 24 else { throw Stop("未対応のスレッド変数") }
            let data = image.sections["__thread_data"], bss = image.sections["__thread_bss"]
            let base = data?.address ?? bss?.address ?? 0
            let size = max(data?.size ?? 0,(bss?.address ?? base)-base + (bss?.size ?? 0))
            let offset = try image.load(id &+ 16)
            guard offset >= 0, offset < size, size <= 1<<20 else { throw Stop("スレッド変数の範囲外") }
            if tls[localThreadID] == nil {
                let storage = try cpu.reserve(size)
                for i in stride(from:0,to:data?.size ?? 0,by:8) {
                    let width = min(8,(data?.size ?? 0)-i)
                    try cpu.write(storage+i,image.load(base+i,width),width)
                }
                tls[localThreadID] = storage
            }
            cpu.x[0] = (tls[localThreadID] ?? 0) + offset
        case "_uname":
            // Five 256-byte utsname fields. Keep hostname and version private.
            // A Windows probe has no iOS device model.
            var machine = "arm64"
            #if os(iOS)
            var system = utsname()
            if Darwin.uname(&system) == 0 {
                machine = withUnsafeBytes(of:system.machine) {
                    String(decoding:$0.prefix(while: { $0 != 0 }),as:UTF8.self)
                }
            }
            #endif
            for (i,field) in ["Darwin","localhost","","",machine].enumerated() {
                let bytes = Array(field.utf8.prefix(255))
                for j in 0..<256 { try cpu.write(id &+ (256*i+j),j < bytes.count ? Int(bytes[j]) : 0,1) }
            }
            cpu.x[0] = 0
        case "_srand": randSeed = id & 0xffffffff
        case "_sranddev": randSeed = Int(UInt32.random(in:0...UInt32.max))
        case "_rand","_rand_r":
            // Park-Miller sequence. Keep libc rand state local to the guest.
            let seed = try symbol == "_rand_r" ? cpu.read(id,4) : randSeed
            let next = (seed == 0 ? 123459876 : seed) * 16807 % 2147483647
            if symbol == "_rand_r" { try cpu.write(id,next,4) }
            else { randSeed = next }
            cpu.x[0] = next
        case "_arc4random_buf","_SecRandomCopyBytes":
            let secure = symbol == "_SecRandomCopyBytes"
            let count = cpu.x[1], output = secure ? arg : id
            if secure && ((id != 0 && image.imports[id] != "_kSecRandomDefault") || (output == 0 && count != 0)) {
                cpu.x[0] = -50
                return
            }
            guard (0...min(65536,cpu.remainingTransfer)).contains(count) else { throw Stop("乱数バッファ上限") }
            cpu.remainingTransfer -= count
            var random = SystemRandomNumberGenerator()
            for i in stride(from:0,to:count,by:8) {
                try cpu.write(output &+ i,Int(truncatingIfNeeded:random.next() as UInt64),min(count-i,8))
            }
            if secure { cpu.x[0] = 0 }
        case "_arc4random": cpu.x[0] = Int(UInt32.random(in:UInt32.min...UInt32.max))
        case "_arc4random_uniform":
            let limit = UInt32(truncatingIfNeeded:id)
            cpu.x[0] = limit > 1 ? Int(UInt32.random(in:0..<limit)) : 0
        case "__ZNSt3__16chrono12system_clock11from_time_tEl":
            cpu.x[0] = id &* 1_000_000
        case "__ZNSt3__16chrono12system_clock9to_time_tERKNS0_10time_pointIS1_NS0_8durationIxNS_5ratioILl1ELl1000000EEEEEEE":
            cpu.x[0] = try cpu.read(id,8) / 1_000_000
        case "__ZNSt3__16chrono12system_clock3nowEv":
            cpu.x[0] = Int(Date().timeIntervalSince1970 * 1_000_000)
        case "__ZNSt3__16chrono12steady_clock3nowEv":
            cpu.x[0] = scheduler.now
        case "_getenv":
            // The guest starts with an empty environment. No host variables are shared.
            cpu.x[0] = 0
        case "_UIAccessibilityPostNotification":
            // No assistive clients run in the guest. A void notification
            // must not announce guest text or move focus on the host.
            return
        case "_UIAccessibilityIsInvertColorsEnabled", "_UIAccessibilityIsReduceMotionEnabled",
             "_UIAccessibilityIsReduceTransparencyEnabled", "_UIAccessibilityIsGrayscaleEnabled",
             "_UIAccessibilityIsDarkerSystemColorsEnabled", "_UIAccessibilityIsBoldTextEnabled",
             "_UIAccessibilityIsVoiceOverRunning", "_UIAccessibilityIsSwitchControlRunning":
            // The virtual screen has no assistive services or color filters.
            cpu.x[0] = 0
        case "_socket":
            // Only URLSession has a route. Never hand out a native descriptor.
            if guestErrno == 0 { guestErrno = try make("errno") }
            try cpu.write(guestErrno,1,4) // EPERM
            cpu.x[0] = 0xffffffff
        case "_getifaddrs":
            guard id != 0 else { cpu.x[0] = -1; return }
            try cpu.write(id,guestInterfaces(),8)
            cpu.x[0] = 0
        case "_freeifaddrs":
            if id != 0 {
                guard interfaceLists.remove(id) != nil else { throw Stop("不正なインターフェイス一覧") }
                try cpu.release(id)
            }
        case "_inet_addr", "_inet_aton":
            let address = try guestIPv4(id)
            if symbol == "_inet_addr" {
                cpu.x[0] = Int(address ?? UInt32.max)
            } else if let address {
                if cpu.x[1] != 0 { try cpu.write(cpu.x[1],Int(address),4) }
                cpu.x[0] = 1
            } else {
                cpu.x[0] = 0
            }
        case "_htonl", "_ntohl": cpu.x[0] = Int(UInt32(truncatingIfNeeded:id).byteSwapped)
        case "_htons", "_ntohs": cpu.x[0] = Int(UInt16(truncatingIfNeeded:id).byteSwapped)
        case _ where symbol.hasPrefix("_nw_path_") || symbol.hasPrefix("_nw_interface_") || symbol.hasPrefix("_SCNetworkReachability"):
            try pathCall(symbol,id,cpu.x[1])
        case "_CC_SHA256","_CC_MD5":
            try guestDigest(symbol == "_CC_MD5" ? .md5 : .sha256,input:id,count:cpu.x[1] & 0xffffffff,output:arg)
        case "_NXGetLocalArchInfo": cpu.x[0] = try arm64ArchInfo()
        case "_NXGetArchInfoFromName":
            cpu.x[0] = try id != 0 && runtimeName(id) == "arm64" ? arm64ArchInfo() : 0
        case "_NXGetArchInfoFromCpuType":
            let subtype = cpu.x[1] & 0xffffffff
            cpu.x[0] = try id & 0xffffffff == 0x0100000c && (subtype == 0 || subtype == 0xffffffff) ? arm64ArchInfo() : 0
        case "_NXFreeArchInfo":
            guard id == 0 || id == localArchInfo else { throw Stop("不明なアーキテクチャ情報") }
        case "_uuid_generate","_uuid_generate_random":
            var bytes = UUID().uuid
            try withUnsafeBytes(of:&bytes) { buffer in
                for (i,b) in buffer.enumerated() { try cpu.write(id &+ i,Int(b),1) }
            }
        case "_getpid": cpu.x[0] = 1 // One process within this guest.
        case "_AudioFormatGetPropertyInfo": try guestAudioFormat(infoOnly:true)
        case "_AudioFormatGetProperty": try guestAudioFormat(infoOnly:false)
        case "_VTIsHardwareDecodeSupported":
            cpu.x[0] = Self.hardwareDecodeAvailable(UInt32(truncatingIfNeeded:id)) ? 1 : 0
        case "_getsectiondata":
            func sectionName(_ pointer:Int) throws -> String? {
                guard pointer != 0 else { return nil }
                var bytes = [UInt8]()
                for i in 0..<16 {
                    let b = try cpu.read(pointer &+ i,1)
                    if b == 0 { return String(bytes:bytes,encoding:.utf8) }
                    bytes.append(UInt8(b))
                }
                return String(bytes:bytes,encoding:.utf8)
            }
            let sizeOut = cpu.x[3]
            guard let segment = try sectionName(cpu.x[1]), let name = try sectionName(arg),
                  let section = image.mappedSection(header:id,segment:segment,name:name) else {
                cpu.x[0] = 0
                return
            }
            if sizeOut != 0 { try cpu.write(sizeOut,section.size,8) }
            cpu.x[0] = section.address
        case "__dyld_image_count":
            cpu.x[0] = 1 + image.modules.count
        case "__dyld_get_image_name","__dyld_get_image_header","__dyld_get_image_vmaddr_slide":
            // The main executable uses its preferred address. Each guest
            // framework starts at zero before its fixed slide is applied.
            let index = id & 0xffffffff
            guard index <= image.modules.count else { cpu.x[0] = 0; return }
            let base = index == 0 ? image.base : image.modules.keys.sorted()[index-1]
            if symbol == "__dyld_get_image_name" { cpu.x[0] = try guestImagePath(base) }
            else if symbol == "__dyld_get_image_header" { cpu.x[0] = base }
            else { cpu.x[0] = index == 0 ? 0 : base }
        case "_dladdr":
            // Only images mapped by the interpreter have a guest address.
            // Nearest-symbol information is unavailable for stripped images.
            let out = cpu.x[1]
            guard out != 0, let offset = try? image.offset(id) else { cpu.x[0] = 0; return }
            let base:Int
            if offset < image.bytes.count { base = image.base }
            else if let lib = image.modules.first(where:{ id >= $0.key && id-$0.key < 0x10000000 }) {
                base = lib.key
            } else { cpu.x[0] = 0; return }
            let name = try guestImagePath(base)
            guard name != 0 else { cpu.x[0] = 0; return }
            try cpu.write(out,name,8)
            try cpu.write(out &+ 8,base,8)
            try cpu.write(out &+ 16,0,8)
            try cpu.write(out &+ 24,0,8)
            cpu.x[0] = 1
        case "_CFDataCreateCopy","_CFDataCreateMutableCopy",
             "_CFDataCreateMutable","_CFDataAppendBytes","_CFDataGetBytePtr","_CFDataGetMutableBytePtr",
             "_CFDataGetLength","_CFDataSetLength","_CFDataIncreaseLength","_CFDataGetBytes",
             "_dlopen","_dlsym","_dlclose","_CFDataCreate","_CFDataCreateWithBytesNoCopy",
             "_CFPropertyListCreateWithData","_CFPropertyListCreateFromXMLData",
             "_CFGetTypeID","_CFStringGetTypeID","_CFDictionaryGetTypeID","_CFDataGetTypeID":
            try virtualCore(symbol)
        case "_abort": throw Stop("ゲストが abort() を呼び出しました")
        case "_strerror_r":
            try guestErrorString(Int(Int32(truncatingIfNeeded:id)),cpu.x[1],arg)
        case "_fileno":
            switch image.imports[id] {
            case "___stdinp": cpu.x[0] = 0
            case "___stdoutp": cpu.x[0] = 1
            case "___stderrp": cpu.x[0] = 2
            default: throw Stop("未対応の C ファイルストリーム")
            }
        case "_isatty","_fsync","_fsync$NOCANCEL":
            // The guest has neither a terminal nor disk-backed descriptors.
            let fd = id & 0xffffffff
            let valid = fd <= 2 || descriptors[fd] != nil
            if guestErrno == 0 { guestErrno = try make("errno") }
            try cpu.write(guestErrno,valid ? (symbol == "_isatty" ? 25 : 22) : 9,4)
            cpu.x[0] = symbol == "_isatty" ? 0 : 0xffffffff
        case "_fputs","_fflush":
            // The two guest FILE streams have the same discard-only behavior
            // as writes to fd 1 and 2. Never pass guest FILE* values to libc.
            let stream = symbol == "_fputs" ? cpu.x[1] : id
            let name = image.imports[stream]
            guard name == "___stderrp" || name == "___stdoutp" || (stream == 0 && symbol == "_fflush") else {
                throw Stop("未対応の C ファイルストリーム")
            }
            if symbol == "_fputs" {
                var n = 0
                while true {
                    guard n <= 1048576, cpu.remainingTransfer > 0 else { throw Stop("ゲスト出力上限") }
                    cpu.remainingTransfer -= 1
                    if try cpu.read(id &+ n,1) == 0 { break }
                    n += 1
                }
            }
            cpu.x[0] = 0
        case "_open_dprotected_np":
            // The virtual filesystem has no protected storage. Never downgrade
            // the request to an ordinary file or open a path on the host.
            if guestErrno == 0 { guestErrno = try make("errno") }
            try cpu.write(guestErrno,45,4) // Darwin ENOTSUP
            cpu.x[0] = 0xffffffff
        case "_open$NOCANCEL","_read$NOCANCEL","_write$NOCANCEL","_close$NOCANCEL":
            // All syscalls run synchronously in the interpreter.
            try descriptorCall(String(symbol.dropLast(9)),path:symbol == "_open$NOCANCEL" ? runtimeName(id) : nil)
        case "_open","_read","_write","_close","_fstat","_fstat$INODE64":
            try descriptorCall(symbol,path:symbol == "_open" ? runtimeName(id) : nil)
        case "_getxattr","_setxattr","_removexattr","_mkdir","_stat","_stat$INODE64","_lstat","_lstat$INODE64":
            try descriptorCall(symbol,path:id == 0 ? nil : runtimeName(id))
        case "_access":
            // Resolve only the in-memory filesystem shared with guest NSFileManager.
            let mode = cpu.x[1] & 0xffffffff
            let path = try runtimeName(id)
            let directory = collection.directories.contains(path)
            let file = collection.files[path] != nil || sql.contains(path)
            let error:Int
            if mode > 7 { error = 22 }
            else if !directory && !file { error = 2 }
            else if !directory && mode & 1 != 0 { error = 13 }
            else { error = 0 }
            if error != 0 {
                if guestErrno == 0 { guestErrno = try make("errno") }
                try cpu.write(guestErrno,error,4)
            }
            cpu.x[0] = error == 0 ? 0 : 0xffffffff
        case "___error", "_sysctl", "_sysctlbyname":
            // Keep system queries inside the interpreter. No host sysctl access.
            if guestErrno == 0 { guestErrno = try make("errno") }
            if symbol == "___error" { cpu.x[0] = guestErrno }
            else { try readGuestSystemInfo(byName:symbol == "_sysctlbyname") }
        case "_clock_gettime_nsec_np","_clock_gettime":
            let clock = id & 0xffffffff
            let ns:Int
            #if canImport(Darwin)
            let clocks:[Int:clockid_t] = [0:CLOCK_REALTIME, 4:CLOCK_MONOTONIC_RAW, 5:CLOCK_MONOTONIC_RAW_APPROX,
                                         6:CLOCK_MONOTONIC, 8:CLOCK_UPTIME_RAW, 9:CLOCK_UPTIME_RAW_APPROX]
            guard let selected = clocks[clock] else { throw Stop("未対応のクロック種別") }
            ns = Int(clamping:clock_gettime_nsec_np(selected))
            #else
            switch clock {
            case 0: ns = Int(Date().timeIntervalSince1970 * 1_000_000_000)
            case 4,5,6,8,9: ns = scheduler.now
            default: throw Stop("未対応のクロック種別")
            }
            #endif
            if symbol == "_clock_gettime" {
                try cpu.write(cpu.x[1],ns / 1_000_000_000,8)
                try cpu.write(cpu.x[1] &+ 8,ns % 1_000_000_000,8)
                cpu.x[0] = 0
            } else { cpu.x[0] = ns }
        case "_time":
            let seconds = Int(Date().timeIntervalSince1970.rounded(.down))
            if id != 0 { try cpu.write(id,seconds,8) }
            cpu.x[0] = seconds
        case "_localtime_r","_gmtime_r":
            try guestBrokenDownTime(id,cpu.x[1],zone:symbol == "_localtime_r" ? .current : .gmt)
        case "_gettimeofday":
            let now = Date()
            if id != 0 {
                let microseconds = Int(now.timeIntervalSince1970 * 1_000_000)
                try cpu.write(id,microseconds / 1_000_000,8)
                try cpu.write(id &+ 8,microseconds % 1_000_000,4)
            }
            if cpu.x[1] != 0 {
                let zone = TimeZone.current
                let daylight = zone.isDaylightSavingTime(for:now)
                let minutesWest = -zone.secondsFromGMT(for:now) / 60 + (daylight ? 60 : 0)
                try cpu.write(cpu.x[1],minutesWest,4)
                try cpu.write(cpu.x[1] &+ 4,daylight ? 1 : 0,4)
            }
            cpu.x[0] = 0
        case "_CMTimeMake","_CMTimeMakeWithEpoch":
            let scale = Int(Int32(truncatingIfNeeded:cpu.x[1]))
            let epoch = symbol == "_CMTimeMakeWithEpoch" ? arg : 0
            let out = cpu.x[8]
            try cpu.write(out,scale > 0 ? id : 0,8)
            try cpu.write(out &+ 8,max(scale,0),4)
            try cpu.write(out &+ 12,scale > 0 ? 1 : 0,4)
            try cpu.write(out &+ 16,scale > 0 ? epoch : 0,8)
        case "_ldexpf", "_scalbnf", "_ldexp", "_scalbn":
            // AAPCS64 passes the floating operand in v0 and the signed
            // exponent independently in w0. Scale once, including subnormals.
            let power = Int(Int32(truncatingIfNeeded:id))
            if symbol.hasSuffix("f") {
                let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                cpu.fp[0] = Int(Float(sign:.plus,exponent:power,significand:value).bitPattern)
            } else {
                let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                cpu.fp[0] = Int(truncatingIfNeeded:Double(sign:.plus,exponent:power,significand:value).bitPattern)
            }
            cpu.fpHigh[0] = 0
        case "___sincosf_stret","_sinf","_cosf":
            let angle = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            cpu.fp[0] = Int((symbol == "_cosf" ? cos(angle) : sin(angle)).bitPattern)
            if symbol == "___sincosf_stret" { cpu.fp[1] = Int(cos(angle).bitPattern) }
        case "_CFAbsoluteTimeGetCurrent":
            cpu.fp[0] = Int(truncatingIfNeeded:Date().timeIntervalSinceReferenceDate.bitPattern)
        case "_CACurrentMediaTime":
            cpu.fp[0] = Int(truncatingIfNeeded:ProcessInfo.processInfo.systemUptime.bitPattern)
        case "_mach_absolute_time","_mach_continuous_time","_mach_approximate_time","_mach_continuous_approximate_time":
            cpu.x[0] = scheduler.now
        case "_vm_region_64","_mach_vm_region": try guestRegion()
        case "_mach_task_self": cpu.x[0] = guestTask.name
        case "_mach_thread_self": cpu.x[0] = guestTask.threadPort(threadID,retaining:true)
        case "_mach_port_allocate","_mach_port_insert_right","_mach_port_deallocate",
             "_mach_port_mod_refs","_mach_port_destroy","_mach_port_type":
            try guestTask.portCall(symbol,cpu)
        case "_task_get_exception_ports": try guestTask.query(cpu)
        case "_mach_timebase_info":
            try cpu.write(id,1,4)
            try cpu.write(id &+ 4,1,4)
            cpu.x[0] = 0
        case "_objc_autoreleasePoolPush": cpu.x[0] = 1
        case "_objc_retainBlock","__Block_copy":
            if blockCounts[id] != nil || (id >= cpu.low && id < cpu.low + cpu.stack.count) {
                cpu.x[0] = try copyGuestBlock(id).1
            }
        case "__Block_object_assign":
            try assignBlockField(id,source:cpu.x[1],flags:arg)
        case "__Block_object_dispose":
            try disposeBlockField(id,flags:cpu.x[1])
        case "__Block_release": try releaseCopiedBlock(id)
        case "_objc_retainAutorelease", "_objc_autorelease", "_objc_autoreleasePoolPop", "_objc_release", "_objc_retain", "_objc_retainAutoreleasedReturnValue",
             "_objc_claimAutoreleasedReturnValue", "_objc_unsafeClaimAutoreleasedReturnValue", "_objc_autoreleaseReturnValue",
             "_objc_retainAutoreleaseReturnValue": break
        case "_objc_opt_class": cpu.x[0] = classIDs[kind] ?? id
        case "_objc_allocWithZone", "_objc_alloc","_objc_alloc_init", "_objc_opt_new":
            try allocateGuest(kind,initialize:symbol == "_objc_alloc_init" || symbol == "_objc_opt_new")
        case "_NSProtocolFromString","_objc_getProtocol":
            try indexGuestProtocols()
            let name = try symbol == "_objc_getProtocol" ? runtimeName(id) : text(id)
            let parts = name.split(separator:".")
            let swiftName = "_TtP" + parts.map { String($0.utf8.count) + $0 }.joined() + "_"
            cpu.x[0] = protocolIDs[name] ?? (parts.count == 2 ? protocolIDs[swiftName] : nil) ?? 0
        case "_protocol_copyMethodDescriptionList":
            cpu.x[0] = try copyProtocolMethods(id,required:cpu.x[1] & 255 != 0,instance:arg & 255 != 0,count:cpu.x[3])
        case "_protocol_getMethodDescription":
            let key = try selectorName(cpu.x[1])
            let match = try protocolDescription(id,key:key,required:arg & 255 != 0,instance:cpu.x[3] & 255 != 0)
            cpu.x[0] = match?.selector ?? 0
            cpu.x[1] = match?.types ?? 0
        case "_protocol_getName": cpu.x[0] = try image.load(id &+ 8)
        case "_NSStringFromProtocol":
            let name = try make("NSString")
            stringValues[name] = try image.cString(image.load(id &+ 8))
            cpu.x[0] = name
        case "_class_conformsToProtocol": cpu.x[0] = try conforms(id,to:cpu.x[1]) ? 1 : 0
        case "_NSClassFromString":
            let name = try text(id)
            let parts = name.split(separator:".")
            let swiftName = "_TtC" + parts.map { String($0.utf8.count) + $0 }.joined()
            cpu.x[0] = classIDs[name] ?? (parts.count == 2 ? classIDs[swiftName] : nil) ?? 0
        case "_objc_getClass", "_objc_lookUpClass":
            cpu.x[0] = try classIDs[runtimeName(id)] ?? 0
        case "_class_getName":
            let cls = metaOwners[id] ?? id
            guard classes[cls] != nil else { throw Stop("未対応のクラス名取得") }
            cpu.x[0] = try image.load(ro(cls) &+ 24)
        case "_NSStringFromClass":
            if id != 0 {
                let name = try make("NSString")
                stringValues[name] = kind
                cpu.x[0] = name
            }
        case "_UIApplicationMain", "_$s5UIKit17UIApplicationMainys5Int32VAD_SpySpys4Int8VGGSgSSSgAJtF":
            let name = try symbol == "_UIApplicationMain" ? text(cpu.x[3]) : swiftString(cpu.x[4],cpu.x[5])
            guard let item = classes.first(where: { $0.value == name }) else { throw Stop("未対応の UIApplicationDelegate \(name)") }
            delegate = item.key
            appMain = true
            cpu.x[30] = 0
        default:
            if try swiftCall(symbol) { return }
            if symbol.hasPrefix("_objc_retain_x"),
               let r = Int(symbol.dropFirst("_objc_retain_x".count)), (0..<31).contains(r) {
                cpu.x[0] = cpu.x[r]
                return
            }
            if symbol.hasPrefix("_objc_release_x") { return }
            for prefix in ["_swift_release_x","_swift_retain_x"] where symbol.hasPrefix(prefix) {
                if let r = Int(symbol.dropFirst(prefix.count)), (0..<31).contains(r) {
                    ui.updateNativeCount(cpu.x[r],by:prefix == "_swift_retain_x" ? 1 : -1)
                    return
                }
            }
            guard symbol == "_objc_msgSend" || symbol.hasPrefix("_objc_msgSend$") else { throw Stop("未対応の外部関数 \(symbol)") }
            if id == 0 {
                // arm64 objc_msgSend returns zero in every result register for nil.
                // A missing image must not return stale d0/d1 as its CGSize.
                cpu.x[1] = 0
                for i in 0..<4 {
                    cpu.fp[i] = 0
                    cpu.fpHigh[i] = 0
                }
                return
            }
            let selector = try symbol == "_objc_msgSend" ? selectorName(cpu.x[1]) : String(symbol.dropFirst(14))
            if selector == "copy" || selector == "copyWithZone:" {
                if image.imports[id] == "__NSConcreteGlobalBlock" { return }
                if kind == "?", let isa = try? cpu.read(id,8),
                   let name = image.imports[isa], name.hasPrefix("__NSConcrete"), name.hasSuffix("Block") {
                    if blockCounts[id] != nil || (id >= cpu.low && id < cpu.low + cpu.stack.count) {
                        cpu.x[0] = try copyGuestBlock(id).1
                    }
                    return
                }
            }
            // App delegates and coordinators often implement navigation
            // accessors even when the receiver is not a UIKit controller.
            if selector == "window" || selector == "view" || selector == "setWindow:" ||
               selector == "rootViewController" || selector == "setRootViewController:" ||
               GuestNavigation.routedSelectors.contains(selector),
               classes[id] == nil, let cls = classIDs[kind],
               let entry = try inheritedMethod(cls,selector,isClass:false) {
                cpu.continuation = entry
                return
            }
            if try foundation(selector,id,kind,arg) { return }
            if let owner = attributes[id]?["owner"], attributes[owner]?["layer"] == id,
               ["setHidden:","isHidden","frame","bounds","setFrame:"].contains(selector) {
                if let cls = classIDs[kind], let entry = try inheritedMethod(cls,selector,isClass:false) {
                    cpu.continuation = entry
                    return
                }
                if try foundation(selector,id,"CALayer",arg) { return }
            }
            if try routeNavigation(id,selector,arg) { return }
            switch selector {
            case "methodForSelector:", "instanceMethodForSelector:":
                // Expose only a guest implementation backed by executable guest text.
                let saved = cpu.x[1]
                defer { cpu.x[1] = saved }
                let name = try selectorName(arg)
                let isClass = classes[id] != nil
                guard selector == "methodForSelector:" || isClass,
                      let cls = isClass ? id : classIDs[kind],
                      let entry = try inheritedMethod(cls,name,isClass:isClass && selector == "methodForSelector:"),
                      entry & 3 == 0, image.containsInstruction(entry) else {
                    throw Stop("未対応のゲスト実装参照 " + kind + "." + name)
                }
                cpu.x[0] = entry
            case "conformsToProtocol:": cpu.x[0] = try conforms(id,to:arg) ? 1 : 0
            case "instancesRespondToSelector:": cpu.x[0] = try responds(id,arg,instance:true) ? 1 : 0
            case "respondsToSelector:": cpu.x[0] = try responds(id,arg) ? 1 : 0
            case "isMemberOfClass:":
                // Test the immediate class (the metaclass for a class object).
                // Imported class references may use separate relocation slots.
                if arg == 0 || id == 0 { cpu.x[0] = 0 }
                else if classes[id] != nil || metaOwners[id] != nil { cpu.x[0] = try image.load(id) == arg ? 1 : 0 }
                else if image.imports[id]?.hasPrefix("_OBJC_CLASS_$_") == true { cpu.x[0] = 0 }
                else if let cls = classIDs[kind] { cpu.x[0] = cls == arg ? 1 : 0 }
                else { cpu.x[0] = image.imports[arg] == "_OBJC_CLASS_$_"+kind ? 1 : 0 }
            case "isKindOfClass:", "isSubclassOfClass:": cpu.x[0] = try matches(id,arg) ? 1 : 0
            case "performSelector:onThread:withObject:waitUntilDone:":
                try performOnThread(id,selector:arg,thread:cpu.x[3],object:cpu.x[4],wait:cpu.x[5] & 1 != 0)
            case "performSelector:", "performSelector:withObject:", "performSelector:withObject:withObject:":
                let target = try selectorName(arg)
                guard !target.hasPrefix("performSelector:") else { throw Stop("セレクタの再帰") }
                cpu.x[1] = arg
                cpu.x[2] = selector == "performSelector:" ? 0 : cpu.x[3]
                cpu.x[3] = selector == "performSelector:withObject:withObject:" ? cpu.x[4] : 0
                try dispatch("_objc_msgSend")
            case "superclass":
                if let cls = classIDs[kind] { cpu.x[0] = try image.load(cls+8) }
                else if kind == "NSObject" { cpu.x[0] = 0 }
                else { throw Stop("未対応の親クラス " + kind) }
            case "class": cpu.x[0] = classIDs[kind] ?? id
            case "retain", "release", "autorelease": break
            case "alloc","allocWithZone:","new": try allocateGuest(kind,initialize:selector == "new",zone:selector == "allocWithZone:" ? arg : 0)
            case "init":
                if let cls = classIDs[kind] { cpu.continuation = try defaultInitializer(cls) }
            case "initWithWindowScene:":
                guard type(arg) == "UIWindowScene" else { throw Stop("UIWindowScene が必要です") }
                attributes[id,default:[:]]["windowScene"] = arg
                viewFrames[id] = [0,0,390,844]
            case "endEditing:":
                if try !textInputCall(selector,id,kind,arg) { cpu.x[0] = 0 }
            case "setHidden:": try setGuestHidden(id,arg)
            case "isHidden": cpu.x[0] = attributes[id]?["setHidden:"] ?? 0
            case "rootViewController": cpu.x[0] = attributes[id]?["setRootViewController:"] ?? 0
            case "windowScene": cpu.x[0] = attributes[id]?["windowScene"] ?? 0
            case "mainScreen":
                if collection.screen == 0 { collection.screen = try make("UIScreen") }
                cpu.x[0] = collection.screen
            case "center","setCenter:":
                if let cls = classIDs[kind], let entry = try inheritedMethod(cls,selector,isClass:false) {
                    cpu.continuation = entry
                } else { try viewCenter(id,kind:kind,setting:selector == "setCenter:") }
            case "bounds", "frame":
                // A guest layout node may own a backing layer but no view
                // frame of its own. Its getter determines the drawing extent.
                if let cls = classIDs[kind], let entry = try inheritedMethod(cls,selector,isClass:false) {
                    cpu.continuation = entry
                } else { readViewFrame(id,bounds:selector == "bounds") }
            case "initWithFrame:", "setFrame:":
                var base = kind
                if let cls = classIDs[kind] {
                    if let entry = try inheritedMethod(cls,selector,isClass:false) {
                        cpu.continuation = entry
                        return
                    }
                    var parent = cls
                    for _ in 0..<64 {
                        guard classes[parent] != nil else { break }
                        parent = try image.load(parent &+ 8)
                    }
                    base = type(parent)
                }
                try storeViewFrame(id,kind:base)
                if let controller = attributes[id]?["setRootViewController:"] { try fitRootView(controller) }
            case "view":
                if try inheritsSuffix(kind,"GestureRecognizer") { cpu.x[0] = attributes[id]?["gestureView"] ?? 0 }
                else if try inheritsSuffix(kind,"Controller") { cpu.x[0] = try loadControllerView(id) }
                else {
                    if attributes[id]?["view"] == nil { attributes[id,default:[:]]["view"] = try make("UIView") }
                    cpu.x[0] = attributes[id]?["view"] ?? 0
                }
            case "buttonWithType:": cpu.x[0] = try make("UIButton")
            case "setTitle:forState:":
                if cpu.x[3] == 0 {
                    if attributes[id]?["hasTitleStates"] == 1 {
                        let plain = try arg == 0 ? "" : text(arg)
                        attributes[id]?["plainTitle"] = try modelText(plain)
                        if attributes[id]?["displayedTitle"] ?? 0 != 0 { break }
                    }
                    labels[id,default:GuestLabel()].text = try arg == 0 ? "" : text(arg)
                    labels[id]?.button = id
                    labels[id]?.alignment = buttonTextAlignment(id)
                    labels[id]?.color = "whiteColor"
                }
            case "setTitleColor:forState:":
                let state = cpu.x[3]
                guard state & ~0xf == 0 else { throw Stop("未対応のボタン状態") }
                attributes[id,default:[:]]["titleColor"+String(state)] = arg == 0 ? nil : arg
            case "currentTitleColor","titleColorForState:":
                let state = selector == "currentTitleColor" ? (attributes[id]?["controlState"] ?? 0) : arg
                cpu.x[0] = attributes[id]?["titleColor"+String(state)] ?? attributes[id]?["titleColor0"] ?? 0
            case "removeTarget:action:forControlEvents:":
                if cpu.x[4] & 64 != 0, let action = actions[id], arg == 0 || arg == action.target {
                    let requested = try cpu.x[3] == 0 ? nil : selectorName(cpu.x[3])
                    if requested == nil || requested == action.selector { actions[id] = nil }
                }
                cpu.x[0] = 0
            case "addTarget:action:forControlEvents:":
                if cpu.x[4] & 64 != 0 { actions[id] = (arg,try selectorName(cpu.x[3])) }
            case "setText:": labels[id,default:GuestLabel()].text = try text(arg)
            case "setTextColor:": labels[id,default:GuestLabel()].color = try displayColor(arg)
            case "setTextAlignment:": labels[id,default:GuestLabel()].alignment = arg
            case "setBackgroundColor:":
                if let cls = classIDs[kind], let entry = try inheritedMethod(cls,selector,isClass:false) {
                    cpu.continuation = entry
                } else { attributes[id,default:[:]][selector] = arg }
            case "setRootViewController:":
                if let old = attributes[id]?[selector], attributes[old]?["rootWindow"] == id {
                    attributes[old]?["rootWindow"] = nil
                }
                attributes[id,default:[:]][selector] = arg == 0 ? nil : arg
                if arg != 0 {
                    attributes[arg,default:[:]]["rootWindow"] = id
                    try fitRootView(arg)
                }
            case "setWindow:":
                attributes[id,default:[:]][selector] = arg
            case "window": cpu.x[0] = try windowForView(id)
            case "insertSubview:atIndex:","insertSubview:belowSubview:","insertSubview:aboveSubview:",
                 "bringSubviewToFront:","sendSubviewToBack:","exchangeSubviewAtIndex:withSubviewAtIndex:":
                try reorderView(selector,parent:id,child:arg,relative:cpu.x[3])
            case "addInteraction:", "removeInteraction:":
                guard type(arg) == "UILargeContentViewerInteraction", objects[arg] != nil, arg != id else {
                    throw Stop("未対応の UIInteraction " + type(arg))
                }
                let previous = attributes[arg]?["interactionView"]
                let adding = selector == "addInteraction:"
                if adding {
                    guard previous != id else { return }
                    guard (interactions[id]?.count ?? 0) < 256 else { throw Stop("UIInteraction の登録上限") }
                } else if previous != id { return }
                if let previous { interactions[previous]?.removeAll { $0 == arg } }
                attributes[arg,default:[:]]["interactionView"] = adding ? id : nil
                if adding { interactions[id,default:[]].append(arg) }
            case "interactions":
                let items = interactions[id] ?? []
                guard collection.entries + items.count <= cpu.objectLimit*8 else { throw Stop("UIInteraction 一覧の上限") }
                let array = try make("NSArray")
                collection.arrays[array] = items
                collection.entries += items.count
                cpu.x[0] = array
            case "addGestureRecognizer:", "removeGestureRecognizer:":
                try setGesture(arg,on:id,adding:selector == "addGestureRecognizer:")
            case "gestureRecognizers":
                let items = gestures[id] ?? []
                guard !items.isEmpty else { cpu.x[0] = 0; return }
                guard collection.entries + items.count <= cpu.objectLimit*8 else { throw Stop("ジェスチャー一覧の上限") }
                let array = try make("NSArray")
                collection.arrays[array] = items
                collection.entries += items.count
                cpu.x[0] = array
            case "subviews":
                let result = try make("NSArray")
                collection.arrays[result] = children[id] ?? []
                cpu.x[0] = result
            case "addSubview:":
                // A wrapper may be initialized before its content controller
                // has a view. Keep the wrapper empty until a real child arrives.
                if arg != 0 { try attachView(arg,to:id) }
            case "removeFromSuperview": detachView(id)
            case "superview": cpu.x[0] = attributes[id]?["superview"] ?? 0
            case "makeKeyAndVisible", "makeKeyWindow": try showGuestWindow(id,makeKey:true)
            default:
                let isClass = classes[id] != nil || image.imports[id]?.hasPrefix("_OBJC_CLASS_$_") == true
                if let imp = try externalCategory(kind,selector,isClass:isClass) {
                    cpu.continuation = imp
                    return
                }
                // Guest class methods are stored on the metaclass. Tail-call
                // their implementation with the caller's arguments and return PC.
                if let cls = classIDs[kind] {
                    var implementation = try inheritedMethod(cls,selector,isClass:isClass)
                    if implementation == nil, selector == "copy" || selector == "mutableCopy" {
                        let zoned = selector + "WithZone:"
                        implementation = try inheritedMethod(cls,zoned,isClass:isClass)
                        if implementation != nil {
                            cpu.x[1] = try registerSelector(zoned)
                            cpu.x[2] = 0
                        }
                    }
                    if let implementation {
                        if !isClass, observation.entries[id] != nil, selector.hasPrefix("set"),
                           try observedSetter(id,selector,implementation,arg) { return }
                        cpu.continuation = implementation
                        return
                    }
                }
                if let cls = classIDs[kind] {
                    var parent = try image.load(cls+8)
                    for _ in 0..<64 {
                        guard classes[parent] != nil else { break }
                        parent = try image.load(parent+8)
                    }
                    if parent != 0, try foundation(selector,id,type(parent),arg) { return }
                    if let base = Self.externalParents[type(parent)], try inheritedUIKit(selector,id,base,arg) { return }
                } else if let base = Self.externalParents[kind], try inheritedUIKit(selector,id,base,arg) { return }
                if !isClass, selector == "valueForKey:", classIDs[kind] != nil {
                    cpu.x[0] = try objectProperty(id,key:text(arg))
                    return
                }
                if !isClass, let cls = classIDs[kind], let imp = try resolveInstance(cls,selector) {
                    cpu.continuation = imp
                    return
                }
                if !isClass, let cls = classIDs[kind], try forwardGuestMessage(id,cls,selector,symbol) { return }
                if kind == "UIColor" && selector.hasSuffix("Color") {
                    cpu.x[0] = try make(selector)
                    namedColors.insert(cpu.x[0])
                }
                else { throw Stop("未対応のメソッド [\(kind) \(selector)]") }
            }
        }
    }

    // A reference to an imported NSString * const uses two loads. The GOT
    // holds the address of the global variable, whose value is the object.
    func bindLaunchConstants(role:Int,bundleKeys:[String:String]) throws {
        func storage(_ id:Int) throws -> Int {
            let slot = try cpu.reserve(8)
            try cpu.write(slot,id,8)
            return slot
        }
        var constants = [String:Int]()
        let geometry = ["_CGPointZero":16,"_CGSizeZero":16,"_CGRectZero":32,"_CGRectNull":32,"_CGRectInfinite":32,"_UIEdgeInsetsZero":32,
                        "_NSDirectionalEdgeInsetsZero":32,"_CGAffineTransformIdentity":48]
        for (site,symbol) in image.imports {
            if symbol == "_CATransform3DIdentity", constants[symbol] == nil {
                let address = try cpu.reserve(128)
                try storeTransform3DIdentity(at:address)
                constants[symbol] = address
            }
            // Imported structs point directly at their components. Without
            // backing storage the guest would interpret GOT entries as doubles.
            if let size = geometry[symbol], constants[symbol] == nil {
                let address = try cpu.reserve(size)
                if symbol == "_CGRectNull" || symbol == "_CGRectInfinite" {
                    let r = symbol == "_CGRectNull" ? CGRect.null : CGRect.infinite
                    for (i,n) in [r.origin.x,r.origin.y,r.size.width,r.size.height].enumerated() {
                        try cpu.write(address+8*i,Int(truncatingIfNeeded:Double(n).bitPattern),8)
                    }
                }
                if symbol == "_CGAffineTransformIdentity" {
                    try cpu.write(address,Int(1.0.bitPattern),8)
                    try cpu.write(address+24,Int(1.0.bitPattern),8)
                }
                constants[symbol] = address
            }
            if (symbol == "_UIScrollViewDecelerationRateFast" || symbol == "_UIScrollViewDecelerationRateNormal"),
               constants[symbol] == nil {
                let rate = symbol.hasSuffix("Fast") ? 0.99 : 0.998
                constants[symbol] = try storage(Int(rate.bitPattern))
            }
            if symbol == "_UIWindowSceneSessionRoleApplication", constants[symbol] == nil {
                constants[symbol] = try storage(role)
            }
            if (symbol == "_UIApplicationBackgroundFetchIntervalMinimum" ||
                symbol == "_UIApplicationBackgroundFetchIntervalNever"), constants[symbol] == nil {
                let value = symbol.hasSuffix("Never") ? Double.greatestFiniteMagnitude : 0.0
                let address = try cpu.reserve(8)
                try cpu.write(address,Int(truncatingIfNeeded:value.bitPattern),8)
                constants[symbol] = address
            }
            if let key = bundleKeys[symbol], constants[symbol] == nil {
                let id = try make("NSString")
                stringValues[id] = key
                constants[symbol] = try storage(id)
            }
            if let id = constants[symbol] { image.relocated[site] = id }
        }
    }

    func run(storyboard: Storyboard?, sceneDelegate: String?) throws -> Frame {
        defer { launchUI = GuestLaunchPresentation() }
        do { return try launch(storyboard:storyboard,sceneDelegate:sceneDelegate) }
        catch let error as Stop {
            if let frame = stoppedLaunchFrame(error) { return frame }
            throw error
        }
    }

    private func launch(storyboard: Storyboard?, sceneDelegate: String?) throws -> Frame {
        if let list = image.sections["__objc_classlist"] {
            guard list.size <= 8*131072, list.size % 8 == 0 else { throw Stop("クラス数超過") }
            for i in 0..<(list.size/8) {
                let pointer = try image.load(list.address+8*i)
                let name = try image.cString(image.load(ro(pointer) &+ 24))
                metaOwners[try image.load(pointer)] = pointer
                classes[pointer] = name
                classIDs[name] = pointer
            }
        }
        let sp = cpu.x[31]
        cpu.x[0] = 1
        argv = sp
        cpu.x[1] = sp
        try cpu.write(sp,sp+32,8)
        try cpu.write(sp+32,0x707061,4)
        let role = try make("NSString")
        stringValues[role] = "UIWindowSceneSessionRoleApplication"
        sceneRole = role
        let bundleKeys = ["_kCFBundleVersionKey":"CFBundleVersion","_kCFBundleNameKey":"CFBundleName",
                          "_kCFBundleExecutableKey":"CFBundleExecutable","_kCFBundleIdentifierKey":"CFBundleIdentifier"]
        try installEmptyCollections()
        try installArrayCallbacks()
        try installAsyncFunctions()
        try installDispatchPredicates()
        try installGuestTask()
        try installAnyMetadata()
        try installGuestClassMask()
        try installOutputStreamTables()
        try bindLaunchConstants(role:role,bundleKeys:bundleKeys)
        try runInitializers()
        do {
            try cpu.execute(image.start,call:dispatch)
            try drainBlocks()
        } catch let error as Stop {
            throw Stop("起動処理 \(cpu.steps) ステップ・\(classes.count) クラス・\(image.modules.count) Framework\n" + (error.errorDescription ?? "未対応"))
        }
        if ui.conformance != nil { return try swiftFrame(tapped:false) }
        if !appMain { return Frame(value:UInt32(truncatingIfNeeded:cpu.x[0]),steps:cpu.steps,pixels:Data()) }
        cpu.x[31] = sp
        application = try make("UIApplication")
        let appOwner = try makeDelegate(delegate)
        attributes[application,default:[:]]["delegate"] = appOwner
        if let storyboard, sceneDelegate == nil {
            try install(storyboard,owner:appOwner)
            try invoke(appOwner,"setWindow:",visible,optional:true)
        }
        let early = try invoke(appOwner,"application:willFinishLaunchingWithOptions:",application,optional:true)
        let late = try invoke(appOwner,"application:didFinishLaunchingWithOptions:",application,optional:true)
        guard early != nil || late != nil || storyboard != nil || sceneDelegate != nil else {
            throw Stop("起動メソッドがありません")
        }
        let launched = late ?? early ?? 1
        try postLifecycle("UIApplicationDidFinishLaunchingNotification",from:application)
        try notifyRunLoop(1)
        if let sceneDelegate {
            let parts = sceneDelegate.split(separator:".")
            let mangled = "_TtC" + parts.map { String($0.utf8.count) + $0 }.joined()
            guard let cls = classIDs[sceneDelegate] ?? classIDs[mangled] else {
                throw Stop("SceneDelegate が見つかりません " + sceneDelegate)
            }
            let owner = try makeDelegate(cls)
            let scene = try make("UIWindowScene")
            connectedScene = scene
            attributes[scene,default:[:]]["delegate"] = owner
            if let storyboard {
                try install(storyboard,owner:owner)
                if visible != 0 { attributes[visible,default:[:]]["windowScene"] = scene }
                try invoke(owner,"setWindow:",visible,optional:true)
            }
            let options = try make("UISceneConnectionOptions")
            let session = try make("UISceneSession")
            attributes[scene,default:[:]]["session"] = session
            attributes[session] = ["scene":scene]
            try invoke(owner,"scene:willConnectToSession:options:",scene,optional:storyboard != nil,
                       second:session,third:options)
            try postLifecycle("UISceneWillConnectNotification",from:scene)
            try invoke(owner,"sceneWillEnterForeground:",scene,optional:true)
            launchUI.active = true
            // Give queued startup operations a turn between the foreground
            // callback and observers which can wait for their results.
            try drainBlocks()
            try postLifecycle("UISceneWillEnterForegroundNotification",from:scene)
            applicationState = 0
            try invoke(owner,"sceneDidBecomeActive:",scene,optional:true)
            try postLifecycle("UISceneDidActivateNotification",from:scene)
        } else {
            applicationState = 0
            try invoke(appOwner,"applicationDidBecomeActive:",application,optional:true)
        }
        launchUI.active = true
        try postLifecycle("UIApplicationDidBecomeActiveNotification",from:application)
        for (controller,setter,value) in pendingOutlets {
            try invoke(controller,setter,value)
        }
        try drainBlocks()
        try notifyRunLoop(4)
        try updateController()
        try notifyRunLoop(32)
        try drainBlocks()
        cpu.x[0] = launched
        var frame = try snapshot()
        if !actions.isEmpty || !gestures.isEmpty || !background.pending.isEmpty || needsNextFrame || frame.editorID != 0 || frame.screen?.labels.contains(where:{ $0.button != nil }) == true { frame.session = GuestSession(self,initial:frame) }
        return frame
    }
    private func makeDelegate(_ cls:Int) throws -> Int {
        try initializeClass(cls)
        let instance = try make(type(cls))
        let owner = try invoke(instance,"init",0,optional:true) ?? instance
        guard owner != 0 else { throw Stop("\(type(cls)) の初期化失敗") }
        return owner
    }

    // Deliver only to the guest center. UIKit notification constants can be
    // represented by a Mach-O import, or by a guest NSString of the same name.
    private func postLifecycle(_ name:String,from sender:Int) throws {
        let symbol = "_" + name
        guard collection.center != 0, collection.observers.contains(where: {
            ($0.name == nil || $0.name == symbol || $0.name == name) && ($0.sender == 0 || $0.sender == sender)
        }) else { return }
        let token:Int
        if let site = image.imports.first(where:{ $0.value == symbol })?.key {
            token = site
        } else {
            token = try make("NSString")
            stringValues[token] = name
        }
        let saved = cpu.x
        defer { cpu.x = saved }
        cpu.x[3] = sender
        _ = try foundation("postNotificationName:object:",collection.center,"NSNotificationCenter",token)
    }

    // UIKit callbacks follow normal instance-method lookup, including inherited
    // implementations. An absent optional callback differs from a nil return.
    @discardableResult
    func invoke(_ target:Int, _ selector:String, _ argument:Int, optional:Bool = false,
                second:Int = 0, third:Int = 0) throws -> Int? {
        let savedSelector = cpu.x[1]
        cpu.x[1] = 0
        let owner = type(target)
        guard let cls = classIDs[owner] ?? classes.first(where:{ $0.value == owner })?.key,
              let entry = try inheritedMethod(cls,selector,isClass:false) else {
            cpu.x[1] = savedSelector
            if optional { return nil }
            throw Stop("メソッドがありません [\(type(target)) \(selector)]")
        }
        // A static list supplies its own SEL. An added IMP has no list entry.
        if cpu.x[1] == 0 { cpu.x[1] = try registerSelector(selector) }
        cpu.x[31] = cpu.low + cpu.stack.count - 256
        cpu.x[0] = target
        cpu.x[2] = argument
        cpu.x[3] = second
        cpu.x[4] = third
        do { try cpu.execute(entry,call:dispatch) }
        catch let error as Stop {
            throw Stop("\(type(target)).\(selector)・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
        }
        return cpu.x[0]
    }
    func tap(_ button: Int) throws -> Frame {
        if ui.conformance != nil { return try swiftTap(button) }
        guard let view = attributes[navigation.current]?["view"],
              try displayedLabels(in:view).contains(where:{ $0.acceptsInput(button) })
        else { throw Stop("未対応のボタン操作です") }
        if try !sendGuestTap(button), try !focusGuestTextInput(button), attributes[button]?["inputKind"] == nil {
            guard let action = actions[button] else { throw Stop("未対応のボタン操作です") }
            try invoke(action.target,action.selector,button)
        }
        return try finishInteraction()
    }
    func finishInteraction() throws -> Frame {
        let previous = navigation.current
        try drainBlocks(beforeDisplay:true,interactive:true)
        try notifyRunLoop(4)
        try updateController()
        try notifyRunLoop(32)
        // Publish a transition before executing unrelated pending work.
        // Its completion remains queued and drives the next session turn.
        if previous == navigation.current { try drainBlocks(beforeDisplay:true) }
        cpu.x[0] = 0
        return try snapshot()
    }
    func snapshot() throws -> Frame {
        guard visible != 0, let view = attributes[navigation.current]?["view"] else { throw Stop("表示可能なルートビューがありません") }
        return try frameForView(view)
    }
    func frameForView(_ view:Int) throws -> Frame {
        try performLayout(view)
        if launchUI.presenting || localThreadID == 1 { try displayAttachedLayers(view) }
        var screen = GuestScreen(depth:navigation.depth,layout:layout)
        if let color = attributes[view]?["setBackgroundColor:"] { screen.background = try displayColor(color) }
        screen.labels = try displayedLabels(in:view)
        if layout != nil {
            let rects = try screen.rectangles(width:390,height:844)
            for i in screen.labels.indices { screen.labels[i].rect = rects[i] }
        }
        var frame = Frame(value:UInt32(truncatingIfNeeded:cpu.x[0]),steps:cpu.steps,pixels:Data())
        frame.frameworkCalls = cpu.frameworkCalls
        frame.pendingTasks = background.pending.count
        frame.timedWork = needsNextFrame
        frame.screen = screen
        if !guestTextInputSecure, let value = guestTextInputValue(),
           screen.labels.contains(where:{ $0.acceptsInput(textInput.firstResponder) }) {
            frame.editorID = textInput.firstResponder
            frame.editorText = value
        }
        return frame
    }

    fileprivate func advanceDisplay(_ last:Frame?) throws -> Frame {
        // Never run layout, observers or input on a suspended main stack.
        let previous = mainTurn?.previous ?? navigation.current
        let afterUpdate = mainTurn?.afterUpdate ?? false
        if let turn = mainTurn {
            try restoreMain(turn)
        } else {
            try notifyRunLoop(4)
            try drainBlocks(beforeDisplay:true,displayTurn:last == nil ? nil : (previous,false))
        }
        if !mainParked && !afterUpdate {
            try updateController()
            try notifyRunLoop(32)
            if previous == navigation.current {
                try drainBlocks(beforeDisplay:true,displayTurn:last == nil ? nil : (previous,true))
            }
        }
        if mainParked, let last {
            var frame = Frame(value:last.value,steps:cpu.steps,pixels:last.pixels)
            frame.screen = last.screen
            frame.frameworkCalls = cpu.frameworkCalls
            frame.timedWork = true
            frame.waitingForMain = true
            return frame
        }
        return try snapshot()
    }
}

actor GuestSession {
    private let runtime: UIKitGuest
    private var previous:Frame?
    init(_ runtime: UIKitGuest,initial:Frame? = nil) {
        self.runtime = runtime
        previous = initial
        previous?.session = nil
    }
    // Stay synchronous so no other actor call can touch the active runtime.
    private func perform(display:Bool = false,_ operation:@escaping @Sendable (UIKitGuest) throws -> Frame) throws -> Frame {
        if !display, runtime.mainParked, var last = previous {
            last.session = self
            return last
        }
        var result = try GuestWorker.run(runtime) { guest in
            try guest.cpu.beginUIEvent()
            return try operation(guest)
        }
        previous = result
        previous?.session = nil
        result.session = self
        return result
    }
    func advanceIfDue() throws -> Frame? {
        let now = Date().timeIntervalSinceReferenceDate
        guard runtime.mainParked || runtime.workIsDue(now:now) else { return nil }
        let last = previous
        return try perform(display:true) { try $0.advanceDisplay(last) }
    }
    func runBackgroundTask() throws -> Frame {
        try perform { runtime in
            try runtime.runDueTask(now:Date())
            return try runtime.snapshot()
        }
    }
    func edit(_ field:Int, _ operation:GuestTextEdit, submit:Bool = false) throws -> Frame {
        try perform { runtime in
            guard field != 0, runtime.textInput.firstResponder == field, !runtime.guestTextInputSecure,
                  let view = runtime.attributes[runtime.navigation.current]?["view"],
                  try runtime.displayedLabels(in:view).contains(where:{ $0.acceptsInput(field) }) else {
                return try runtime.snapshot()
            }
            let accepted = try runtime.editGuestTextInput(operation)
            if submit && accepted && runtime.textInput.firstResponder == field && !runtime.guestTextInputSecure {
                try runtime.editGuestTextInput(.submit)
            }
            return try runtime.finishInteraction()
        }
    }
    func tap(_ button: Int) throws -> Frame {
        try perform { try $0.tap(button) }
    }
}
