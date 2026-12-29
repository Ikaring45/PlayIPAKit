import Foundation

// All task IDs, blocks and requests belong to a single interpreter session.
// Nothing is submitted to the host's BGTaskScheduler.
extension UIKitGuest {
    struct BackgroundState {
        struct Request {
            let id:Int
            let name:String
            let kind:String
            var earliest:Int = 0
            var network = false
            var power = false
        }
        // These completion assertions live only for the lifetime of the guest.
        // They neither schedule work nor extend the host process's runtime.
        // Requested interval only. The guest cannot wake its host.
        var minimumFetchInterval = Double.greatestFiniteMagnitude
        var localNotifications = [Int]()
        var nextAssertion = 1
        var assertions = [Int:Int]()
        var scheduler = 0
        var handlers = [String:(queue:Int,entry:Int,block:Int)]()
        var requests = [Int:Request]()
        var pending = [String:Request]()
        var active = [Int:Request]()
        var results = [String:Bool]()
    }

    func backgroundCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        let allowed = info["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
        switch (kind,selector) {
        case ("UIApplication","setMinimumBackgroundFetchInterval:"):
            let interval = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard interval.isFinite, interval >= 0 else { throw Stop("無効なバックグラウンド更新間隔") }
            background.minimumFetchInterval = interval
        case ("UIApplication","backgroundRefreshStatus"):
            cpu.x[0] = 1 // UIBackgroundRefreshStatusDenied
        case ("UIApplication","beginBackgroundTaskWithName:expirationHandler:"),
             ("UIApplication","beginBackgroundTaskWithExpirationHandler:"):
            guard background.assertions.count < 128, background.nextAssertion < Int.max else {
                throw Stop("ゲストの継続タスク数の上限")
            }
            let handler = selector == "beginBackgroundTaskWithExpirationHandler:" ? arg : second
            let copy = try handler == 0 ? 0 : copyGuestBlock(handler).1
            let token = background.nextAssertion
            background.nextAssertion += 1
            background.assertions[token] = copy
            cpu.x[0] = token
        case ("UIApplication","endBackgroundTask:"):
            guard let block = background.assertions.removeValue(forKey:arg) else {
                throw Stop("継続タスクの識別子が無効です")
            }
            if block != 0 { try releaseCopiedBlock(block) }
        case ("BGTaskScheduler","sharedScheduler"):
            if background.scheduler == 0 { background.scheduler = try make(kind) }
            cpu.x[0] = background.scheduler
        case ("BGTaskScheduler","registerForTaskWithIdentifier:usingQueue:launchHandler:"):
            let name = try text(arg)
            guard allowed.contains(name) else { cpu.x[0] = 0; return true }
            guard background.handlers[name] == nil, background.handlers.count < 128 else { throw Stop("バックグラウンド処理の重複登録または登録数超過") }
            let (entry,block) = try copyGuestBlock(cpu.x[4])
            background.handlers[name] = (second,entry,block)
            cpu.x[0] = 1
        case ("BGAppRefreshTaskRequest","initWithIdentifier:"), ("BGProcessingTaskRequest","initWithIdentifier:"):
            background.requests[object] = .init(id:arg,name:try text(arg),kind:kind)
            cpu.x[0] = object
        case ("BGTaskScheduler","submitTaskRequest:error:"):
            guard let request = background.requests[arg] else { throw Stop("未初期化のタスク要求") }
            let modes = info["UIBackgroundModes"] as? [String] ?? []
            let refresh = request.kind == "BGAppRefreshTaskRequest"
            let count = background.pending.values.filter { $0.kind == request.kind && $0.name != request.name }.count
            let permitted = allowed.contains(request.name) && modes.contains(refresh ? "fetch" : "processing")
            if !permitted || count >= (refresh ? 1 : 10) {
                if second != 0 {
                    let error = try make("NSError")
                    attributes[error] = ["code":permitted ? 2 : 3]
                    try cpu.write(second,error,8)
                }
                cpu.x[0] = 0
            } else {
                background.pending[request.name] = request
                cpu.x[0] = 1
            }
        case ("BGTaskScheduler","getPendingTaskRequestsWithCompletionHandler:"):
            let array = try make("NSArray")
            var items = [Int]()
            for request in background.pending.values.sorted(by:{ $0.name < $1.name }) {
                let copy = try make(request.kind)
                background.requests[copy] = request
                items.append(copy)
            }
            collection.arrays[array] = items
            try enqueueCallback(arg,argument:array)
        case ("BGTaskScheduler","cancelTaskRequestWithIdentifier:"):
            background.pending.removeValue(forKey:try text(arg))
        case ("BGTaskScheduler","cancelAllTaskRequests"): background.pending.removeAll()
        case (_,"identifier"):
            guard let request = background.requests[object] ?? background.active[object] else { return false }
            cpu.x[0] = request.id
        case (_,"setEarliestBeginDate:"):
            guard arg == 0 || collection.dates[arg] != nil else { throw Stop("未対応のタスク開始日時") }
            background.requests[object]?.earliest = arg
        case (_,"earliestBeginDate"): cpu.x[0] = background.requests[object]?.earliest ?? 0
        case ("BGProcessingTaskRequest","setRequiresNetworkConnectivity:"): background.requests[object]?.network = arg != 0
        case ("BGProcessingTaskRequest","requiresNetworkConnectivity"): cpu.x[0] = background.requests[object]?.network == true ? 1 : 0
        case ("BGProcessingTaskRequest","setRequiresExternalPower:"): background.requests[object]?.power = arg != 0
        case ("BGProcessingTaskRequest","requiresExternalPower"): cpu.x[0] = background.requests[object]?.power == true ? 1 : 0
        case (_,"setTaskCompletedWithSuccess:"):
            guard let request = background.active.removeValue(forKey:object) else { throw Stop("実行中のタスクがありません") }
            background.results[request.name] = arg != 0
        case (_,"setExpirationHandler:"):
            guard background.active[object] != nil else { return false }
            attributes[object,default:[:]]["expiration"] = try arg == 0 ? 0 : copyGuestBlock(arg).1
        default: return false
        }
        return true
    }

    func runDueTask(now:Date) throws {
        guard let name = background.pending.keys.sorted().first(where:{ key in
            guard let r = background.pending[key], !r.network, !r.power,
                  background.handlers[key] != nil else { return false }
            return r.earliest == 0 || (collection.dates[r.earliest] ?? .infinity) <= now.timeIntervalSinceReferenceDate
        }), let handler = background.handlers[name], let request = background.pending.removeValue(forKey:name)
        else { throw Stop("開始条件を満たすタスクがありません") }
        let task = try make(request.kind == "BGAppRefreshTaskRequest" ? "BGAppRefreshTask" : "BGProcessingTask")
        background.active[task] = request
        let state = applicationState, queue = currentQueue, label = currentQueueLabel, old = inBackgroundBlock
        defer { currentQueue = queue; applicationState = state; currentQueueLabel = label; inBackgroundBlock = old }
        currentQueue = handler.queue
        applicationState = 2
        inBackgroundBlock = image.imports[handler.queue] != "__dispatch_main_q"
        currentQueueLabel = queues[handler.queue] ?? (inBackgroundBlock ? "guest.background" : "com.apple.main-thread")
        cpu.x[0] = handler.block
        cpu.x[1] = task
        try cpu.execute(handler.entry,call:dispatch)
        try drainBlocks()
    }
}
