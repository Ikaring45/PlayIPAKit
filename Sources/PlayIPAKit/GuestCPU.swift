import Foundation
import GuestSIMD

final class GuestCPU {
    let image: MachImage
    var x = Array(repeating: 0, count: 32)
    var fpHigh = Array(repeating: 0, count: 32)
    var fp = Array(repeating: 0, count: 32)
    var stack = Data(count: 512*1024)
    // Bounded backing store for guest object fields, with no host pointer access.
    let heapBase = 0x600000000
    var heap = Data()
    func allocate(_ bytes:Int) throws -> Int {
        guard bytes > 0, bytes <= 512, bytes & 15 == 0, heap.count <= heapLimit - bytes else {
            throw Stop("オブジェクト用のヒープ上限")
        }
        let address = heapBase + heap.count
        heap.append(Data(count:bytes))
        objectSlots[address] = bytes
        return address
    }
    // Heap offsets and request sizes fit in 32 bits even for the largest
    // guest. Validate addresses before conversion so high bits cannot alias.
    private var allocations = [UInt32:UInt32]()
    private func heapOffset(_ address:Int) -> UInt32? {
        guard address >= heapBase, address < heapBase + heap.count else { return nil }
        return UInt32(address - heapBase)
    }
    private var objectSlots = [Int:Int]()
    func allocationSize(_ address:Int) -> Int {
        if let bytes = objectSlots[address] { return bytes }
        guard let offset = heapOffset(address), let size = allocations[offset] else { return 0 }
        return max(16,(Int(size)+15) & ~15)
    }
    func reserve(_ size:Int,alignment:Int = 16) throws -> Int {
        guard alignment > 0, alignment <= 65536, alignment.nonzeroBitCount == 1 else { throw Stop("不正なアラインメント") }
        let padding = (-heap.count) & (alignment-1)
        guard size >= 0, size <= 4<<20 else { throw Stop("ゲストメモリの確保サイズ上限") }
        guard heap.count + padding + max(16,(size+15) & ~15) <= heapLimit else { throw Stop("ゲストヒープ上限") }
        guard allocations.count < allocationLimit else { throw Stop("ゲストメモリの同時確保件数上限") }
        heap.append(Data(count:padding))
        let address = heapBase + heap.count
        heap.append(Data(count:max(16,(size+15) & ~15)))
        allocations[UInt32(address-heapBase)] = UInt32(size)
        return address
    }
    func resize(_ address:Int,_ size:Int) throws -> Int {
        if address == 0 { return try reserve(size) }
        guard let key = heapOffset(address), let old = allocations[key] else { throw Stop("再確保対象がありません") }
        let dest = try reserve(size)
        let start = address-heapBase, count = min(size,Int(old))
        let bytes = heap.subdata(in:start..<start+count)
        let offset = dest-heapBase
        heap.replaceSubrange(offset..<offset+count,with:bytes)
        try release(address)
        return dest
    }
    func release(_ address:Int) throws {
        // Never reuse guest pointers within the same session.
        if address == 0 { return }
        guard let offset = heapOffset(address), allocations.removeValue(forKey:offset) != nil else {
            throw Stop("無効なメモリ解放")
        }
    }
    // Each live stack occupies an isolated 16 MiB address slot. The rest
    // of the slot stays unmapped, including the guard below the stack.
    private(set) var low = 0x700000000
    private var parkedStacks = [Int:Data]()
    var guestStackRanges:[(Int,Int)] {
        [(low,stack.count)] + parkedStacks.map { ($0.key,$0.value.count) }
    }
    func newStack(_ base:Int,size:Int) {
        parkedStacks[base] = Data(count:size)
    }
    func releaseStack(_ base:Int) { parkedStacks.removeValue(forKey:base) }

    // Non-local returns are confined to one interpreter frame. A worker's
    // root frame survives a scheduling yield via exchange(_:). Nested Swift
    // callbacks must unwind normally before their caller can jump again.
    struct JumpPoint {
        let token:Int, base:Int
        let saved:[Int], doubles:[Int]
    }
    private var jumps = [Int:JumpPoint]()
    private var jumpSerial = 0
    func jumpCall(_ symbol:String) throws {
        let buffer = x[0]
        guard interpreterDepth > 0, buffer != 0 else { throw Stop("ゲストのジャンプバッファが不正です") }
        if symbol == "_sigsetjmp" || symbol == "_setjmp" || symbol == "__setjmp" {
            guard jumps.count < 128 || jumps[buffer] != nil,
                  x[31] >= low, x[31] <= low+stack.count, image.containsInstruction(x[30]) else {
                throw Stop("ゲストのジャンプ位置を保存できません")
            }
            // The guest has no signal delivery or mutable signal mask.
            // Only an opaque marker is placed in the guest's buffer.
            jumpSerial += 1
            try write(buffer,jumpSerial,8)
            jumps[buffer] = JumpPoint(token:jumpSerial,base:low,saved:Array(x[19...31]),doubles:Array(fp[8...15]))
            x[0] = 0
        } else {
            guard let point = jumps[buffer], point.base == low, try read(buffer,8) == point.token,
                  x[31] >= low, x[31] <= point.saved[12] else {
                throw Stop("失効したジャンプ位置またはゲストの実行範囲外です")
            }
            let result = x[1] & 0xffffffff
            x.replaceSubrange(19...31,with:point.saved)
            fp.replaceSubrange(8...15,with:point.doubles)
            reservation = nil
            continuation = x[30]
            x[0] = result == 0 ? 1 : result
        }
    }
    struct Registers {
        var jumps = [Int:JumpPoint]()
        var x = [Int](repeating:0,count:32)
        var fp = [Int](repeating:0,count:32)
        var high = [Int](repeating:0,count:32)
        var pc = 0, base = 0
        var zero = false, negative = false, carry = false, overflow = false
        var continuation:Int?
    }
    func exchange(_ state:inout Registers) throws {
        guard let next = parkedStacks.removeValue(forKey:state.base) else { throw Stop("スレッドのスタックがありません") }
        parkedStacks[low] = stack
        stack = next
        swap(&low,&state.base)
        exchangeRegisters(&state)
    }
    // The main queue can keep using the same guest stack while parked.
    // Only its register file is exchanged at a host frame boundary.
    func exchangeRegisters(_ state:inout Registers) {
        swap(&jumps,&state.jumps)
        swap(&x,&state.x)
        swap(&fp,&state.fp)
        swap(&fpHigh,&state.high)
        swap(&pc,&state.pc)
        swap(&zero,&state.zero)
        swap(&negative,&state.negative)
        swap(&carry,&state.carry)
        swap(&overflow,&state.overflow)
        swap(&continuation,&state.continuation)
        // Another guest thread can modify memory before we resume.
        reservation = nil
    }
    var nextThreadTick = Int.max
    var onThreadTick:(() throws -> Void)?
    private(set) var atWorkerRoot = false
    private(set) var interpreterDepth = 0
    let executionLimit:Int
    // Keep collection/metadata quotas independent from compact object slots.
    let objectLimit:Int
    let handleLimit:Int
    let allocationLimit:Int
    let heapLimit:Int
    var pc = 0, steps = 0
    var startup = false, startupSteps = 0
    // Keep the diagnostic clock monotonic. A new host event may get a
    // fresh budget only after control has returned from the interpreter.
    private(set) var eventStart = 0
    func beginUIEvent() throws {
        guard !startup, interpreterDepth == 0, low == 0x700000000 else {
            throw Stop("処理中のゲストイベントには再入できません")
        }
        eventStart = steps
    }
    var frameworkCalls = [String:Int]()
    var zero = false, negative = false, carry = false, overflow = false
    init(_ image: MachImage) {
        self.image = image
        let large = image.bytes.count >= 32<<20
        // Object slots and guest malloc share an append-only arena. A large
        // executable can retain several generations of parsed collections.
        // This is a ceiling only. Data grows as guest allocations are made.
        let extended = image.bytes.count >= 128<<20
        executionLimit = large ? 112_000_000 : 500_000
        objectLimit = large ? 49152 : 8192
        handleLimit = extended ? 196608 : (large ? 98304 : 8192)
        heapLimit = extended ? 128<<20 : (large ? 64<<20 : 16<<20)
        // Spend the saved record space only on extended images. Keep the
        // smaller guests' limits and all byte limits unchanged.
        allocationLimit = heapLimit / (extended ? 128 : 256)
        // Account for local copies and zero fills across the whole session.
        // An extended arena can process up to its own size. This does not
        // affect HTTP, any per-call limit or the budget for other guests.
        if extended { remainingTransfer = heapLimit }
        x[31] = low + stack.count - 256
    }
    var reservation:(address:Int,size:Int)?
    var remainingTransfer = 32 << 20
    // Each page overlays 4 KiB of image bytes. 256 preserves the original byte.
    private final class GlobalPage {
        var values = [UInt16](repeating:256,count:4096)
    }
    private var globals = [Int:GlobalPage]()
    var continuation: Int?
    var ivarOffsets = [Int:Int]()
    func isGlobal(_ a: Int, _ size: Int) -> Bool {
        for key in ["__data","__bss","__common"] {
            if let s = image.sections[key], a >= s.address && a <= s.address+s.size-size { return true }
        }
        return false
    }
    private func isCrashInfo(_ a:Int,_ size:Int) -> Bool {
        guard let record = image.sections["crashpad_info"] else { return false }
        return a >= record.address && a <= record.address+record.size-size
    }
    // Only change permissions on file-backed, initially writable guest data.
    // No host page permissions or executable mappings are involved.
    private(set) var readOnlyDataPages = Set<Int>()
    // Anonymous pages share the guest heap budget but cannot be freed
    // or resized as malloc allocations. -1 denotes a hole left by munmap.
    private(set) var anonymousPages = [Int:Int]()
    func mapAnonymous(_ length:Int,_ access:Int) throws -> Int {
        guard length > 0, length <= 4<<20, [0,1,3].contains(access) else { throw Stop("不正な匿名領域") }
        let bytes = (length+16383) & ~16383
        let start = try reserve(bytes,alignment:16384)
        allocations[UInt32(start-heapBase)] = nil
        for page in stride(from:start,to:start+bytes,by:16384) { anonymousPages[page] = access }
        return start
    }
    func changeAnonymousPages(_ start:Int,_ length:Int,_ access:Int) -> Bool {
        guard start >= heapBase, start & 16383 == 0, length > 0, length <= heap.count,
              [-1,0,1,3].contains(access) else { return false }
        let bytes = (length+16383) & ~16383
        guard start-heapBase <= heap.count-bytes else { return false }
        let pages = stride(from:start,to:start+bytes,by:16384)
        guard pages.allSatisfy({ (anonymousPages[$0] ?? -1) >= 0 }) else { return false }
        for page in pages { anonymousPages[page] = access }
        return true
    }
    private func checkHeapAccess(_ address:Int,_ size:Int,_ requested:Int) throws {
        if anonymousPages.isEmpty { return }
        let first = address & ~16383, last = (address+size-1) & ~16383
        if (anonymousPages[first] ?? 3) < requested || (last != first && (anonymousPages[last] ?? 3) < requested) {
            throw Stop("ゲスト匿名ページのアクセス違反")
        }
    }
    func protectData(_ address:Int,_ length:Int,_ access:Int) -> Int {
        guard address >= 0, address & 16383 == 0, length > 0, length <= Int.max-16383,
              access & ~7 == 0 else { return 22 }
        if address >= heapBase {
            guard access == 0 || access == 1 || access == 3 else { return 13 }
            return changeAnonymousPages(address,length,access) ? 0 : 12
        }
        guard access == 1 || access == 3 else { return 13 }
        let bytes = (length+16383) & ~16383
        guard let data = image.mappedSection(header:image.base,segment:"__DATA",name:"__data"),
              address >= data.address, address-data.address <= data.size-bytes,
              let region = image.segments.first(where:{address >= $0.address && address-$0.address <= $0.size-bytes}),
              let flags = image.guestProtection[region.address], flags.current == 3, flags.maximum & 3 == 3
        else { return 12 }
        let pages = stride(from:address,to:address+bytes,by:16384)
        if access == 1 { readOnlyDataPages.formUnion(pages) }
        else { readOnlyDataPages.subtract(pages) }
        return 0
    }
    private func checkDataWrite(_ address:Int,_ size:Int) throws {
        if readOnlyDataPages.isEmpty { return }
        if readOnlyDataPages.contains(address & ~16383) ||
            readOnlyDataPages.contains((address+size-1) & ~16383) {
            throw Stop("読み取り専用のゲストページへの書き込み")
        }
    }
    // Reserve every page before a multiword initializer changes any bytes.
    // Only the guest's writable section overlay is ever modified.
    func prepareGlobalWrite(_ address:Int, size:Int) throws {
        guard (1...4096).contains(size), address > 0, address <= Int.max - size,
              isGlobal(address,size) else { throw Stop("ゲストの静的領域外への書き込み") }
        try checkDataWrite(address,size)
        let pages = (address>>12)...((address+size-1)>>12)
        let needed = pages.filter { globals[$0] == nil }
        guard globals.count + needed.count <= 2048 else { throw Stop("ゲスト変数の容量超過") }
        for key in needed { globals[key] = GlobalPage() }
    }

    func read(_ a: Int, _ size: Int) throws -> Int {
        if a >= heapBase && a <= heapBase+heap.count-size {
            try checkHeapAccess(a,size,1)
            var v = 0
            for i in 0..<size { v |= Int(heap[a-heapBase+i]) << (i*8) }
            return v
        }
        if a >= low && a <= low+stack.count-size {
            var v = 0
            for i in 0..<size { v |= Int(stack[a-low+i]) << (i*8) }
            return v
        }
        // A pointer passed between threads may address the caller's stack.
        if a >= 0x700000000, let other = parkedStacks[a & ~0xffffff] {
            let offset = a & 0xffffff
            guard offset <= other.count-size else { throw Stop("スタック外の読み込み") }
            var v = 0
            for i in 0..<size { v |= Int(other[offset+i]) << (8*i) }
            return v
        }
        if size == 4, let offset = ivarOffsets[a] { return offset }
        let info = isCrashInfo(a,size)
        if info || isGlobal(a,size) {
            let s = image.sections["__data"]
            let raw = try (info || (s != nil && a >= s!.address && a <= s!.address+s!.size-size)) ? image.load(a,size) : 0
            var v = 0
            for i in 0..<size {
                let saved = globals[(a+i)>>12]?.values[(a+i)&4095] ?? 256
                let byte = saved == 256 ? UInt8(truncatingIfNeeded:raw >> (i*8)) : UInt8(saved)
                v |= Int(byte) << (i*8)
            }
            return v
        }
        return try image.load(a,size)
    }
    func write(_ a: Int, _ v: Int, _ size: Int) throws {
        if let r = reservation, a < r.address &+ r.size, a &+ size > r.address { reservation = nil }
        if a >= heapBase && a <= heapBase+heap.count-size {
            try checkHeapAccess(a,size,3)
            for i in 0..<size { heap[a-heapBase+i] = UInt8(truncatingIfNeeded:v >> (8*i)) }
            return
        }
        if isGlobal(a,size) || isCrashInfo(a,size) {
            try checkDataWrite(a,size)
            let pages = (a>>12)...((a+size-1)>>12)
            for key in pages where globals[key] == nil {
                guard globals.count < 2048 else { throw Stop("ゲスト変数の容量超過") }
                globals[key] = GlobalPage()
            }
            for i in 0..<size {
                globals[(a+i)>>12]?.values[(a+i)&4095] = UInt16((v >> (i*8)) & 255)
            }
            return
        }
        if a >= 0x700000000, let bytes = parkedStacks[a & ~0xffffff]?.count {
            let offset = a & 0xffffff
            guard offset <= bytes-size else { throw Stop("スタック外への書き込み") }
            for i in 0..<size { parkedStacks[a & ~0xffffff]?[offset+i] = UInt8(truncatingIfNeeded:v >> (i*8)) }
            return
        }
        guard a >= low && a <= low+stack.count-size else { throw Stop("スタック外への書き込み") }
        for i in 0..<size { stack[a-low+i] = UInt8(truncatingIfNeeded: v >> (i*8)) }
    }
    func condition(_ code: Int) -> Bool {
        let yes = [zero,carry,negative,overflow,carry && !zero,negative == overflow,!zero && negative == overflow,true][code>>1]
        return code & 1 == 0 || code == 15 ? yes : !yes
    }
    // FMINNM and FMAXNM use the numeric operand when one input is a quiet NaN.
    // Quiet signalling NaNs first, and order signed zeros independently of the host.
    private func extremum<T:BinaryFloatingPoint>(_ a:T,_ b:T,minimum:Bool) -> T {
        if a.isSignalingNaN { return a + a }
        if b.isSignalingNaN { return b + b }
        if a.isNaN { return b.isNaN ? a : b }
        if b.isNaN { return a }
        if a == 0 && b == 0 && a.sign != b.sign { return minimum ? -T.zero : T.zero }
        return (minimum ? a < b : a > b) ? a : b
    }
    private func packedExtremum(_ lhs:Int,_ rhs:Int,doubles:Bool,minimum:Bool) -> Int {
        if doubles {
            let a = Double(bitPattern:UInt64(truncatingIfNeeded:lhs))
            let b = Double(bitPattern:UInt64(truncatingIfNeeded:rhs))
            return Int(truncatingIfNeeded:extremum(a,b,minimum:minimum).bitPattern)
        }
        var result = 0
        for shift in [0,32] {
            let a = Float(bitPattern:UInt32(truncatingIfNeeded:lhs >> shift))
            let b = Float(bitPattern:UInt32(truncatingIfNeeded:rhs >> shift))
            result |= Int(extremum(a,b,minimum:minimum).bitPattern) << shift
        }
        return result
    }
    private func saturatedInteger(_ value:Double,wide:Bool,unsigned:Bool) -> Int {
        if value.isNaN { return 0 }
        if unsigned {
            if value <= 0 { return 0 }
            if value >= (wide ? Double(UInt64.max) : Double(UInt32.max)) { return wide ? -1 : 0xffffffff }
            return Int(truncatingIfNeeded:UInt64(value))
        }
        let lower = wide ? Int.min : Int(Int32.min)
        let upper = wide ? Int.max : Int(Int32.max)
        if value <= Double(lower) { return lower }
        if value >= Double(upper) { return upper }
        return Int(value)
    }
    private func packedInteger(_ word:Int,doubles:Bool,unsigned:Bool) -> Int {
        if doubles {
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:word))
            return saturatedInteger(value,wide:true,unsigned:unsigned)
        }
        var result = 0
        for shift in [0,32] {
            let value = Float(bitPattern:UInt32(truncatingIfNeeded:word >> shift))
            let integer = saturatedInteger(Double(value),wide:false,unsigned:unsigned)
            result |= (integer & 0xffffffff) << shift
        }
        return result
    }
    func execute(_ entry: Int, call: (String) throws -> Void) throws {
        pc = entry
        x[30] = 0
        try resume(worker:false,call:call)
    }

    // A worker can pause only between instructions in its outer interpreter.
    // Nested guest calls must return to the Swift helper that made them.
    var pauseMain = false
    func resume(worker:Bool,mainBlock:Bool = false,call:(String) throws -> Void) throws {
        interpreterDepth += 1
        var parentJumps = [Int:JumpPoint]()
        if !worker && !mainBlock { swap(&jumps,&parentJumps) }
        defer {
            if !worker && !mainBlock { swap(&jumps,&parentJumps) }
            if mainBlock && !pauseMain { jumps.removeAll() }
            interpreterDepth -= 1
        }
        let previous = atWorkerRoot
        atWorkerRoot = worker
        defer { atWorkerRoot = previous }
        while pc != 0 {
            if steps >= nextThreadTick {
                if worker { return }
                if low == 0x700000000 { try onThreadTick?() }
            }
            steps += 1
            if startup {
                guard steps <= 32_000_000 else { throw Stop("初期化の3200万命令上限") }
            } else if steps-max(startupSteps,eventStart) > executionLimit { throw Stop("実行上限 \(executionLimit) 命令に達しました") }
            if let address = image.links[pc], let name = image.imports[pc] {
                frameworkCalls[name,default:0] += 1
                pc = address
                continue
            }
            if let name = image.imports[pc] {
                try call(name)
                pc = continuation ?? x[30]
                continuation = nil
                // Retire the import exactly once, including tail calls.
                if mainBlock && pauseMain { return }
                continue
            }
            let op = try image.load(pc,4)
            let d = op & 31, n = op >> 5 & 31, m = op >> 16 & 31
            let wide = op >> 31 == 1, mask = wide ? -1 : 0xffffffff
            let a = n == 31 ? 0 : x[n], b = m == 31 ? 0 : x[m]
            let here = pc
            pc &+= 4
            func signed(_ v: Int, _ width: Int) -> Int { (v << (64-width)) >> (64-width) }
            func set(_ value: Int) { if d != 31 { x[d] = value & mask } }
            switch op {
            case 0xd503201f,0xd503245f,0xd503233f,0xd50323bf: break
            // DMB, DSB and ISB. Guest contexts are serialized. All prior
            // accesses have finished, and the next instruction is fetched
            // from the image only after the current one retires.
            case _ where op & 0xfffff0ff == 0xd50330bf: break
            case _ where op & 0xfffff0ff == 0xd503309f && op & 0x300 != 0: break
            case 0xd5033fdf: break
            // The guest can save/restore condition flags around a calculation.
            // Only the four defined bits are observable through NZCV.
            case _ where op & 0xffffffe0 == 0xd53b4200:
                let bits = (negative ? 8 : 0) | (zero ? 4 : 0) | (carry ? 2 : 0) | (overflow ? 1 : 0)
                set(bits << 28)
            case _ where op & 0xffffffe0 == 0xd51b4200:
                let bits = d == 31 ? 0 : x[d] >> 28
                negative = bits & 8 != 0
                zero = bits & 4 != 0
                carry = bits & 2 != 0
                overflow = bits & 1 != 0
            case _ where op & 0xffffcc00 == 0x4e284800:
                var lanes = [UInt64(truncatingIfNeeded:fp[d]), UInt64(truncatingIfNeeded:fpHigh[d])]
                guard guest_aesd(&lanes,UInt64(truncatingIfNeeded:fp[n]),UInt64(truncatingIfNeeded:fpHigh[n]),Int32((op>>12) & 3)) != 0
                else { throw Stop("この CPU は AESD に非対応です") }
                fp[d] = Int(truncatingIfNeeded:lanes[0])
                fpHigh[d] = Int(truncatingIfNeeded:lanes[1])
            case 0xd65f03c0: pc = x[30]
            case _ where op & 0x1fe0fc00 == 0x1a000000:
                // ADC/ADCS and SBC/SBCS. For subtraction C means no borrow.
                // Compute modulo the register width, including when Rd is ZR.
                let lhs = a & mask
                let rhs = (op & 0x40000000 != 0 ? ~b : b) & mask
                let incoming = carry
                let sum = (lhs &+ rhs &+ (incoming ? 1 : 0)) & mask
                if op & 0x20000000 != 0 {
                    let sign = wide ? Int.min : 0x80000000
                    zero = sum == 0
                    negative = sum & sign != 0
                    carry = UInt(bitPattern:sum) < UInt(bitPattern:lhs) || (incoming && sum == lhs)
                    overflow = (lhs ^ sum) & (rhs ^ sum) & sign != 0
                }
                set(sum)
            case _ where op & 0xfffffc1f == 0xd61f0000 || op & 0xfffffc1f == 0xd63f0000:
                if op & 0x200000 != 0 { x[30] = pc }
                pc = a
            case _ where op & 0x7c000000 == 0x14000000:
                if wide { x[30] = pc }
                pc = here &+ (signed(op,26)*4)
            case _ where op & 0xff000010 == 0x54000000:
                if condition(op & 15) { pc = here &+ (signed(op>>5,19)*4) }
            case _ where op & 0x7e000000 == 0x34000000:
                if ((d == 31 ? 0 : x[d] & mask) != 0) == (op & 0x1000000 != 0) {
                    pc = here &+ (signed(op>>5,19)*4)
                }
            case _ where op & 0x7e000000 == 0x36000000:
                let bit = (wide ? 32 : 0) + (op>>19 & 31)
                if ((d == 31 ? 0 : x[d]) >> bit & 1) == op>>24 & 1 { pc = here &+ (signed(op>>5,14)*4) }
            case _ where op & 0x1f000000 == 0x10000000:
                let imm = signed((op>>5 & 0x7ffff)*4 + (op>>29 & 3),21)
                if d != 31 { x[d] = wide ? (here & ~4095) &+ (imm<<12) : here &+ imm }
            case _ where op & 0x1f800000 == 0x12800000:
                let shift = (op>>21 & 3)*16, value = (op>>5 & 65535)<<shift
                switch op>>29 & 3 {
                case 0: set(~value)
                case 2: set(value)
                case 3: set(x[d] & ~(65535<<shift) | value)
                default: throw Stop("不正なMOV")
                }
            case _ where op & 0x1f800000 == 0x12000000:
                // ARM logical immediate: rotate a run of bits and replicate it.
                let s = op>>10 & 63, r = op>>16 & 63
                let descriptor = ((op>>22 & 1)<<6) | (~s & 63)
                let width = 1 << (63 - descriptor.leadingZeroBitCount)
                guard width >= 2, width <= (wide ? 64 : 32), (s & (width-1)) != width-1 else { throw Stop("logical immediate 不正") }
                var value = 0
                for bit in 0..<(wide ? 64 : 32) where (bit+r) % width <= s % width { value |= 1 << bit }
                switch op>>29 & 3 {
                case 0: set(a & value)
                case 1: set(a | value)
                case 2: set(a ^ value)
                default:
                    let result = a & value
                    set(result)
                    zero = result == 0
                    negative = result & (1 << (wide ? 63 : 31)) != 0
                    carry = false
                    overflow = false
                }
            case _ where op & 0xfffffc00 == 0xc89ffc00:
                try write(x[n],d == 31 ? 0 : x[d],8)
            case _ where op & 0xffe0fc00 == 0xcb808000:
                set(a &- (b >> 32))
            case _ where op & 0xffe0fc00 == 0x8b20c000:
                set(x[n] &+ signed(b,32))
            case _ where op & 0xffe0fc00 == 0x9bc07c00:
                set(Int(bitPattern:UInt(bitPattern:a).multipliedFullWidth(by:UInt(bitPattern:b)).high))
            case _ where op & 0xffe0fc00 == 0x9b407c00:
                set(a.multipliedFullWidth(by:b).high)
            case _ where op & 0xff600000 == 0x9b200000:
                let signedOperands = op & 0x800000 == 0
                let left = signedOperands ? signed(a,32) : a & 0xffffffff
                let right = signedOperands ? signed(b,32) : b & 0xffffffff
                let accumulator = op>>10 & 31
                let c = accumulator == 31 ? 0 : x[accumulator]
                set(op & 0x8000 == 0 ? c &+ (left &* right) : c &- (left &* right))
            case _ where op & 0x7fe00000 == 0x1b000000:
                let accumulator = op>>10 & 31
                let v = accumulator == 31 ? 0 : x[accumulator]
                set(op & 0x8000 == 0 ? v &+ (a &* b) : v &- (a &* b))
            case _ where op & 0x7fe0f800 == 0x1ac00800:
                if b & mask == 0 { set(0) }
                else if op & 0x400 != 0 {
                    let lhs = signed(a,wide ? 64 : 32), rhs = signed(b,wide ? 64 : 32)
                    set(lhs.dividedReportingOverflow(by:rhs).partialValue)
                } else { set(Int(bitPattern:UInt(bitPattern:a & mask) / UInt(bitPattern:b & mask))) }
            case _ where op & 0x7fe0f000 == 0x1ac02000:
                let width = wide ? 64 : 32
                let shift = b & (width-1)
                let u = UInt(bitPattern:a & mask)
                switch (op>>10) & 3 {
                case 0: set(a << shift)
                case 1: set(Int(bitPattern:u >> shift))
                case 2: set(signed(a,width) >> shift)
                default: set(Int(bitPattern:(u >> shift) | (u << (width-shift))))
                }
            case _ where op & 0x7ffffc00 == 0x5ac00400:
                set(((a & 0x00ff00ff00ff00ff) << 8) | ((a >> 8) & 0x00ff00ff00ff00ff))
            case _ where op & 0x7ffffc00 == 0x5ac00800:
                let lo = UInt32(truncatingIfNeeded:a).byteSwapped
                let hi = UInt32(truncatingIfNeeded:a>>32).byteSwapped
                set(Int(lo) | (Int(hi)<<32))
            case _ where op & 0xfffffc00 == 0xdac00c00: set(a.byteSwapped)
            case _ where op & 0x7ffffc00 == 0x5ac01000:
                set(wide ? a.leadingZeroBitCount : UInt32(truncatingIfNeeded:a).leadingZeroBitCount)
            case _ where op & 0x7ffffc00 == 0x5ac00000:
                var reversed = 0
                for bit in 0..<(wide ? 64 : 32) { reversed = (reversed << 1) | ((a >> bit) & 1) }
                set(reversed)
            case _ where op & 0x3fe00800 == 0x1a800000:
                let other = op & 0x40000000 == 0 ? b : ~b
                set(condition(op>>12 & 15) ? a : other &+ (op >> 10 & 1))
            case _ where op & 0x3fe00410 == 0x3a400000:
                if condition(op>>12 & 15) {
                    let u = a & mask, rhs = op & 0x800 != 0 ? m : (b & mask)
                    let sub = op & 0x40000000 != 0
                    let v = (sub ? u &- rhs : u &+ rhs) & mask
                    zero = v == 0
                    negative = v & (1 << (wide ? 63 : 31)) != 0
                    carry = sub ? UInt(bitPattern:u) >= UInt(bitPattern:rhs) : UInt(bitPattern:v) < UInt(bitPattern:u)
                    let sign = 1 << (wide ? 63 : 31)
                    overflow = ((u ^ rhs) & sign != 0) == sub && (u ^ v) & sign != 0
                } else {
                    negative = op & 8 != 0
                    zero = op & 4 != 0
                    carry = op & 2 != 0
                    overflow = op & 1 != 0
                }
            case _ where op & 0x7fa00000 == 0x13800000:
                let width = wide ? 64 : 32, amount = op >> 10 & 63
                guard amount < width else { throw Stop("不正な EXTR シフト") }
                let lower = UInt(bitPattern:b & mask) >> amount
                set(Int(bitPattern:lower) | (a << (width-amount)))
            case _ where op & 0x7f800000 == 0x13000000 || op & 0x7f800000 == 0x33000000 || op & 0x7f800000 == 0x53000000:
                let r = op>>16 & 63, s = op>>10 & 63, bits = wide ? 64 : 32
                guard r < bits, s < bits else { throw Stop("ビット範囲不正") }
                let base = op & 0x60000000 == 0x20000000 ? x[d] : 0
                let width = s >= r ? s-r+1 : s+1
                let k = s >= r ? 0 : bits-r
                let fieldMask = Int(bitPattern:UInt.max >> (64-width)) << k
                let value = s >= r ? Int(bitPattern:UInt(bitPattern:a) >> r) : a << k
                let field = (base & ~fieldMask) | (value & fieldMask)
                set(op & 0x60000000 == 0 ? signed(field,width+k) : field)
            case _ where op & 0x1f000000 == 0x0a000000:
                let width = wide ? 64 : 32, shift = op>>10 & 63
                guard shift < width else { throw Stop("不正なシフト") }
                let u = UInt(bitPattern:b & mask)
                var right:Int
                switch (op>>22) & 3 {
                case 0: right = b << shift
                case 1: right = Int(bitPattern:u >> shift)
                case 2: right = signed(b,width) >> shift
                default: right = Int(bitPattern:(u >> shift) | (u << (width-shift)))
                }
                if op & 0x200000 != 0 { right = ~right }
                switch (op>>29) & 3 {
                case 0: set(a & right)
                case 1: set(a | right)
                case 2: set(a ^ right)
                default:
                    let value = a & right & mask
                    zero = value == 0
                    negative = value & (1 << (width-1)) != 0
                    carry = false
                    overflow = false
                    set(value)
                }
            case _ where op & 0x1f000000 == 0x11000000 || op & 0x1f000000 == 0x0b000000:
                let immediate = op & 0x10000000 != 0
                let extended = !immediate && op & 0x200000 != 0
                let left = (immediate || extended ? x[n] : a) & mask
                let right:Int
                if immediate { right = (op>>10 & 4095) << (op & 0x400000 == 0 ? 0 : 12) }
                else if extended {
                    let width = 8 << (op>>13 & 3), shift = op>>10 & 7
                    guard shift <= 4 else { throw Stop("不正な拡張シフト") }
                    let value = op & 0x8000 == 0 ? b & Int(bitPattern:UInt.max >> (64-width)) : signed(b,width)
                    right = (value << shift) & mask
                } else {
                    let shift = op>>10 & 63
                    guard wide || shift < 32 else { throw Stop("不正なシフト") }
                    switch op>>22 & 3 {
                    case 0: right = (b << shift) & mask
                    case 1: right = Int(bitPattern:UInt(bitPattern:b & mask) >> shift)
                    case 2: right = (signed(b,wide ? 64 : 32) >> shift) & mask
                    default: throw Stop("不正なシフト種別")
                    }
                }
                let sub = op & 0x40000000 != 0
                let result = (sub ? left &- right : left &+ right) & mask
                if op & 0x20000000 != 0 {
                    let sign = 1 << (wide ? 63 : 31)
                    zero = result == 0
                    negative = result & sign != 0
                    carry = sub ? UInt(bitPattern:left) >= UInt(bitPattern:right) : UInt(bitPattern:result) < UInt(bitPattern:left)
                    overflow = ((left ^ right) & sign != 0) == sub && (left ^ result) & sign != 0
                    set(result)
                } else if immediate || extended { x[d] = result } else { set(result) }
            case _ where op & 0x3fff7c00 == 0x085f7c00:
                let size = 1 << (op>>30)
                let value = try read(x[n],size)
                reservation = (x[n],size)
                if d != 31 { x[d] = value }
            case _ where op & 0x3fe07c00 == 0x08007c00:
                let size = 1 << (op>>30)
                let success = reservation?.address == x[n] && reservation?.size == size
                reservation = nil
                if success { try write(x[n],d == 31 ? 0 : x[d],size) }
                if m != 31 { x[m] = success ? 0 : 1 }
            case _ where op & 0xfffff0ff == 0xd503305f: reservation = nil
            case _ where op & 0x3fbffc00 == 0x089ffc00:
                // LDAR/STLR. Guest execution is serialized.
                let size = 1 << (op >> 30)
                if op & 0x400000 != 0 {
                    let value = try read(x[n],size)
                    if d != 31 { x[d] = value }
                } else { try write(x[n],d == 31 ? 0 : x[d],size) }
            case _ where op & 0x3a000000 == 0x28000000:
                let simd = op & 0x4000000 != 0
                let size = simd ? (4 << (op>>30)) : (wide ? 8 : 4)
                guard size <= 16 else { throw Stop("未対応のベクトル転送") }
                let mode = op>>23 & 3, delta = signed(op>>15,7)*size
                let address = x[n] &+ (mode == 1 ? 0 : delta)
                for (i,r) in [d,op>>10 & 31].enumerated() {
                    let pos = address &+ (i*size)
                    if size == 16 {
                        if op & 0x400000 != 0 {
                            fp[r] = try read(pos,8)
                            fpHigh[r] = try read(pos &+ 8,8)
                        } else {
                            try write(pos,fp[r],8)
                            try write(pos &+ 8,fpHigh[r],8)
                        }
                    } else if op & 0x400000 != 0 {
                        let value = try read(pos,size)
                        if simd { fp[r] = value; fpHigh[r] = 0 } else if r != 31 { x[r] = value }
                    } else { try write(pos,simd ? fp[r] : (r == 31 ? 0 : x[r]),size) }
                }
                if mode == 1 || mode == 3 { x[n] &+= delta }
            // PRFM (register, unsigned or literal) and PRFUM (unscaled)
            // encode a cache hint in Rt, not a destination register. Decode
            // them before general loads, even for an unmapped hint address.
            case _ where op & 0xffe00c00 == 0xf8a00800 || op & 0xffc00000 == 0xf9800000 ||
                         op & 0xff000000 == 0xd8000000 || op & 0xffe00c00 == 0xf8800000:
                break
            case _ where op & 0x3ba04c00 == 0x38204800 || op & 0x3fa04c00 == 0x38a04800 || op & 0xffa04c00 == 0x3ca04800:
                let simd = op & 0x4000000 != 0
                let size = simd && op & 0x800000 != 0 ? 16 : 1 << (op>>30)
                let index:Int
                switch (op>>13) & 7 {
                case 2: index = b & 0xffffffff
                case 6: index = signed(b,32)
                default: index = b
                }
                let address = x[n] &+ (index &* (op & 4096 != 0 ? size : 1))
                if size == 16 {
                    if op & 0x400000 != 0 {
                        fp[d] = try read(address,8)
                        fpHigh[d] = try read(address &+ 8,8)
                    } else {
                        try write(address,fp[d],8)
                        try write(address &+ 8,fpHigh[d],8)
                    }
                } else if op & 0x800000 != 0 {
                    let value = signed(try read(address,size),size*8)
                    if d != 31 { x[d] = op & 0x400000 == 0 ? value : (value & 0xffffffff) }
                } else if op & 0x400000 != 0 {
                    let value = try read(address,size)
                    if simd { fp[d] = value; fpHigh[d] = 0 }
                    else if d != 31 { x[d] = value }
                } else { try write(address,simd ? fp[d] : (d == 31 ? 0 : x[d]),size) }
            case _ where op & 0xff800000 == 0x3d800000 || op & 0xffa00000 == 0x3c800000:
                let scaled = op & 0x1000000 != 0
                let mode = scaled ? 0 : op>>10 & 3
                guard mode != 2 else { throw Stop("未対応の SIMD アドレス指定") }
                let offset = scaled ? (op>>10 & 4095)*16 : signed(op>>12,9)
                let address = x[n] &+ (mode == 1 ? 0 : offset)
                if mode == 1 || mode == 3 { x[n] &+= offset }
                if op & 0x400000 != 0 {
                    fp[d] = try read(address,8)
                    fpHigh[d] = try read(address &+ 8,8)
                } else {
                    try write(address,fp[d],8)
                    try write(address &+ 8,fpHigh[d],8)
                }
            case _ where op & 0x3b000000 == 0x39000000 || op & 0x3b200000 == 0x38000000:
                let size = 1 << (op>>30), simd = op & 0x4000000 != 0
                let scaled = op & 0x1000000 != 0, mode = scaled ? 0 : (op>>10 & 3)
                let delta = scaled ? (op>>10 & 4095)*size : signed(op>>12,9)
                let address = x[n] &+ (mode == 1 ? 0 : delta)
                if op>>22 & 3 == 0 {
                    try write(address,simd ? fp[d] : (d == 31 ? 0 : x[d]),size)
                } else {
                    let v = try read(address,size)
                    if simd { fp[d] = v; fpHigh[d] = 0 }
                    else if d != 31 { x[d] = op & 0x800000 != 0 ? signed(v,size*8) : v }
                }
                if mode == 1 || mode == 3 { x[n] &+= delta }
            case _ where op & 0xff000000 == 0x58000000:
                if d != 31 { x[d] = try read(here &+ (signed(op>>5,19)*4),8) }
            case _ where op & 0xbffffc00 == 0x0e20a800:
                func negativeMask(_ lane:Int) -> Int {
                    var value = 0
                    for bit in stride(from:0,to:64,by:8) where (lane >> bit) & 128 != 0 { value |= 255 << bit }
                    return value
                }
                fp[d] = negativeMask(fp[n])
                fpHigh[d] = op & 0x40000000 == 0 ? 0 : negativeMask(fpHigh[n])
            // XTN/XTN2. Read both halves first since Vd may alias Vn.
            // Each destination element gets the low bits without saturation.
            case _ where op & 0xbf3ffc00 == 0x0e212800 && op & 0xc00000 != 0xc00000:
                let width = 8 << ((op >> 22) & 3)
                let mask = (1 << width)-1
                var result = 0
                for index in 0..<(64/width) {
                    let bit = index*width*2
                    let source = bit < 64 ? fp[n] : fpHigh[n]
                    result |= ((source >> (bit & 63)) & mask) << (index*width)
                }
                if op & 0x40000000 == 0 { fp[d] = result; fpHigh[d] = 0 }
                else { fpHigh[d] = result }
            case _ where op & 0xbffffc00 == 0x0e617800:
                let raw = op & 0x40000000 == 0 ? fp[n] : fpHigh[n]
                func widen(_ bits:Int) -> Int {
                    Int(truncatingIfNeeded:Double(Float(bitPattern:UInt32(truncatingIfNeeded:bits))).bitPattern)
                }
                fp[d] = widen(raw)
                fpHigh[d] = widen(raw >> 32)
            case _ where op & 0xbffffc00 == 0x0e616800:
                func narrow(_ bits:Int) -> Int {
                    Int(Float(Double(bitPattern:UInt64(truncatingIfNeeded:bits))).bitPattern)
                }
                let pair = narrow(fp[n]) | (narrow(fpHigh[n]) << 32)
                if op & 0x40000000 == 0 { fp[d] = pair; fpHigh[d] = 0 }
                else { fpHigh[d] = pair }
            // Interleaved LD2/3/4 and ST2/3/4, with optional post-index.
            case _ where op & 0xbf203000 == 0x0c000000 && op & 0xc000 != 0xc000:
                let fields = 4 - (op >> 14 & 3), size = 1 << (op >> 10 & 3)
                let span = op & 0x40000000 == 0 ? 8 : 16
                let post = op & 0x800000 != 0, load = op & 0x400000 != 0
                guard (post || m == 0), size < span else { throw Stop("不正なベクトル構造体転送") }
                let base = x[n]
                for field in 0..<fields {
                    let r = (d+field) & 31
                    var low = 0, high = 0
                    for byte in stride(from:0,to:span,by:size) {
                        let address = base &+ (byte*fields+field*size)
                        let shift = (byte & 7)*8
                        if load {
                            let part = try read(address,size) << shift
                            if byte < 8 { low |= part } else { high |= part }
                        } else {
                            let part = byte < 8 ? fp[r] : fpHigh[r]
                            try write(address,part >> shift,size)
                        }
                    }
                    if load { fp[r] = low; fpHigh[r] = high }
                }
                if post { x[n] = base &+ (m == 31 ? fields*span : x[m]) }
            // FABD: compute the difference at lane precision before taking
            // its magnitude. Scalar results clear all unused vector lanes.
            case _ where op & 0xffa0fc00 == 0x7ea0d400 || op & 0xffa0fc00 == 0x6ea0d400 ||
                         op & 0xffe0fc00 == 0x2ea0d400:
                let single = op & 0x400000 == 0
                let scalar = op & 0x10000000 != 0
                func difference(_ a:Int,_ b:Int) -> Int {
                    if !single {
                        let lhs = Double(bitPattern:UInt64(truncatingIfNeeded:a))
                        let rhs = Double(bitPattern:UInt64(truncatingIfNeeded:b))
                        return Int(truncatingIfNeeded:(lhs-rhs).magnitude.bitPattern)
                    }
                    func lane(_ offset:Int) -> Int {
                        let lhs = Float(bitPattern:UInt32(truncatingIfNeeded:a >> offset))
                        let rhs = Float(bitPattern:UInt32(truncatingIfNeeded:b >> offset))
                        return Int((lhs-rhs).magnitude.bitPattern) << offset
                    }
                    return scalar ? lane(0) : lane(0) | lane(32)
                }
                fp[d] = difference(fp[n],fp[m])
                fpHigh[d] = !scalar && op & 0x40000000 != 0 ? difference(fpHigh[n],fpHigh[m]) : 0
            case _ where op & 0xffe0dc00 == 0x6e60dc00 || op & 0xff60fc00 == 0x4e60d400 ||
                         op & 0xffe0f400 == 0x4fc09000:
                let indexed = op & 0x1000000 != 0
                let scalar = op & 0x800 == 0 ? fp[m] : fpHigh[m]
                func arithmetic(_ a:Int,_ b:Int) -> Int {
                    let left = Double(bitPattern:UInt64(truncatingIfNeeded:a))
                    let right = Double(bitPattern:UInt64(truncatingIfNeeded:indexed ? scalar : b))
                    let value:Double
                    if !indexed && op & 0x20000000 == 0 {
                        value = op & 0x800000 == 0 ? left+right : left-right
                    } else { value = !indexed && op & 8192 != 0 ? left/right : left*right }
                    return Int(truncatingIfNeeded:value.bitPattern)
                }
                fp[d] = arithmetic(fp[n],fp[m])
                fpHigh[d] = arithmetic(fpHigh[n],fpHigh[m])
            case _ where op & 0x9fbffc00 == 0x0e21d800:
                // AdvSIMD integer lanes to floating point, no fractional bits.
                let unsigned = op & 0x20000000 != 0, doubles = op & 0x400000 != 0
                let wide = op & 0x40000000 != 0
                guard wide || !doubles else { throw Stop("不正な SIMD 浮動小数点変換幅") }
                func convert(_ word:Int) -> Int {
                    if doubles {
                        let value = unsigned ? Double(UInt(bitPattern:word)) : Double(word)
                        return Int(truncatingIfNeeded:value.bitPattern)
                    }
                    func single(_ part:Int) -> Int {
                        let raw = UInt32(truncatingIfNeeded:part)
                        return Int((unsigned ? Float(raw) : Float(Int32(bitPattern:raw))).bitPattern)
                    }
                    return single(word) | (single(word >> 32) << 32)
                }
                fp[d] = convert(fp[n])
                fpHigh[d] = wide ? convert(fpHigh[n]) : 0
            case _ where op & 0xbfe0fc00 == 0x0ea08400:
                func lanes(_ left:Int,_ right:Int) -> Int {
                    let low = (left &+ right) & 0xffffffff
                    return low | (((left >> 32) + (right >> 32)) << 32)
                }
                fp[d] = lanes(fp[n],fp[m])
                fpHigh[d] = op & 0x40000000 != 0 ? lanes(fpHigh[n],fpHigh[m]) : 0
            case _ where op & 0xffe0fc00 == 0x4ee08400:
                fp[d] = fp[n] &+ fp[m]
                fpHigh[d] = fpHigh[n] &+ fpHigh[m]
            // Floating-point vector comparisons against immediate zero.
            // The mask is all ones for each true lane. NaNs are unordered.
            case _ where op & 0x9fbfec00 == 0x0ea0c800 || op & 0xbfbffc00 == 0x0ea0e800:
                let wide = op & 0x40000000 != 0, doubles = op & 0x400000 != 0
                guard wide || !doubles else { throw Stop("不正な SIMD 浮動小数点比較の幅") }
                func matchesZero(_ value:Double) -> Bool {
                    switch op & 0xbfbffc00 {
                    case 0x0ea0c800: return value > 0
                    case 0x2ea0c800: return value >= 0
                    case 0x0ea0d800: return value == 0
                    case 0x2ea0d800: return value <= 0
                    default: return value < 0
                    }
                }
                func compareHalf(_ word:Int) -> Int {
                    if doubles {
                        return matchesZero(Double(bitPattern:UInt64(truncatingIfNeeded:word))) ? -1 : 0
                    }
                    var result = 0
                    for shift in [0,32] {
                        let value = Float(bitPattern:UInt32(truncatingIfNeeded:word >> shift))
                        if matchesZero(Double(value)) { result |= 0xffffffff << shift }
                    }
                    return result
                }
                let low = compareHalf(fp[n]), high = wide ? compareHalf(fpHigh[n]) : 0
                fp[d] = low
                fpHigh[d] = high
            // FCMEQ, packed single or double. Ordered equality treats
            // signed zeros as equal and leaves every NaN lane clear.
            case _ where op & 0xbfe0fc00 == 0x0e20e400 || op & 0xffe0fc00 == 0x4e60e400:
                func equalFloats(_ lhs:Int,_ rhs:Int) -> Int {
                    if op & 0x400000 != 0 {
                        return Double(bitPattern:UInt64(truncatingIfNeeded:lhs)) ==
                            Double(bitPattern:UInt64(truncatingIfNeeded:rhs)) ? -1 : 0
                    }
                    var result = 0
                    for shift in [0,32] {
                        let a = Float(bitPattern:UInt32(truncatingIfNeeded:lhs >> shift))
                        let b = Float(bitPattern:UInt32(truncatingIfNeeded:rhs >> shift))
                        if a == b { result |= 0xffffffff << shift }
                    }
                    return result
                }
                fp[d] = equalFloats(fp[n],fp[m])
                fpHigh[d] = op & 0x40000000 != 0 ? equalFloats(fpHigh[n],fpHigh[m]) : 0
            // UZP1/UZP2 .4S. Read both sources before writing an alias.
            case _ where op & 0xffe0bc00 == 0x4e801800:
                let shift = op & 0x4000 == 0 ? 0 : 32
                func pair(_ r:Int) -> Int {
                    ((fp[r] >> shift) & 0xffffffff) | ((fpHigh[r] >> shift) << 32)
                }
                let lo = pair(n), hi = pair(m)
                fp[d] = lo
                fpHigh[d] = hi
            // SQXTN / UQXTN and their upper-half forms. Read both halves
            // before writing, since the destination often aliases the source.
            case _ where op & 0x9f3ffc00 == 0x0e214800:
                let bits = 8 << ((op >> 22) & 3)
                guard bits <= 32 else { throw Stop("不正な SIMD 縮小幅") }
                let unsigned = op & 0x20000000 != 0
                let maximum = (1 << bits)-1, sign = 1 << (bits-1)
                var packed = 0
                for i in 0..<(64/bits) {
                    let shift = i*bits*2
                    let raw = (shift < 64 ? fp[n] : fpHigh[n]) >> (shift & 63)
                    let part:Int
                    if unsigned {
                        let source = UInt(bitPattern:raw) & (UInt.max >> (64-2*bits))
                        part = Int(min(source,UInt(maximum)))
                    } else {
                        part = min(sign-1,max(-sign,signed(raw,2*bits))) & maximum
                    }
                    packed |= part << (i*bits)
                }
                if op & 0x40000000 == 0 { fp[d] = packed; fpHigh[d] = 0 }
                else { fpHigh[d] = packed }
            // XTN / XTN2 vD.4H/8H, vN.4S
            case _ where op & 0xbffffc00 == 0x0e612800:
                func pack(_ x:Int) -> Int { (x & 65535) | ((x >> 16) & 0xffff0000) }
                let result = pack(fp[n]) | (pack(fpHigh[n]) << 32)
                if op & 0x40000000 == 0 { fp[d] = result; fpHigh[d] = 0 }
                else { fpHigh[d] = result }
            // UMAXV and UMINV with unsigned 8/16/32-bit elements.
            case _ where op & 0xbf3efc00 == 0x2e30a800:
                let width = 8 << (op >> 22 & 3), wide = op & 0x40000000 != 0
                guard width < 32 || (width == 32 && wide) else { throw Stop("不正な UMINV/UMAXV 幅") }
                let mask = (1 << width)-1, minimum = op & 0x10000 != 0
                var value = minimum ? mask : 0
                for shift in stride(from:0,to:64,by:width) {
                    let low = (fp[n] >> shift) & mask
                    value = minimum ? min(value,low) : max(value,low)
                    if wide {
                        let high = (fpHigh[n] >> shift) & mask
                        value = minimum ? min(value,high) : max(value,high)
                    }
                }
                fp[d] = value
                fpHigh[d] = 0
            // ADDP Dd, Vn.2D reduces both lanes to one scalar.
            case _ where op & 0xfffffc00 == 0x5ef1b800:
                fp[d] = fp[n] &+ fpHigh[n]
                fpHigh[d] = 0
            // USHL / SSHL use the signed low byte of each shift lane.
            // Non-masking shifts also handle counts at or beyond the lane width.
            case _ where op & 0x9f20fc00 == 0x0e204400:
                let width = 8 << (op >> 22 & 3), wide = op & 0x40000000 != 0
                guard width < 64 || wide else { throw Stop("不正な USHL/SSHL 幅") }
                let mask = width == 64 ? -1 : (1 << width)-1
                let logical = op & 0x20000000 != 0
                func shiftLanes(_ data:Int,_ counts:Int) -> Int {
                    var result = 0
                    for offset in stride(from:0,to:64,by:width) {
                        let count = Int(Int8(truncatingIfNeeded:counts >> offset))
                        let value = (data >> offset) & mask
                        let shifted:Int
                        if count >= 0 { shifted = value << count }
                        else if logical { shifted = Int(bitPattern:UInt(bitPattern:value) >> -count) }
                        else { shifted = signed(value,width) >> -count }
                        result |= (shifted & mask) << offset
                    }
                    return result
                }
                fp[d] = shiftLanes(fp[n],fp[m])
                fpHigh[d] = wide ? shiftLanes(fpHigh[n],fpHigh[m]) : 0
            // CMEQ writes an all-ones mask for each equal integer lane.
            case _ where op & 0xbf20fc00 == 0x2e208c00 || op & 0xbf3ffc00 == 0x0e209800:
                let againstZero = op & 0x20000000 == 0
                let width = 8 << (op >> 22 & 3), wide = op & 0x40000000 != 0
                guard width < 64 || wide else { throw Stop("不正な CMEQ 幅") }
                let mask = width == 64 ? -1 : (1 << width)-1
                func equalLanes(_ left:Int,_ right:Int) -> Int {
                    let diff = left ^ right
                    var result = 0
                    for shift in stride(from:0,to:64,by:width) where (diff >> shift) & mask == 0 {
                        result |= mask << shift
                    }
                    return result
                }
                fp[d] = equalLanes(fp[n],againstZero ? 0 : fp[m])
                fpHigh[d] = wide ? equalLanes(fpHigh[n],againstZero ? 0 : fpHigh[m]) : 0
            // LD1R: load exactly one element, then replicate its bits across the vector.
            case _ where op & 0xbffff000 == 0x0d40c000 || op & 0xbfe0f000 == 0x0dc0c000:
                let size = 1 << ((op >> 10) & 3)
                let value = try read(x[n],size)
                var lane = 0
                for shift in stride(from:0,to:64,by:size*8) { lane |= value << shift }
                fp[d] = lane
                fpHigh[d] = op & 0x40000000 != 0 ? lane : 0
                if op & 0x00800000 != 0 { x[n] &+= m == 31 ? size : x[m] }
            case _ where op & 0xbfffeC00 == 0x0d408000:
                let shift = (op>>12 & 1)*32
                let high = op & 0x40000000 != 0
                let old = high ? fpHigh[d] : fp[d]
                let value = try read(x[n],4)
                let updated = (old & ~(0xffffffff << shift)) | (value << shift)
                if high { fpHigh[d] = updated } else { fp[d] = updated }
            case _ where op & 0xffe0fc00 == 0x5e000400 || op & 0xbfe0fc00 == 0x0e000400 || op & 0xbfe0fc00 == 0x0e003c00:
                guard m & 15 != 0 else { throw Stop("不正な SIMD インデックス") }
                let bits = 8 << m.trailingZeroBitCount
                let shift = (m & 15) / (bits / 4) * bits
                let source = m >= 16 ? fpHigh[n] : fp[n]
                let element = (source >> shift) & Int(bitPattern:UInt.max >> (64-bits))
                if op & 0x10000000 != 0 { fp[d] = element; fpHigh[d] = 0 }
                else if op & 0x3800 != 0 { if d != 31 { x[d] = element } }
                else {
                    var lane = 0
                    for i in stride(from:0,to:64,by:bits) { lane |= element << i }
                    fp[d] = lane
                    fpHigh[d] = op & 0x40000000 != 0 ? lane : 0
                }
            case _ where op & 0xffe0fc00 == 0x4e001c00 || op & 0xffe08400 == 0x6e000400:
                guard m & 15 != 0 else { throw Stop("不正な SIMD インデックス") }
                let bits = 8 << m.trailingZeroBitCount
                let shift = (m & 15) / (bits / 4) * bits
                let mask = Int(bitPattern:UInt.max >> (64-bits)) << shift
                let old = m >= 16 ? fpHigh[d] : fp[d]
                var element = a
                if op & 0x20000000 != 0 {
                    let byte = (op >> 11) & 15
                    guard byte % (bits/8) == 0 else { throw Stop("不正な SIMD オフセット") }
                    element = (byte < 8 ? fp[n] : fpHigh[n]) >> ((byte%8)*8)
                }
                let result = (old & ~mask) | ((element << shift) & mask)
                if m >= 16 { fpHigh[d] = result } else { fp[d] = result }
            case _ where op & 0xbfe0fc00 == 0x0e000c00:
                guard [1,2,4,8].contains(m) else { throw Stop("不正な SIMD 幅") }
                let element = a & Int(bitPattern:UInt.max >> (64-8*m))
                var lane = 0
                for shift in stride(from:0,to:64,by:8*m) { lane |= element << shift }
                fp[d] = lane
                fpHigh[d] = op & 0x40000000 != 0 ? lane : 0
            case _ where op & 0x9f20fc00 == 0x0e201c00:
                // Bitwise AdvSIMD operations. Select/insert also read Vd.
                func combine(_ lhs:Int,_ rhs:Int,_ old:Int) -> Int {
                    switch op & 0x20c00000 {
                    case 0: return lhs & rhs                       // AND
                    case 0x00400000: return lhs & ~rhs             // BIC
                    case 0x00800000: return lhs | rhs              // ORR
                    case 0x00c00000: return lhs | ~rhs             // ORN
                    case 0x20000000: return lhs ^ rhs              // EOR
                    case 0x20400000: return (old & lhs) | (~old & rhs) // BSL
                    case 0x20800000: return (rhs & lhs) | (~rhs & old) // BIT
                    default: return (~rhs & lhs) | (rhs & old)     // BIF
                    }
                }
                fp[d] = combine(fp[n],fp[m],fp[d])
                fpHigh[d] = op & 0x40000000 != 0 ? combine(fpHigh[n],fpHigh[m],fpHigh[d]) : 0
            case _ where op & 0xffe0bc00 == 0x0e803800:
                let shift = op & 0x4000 == 0 ? 0 : 32
                fp[d] = ((fp[n] >> shift) & 0xffffffff) | ((fp[m] >> shift) << 32)
                fpHigh[d] = 0
            case _ where op & 0xffe0bc00 == 0x4e802800:
                let shift = op & 0x4000 == 0 ? 0 : 32
                fp[d] = ((fp[n] >> shift) & 0xffffffff) | ((fp[m] >> shift) << 32)
                fpHigh[d] = ((fpHigh[n] >> shift) & 0xffffffff) | ((fpHigh[m] >> shift) << 32)
            case _ where op & 0xbffffc00 == 0x0ea00800:
                func reverse(_ v:Int) -> Int { (v << 32) | ((v >> 32) & 0xffffffff) }
                fp[d] = reverse(fp[n])
                fpHigh[d] = op & 0x40000000 == 0 ? 0 : reverse(fpHigh[n])
            // FABS / FNEG on packed singles and doubles change only sign
            // bits. Preserve signed zero, NaN payloads and subnormal values.
            case _ where op & 0x9fbffc00 == 0x0ea0f800:
                let doubles = op & 0x400000 != 0, full = op & 0x40000000 != 0
                guard full || !doubles else { throw Stop("不正な浮動小数点ベクトル幅") }
                let signs = doubles ? Int.min : (Int.min | (1 << 31))
                func sign(_ v:Int) -> Int { op & 0x20000000 != 0 ? v ^ signs : v & ~signs }
                fp[d] = sign(fp[n])
                fpHigh[d] = full ? sign(fpHigh[n]) : 0
            case _ where op & 0xffe0bc00 == 0x4e803800:
                let left = op & 0x4000 == 0 ? fp[n] : fpHigh[n]
                let right = op & 0x4000 == 0 ? fp[m] : fpHigh[m]
                fp[d] = (left & 0xffffffff) | (right << 32)
                fpHigh[d] = ((left >> 32) & 0xffffffff) | (right & ~0xffffffff)
            case _ where op & 0xbfe08400 == 0x2e000000:
                let full = op & 0x40000000 != 0
                let index = op>>11 & 15
                guard full || index < 8 else { throw Stop("不正な EXT") }
                let lanes = full ? [fp[n],fpHigh[n],fp[m],fpHigh[m]] : [fp[n],fp[m]]
                func part(_ i:Int) -> Int {
                    let base = index/8+i, shift = 8*(index%8)
                    return Int(bitPattern:UInt(bitPattern:lanes[base]) >> shift) | (lanes[base+1] << (64-shift))
                }
                fp[d] = part(0)
                fpHigh[d] = full ? part(1) : 0
            case _ where op & 0xbf20fc00 == 0x0e209c00:
                // MUL (vector), retaining the low bits of each product.
                let size = (op >> 22) & 3
                guard size < 3 else { throw Stop("不正なベクトル乗算の要素幅") }
                let bits = 8 << size, laneMask = (1 << bits) - 1
                func products(_ a:Int,_ b:Int) -> Int {
                    var result = 0
                    for i in 0..<(64/bits) {
                        let shift = i*bits
                        let product = ((a >> shift) & laneMask) &* ((b >> shift) & laneMask)
                        result |= (product & laneMask) << shift
                    }
                    return result
                }
                fp[d] = products(fp[n],fp[m])
                fpHigh[d] = op & 0x40000000 == 0 ? 0 : products(fpHigh[n],fpHigh[m])
            case _ where op & 0xbf3ffc00 == 0x0e31b800:
                // ADDV narrows the vector sum to the original lane width.
                let size = (op >> 22) & 3, full = op & 0x40000000 != 0
                guard size < 3, full || size < 2 else { throw Stop("不正な水平加算の要素幅") }
                let bits = 8 << size, laneMask = (1 << bits) - 1
                var result = 0
                for i in 0..<((full ? 128 : 64)/bits) {
                    let word = i*bits < 64 ? fp[n] : fpHigh[n]
                    result += (word >> ((i*bits)%64)) & laneMask
                }
                fp[d] = result & laneMask
                fpHigh[d] = 0
            case _ where op & 0x9f20ec00 == 0x0e200000:
                // S/UADDL and S/UADDW. Q selects the input half. Both
                // forms produce a full 128-bit result even when Q is clear.
                let size = (op >> 22) & 3
                guard size < 3 else { throw Stop("不正な拡張加算の要素幅") }
                let bits = 8 << size, outBits = bits*2
                let upper = op & 0x40000000 != 0, wide = op & 0x1000 != 0
                let unsigned = op & 0x20000000 != 0
                let mask = (1 << bits) - 1, outMask = outBits == 64 ? -1 : (1 << outBits) - 1
                let a = upper ? fpHigh[n] : fp[n], b = upper ? fpHigh[m] : fp[m]
                var lo = 0, hi = 0
                for i in 0..<(64/bits) {
                    let offset = i*outBits, shift = offset%64
                    let x = (a >> (i*bits)) & mask, y = (b >> (i*bits)) & mask
                    let lhs = wide ? (offset < 64 ? fp[n] : fpHigh[n]) >> shift : (unsigned ? x : signed(x,bits))
                    let value = (lhs &+ (unsigned ? y : signed(y,bits))) & outMask
                    if offset < 64 { lo |= value << shift }
                    else { hi |= value << shift }
                }
                fp[d] = lo
                fpHigh[d] = hi
            case _ where op & 0x9f3fbc00 == 0x0e202800:
                // SADDLP/UADDLP and SADALP/UADALP. Widen each pair before
                // addition; accumulation wraps independently in the new lane.
                let size = (op >> 22) & 3
                guard size < 3 else { throw Stop("不正なペア加算の要素幅") }
                let bits = 8 << size, outBits = bits*2
                let unsigned = op & 0x20000000 != 0, accumulate = op & 0x4000 != 0
                let mask = (1 << bits) - 1, outMask = outBits == 64 ? -1 : (1 << outBits) - 1
                func pairSum(_ source:Int,_ prior:Int) -> Int {
                    var result = 0
                    for i in 0..<(64/outBits) {
                        let shift = i*outBits
                        let a = (source >> shift) & mask
                        let b = (source >> (shift+bits)) & mask
                        let sum = unsigned ? a+b : signed(a,bits)+signed(b,bits)
                        let total = accumulate ? sum &+ (prior >> shift) : sum
                        result |= (total & outMask) << shift
                    }
                    return result
                }
                fp[d] = pairSum(fp[n],fp[d])
                fpHigh[d] = op & 0x40000000 == 0 ? 0 : pairSum(fpHigh[n],fpHigh[d])
            case _ where op & 0xbffffc00 == 0x0e205800:
                let count = op & 0x40000000 == 0 ? 8 : 16
                var low = 0, high = 0
                for i in 0..<count {
                    let shift = (i%8)*8
                    let byte = ((i < 8 ? fp[n] : fpHigh[n]) >> shift) & 255
                    if i < 8 { low |= byte.nonzeroBitCount << shift }
                    else { high |= byte.nonzeroBitCount << shift }
                }
                fp[d] = low
                fpHigh[d] = high
            case _ where op & 0xbffffc00 == 0x2e205800:
                fp[d] = ~fp[n]
                fpHigh[d] = op & 0x40000000 != 0 ? ~fpHigh[n] : 0
            // USHR / SSHR immediate. immh == 0 belongs to the modified
            // immediate family (e.g. MOVI), not a shift by a zero width.
            case _ where op & 0x9f80fc00 == 0x0f000400 && op & 0x780000 != 0:
                let imm = (op >> 16) & 127, wide = op & 0x40000000 != 0
                let width = imm < 16 ? 8 : (imm < 32 ? 16 : (imm < 64 ? 32 : 64))
                guard width < 64 || wide else { throw Stop("不正な USHR/SSHR 幅") }
                let mask = width == 64 ? -1 : (1 << width)-1
                let shift = 2*width - imm, logical = op & 0x20000000 != 0
                func shiftRight(_ source:Int) -> Int {
                    var result = 0
                    for offset in stride(from:0,to:64,by:width) {
                        let lane = (source >> offset) & mask
                        let value = logical ? Int(bitPattern:UInt(bitPattern:lane) >> shift) : signed(lane,width) >> shift
                        result |= (value & mask) << offset
                    }
                    return result
                }
                fp[d] = shiftRight(fp[n])
                fpHigh[d] = wide ? shiftRight(fpHigh[n]) : 0
            case _ where op & 0x9f80fc00 == 0x0f00a400:
                // SSHLL/USHLL including the zero-shift aliases. Read the
                // selected half before writing a potentially aliased result.
                let imm = (op >> 16) & 127
                guard (8..<64).contains(imm) else { throw Stop("不正な拡張シフト幅") }
                let bits = imm < 16 ? 8 : (imm < 32 ? 16 : 32)
                let shift = imm - bits, outBits = 2*bits
                let source = op & 0x40000000 == 0 ? fp[n] : fpHigh[n]
                let mask = (1 << bits) - 1, outMask = outBits == 64 ? -1 : (1 << outBits) - 1
                var lo = 0, hi = 0
                for i in 0..<(64/bits) {
                    let x = (source >> (i*bits)) & mask
                    let y = op & 0x20000000 != 0 ? x : signed(x,bits)
                    let lane = ((y << shift) & outMask) << ((i*outBits)%64)
                    if i*outBits < 64 { lo |= lane } else { hi |= lane }
                }
                fp[d] = lo
                fpHigh[d] = hi
            case _ where op & 0x9ff8ec00 == 0x0f00c400:
                // MOVI/MVNI, MSL #8 or #16. Set the vacated bits before
                // inversion, then replicate each 32-bit lane.
                let byte = (op>>16 & 7)*32 + (op>>5 & 31)
                let shift = op & 4096 == 0 ? 8 : 16
                let word = (byte << shift) | ((1 << shift) - 1)
                let lane = word | (word << 32)
                fp[d] = op & 0x20000000 == 0 ? lane : ~lane
                fpHigh[d] = op & 0x40000000 == 0 ? 0 : fp[d]
            case _ where op & 0x9ff88c00 == 0x0f000400:
                let shifted = ((op>>16 & 7)*32 + (op>>5 & 31)) << ((op>>13 & 3)*8)
                let lane = shifted | (shifted << 32)
                func combine(_ value:Int) -> Int {
                    if op & 4096 != 0 { return op & 0x20000000 == 0 ? value | lane : value & ~lane }
                    return op & 0x20000000 == 0 ? lane : ~lane
                }
                fp[d] = combine(fp[d])
                fpHigh[d] = op & 0x40000000 != 0 ? combine(fpHigh[d]) : 0
            case _ where op & 0xbff8fc00 == 0x0f00e400:
                let byte = (op>>16 & 7)*32 + (op>>5 & 31)
                fp[d] = byte &* 0x0101010101010101
                fpHigh[d] = op & 0x40000000 != 0 ? fp[d] : 0
            case _ where op & 0xbff8fc00 == 0x2f00e400:
                let immediate = (op>>16 & 7)*32 + (op>>5 & 31)
                var value = 0
                for bit in 0..<8 where immediate & (1<<bit) != 0 { value |= 255 << (bit*8) }
                fp[d] = value
                fpHigh[d] = op & 0x40000000 != 0 ? value : 0
            case _ where op & 0xffa0fc07 == 0x1e202000 || op & 0xffa00c00 == 0x1e200400:
                // FCMP(E) and FCCMP(E), scalar S/D. The low nibble in FCCMP
                // is the replacement NZCV value when the condition is false.
                let conditional = op & 0x400 != 0
                if conditional && !condition(op >> 12 & 15) {
                    negative = op & 8 != 0
                    zero = op & 4 != 0
                    carry = op & 2 != 0
                    overflow = op & 1 != 0
                    break
                }
                func floating(_ bits:Int) -> Double {
                    if op & 0x400000 == 0 { return Double(Float(bitPattern:UInt32(truncatingIfNeeded:bits))) }
                    return Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                }
                let left = floating(fp[n]), right = conditional || op & 8 == 0 ? floating(fp[m]) : 0
                negative = left < right
                zero = left == right
                carry = !negative
                overflow = left.isNaN || right.isNaN
            case _ where op & 0xffa00c00 == 0x1e200c00:
                fp[d] = fp[condition(op>>12 & 15) ? n : m] & (op & 0x400000 == 0 ? 0xffffffff : -1)
                fpHigh[d] = 0
            case _ where op & 0xffa01fe0 == 0x1e201000 || op & 0x9ff8fc00 == 0x0f00f400:
                let vector = op & 0x10000000 == 0
                let bits = vector ? (op>>16 & 7)*32 + (op>>5 & 31) : op>>13 & 255
                let exponent = (bits>>4 & 3) + (bits & 64 == 0 ? 1 : -3)
                let value = Double(sign:bits & 128 == 0 ? .plus : .minus,exponent:exponent,
                                   significand:1 + Double(bits & 15)/16)
                let single = Int(Float(value).bitPattern)
                if vector {
                    fp[d] = op & 0x20000000 == 0 ? single | (single << 32) : Int(truncatingIfNeeded:value.bitPattern)
                    fpHigh[d] = op & 0x40000000 == 0 ? 0 : fp[d]
                } else {
                    fp[d] = op & 0x400000 == 0 ? single : Int(truncatingIfNeeded:value.bitPattern)
                    fpHigh[d] = 0
                }
            case _ where op & 0xffff8000 == 0x1e038000:
                let fraction = 64 - ((op >> 10) & 63)
                let value = Float(UInt32(truncatingIfNeeded:a)) / Float(1 << fraction)
                fp[d] = Int(value.bitPattern)
                fpHigh[d] = 0
            case _ where op & 0x7fa6fc00 == 0x1e200000 || op & 0x7fbefc00 == 0x1e240000:
                // Scalar FCVT{N,A,P,M,Z}{S,U}: round first, then saturate.
                let source = op & 0x400000 != 0 ? Double(bitPattern:UInt64(truncatingIfNeeded:fp[n])) :
                    Double(Float(bitPattern:UInt32(truncatingIfNeeded:fp[n])))
                let f:Double
                switch (op >> 18) & 7 {
                case 0: f = source.rounded(.toNearestOrEven)
                case 1: f = source.rounded(.toNearestOrAwayFromZero)
                case 2: f = source.rounded(.up)
                case 4: f = source.rounded(.down)
                default: f = source.rounded(.towardZero)
                }
                set(saturatedInteger(f,wide:wide,unsigned:op & 0x10000 != 0))
            case _ where op & 0xfffffc00 == 0x9e670000: fp[d] = a; fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x1e260000: set(fp[n] & 0xffffffff)
            case _ where op & 0xfffffc00 == 0x1e270000: fp[d] = a & 0xffffffff; fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x9e660000: set(fp[n])
            case _ where op & 0xffbffc00 == 0x1e204000: // FMOV S/D between scalar registers
                fp[d] = fp[n] & (op & 0x400000 == 0 ? 0xffffffff : -1)
                fpHigh[d] = 0
            case _ where op & 0x7ffefc00 == 0x1e220000:
                let unsigned = op & 0x10000 != 0
                let value:Float
                if wide { value = unsigned ? Float(UInt(bitPattern:a)) : Float(a) }
                else { value = unsigned ? Float(UInt32(truncatingIfNeeded:a)) : Float(Int32(truncatingIfNeeded:a)) }
                fp[d] = Int(value.bitPattern)
                fpHigh[d] = 0
            case _ where op & 0x7ffefc00 == 0x1e620000:
                let value: Double
                if op & 0x10000 == 0 { value = Double(wide ? a : Int(Int32(truncatingIfNeeded:a))) }
                else { value = Double(UInt(bitPattern:a & mask)) }
                fp[d] = Int(truncatingIfNeeded:value.bitPattern)
                fpHigh[d] = 0
            // Vector FRINTN, FRINTP, FRINTM and FRINTZ.
            case _ where op & 0xbf3fec00 == 0x0e218800:
                let doubles = op & 0x400000 != 0, wide = op & 0x40000000 != 0
                guard wide || !doubles else { throw Stop("不正な SIMD 丸め幅") }
                let rule:FloatingPointRoundingRule
                switch op & 0x801000 {
                case 0: rule = .toNearestOrEven
                case 0x800000: rule = .up
                case 0x1000: rule = .down
                default: rule = .towardZero
                }
                func roundedLanes(_ word:Int) -> Int {
                    if doubles {
                        let value = Double(bitPattern:UInt64(truncatingIfNeeded:word))
                        return Int(truncatingIfNeeded:value.rounded(rule).bitPattern)
                    }
                    let lo = Float(bitPattern:UInt32(truncatingIfNeeded:word))
                    let hi = Float(bitPattern:UInt32(truncatingIfNeeded:word >> 32))
                    return Int(lo.rounded(rule).bitPattern) | (Int(hi.rounded(rule).bitPattern) << 32)
                }
                fp[d] = roundedLanes(fp[n])
                fpHigh[d] = wide ? roundedLanes(fpHigh[n]) : 0
            // AdvSIMD scalar SCVTF / UCVTF use the low integer lane of Vn.
            case _ where op & 0xdfbffc00 == 0x5e21d800:
                let unsigned = op & 0x20000000 != 0
                if op & 0x400000 != 0 {
                    let result = unsigned ? Double(UInt(bitPattern:fp[n])) : Double(fp[n])
                    fp[d] = Int(truncatingIfNeeded:result.bitPattern)
                } else {
                    let bits = UInt32(truncatingIfNeeded:fp[n])
                    let result = unsigned ? Float(bits) : Float(Int32(bitPattern:bits))
                    fp[d] = Int(result.bitPattern)
                }
                fpHigh[d] = 0
            // AdvSIMD scalar FCVTZS / FCVTZU write S or D, not W or X.
            case _ where op & 0xdfbffc00 == 0x5ea1b800:
                let doubles = op & 0x400000 != 0
                let value = doubles ? Double(bitPattern:UInt64(truncatingIfNeeded:fp[n])) :
                    Double(Float(bitPattern:UInt32(truncatingIfNeeded:fp[n])))
                fp[d] = saturatedInteger(value,wide:doubles,unsigned:op & 0x20000000 != 0) & (doubles ? -1 : 0xffffffff)
                fpHigh[d] = 0
            // FCVTZS / FCVTZU without a fixed-point scale.
            case _ where op & 0x9fbffc00 == 0x0ea1b800:
                let unsigned = op & 0x20000000 != 0, doubles = op & 0x400000 != 0
                let wide = op & 0x40000000 != 0
                guard wide || !doubles else { throw Stop("不正な SIMD 整数変換幅") }
                fp[d] = packedInteger(fp[n],doubles:doubles,unsigned:unsigned)
                fpHigh[d] = wide ? packedInteger(fpHigh[n],doubles:doubles,unsigned:unsigned) : 0
            case _ where op & 0xbf20fc00 == 0x0e20c400:
                let minimum = op & 0x800000 != 0, doubles = op & 0x400000 != 0
                let wide = op & 0x40000000 != 0
                guard wide || !doubles else { throw Stop("不正な SIMD 浮動小数点幅") }
                fp[d] = packedExtremum(fp[n],fp[m],doubles:doubles,minimum:minimum)
                fpHigh[d] = wide ? packedExtremum(fpHigh[n],fpHigh[m],doubles:doubles,minimum:minimum) : 0
            case _ where op & 0xffa0ec00 == 0x1e206800:
                let minimum = op & 0x1000 != 0
                if op & 0x400000 == 0 {
                    let lhs = Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]))
                    let rhs = Float(bitPattern:UInt32(truncatingIfNeeded:fp[m]))
                    fp[d] = Int((minimum ? Float.minimum(lhs,rhs) : Float.maximum(lhs,rhs)).bitPattern)
                } else {
                    let lhs = Double(bitPattern:UInt64(truncatingIfNeeded:fp[n]))
                    let rhs = Double(bitPattern:UInt64(truncatingIfNeeded:fp[m]))
                    fp[d] = Int(truncatingIfNeeded:(minimum ? Double.minimum(lhs,rhs) : Double.maximum(lhs,rhs)).bitPattern)
                }
                fpHigh[d] = 0
            // FNMUL negates the rounded product, including signed zero.
            case _ where op & 0xffa0fc00 == 0x1e208800:
                if op & 0x400000 == 0 {
                    let left = Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]))
                    let right = Float(bitPattern:UInt32(truncatingIfNeeded:fp[m]))
                    fp[d] = Int((-(left*right)).bitPattern)
                } else {
                    let left = Double(bitPattern:UInt64(truncatingIfNeeded:fp[n]))
                    let right = Double(bitPattern:UInt64(truncatingIfNeeded:fp[m]))
                    fp[d] = Int(truncatingIfNeeded:(-(left*right)).bitPattern)
                }
                fpHigh[d] = 0
            case _ where op & 0xffe0cc00 == 0x1e200800:
                let lhs = Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]))
                let rhs = Float(bitPattern:UInt32(truncatingIfNeeded:fp[m]))
                let result:Float
                switch (op >> 12) & 3 {
                case 0: result = lhs * rhs
                case 1: result = lhs / rhs
                case 2: result = lhs + rhs
                default: result = lhs - rhs
                }
                fp[d] = Int(result.bitPattern)
                fpHigh[d] = 0
            case _ where op & 0xffbffc00 == 0x1e214000 || op & 0xffbffc00 == 0x1e20c000:
                let double = op & 0x400000 != 0
                let sign = double ? Int.min : 0x80000000
                let value = fp[n] & (double ? -1 : 0xffffffff)
                fp[d] = op & 0x10000 != 0 ? value ^ sign : value & ~sign
                fpHigh[d] = 0
            case _ where op & 0xffbc7c00 == 0x1e244000 && (op >> 15) & 7 != 5:
                let rule:FloatingPointRoundingRule
                switch (op >> 15) & 7 {
                case 1: rule = .up
                case 2: rule = .down
                case 3: rule = .towardZero
                case 4: rule = .toNearestOrAwayFromZero
                default: rule = .toNearestOrEven // default FPCR for FRINTI and FRINTX
                }
                if op & 0x400000 == 0 {
                    fp[d] = Int(Float(bitPattern:UInt32(truncatingIfNeeded:fp[n])).rounded(rule).bitPattern)
                } else {
                    fp[d] = Int(truncatingIfNeeded:Double(bitPattern:UInt64(truncatingIfNeeded:fp[n])).rounded(rule).bitPattern)
                }
                fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x1e22c000:
                fp[d] = Int(truncatingIfNeeded:Double(Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]))).bitPattern)
                fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x1e624000:
                fp[d] = Int(Float(Double(bitPattern:UInt64(truncatingIfNeeded:fp[n]))).bitPattern)
                fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x1e21c000:
                fp[d] = Int(Float(bitPattern:UInt32(truncatingIfNeeded:fp[n])).squareRoot().bitPattern)
                fpHigh[d] = 0
            case _ where op & 0xfffffc00 == 0x7e30d800:
                let a = Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]))
                let b = Float(bitPattern:UInt32(truncatingIfNeeded:fp[n]>>32))
                fp[d] = Int((a+b).bitPattern)
                fpHigh[d] = 0
            case _ where op & 0xbfe0dc00 == 0x2e20dc00 || op & 0xbfc0f400 == 0x0f809000 ||
                         op & 0xffc0f400 == 0x5f809000 || op & 0xbf60fc00 == 0x0e20d400:
                let indexed = op & 0x1000000 != 0
                let scalarOnly = op & 0x10000000 != 0
                let lane = (op>>20 & 2) | (op>>21 & 1)
                let scalar = ((op & 0x800 == 0 ? fp[m] : fpHigh[m]) >> (32*(lane & 1))) & 0xffffffff
                func pair(_ a:Int,_ b:Int) -> Int {
                    var result = 0
                    for shift in [0,32] {
                        let left = Float(bitPattern:UInt32(truncatingIfNeeded:a>>shift))
                        let right = Float(bitPattern:UInt32(truncatingIfNeeded:indexed ? scalar : b>>shift))
                        let value:Float
                        if !indexed && op & 0x20000000 == 0 {
                            value = op & 0x800000 == 0 ? left+right : left-right
                        } else { value = !indexed && op & 8192 != 0 ? left/right : left*right }
                        result |= Int(value.bitPattern)<<shift
                    }
                    return result
                }
                fp[d] = pair(fp[n],fp[m]) & (scalarOnly ? 0xffffffff : -1)
                fpHigh[d] = !scalarOnly && op & 0x40000000 != 0 ? pair(fpHigh[n],fpHigh[m]) : 0
            case _ where op & 0xffe0cc00 == 0x1e600800:
                let lhs = Double(bitPattern:UInt64(truncatingIfNeeded:fp[n]))
                let rhs = Double(bitPattern:UInt64(truncatingIfNeeded:fp[m]))
                let result:Double
                switch (op >> 12) & 3 {
                case 0: result = lhs * rhs
                case 1: result = lhs / rhs
                case 2: result = lhs + rhs
                default: result = lhs - rhs
                }
                fp[d] = Int(truncatingIfNeeded:result.bitPattern)
                fpHigh[d] = 0
            default: throw Stop(String(format:"%d 命令目 PC +0x%X 未対応 0x%08X",steps,here &- image.base,op))
            }
        }
    }
}
