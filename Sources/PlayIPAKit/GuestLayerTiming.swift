import Foundation

extension UIKitGuest {
    struct LayerTransaction {
        var disabled = false
        var duration = 0.25
        var timing = 0
        var values = [String:Int]()
        var completion = 0
        var animations = Set<Int>()
    }

    // A transaction owns its copied callback until all the animations it
    // scheduled have finished or been removed. Transfer it to the main queue.
    var hasReadyTransaction:Bool {
        if let stack = layerTransactions[localThreadID], stack.count == 1, stack[0].completion != 0 { return true }
        return transactionCompletions.contains { request in
            !request.animations.contains(where:{ layerAnimations[$0]?.finished == false })
        }
    }

    func flushTransactionCompletions() throws {
        let thread = localThreadID
        if let stack = layerTransactions[thread], stack.count == 1,
           let root = stack.first, root.completion != 0 {
            try queueTransactionCompletion(root)
            layerTransactions[thread]?[0].completion = 0
            layerTransactions[thread]?[0].animations.removeAll()
        }
        var index = 0
        while index < transactionCompletions.count {
            let request = transactionCompletions[index]
            if request.animations.contains(where:{ layerAnimations[$0]?.finished == false }) {
                index += 1
                continue
            }
            try enqueueAnimationCompletion(request.completion)
            transactionCompletions.remove(at:index)
            try releaseCopiedBlock(request.completion)
        }
    }

    private func queueTransactionCompletion(_ item:LayerTransaction) throws {
        guard item.completion != 0 else { return }
        guard transactionCompletions.count < 256 else { throw Stop("描画完了処理の上限") }
        transactionCompletions.append(item)
    }

    func transactionCall(_ selector:String,_ arg:Int) throws -> Bool {
        let thread = localThreadID
        var stack = layerTransactions[thread] ?? [LayerTransaction()]
        var top = stack.last ?? LayerTransaction()
        switch selector {
        case "begin":
            guard stack.count <= 64 else { throw Stop("レイヤートランザクションの上限") }
            top.completion = 0
            top.animations.removeAll()
            stack.append(top)
        case "commit":
            guard stack.count > 1 else { throw Stop("レイヤートランザクションが開始されていません") }
            try queueTransactionCompletion(top)
            stack.removeLast()
        case "valueForKey:", "setValue:forKey:":
            let write = selector == "setValue:forKey:"
            let keyRef = write ? cpu.x[3] : arg
            let key = try image.imports[keyRef] ?? text(keyRef)
            switch key {
            case "_kCATransactionDisableActions", "disableActions":
                if write { top.disabled = try (animationNumber(arg) ?? 0) != 0 }
                else { cpu.x[0] = try boxedScalar(top.disabled ? 1 : 0) }
            case "_kCATransactionAnimationDuration", "animationDuration":
                if write {
                    guard let seconds = try animationNumber(arg), seconds.isFinite, seconds >= 0 else { throw Stop("アニメーション時間が不正です") }
                    top.duration = seconds
                } else { cpu.x[0] = try boxedScalar(top.duration) }
            case "_kCATransactionAnimationTimingFunction", "animationTimingFunction":
                if write { return try transactionCall("setAnimationTimingFunction:",arg) }
                cpu.x[0] = top.timing
            case "_kCATransactionCompletionBlock", "completionBlock":
                if write { return try transactionCall("setCompletionBlock:",arg) }
                cpu.x[0] = top.completion
            default:
                guard !key.isEmpty, key.utf8.count <= 4096 else { throw Stop("描画設定キーが不正です") }
                if write {
                    guard top.values.count < 128 || top.values[key] != nil else { throw Stop("描画設定の上限") }
                    top.values[key] = arg == 0 ? nil : arg
                } else { cpu.x[0] = top.values[key] ?? 0 }
            }
            stack[stack.count-1] = top
        case "completionBlock": cpu.x[0] = top.completion
        case "setCompletionBlock:":
            let copy = try arg == 0 ? 0 : copyGuestBlock(arg).1
            if top.completion != 0 { try releaseCopiedBlock(top.completion) }
            top.completion = copy
            top.animations.removeAll()
            stack[stack.count-1] = top
        case "disableActions": cpu.x[0] = top.disabled ? 1 : 0
        case "animationDuration": cpu.fp[0] = Int(top.duration.bitPattern); cpu.fpHigh[0] = 0
        case "animationTimingFunction": cpu.x[0] = top.timing
        case "setDisableActions:", "setAnimationDuration:", "setAnimationTimingFunction:":
            if selector == "setDisableActions:" { top.disabled = arg & 1 != 0 }
            else if selector == "setAnimationDuration:" {
                let duration = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard duration.isFinite, duration >= 0 else { throw Stop("アニメーション時間が不正です") }
                top.duration = duration
            } else {
                guard arg == 0 || type(arg) == "CAMediaTimingFunction" else { throw Stop("補間曲線が不正です") }
                top.timing = arg
            }
            stack[stack.count-1] = top
        default: return false
        }
        layerTransactions[thread] = stack
        return true
    }

    // Local time maps a parent time t to (t - beginTime) * speed + timeOffset.
    func layerTime(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "speed": cpu.fp[0] = attributes[id]?["speed"] ?? Int(Float(1).bitPattern); cpu.fpHigh[0] = 0
        case "setSpeed:":
            let speed = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            guard speed.isFinite else { throw Stop("不正な再生速度") }
            attributes[id,default:[:]]["speed"] = Int(speed.bitPattern)
        case "setBeginTime:", "setTimeOffset:":
            guard Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])).isFinite else { throw Stop("不正なレイヤー時刻") }
            attributes[id,default:[:]][selector == "setBeginTime:" ? "beginTime" : "timeOffset"] = cpu.fp[0]
        case "timeOffset", "beginTime": cpu.fp[0] = attributes[id]?[selector] ?? 0; cpu.fpHigh[0] = 0
        case "convertTime:fromLayer:", "convertTime:toLayer:":
            let from = selector == "convertTime:fromLayer:"
            var value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            func chain(_ layer:Int) throws -> [Int] {
                var ids = [Int](), current = layer
                while current != 0 {
                    guard ids.count < 128, objects[current] != nil else { throw Stop("レイヤー階層が不正です") }
                    ids.append(current)
                    if let view = attributes[current]?["owner"], let parent = attributes[view]?["superview"] {
                        current = try backingLayer(parent)
                    } else { current = attributes[current]?["layerParent"] ?? 0 }
                }
                return ids
            }
            var source = try chain(from ? arg : id), dest = try chain(from ? id : arg)
            while !source.isEmpty, source.last == dest.last { source.removeLast(); dest.removeLast() }
            for layer in source + dest.reversed() {
                let speed = Double(Float(bitPattern:UInt32(truncatingIfNeeded:attributes[layer]?["speed"] ?? Int(Float(1).bitPattern))))
                let begin = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[layer]?["beginTime"] ?? 0))
                let offset = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[layer]?["timeOffset"] ?? 0))
                value = source.contains(layer) ? (value-offset)/speed+begin : (value-begin)*speed+offset
            }
            guard value.isFinite else { throw Stop("レイヤーの時刻を変換できません") }
            cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern); cpu.fpHigh[0] = 0
        default: return false
        }
        return true
    }
}
