import Foundation

// Darwin LP64 pthread_attr_t. The record lives entirely in the guest so
// passing a copy does not depend on the address used for initialization.
// Layout and defaults: apple-oss-distributions/libpthread, src/types_internal.h
// (pthread_attr_s) and src/pthread.c (_pthread_attr_default).
private enum GuestThreadAttr {
    static let size = 64, signature = 0x54484441
    static let page = 16384, defaultStack = 512*1024
    static let defaultGuard = 1 << 28
    static let joinable = 1, detached = 2
    static let invalid = 22, unsupported = 45
}

extension UIKitGuest {
    private func threadAttributeRange(_ pointer:Int,_ size:Int) -> Bool {
        guard pointer > 0, pointer <= Int.max-size else { return false }
        if pointer >= cpu.heapBase, pointer <= cpu.heapBase+cpu.heap.count-size {
            let capacity = cpu.allocationSize(pointer)
            return capacity == 0 || capacity >= size
        }
        if pointer >= cpu.low, pointer <= cpu.low+cpu.stack.count-size { return true }
        return cpu.isGlobal(pointer,size)
    }

    func guestThreadAttributes(_ pointer:Int) throws -> (stack:Int,guardSize:Int,detached:Bool) {
        typealias Attr = GuestThreadAttr
        if pointer == 0 { return (Attr.defaultStack,Attr.page,false) }
        guard pointer & 7 == 0, threadAttributeRange(pointer,Attr.size),
              try cpu.read(pointer,8) == Attr.signature,
              try cpu.read(pointer+16,8) == 0 else { throw Stop("pthread 属性が不正です") }
        let flags = try cpu.read(pointer+40,4), state = flags & 255
        let requested = try cpu.read(pointer+24,8)
        let stack = requested == 0 ? Attr.defaultStack : requested
        let guardSize = flags & Attr.defaultGuard != 0 ? Attr.page : try cpu.read(pointer+8,8)
        guard state == Attr.joinable || state == Attr.detached,
              stack >= Attr.page, stack % Attr.page == 0,
              guardSize >= 0, guardSize % Attr.page == 0 else { throw Stop("pthread 属性値が不正です") }
        return (stack,guardSize,state == Attr.detached)
    }

    func threadAttributeCall(_ symbol:String) throws -> Bool {
        typealias Attr = GuestThreadAttr
        switch symbol {
        case "_pthread_attr_init","_pthread_attr_destroy",
             "_pthread_attr_getstacksize","_pthread_attr_setstacksize",
             "_pthread_attr_getguardsize","_pthread_attr_setguardsize",
             "_pthread_attr_getscope","_pthread_attr_setscope",
             "_pthread_attr_getdetachstate","_pthread_attr_setdetachstate": break
        default: return false
        }
        let pointer = cpu.x[0], arg = cpu.x[1]
        // pthread routines return the error number directly.
        cpu.x[0] = Attr.invalid
        guard pointer & 7 == 0, threadAttributeRange(pointer,Attr.size) else { return true }
        if symbol == "_pthread_attr_init" {
            if cpu.isGlobal(pointer,Attr.size) { try cpu.prepareGlobalWrite(pointer,size:Attr.size) }
            for offset in stride(from:8,to:Attr.size,by:8) { try cpu.write(pointer+offset,0,8) }
            // Legacy QoS, joinable, inherit scheduling, SCHED_OTHER, one guard page.
            try cpu.write(pointer+32,0x8ff,8)
            try cpu.write(pointer+40,Attr.defaultGuard | 0x010101,4)
            try cpu.write(pointer,Attr.signature,8)
            cpu.x[0] = 0
            return true
        }
        guard let current = try? guestThreadAttributes(pointer) else { return true }
        let value = arg & 0xffffffff
        switch symbol {
        case "_pthread_attr_destroy":
            try cpu.write(pointer,0,8)
        case "_pthread_attr_setstacksize":
            guard arg >= Attr.page, arg % Attr.page == 0 else { return true }
            try cpu.write(pointer+24,arg,8)
        case "_pthread_attr_setguardsize":
            guard arg >= 0, arg % Attr.page == 0 else { return true }
            try cpu.write(pointer+8,arg,8)
            try cpu.write(pointer+40,cpu.read(pointer+40,4) & ~Attr.defaultGuard,4)
        case "_pthread_attr_setscope":
            if value == 2 { cpu.x[0] = Attr.unsupported; return true }
            guard value == 1 else { return true }
        case "_pthread_attr_setdetachstate":
            guard value == Attr.joinable || value == Attr.detached else { return true }
            try cpu.write(pointer+40,value,1)
        case "_pthread_attr_getstacksize","_pthread_attr_getguardsize":
            guard threadAttributeRange(arg,8) else { return true }
            try cpu.write(arg,symbol == "_pthread_attr_getstacksize" ? current.stack : current.guardSize,8)
        case "_pthread_attr_getscope","_pthread_attr_getdetachstate":
            guard threadAttributeRange(arg,4) else { return true }
            let state = current.detached ? Attr.detached : Attr.joinable
            try cpu.write(arg,symbol == "_pthread_attr_getscope" ? 1 : state,4)
        default: return false
        }
        cpu.x[0] = 0
        return true
    }
}
