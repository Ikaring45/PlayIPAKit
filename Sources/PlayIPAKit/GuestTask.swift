// One Mach namespace per interpreter. Names are meaningful only to this
// guest, never passed into host Mach calls or shared between sessions.
struct GuestTask {
    let name = 0x101
    var storage = 0

    // ARM64 XNU exception numbers 1 through 13. No parent task or inherited
    // rights are present. Equal actions are reported as one mask.
    struct Action: Equatable {
        var port = 0
        var behavior = 0
        var flavor = 0
    }
    var actions = Array(repeating:Action(),count:14)

    func query(_ cpu:GuestCPU) throws {
        let x = cpu.x
        let mask = x[1] & 0xffffffff
        guard x[0] & 0xffffffff == name, mask & ~0x3ffe == 0, x[3] != 0 else {
            cpu.x[0] = 4 // KERN_INVALID_ARGUMENT
            return
        }
        let capacity = min(13,try cpu.read(x[3],4))
        var groups = [(mask:Int, action:Action)]()
        for i in 1...13 where mask & (1<<i) != 0 {
            let action = actions[i]
            if let index = groups.firstIndex(where:{ $0.action == action }) {
                groups[index].mask |= 1<<i
            } else if groups.count < capacity {
                groups.append((1<<i,action))
            }
        }
        if !groups.isEmpty, [x[2],x[4],x[5],x[6]].contains(0) {
            cpu.x[0] = 4
            return
        }
        for (index,group) in groups.enumerated() {
            let offset = index*4
            try cpu.write(x[2] &+ offset,group.mask,4)
            try cpu.write(x[4] &+ offset,group.action.port,4)
            try cpu.write(x[5] &+ offset,group.action.behavior,4)
            try cpu.write(x[6] &+ offset,group.action.flavor,4)
        }
        try cpu.write(x[3],groups.count,4)
        cpu.x[0] = 0
    }
}

extension UIKitGuest {
    func installGuestTask() throws {
        for (slot,symbol) in image.imports where symbol == "_mach_task_self_" && image.relocated[slot] == slot {
            if guestTask.storage == 0 {
                let word = try cpu.reserve(4)
                try cpu.write(word,guestTask.name,4)
                guestTask.storage = word
            }
            image.relocated[slot] = guestTask.storage
        }
    }
}
