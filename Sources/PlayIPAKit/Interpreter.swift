import Foundation

struct Stop: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Frame {
    var pendingTasks = 0
    var timedWork = false
    var waitingForMain = false
    let value: UInt32
    let steps: Int
    let pixels: Data
    var screen: GuestScreen?
    var editorID = 0
    var editorText:String?
    var session: GuestSession?
    var frameworkCalls = [String:Int]()

    // A frozen frame has no runnable state. Its step count is the time
    // of the successful presentation, not the subsequent failure.
    var stoppedReason:String?
    func frozen(after reason:String) -> Frame {
        var result = self
        result.session = nil
        result.editorID = 0
        result.editorText = nil
        result.timedWork = false
        result.waitingForMain = false
        result.pendingTasks = 0
        result.stoppedReason = reason
        return result
    }
}

enum Interpreter {
    static func run(_ raw: Data, input: UInt32 = 0, storyboard: Storyboard? = nil, sceneDelegate: String? = nil, info:[String:Any] = [:], bundles:[String:Data] = [:], localized:[String:Any]? = nil, allowedHosts:Set<String> = [], allowPOST:Bool = false, framework:(String) throws -> Data? = { _ in nil }) throws -> Frame {
        let data = try MachImage.thin(raw)
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Frame in
            func word(_ offset: Int) throws -> UInt32 {
                guard offset >= 0, offset <= bytes.count - 4 else { throw Stop("読み込み範囲外 \(offset)") }
                return UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            guard try word(0) == 0xfeedfacf, try word(4) == 0x0100000c, try word(12) == 2
            else { throw Stop("単一のARM64 Mach-O実行ファイルが必要です") }
            let count = Int(try word(16)), end = 32 + Int(try word(20))
            guard end <= bytes.count, count <= 4096 else { throw Stop("不正なヘッダ") }
            var cursor = 32, entry: Int?
            for _ in 0..<count {
                let cmd = try word(cursor), length = Int(try word(cursor + 4))
                guard length >= 8, cursor + length <= end else { throw Stop("不正なロードコマンド") }
                if cmd == 0x80000028 {
                    guard length >= 24, try word(cursor + 12) == 0 else { throw Stop("不正なLC_MAIN") }
                    entry = Int(try word(cursor + 8))
                }
                if cmd == 0x2c || cmd == 0x21 {
                    guard length >= 20, try word(cursor + 16) == 0 else { throw Stop("暗号化された実行ファイルは非対応です") }
                }
                cursor += length
            }
            guard var pc = entry, pc >= end, pc % 4 == 0 else { throw Stop("LC_MAINが見つかりません") }
            let image = try MachImage(data)
            try image.link(framework)
            if image.sections["__stubs"] != nil || image.sections["__objc_classlist"] != nil {
                let runtime = UIKitGuest(image,info:info)
                runtime.network = GuestHTTPAccess(allowedHosts:allowedHosts,allowPOST:allowPOST)
                runtime.collection.bundles = bundles
                runtime.localized = localized
                return try runtime.run(storyboard:storyboard,sceneDelegate:sceneDelegate)
            }
            // Guest ABI: X0 is a virtual RGBA buffer, W1 is the user input.
            var regs = [UInt32](repeating: 0, count: 32)
            regs[0] = 0x10000
            regs[1] = input
            var pixels = Data(count: 128 * 128 * 4)
            var zero = false
            for step in 1...500_000 {
                let op = try word(pc)
                let d = Int(op & 31), n = Int(op >> 5 & 31), m = Int(op >> 16 & 31)
                let imm = op >> 10 & 4095
                let shift = (op >> 21 & 1) * 16
                let literal = (op >> 5 & 65535) << shift
                let here = pc
                pc += 4
                switch op {
                case 0xd65f03c0:
                    return Frame(value: regs[0], steps: step, pixels: pixels)
                case 0xd503201f, 0xd503245f: break
                case _ where op & 0xffc00000 == 0x52800000: regs[d] = literal
                case _ where op & 0xffc00000 == 0x72800000:
                    regs[d] = (regs[d] & ~(UInt32(65535) << shift)) | literal
                case _ where op & 0xffe0fc00 == 0x4a000000: regs[d] = regs[n] ^ regs[m]
                case _ where op & 0xffe0fc00 == 0x2a000000: regs[d] = regs[n] | regs[m]
                case _ where op & 0xffe0fc00 == 0x0b000000: regs[d] = regs[n] &+ regs[m]
                case _ where op & 0xffe0fc00 == 0x1b007c00: regs[d] = regs[n] &* regs[m]
                case _ where op & 0xffc00000 == 0x11000000 && n != 31 && d != 31:
                    regs[d] = regs[n] &+ imm
                case _ where op & 0xffc00000 == 0x71000000 && n != 31:
                    regs[d] = regs[n] &- imm
                    zero = regs[d] == 0
                case _ where op & 0xffe08000 == 0x53000000 && (op >> 16 & 31) == (op >> 10 & 31) + 1:
                    regs[d] = regs[n] << (32 - (op >> 16 & 31))
                case _ where op & 0xfffffc00 == 0xb8004400 && n != 31 && d != n:
                    let index = Int(regs[n]) - 0x10000
                    guard index >= 0, index <= pixels.count - 4 else { throw Stop("画面メモリ範囲外") }
                    for i in 0..<4 { pixels[index+i] = UInt8(truncatingIfNeeded: regs[d] >> (8*i)) }
                    regs[n] += 4
                case _ where op & 0xff00001e == 0x54000000:
                    if zero == (op & 1 == 0) { pc = here + Int(Int32(bitPattern: op << 8) >> 13) * 4 }
                case _ where op & 0xfc000000 == 0x14000000:
                    pc = here + Int(Int32(bitPattern: op << 6) >> 6) * 4
                default:
                    throw Stop(String(format: "%d 命令目で停止  PC +0x%X  未対応 0x%08X", step, here, op))
                }
                regs[31] = 0
            }
            throw Stop("50万命令の上限に達しました")
        }
    }
}


