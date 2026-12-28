import Foundation

extension UIKitGuest {
    // A pending signal belongs to one waiter. Reserving it here keeps a
    // second wait in the signalling block from consuming that signal.
    final class GuestSemaphore {
        final class Waiter {
            let deadline:Int
            var ready = false
            init(_ deadline:Int) { self.deadline = deadline }
            func expired(at now:Int) -> Bool { deadline != -1 && deadline <= now }
        }
        var permits:Int
        var reversed = false, terminated = false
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
        try semaphoreOperation(semaphore,signal:symbol == "_dispatch_semaphore_signal",deadline:deadline)
    }

    func machSemaphoreCall(_ symbol:String) throws {
        let x = cpu.x
        if symbol == "_semaphore_create" { try guestTask.createSemaphore(cpu); return }
        let destroy = symbol == "_semaphore_destroy"
        let port = x[destroy ? 1 : 0] & 0xffffffff
        guard let sync = guestTask.ports[port]?.semaphore else { cpu.x[0] = 4; return }
        if destroy {
            guard x[0] & 0xffffffff == guestTask.name else { cpu.x[0] = 4; return }
            sync.terminated = true
            if !sync.waiters.isEmpty { scheduler.needsPoll = true }
            guestTask.ports[port] = nil
            cpu.x[0] = 0
            return
        }
        let signal = symbol == "_semaphore_signal"
        var deadline = -1
        if symbol == "_semaphore_timedwait" {
            // mach_timespec_t is an 8-byte aggregate in one ARM64 register.
            let sec = x[1] & 0xffffffff, nsec = (x[1] >> 32) & 0xffffffff
            guard nsec < 1_000_000_000 else { cpu.x[0] = 18; return }
            let duration = sec*1_000_000_000+nsec
            let now = scheduler.now
            deadline = duration == 0 ? 0 : min(now,Int.max-duration)+duration
        }
        try semaphoreOperation(sync,signal:signal,deadline:deadline,mach:true)
        if scheduler.active?.wait != nil { return }
        if sync.terminated { cpu.x[0] = 37 }
        else { cpu.x[0] = signal || cpu.x[0] == 0 ? 0 : 49 }
    }

    private func semaphoreOperation(_ semaphore:GuestSemaphore,signal:Bool,deadline:Int,mach:Bool = false) throws {
        if signal {
            // A worker's deadline may pass between scheduler polls. Deliver
            // this signal only to a live waiter or retain it as a permit.
            if !semaphore.waiters.isEmpty {
                let now = scheduler.now
                semaphore.waiters.removeAll { $0.expired(at:now) }
            }
            if !semaphore.waiters.isEmpty {
                let waiter = semaphore.reversed ? semaphore.waiters.removeLast() : semaphore.waiters.removeFirst()
                waiter.ready = true
                scheduler.needsPoll = true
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
        let token = GuestSemaphore.Waiter(deadline)
        if token.expired(at:scheduler.now) { cpu.x[0] = 1; return }
        if scheduler.active != nil {
            try parkWorker(deadline:deadline) { guest in
                if token.ready { return 0 }
                if semaphore.terminated { return 37 }
                if token.expired(at:guest.scheduler.now) {
                    semaphore.waiters.removeAll { $0 === token }
                    return mach ? 49 : 1
                }
                return nil
            }
            semaphore.waiters.append(token)
            return
        }
        semaphore.waiters.append(token)
        defer { semaphore.waiters.removeAll { $0 === token } }
        try waitOnMain(deadline:deadline) { token.ready || semaphore.terminated || token.expired(at:scheduler.now) }
        if semaphore.terminated { return }
        // There is no external producer. Never block the host thread.
        if !token.ready && deadline == -1 { throw Stop("セマフォの待機を解除できません") }
        cpu.x[0] = token.ready ? 0 : 1
    }
}
