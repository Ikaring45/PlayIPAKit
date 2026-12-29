import Foundation

extension UIKitGuest {
    struct GuestTimer {
        var deadline:Double
        let interval:Double, repeats:Bool, block:Int
        var target = 0, action = 0, userInfo = 0
        var loop:Int?
        var firing = false
        var tolerance = 0.0
    }

    func timerCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        switch (kind,selector) {
        case ("NSRunLoop","mainRunLoop"), ("NSRunLoop","currentRunLoop"):
            let main = selector == "mainRunLoop" ? 1 : localThreadID
            if runLoopObjects[main] == nil { runLoopObjects[main] = try make(kind) }
            cpu.x[0] = runLoopObjects[main] ?? 0
        case ("NSRunLoop","getCFRunLoop"):
            guard let main = runLoopObjects.first(where:{ $0.value == object })?.key else { return false }
            if loops[main] == nil { loops[main] = try make("CFRunLoop") }
            cpu.x[0] = loops[main] ?? 0
        case ("NSRunLoop","addTimer:forMode:"):
            guard runLoopObjects.values.contains(object), let timer = timers[arg],
                  timer.loop == nil || timer.loop == object else { throw Stop("タイマーと登録先のループが一致しません") }
            timers[arg]?.loop = object
        case ("NSTimer","initWithFireDate:interval:target:selector:userInfo:repeats:"),
             ("NSTimer","scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:"),
             ("NSTimer","timerWithTimeInterval:target:selector:userInfo:repeats:"),
             ("NSTimer","initWithFireDate:interval:repeats:block:"),
             ("NSTimer","timerWithTimeInterval:repeats:block:"), ("NSTimer","scheduledTimerWithTimeInterval:repeats:block:"):
            let explicit = selector.hasPrefix("init")
            let interval = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard interval.isFinite, timers.count < 256 else { throw Stop("タイマーの上限または無効な間隔") }
            let date = explicit ? collection.dates[arg] : Date().timeIntervalSinceReferenceDate + max(0,interval)
            guard let date, date.isFinite else { throw Stop("タイマーの開始日時が不正です") }
            let first = explicit ? 3 : 2
            let id = try explicit ? object : make("NSTimer")
            let duration = max(0.0001,interval)
            var timer:GuestTimer
            if selector.hasSuffix("block:") {
                let repeats = cpu.x[first] & 1 != 0
                let (_,block) = try copyGuestBlock(cpu.x[first+1])
                timer = GuestTimer(deadline:date,interval:duration,repeats:repeats,block:block)
            } else {
                let target = cpu.x[first], action = cpu.x[first+1]
                guard target != 0, action != 0 else { throw Stop("タイマーの呼び出し先がありません") }
                timer = GuestTimer(deadline:date,interval:duration,repeats:cpu.x[first+3] & 1 != 0,
                                   block:0,target:target,action:action,userInfo:cpu.x[first+2])
            }
            if selector.hasPrefix("scheduled") {
                _ = try timerCall("currentRunLoop",0,"NSRunLoop",0)
                timer.loop = cpu.x[0]
            }
            timers[id] = timer
            cpu.x[0] = id
        case ("NSTimer","userInfo"): cpu.x[0] = timers[object]?.userInfo ?? 0
        case ("NSTimer","fire"): try fireGuestTimer(object)
        case ("NSTimer","invalidate"): try invalidateGuestTimer(object)
        case ("NSTimer","isValid"): cpu.x[0] = timers[object] == nil ? 0 : 1
        case ("NSTimer","timeInterval"):
            let value = timers[object].flatMap { $0.repeats ? $0.interval : nil } ?? 0
            cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
        case ("NSTimer","fireDate"):
            guard let date = timers[object]?.deadline else { cpu.x[0] = 0; return true }
            let ref = try make("NSDate")
            collection.dates[ref] = date
            cpu.x[0] = ref
        case ("NSTimer","setFireDate:"):
            guard let date = collection.dates[arg], date.isFinite else { throw Stop("開始日時が不正です") }
            timers[object]?.deadline = date
        case ("NSTimer","setTolerance:"):
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite && value >= 0 else { throw Stop("タイマーの許容時間が不正です") }
            timers[object]?.tolerance = value
        case ("NSTimer","tolerance"): cpu.fp[0] = Int(truncatingIfNeeded:(timers[object]?.tolerance ?? 0).bitPattern)
        default: return false
        }
        return true
    }

    private func invalidateGuestTimer(_ id:Int) throws {
        if let timer = timers.removeValue(forKey:id), timer.block != 0 { try releaseCopiedBlock(timer.block) }
    }

    private func fireGuestTimer(_ id:Int) throws {
        guard let timer = timers[id], !timer.firing else { return }
        timers[id]?.firing = true
        defer { timers[id]?.firing = false }
        if timer.block != 0 {
            try runBlockHelper(cpu.read(timer.block+16,8),timer.block,id)
        } else {
            let cmd = cpu.x[1]
            defer { cpu.x[1] = cmd }
            let selector = try selectorName(timer.action)
            guard let cls = classIDs[type(timer.target)],
                  let entry = try inheritedMethod(cls,selector,isClass:classes[timer.target] != nil) else {
                throw Stop("未対応のタイマー処理 " + selector)
            }
            try runBlockHelper(entry,timer.target,timer.action,id)
        }
        if !timer.repeats { try invalidateGuestTimer(id) }
    }

    // Poll once per guest run loop turn. Missed intervals do not cause bursts.
    func runTimers(now:Double) throws {
        if localThreadID == 1 { try runLayerAnimations(now:now) }
        guard let current = runLoopObjects[localThreadID] else { return }
        let due = timers.filter { $0.value.loop == current && $0.value.deadline <= now }
            .sorted { ($0.value.deadline,$0.key) < ($1.value.deadline,$1.key) }
        guard !due.isEmpty else { return }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh
        defer { cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high }
        for (id,original) in due {
            guard let timer = timers[id], timer.deadline == original.deadline else { continue }
            if timer.repeats {
                let elapsed = (now-timer.deadline).truncatingRemainder(dividingBy:timer.interval)
                timers[id]?.deadline = now + (timer.interval-elapsed)
            }
            cpu.x[31] = argv
            try fireGuestTimer(id)
        }
    }
}
