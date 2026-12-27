import Foundation

extension UIKitGuest {
    // Interpret UIKit's synchronous model updates and next-turn completions.
    // This is not a presentation layer or a real-time frame interpolator.
    func viewAnimation(_ selector:String,_ arg:Int) throws -> Bool {
        let changes:Int, completion:Int, options:Int
        var duration = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
        var delay = 0.0
        switch selector {
        case "areAnimationsEnabled": cpu.x[0] = animationsEnabled ? 1 : 0; return true
        case "setAnimationsEnabled:": animationsEnabled = arg & 1 != 0; return true
        case "inheritedAnimationDuration":
            cpu.fp[0] = Int(truncatingIfNeeded:animationDuration.bitPattern)
            cpu.fpHigh[0] = 0
            return true
        case "performWithoutAnimation:":
            let saved = animationsEnabled
            defer { animationsEnabled = saved }
            animationsEnabled = false
            guard arg != 0 else { throw Stop("描画ブロックがありません") }
            try runBlockHelper(cpu.read(arg &+ 16,8),arg,0)
            return true
        case "animateWithDuration:animations:", "animateWithDuration:animations:completion:":
            options = 0
            changes = arg
            completion = selector.hasSuffix("completion:") ? cpu.x[3] : 0
        case "animateWithDuration:delay:options:animations:completion:":
            delay = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1]))
            options = arg
            changes = cpu.x[3]
            completion = cpu.x[4]
        default: return false
        }
        guard changes != 0, duration.isFinite, duration >= 0, delay.isFinite, delay >= 0 else {
            throw Stop("ビューアニメーションの引数が不正です")
        }
        guard options & (1 << 3) == 0 else { throw Stop("反復するビューアニメーションは未対応です") }
        if !animationsEnabled { duration = 0 }
        let previous = animationDuration
        defer { animationDuration = previous }
        animationDuration = duration
        try runBlockHelper(cpu.read(changes &+ 16,8),changes,0)
        if completion != 0 { try enqueueAnimationCompletion(completion) }
        return true
    }
}
