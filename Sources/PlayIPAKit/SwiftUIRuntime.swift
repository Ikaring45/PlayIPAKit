import Foundation

/// Interpreted SwiftUI entry points. All closures and metadata are guest addresses.
final class SwiftUIRuntime {
    struct Closure {
        let entry, context: Int
        init(_ entry: Int, _ context: Int) { self.entry = entry; self.context = context }
    }
    var conformance: Int?
    var content: Closure?
    var action: Closure?
    var label: Closure?
    var body = 0, app = 0, result = 0, metadata = 0
    var state = [Int:UInt8]()
}

extension UIKitGuest {
    // A resilient protocol conformance stores pairs of relative references:
    // a requirement descriptor and the guest's implementing thunk.
    private func appMethods(_ descriptor: Int) throws -> (Int,Int) {
        let flags = try image.load(descriptor &+ 12,4)
        guard flags & 0x10000 != 0, flags & 0xff00 == 0 else { throw Stop("未対応の App 準拠情報") }
        let p = descriptor &+ (flags & 0x40 == 0 ? 16 : 20)
        let count = try image.load(p,4)
        guard count <= 128 else { throw Stop("App 準拠情報が不正です") }
        var start = 0, body = 0
        for i in 0..<count {
            let row = p &+ (4+8*i)
            let ref = Int(Int32(truncatingIfNeeded:try image.load(row,4)))
            let target = row &+ (ref & ~1)
            let requirement = try ref & 1 == 0 ? target : image.load(target)
            let entry = row &+ 4 &+ Int(Int32(truncatingIfNeeded:try image.load(row &+ 4,4)))
            switch image.imports[requirement] {
            case "_$s7SwiftUI3AppP4body4BodyQzvgTq": body = entry
            case "_$s7SwiftUI3AppPxycfCTq": start = entry
            default: break
            }
        }
        guard body != 0, start != 0 else { throw Stop("SwiftUI App の初期化または body が見つかりません") }
        return (start,body)
    }

    func swiftCall(_ symbol: String) throws -> Bool {
        let x = cpu.x
        switch symbol {
        case "_swift_getWitnessTable":
            // A conformance descriptor is the guest handle for these witness lookups.
            guard x[0] != 0 else { throw Stop("空のプロトコル準拠です") }
        case "_$s7SwiftUI3AppPAAE4mainyyFZ":
            ui.conformance = x[1]
            ui.metadata = x[0]
            cpu.x[30] = 0
        case "_swift_getTypeByMangledNameInContext","_swift_getTypeByMangledNameInContextInMetadataState":
            // Guest-only storage for opaque values during WindowGroup construction.
            let storage = try make("Swift.Type")
            try cpu.write(storage,storage+128,8)
            try cpu.write(storage+128+64,128,8)
            cpu.x[0] = storage+8
        case "___chkstk_darwin":
            guard x[9] >= 0, x[9] <= cpu.stack.count else { throw Stop("Swift スタック容量超過") }
        case "_swift_allocObject":
            guard (0...512).contains(x[1]) else { throw Stop("Swift オブジェクト容量超過") }
            let obj = try make("Swift.Context")
            try cpu.write(obj,x[0],8)
            cpu.x[0] = obj
        case "_dispatch_once_f":
            if try cpu.read(x[0],8) != -1 {
                try cpu.write(x[0],-1,8)
                cpu.x[0] = x[1]
                cpu.continuation = x[2]
            }
        case "__availability_version_check":
            // Guest platform baseline: iOS 16.0.
            guard x[0] == 1 else { throw Stop("未対応のプラットフォーム照会") }
            let version = try cpu.read(x[1] &+ 4,4)
            cpu.x[0] = version <= 0x100000 ? 1 : 0
        case "_$s7SwiftUI11WindowGroupV2id5title11lazyContentACyxGSSSg_AA4TextVSgxyctcfC":
            ui.content = .init(x[6],x[7])
            cpu.x[30] = 0
        case "_$s7SwiftUI11WindowGroupV7contentACyxGxyXE_tcfC":
            ui.content = .init(x[0],x[1])
            cpu.x[30] = 0
        case "_$s7SwiftUI6ButtonV6action5labelACyxGyyc_xyXEtcfC":
            ui.action = .init(x[0],x[1])
            ui.label = .init(x[2],x[3])
            cpu.x[30] = 0
        case "_$s7SwiftUI5StateV12wrappedValueACyxGx_tcfC":
            guard image.imports[x[1]] == "_$sSbN" else { throw Stop("SwiftUI State は Bool のみ対応しています") }
            let location = try make("State<Bool>")
            let initial = try cpu.read(x[0],1)
            ui.state[location] = UInt8(initial)
            try cpu.write(x[8],initial,1)
            try cpu.write(x[8] &+ 8,location,8)
        case "_$s7SwiftUI5StateV12wrappedValuexvg", "_$s7SwiftUI5StateV12wrappedValuexvs":
            let location = try cpu.read(x[20] &+ 8,8)
            guard let current = ui.state[location] else { throw Stop("未対応の SwiftUI State 参照") }
            if symbol.hasSuffix("vg") { try cpu.write(x[8],Int(current),1) }
            else { ui.state[location] = UInt8(try cpu.read(x[0],1)) }
        default: return false
        }
        return true
    }

    private func evaluate(_ closure: SwiftUIRuntime.Closure) throws {
        guard closure.entry != 0 else { throw Stop("SwiftUI のクロージャがありません") }
        cpu.x[20] = closure.context
        cpu.x[8] = ui.result
        try cpu.execute(closure.entry,call:dispatch)
    }

    func swiftFrame(tapped:Bool) throws -> Frame {
        guard let descriptor = ui.conformance else { throw Stop("SwiftUI App 未初期化") }
        if tapped {
            guard let action = ui.action else { throw Stop("操作対象がありません") }
            try evaluate(action)
        } else {
            let (initialize,body) = try appMethods(descriptor)
            ui.body = body
            ui.app = try make("SwiftUI.App")
            ui.result = try make("SwiftUI.Content")
            cpu.x[31] = argv
            cpu.x[0] = ui.metadata
            cpu.x[20] = ui.metadata
            cpu.x[8] = ui.app
            try cpu.execute(initialize,call:dispatch)
        }
        ui.content = nil
        ui.action = nil
        ui.label = nil
        cpu.x[31] = argv
        try cpu.write(ui.result+24,0,8)
        try evaluate(.init(ui.body,ui.app))
        guard let content = ui.content else { throw Stop("未対応の SwiftUI Scene") }
        try evaluate(content)
        if let label = ui.label { try evaluate(label) }
        let modifiers = try cpu.read(ui.result+24,8)
        guard image.imports[modifiers] == "__swiftEmptyArrayStorage", try cpu.read(ui.result+16,1) == 0 else {
            throw Stop("未対応の SwiftUI View または Text 修飾子")
        }
        var item = GuestLabel()
        item.text = try swiftString(cpu.read(ui.result,8),cpu.read(ui.result+8,8))
        item.alignment = 1
        item.rect = [15,400,360,44]
        if ui.action != nil {
            item.button = 1
            item.color = "systemBlueColor"
        }
        var frame = Frame(value:0,steps:cpu.steps,pixels:Data())
        frame.screen = GuestScreen(labels:[item])
        if !tapped && ui.action != nil { frame.session = GuestSession(self) }
        return frame
    }
}
