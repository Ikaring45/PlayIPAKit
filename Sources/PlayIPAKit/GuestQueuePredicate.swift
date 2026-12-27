import Foundation

extension UIKitGuest {
    // DispatchPredicate is a resilient enum. Keep its queue reference and
    // discriminator in separate words in the guest, never in host pointers.
    static let dispatchPredicate = "_$s8Dispatch0A9PredicateOMa"

    func installDispatchPredicates() throws {
        let cases = ["_$s8Dispatch0A9PredicateO7onQueueyACSo17OS_dispatch_queueCcACmFWC":0,
                     "_$s8Dispatch0A9PredicateO10notOnQueueyACSo17OS_dispatch_queueCcACmFWC":2]
        for (slot,name) in image.imports where image.relocated[slot] == slot {
            if let tag = cases[name] {
                let record = try cpu.reserve(4)
                try cpu.write(record,tag,4)
                image.relocated[slot] = record
            }
        }
    }

    func swiftMainQueue() throws -> Int {
        if let q = ui.mainDispatchQueue { return q }
        let queue:Int
        if let slot = image.imports.first(where:{ $0.value == "__dispatch_main_q" })?.key {
            queue = slot
        } else {
            queue = try make("OS_dispatch_queue")
            image.imports[queue] = "__dispatch_main_q"
        }
        ui.mainDispatchQueue = queue
        return queue
    }

    func matchesQueue(_ expected:Int) throws -> Bool {
        let main = image.imports[expected] == "__dispatch_main_q"
        guard expected != 0, main || queues[expected] != nil else { throw Stop("不明な Dispatch キュー") }
        if currentQueue == 0 { return main && !inBackgroundBlock }
        var queue = currentQueue
        for _ in 0..<64 {
            if queue == expected || (main && image.imports[queue] == "__dispatch_main_q") { return true }
            guard let target = attributes[queue]?["target"], target != 0 else { return false }
            queue = target
        }
        throw Stop("キューのターゲット階層上限")
    }

    func dispatchPredicateResult(_ storage:Int) throws -> Bool {
        let tag = try cpu.read(storage &+ 8,8)
        let matches = try matchesQueue(cpu.read(storage,8))
        switch tag {
        case 0: return matches
        case 2: return !matches
        default: throw Stop("未対応の Dispatch 条件")
        }
    }
}
