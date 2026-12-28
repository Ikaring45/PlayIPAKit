extension GuestCPU {
    // The heap is always resident. Advisory access patterns and reuse
    // require no paging. For discard hints, choose immediate reclamation
    // of the contents, retaining the same bounded backing allocation.
    func adviseAnonymous(_ start:Int,_ length:Int,_ advice:Int) -> Int {
        guard start >= 0, start & 16383 == 0, length > 0, length <= Int.max-16383,
              (0...5).contains(advice) || [7,8,9,11].contains(advice) else { return 22 }
        let bytes = (length+16383) & ~16383
        guard start >= heapBase, start-heapBase <= heap.count-bytes else { return 12 }
        let pages = stride(from:start,to:start+bytes,by:16384)
        guard pages.allSatisfy({ (anonymousPages[$0] ?? -1) >= 0 }) else { return 12 }
        if advice == 5 || advice == 7 || advice == 11 {
            guard pages.allSatisfy({ anonymousPages[$0] == 3 }) else { return 13 }
            let offset = start-heapBase
            heap.resetBytes(in:offset..<offset+bytes)
        }
        return 0
    }
}

// One Mach namespace per interpreter. Names are meaningful only to this
// guest, never passed into host Mach calls or shared between sessions.
struct GuestTask {
    let name = 0x101
    var storage = 0

    struct Port {
        var receives = true
        var sends = 0
        var semaphore:UIKitGuest.GuestSemaphore?
        var thread:Int?
    }
    var ports = [Int:Port]()
    private var nextName = 0x201

    // pthread_mach_thread_np borrows the thread's name. mach_thread_self
    // additionally transfers one send reference to its caller.
    mutating func threadPort(_ handle:Int,retaining:Bool) -> Int {
        if let (key,entry) = ports.first(where:{ $0.value.thread == handle }) {
            if retaining {
                guard entry.sends < 65534 else { return 0 }
                ports[key]?.sends += 1
            }
            return key
        }
        guard ports.count < 1024, nextName < 0x7fffffff else { return 0 }
        ports[nextName] = Port(receives:false,sends:retaining ? 2 : 1,thread:handle)
        defer { nextName += 0x100 }
        return nextName
    }

    mutating func endThread(_ handle:Int) {
        if let key = ports.first(where:{ $0.value.thread == handle })?.key { ports[key] = nil }
    }

    // The guest task owns the semaphore. The caller holds a send right,
    // not a receive right or a host kernel handle.
    mutating func createSemaphore(_ cpu:GuestCPU) throws {
        let x = cpu.x, policy = x[2] & 0xffffffff, permits = Int(Int32(truncatingIfNeeded:x[3]))
        guard x[0] & 0xffffffff == name, x[1] != 0, permits >= 0, policy & ~6 == 0 else {
            cpu.x[0] = 4
            return
        }
        guard ports.count < 1024, nextName < 0x7fffffff else { cpu.x[0] = 3; return }
        try cpu.write(x[1],nextName,4)
        let sync = UIKitGuest.GuestSemaphore(permits)
        sync.reversed = policy & 2 != 0
        ports[nextName] = Port(receives:false,sends:1,semaphore:sync)
        nextName += 0x100
        cpu.x[0] = 0
    }

    // A receive right and any send references share a single guest name.
    // There is no mapping between these names and OS ports on the host.
    mutating func portCall(_ symbol:String,_ cpu:GuestCPU) throws {
        let x = cpu.x, port = x[1] & 0xffffffff
        guard x[0] & 0xffffffff == name else { cpu.x[0] = 4; return }
        if symbol == "_mach_port_allocate" {
            guard port == 1, x[2] != 0 else { cpu.x[0] = 4; return }
            guard ports.count < 1024, nextName < 0x7fffffff else { cpu.x[0] = 3; return }
            try cpu.write(x[2],nextName,4)
            ports[nextName] = Port()
            nextName += 0x100
            cpu.x[0] = 0
            return
        }
        guard var entry = ports[port] else { cpu.x[0] = 15; return }
        if let sync = entry.semaphore {
            switch symbol {
            case "_mach_port_type":
                guard x[2] != 0 else { cpu.x[0] = 4; return }
                try cpu.write(x[2],0x10000,4)
            case "_mach_port_deallocate": entry.sends -= 1
            case "_mach_port_mod_refs":
                guard x[2] & 0xffffffff == 0 else { cpu.x[0] = 17; return }
                entry.sends += Int(Int32(truncatingIfNeeded:x[3]))
                guard entry.sends >= 0 else { cpu.x[0] = 18; return }
                guard entry.sends <= 65534 else { cpu.x[0] = 19; return }
            case "_mach_port_destroy": entry.sends = 0
            default: cpu.x[0] = 17; return
            }
            if entry.sends == 0 { sync.terminated = true }
            ports[port] = entry.sends == 0 ? nil : entry
            cpu.x[0] = 0
            return
        }
        switch symbol {
        case "_mach_port_insert_right":
            guard x[2] & 0xffffffff == port else { cpu.x[0] = 4; return }
            switch x[3] & 0xffffffff {
            case 20 where entry.receives, 19 where entry.receives && entry.sends > 0:
                guard entry.sends < 65534 else { cpu.x[0] = 19; return }
                entry.sends += 1
            default: cpu.x[0] = 17; return
            }
        case "_mach_port_type":
            guard x[2] != 0 else { cpu.x[0] = 4; return }
            let bits = entry.receives ? (0x20000 | (entry.sends > 0 ? 0x10000 : 0)) : 0x100000
            try cpu.write(x[2],bits,4)
        case "_mach_port_deallocate":
            guard entry.sends > 0 else { cpu.x[0] = 17; return }
            entry.sends -= 1
        case "_mach_port_mod_refs":
            let delta = Int(Int32(truncatingIfNeeded:x[3]))
            switch x[2] & 0xffffffff {
            case 0 where entry.receives && entry.sends > 0, 4 where !entry.receives:
                let newCount = entry.sends + delta
                guard newCount >= 0 else { cpu.x[0] = 18; return }
                guard newCount <= 65534 else { cpu.x[0] = 19; return }
                entry.sends = newCount
            case 1 where entry.receives:
                guard delta == -1 || delta == 0 else { cpu.x[0] = 18; return }
                entry.receives = delta == 0
            default: cpu.x[0] = 17; return
            }
        case "_mach_port_destroy":
            entry.receives = false
            entry.sends = 0
        default: throw Stop("未対応のゲストポート操作")
        }
        if !entry.receives {
            for i in actions.indices where actions[i].port == port { actions[i] = Action() }
        }
        ports[port] = entry.receives || entry.sends > 0 ? entry : nil
        cpu.x[0] = 0
    }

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
    // Return only the interpreter's file-backed segments, heap and virtual
    // stacks. No lookup in the host VM and no transferable object rights.
    func guestRegion() throws {
        let x = cpu.x, flavor = x[3] & 0xffffffff
        guard x[0] & 0xffffffff == guestTask.name, flavor == 9 || flavor == 10,
              x[1] != 0, x[2] != 0, x[4] != 0, x[5] != 0, x[6] != 0,
              try cpu.read(x[5],4) >= 9 else { cpu.x[0] = 4; return }
        let address = try cpu.read(x[1],8)
        guard address >= 0 else { cpu.x[0] = 1; return }
        var best:(start:Int,size:Int,protection:Int,maximum:Int,offset:Int)?
        func consider(_ start:Int,_ size:Int,_ current:Int,_ maximum:Int,_ offset:Int) {
            guard size > 0, start >= 0, start <= Int.max-size,
                  start+size > address, start < (best?.start ?? Int.max) else { return }
            best = (start,size,current,maximum,offset)
        }
        let protected = cpu.readOnlyDataPages.sorted()
        for segment in image.segments {
            let access = image.guestProtection[segment.address]
            let end = segment.address + segment.size
            guard end > address else { continue }
            var start = segment.address
            var current = access?.current ?? 1
            for page in protected where page >= segment.address && page <= end-16384 {
                if current != 1 {
                    consider(start,page-start,current,access?.maximum ?? 1,segment.offset+(start-segment.address))
                    start = page
                    current = 1
                }
                if !cpu.readOnlyDataPages.contains(page+16384) {
                    consider(start,page+16384-start,current,access?.maximum ?? 1,segment.offset+(start-segment.address))
                    start = page+16384
                    current = access?.current ?? 1
                }
            }
            consider(start,end-start,current,access?.maximum ?? 1,segment.offset+(start-segment.address))
        }
        var heapStart = cpu.heapBase
        for page in cpu.anonymousPages.keys.sorted() {
            consider(heapStart,page-heapStart,3,3,0)
            if let rights = cpu.anonymousPages[page], rights >= 0 {
                consider(page,16384,rights,3,0)
            }
            heapStart = page+16384
        }
        consider(heapStart,cpu.heapBase+cpu.heap.count-heapStart,3,3,0)
        for (base,size) in cpu.guestStackRanges { consider(base,size,3,3,0) }
        guard let region = best else { cpu.x[0] = 1; return }
        try cpu.write(x[1],region.start,8)
        try cpu.write(x[2],region.size,8)
        let words = [region.protection,region.maximum,1,0,0,region.offset & 0xffffffff,region.offset >> 32,0,0]
        for (i,value) in words.enumerated() { try cpu.write(x[4] &+ i*4,value,4) }
        try cpu.write(x[5],words.count,4)
        try cpu.write(x[6],0,4)
        cpu.x[0] = 0
    }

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
