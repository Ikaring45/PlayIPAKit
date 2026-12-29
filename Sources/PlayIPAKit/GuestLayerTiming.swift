import Foundation

extension UIKitGuest {
    struct LayerTransaction {
        var disabled = false
        var duration = 0.25
        var timing = 0
    }

    func transactionCall(_ selector:String,_ arg:Int) throws -> Bool {
        let thread = localThreadID
        var stack = layerTransactions[thread] ?? [LayerTransaction()]
        var top = stack.last ?? LayerTransaction()
        switch selector {
        case "begin":
            guard stack.count <= 64 else { throw Stop("レイヤートランザクションの上限") }
            stack.append(top)
        case "commit":
            guard stack.count > 1 else { throw Stop("レイヤートランザクションが開始されていません") }
            stack.removeLast()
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
