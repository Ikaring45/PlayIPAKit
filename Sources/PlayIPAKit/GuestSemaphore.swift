import Foundation

extension UIKitGuest {
    // A pending signal belongs to one waiter. Reserving it here keeps a
    // second wait in the signalling block from consuming that signal.
    final class GuestSemaphore {
        final class Waiter { var ready = false }
        var permits:Int
        var waiters = [Waiter]()
        init(_ permits:Int) { self.permits = permits }
    }

    func semaphoreCall(_ symbol:String,_ value:Int,_ deadline:Int) throws {
        if symbol == "_dispatch_semaphore_create" {
            guard value >= 0 else { cpu.x[0] = 0; return }
            let object = try make("OS_dispatch_semaphore")
            semaphores[object] = GuestSemaphore(value)
            cpu.x[0] = object
            return
        }
        guard let semaphore = semaphores[value] else { throw Stop("不明なセマフォ") }
        if symbol == "_dispatch_semaphore_signal" {
            if !semaphore.waiters.isEmpty {
                semaphore.waiters.removeFirst().ready = true
                cpu.x[0] = 1
            } else {
                guard semaphore.permits < Int.max else { throw Stop("セマフォ値の上限") }
                semaphore.permits += 1
                cpu.x[0] = 0
            }
            return
        }
        if semaphore.permits > 0 {
            semaphore.permits -= 1
            cpu.x[0] = 0
            return
        }
        guard deadline >= -1 else { throw Stop("未対応のセマフォ時刻") }
        func expired() -> Bool {
            deadline != -1 && deadline <= Int(clamping:DispatchTime.now().uptimeNanoseconds)
        }
        if expired() { cpu.x[0] = 1; return }
        let token = GuestSemaphore.Waiter()
        semaphore.waiters.append(token)
        defer { semaphore.waiters.removeAll { $0 === token } }
        try dueWork(now:Int(clamping:DispatchTime.now().uptimeNanoseconds))
        try cooperate { token.ready || expired() }
        // There is no external producer. Never block the host thread.
        if !token.ready && deadline == -1 { throw Stop("セマフォの待機を解除できません") }
        cpu.x[0] = token.ready ? 0 : 1
    }
}
