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
    var body = 0, app = 0, result = 0, metadata = 0
    var viewBody = 0, instance = 0, textStorage = 0
    var vertical = false, insideLabel = false
    var buttonTitle: String?
    var state = [Int:UInt8]()
}

extension UIKitGuest {
    // A resilient protocol conformance stores pairs of relative references:
    // a requirement descriptor and the guest's implementing thunk.
    private func witnesses(_ descriptor: Int) throws -> (Int,Int) {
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
            case "_$s7SwiftUI3AppP4body4BodyQzvgTq", "_$s7SwiftUI4ViewP4body4BodyQzvgTq": body = entry
            case "_$s7SwiftUI3AppPxycfCTq": start = entry
            default: break
            }
        }
        guard body != 0 else { throw Stop("SwiftUI body が見つかりません") }
        return (start,body)
    }

    private func viewMethod(_ descriptor: Int) throws -> Int {
        if image.imports[descriptor] != nil { return 0 }
        return try witnesses(descriptor).1
    }

    private func textValue(_ address:Int) throws -> String {
        let modifiers = try cpu.read(address &+ 24,8)
        guard (image.imports[modifiers] == "__swiftEmptyArrayStorage" || modifiers == ui.textStorage),
              try cpu.read(address &+ 16,1) == 0 else {
            throw Stop("未対応の SwiftUI View または Text 修飾子")
        }
        return try swiftString(cpu.read(address,8),cpu.read(address &+ 8,8))
    }

    private func captureTitle(_ closure:SwiftUIRuntime.Closure) throws -> String {
        guard !ui.insideLabel else { throw Stop("ボタンの入れ子は未対応です") }
        ui.insideLabel = true
        let registers = cpu.x, floatRegisters = cpu.fp, position = cpu.pc
        defer {
            ui.insideLabel = false
            cpu.x = registers
            cpu.fp = floatRegisters
            cpu.pc = position
        }
        let buffer = try make("SwiftUI.Label")
        cpu.x[20] = closure.context
        cpu.x[8] = buffer
        try cpu.execute(closure.entry,call:dispatch)
        return try textValue(buffer)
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
            // Virtual value operations for guest Button data inside a TupleView.
            let destroy = 0x500000100, copy = 0x500000108
            image.imports[destroy] = "PlayIPA.destroy"
            image.imports[copy] = "PlayIPA.copy"
            try cpu.write(storage+128+8,destroy,8)
            try cpu.write(storage+128+16,copy,8)
            try cpu.write(storage+8+44,24,4)
            try cpu.write(storage+8+48,32,4)
            cpu.x[0] = storage+8
        case "PlayIPA.destroy": break
        case "PlayIPA.copy":
            for i in stride(from:0,to:32,by:8) {
                try cpu.write(x[0] &+ i,cpu.read(x[1] &+ i,8),8)
            }
        case "_$s7SwiftUI19HorizontalAlignmentV6centerACvgZ":
            ui.vertical = true
            cpu.x[0] = 0
        case "_$s7SwiftUI18LocalizedStringKeyV13stringLiteralACSS_tcfC":
            cpu.x[2] = 0
            cpu.x[3] = ui.textStorage
        case let name where name.hasPrefix("_$s7SwiftUI4TextV_9tableName6bundle7comment"):
            cpu.x[2] = 0
            cpu.x[3] = ui.textStorage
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
            ui.viewBody = try viewMethod(cpu.read(x[31] &+ 8,8))
            ui.content = .init(x[6],x[7])
            cpu.x[30] = 0
        case "_$s7SwiftUI11WindowGroupV7contentACyxGxyXE_tcfC":
            ui.viewBody = try viewMethod(x[3])
            ui.content = .init(x[0],x[1])
            cpu.x[30] = 0
        case "_$s7SwiftUI6ButtonV6action5labelACyxGyyc_xyXEtcfC":
            ui.action = .init(x[0],x[1])
            ui.buttonTitle = try captureTitle(.init(x[2],x[3]))
            try cpu.write(x[8],x[0],8)
            try cpu.write(x[8] &+ 8,x[1],8)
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
            let (initialize,body) = try witnesses(descriptor)
            guard initialize != 0 else { throw Stop("SwiftUI App 初期化がありません") }
            ui.textStorage = try make("SwiftUI.EmptyModifiers")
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
        ui.buttonTitle = nil
        ui.vertical = false
        cpu.x[31] = argv
        try cpu.write(ui.result+24,0,8)
        if ui.instance == 0 {
            try evaluate(.init(ui.body,ui.app))
            guard let content = ui.content else { throw Stop("未対応の SwiftUI Scene") }
            try evaluate(content)
            if ui.viewBody != 0 {
                ui.instance = ui.result
                ui.result = try make("SwiftUI.ViewBody")
            }
        }
        if ui.instance != 0 {
            cpu.x[31] = argv
            try evaluate(.init(ui.viewBody,ui.instance))
        }
        var labels = [GuestLabel]()
        var spacing = 0.0
        if ui.vertical {
            spacing = Double(bitPattern:UInt64(bitPattern:Int64(try cpu.read(ui.result+8,8))))
            guard spacing.isFinite, abs(spacing) < 400 else { throw Stop("VStack の間隔が不正です") }
            var heading = GuestLabel()
            heading.alignment = 1
            heading.text = try textValue(ui.result+24)
            heading.rect = [15,422-spacing/2-22,360,22]
            labels.append(heading)
        }
        var item = GuestLabel()
        item.alignment = 1
        item.rect = [15,ui.vertical ? 422+spacing/2 : 411,360,22]
        if let title = ui.buttonTitle {
            item.text = title
            item.button = 1
            item.color = "systemBlueColor"
        } else { item.text = try textValue(ui.result) }
        labels.append(item)
        var frame = Frame(value:0,steps:cpu.steps,pixels:Data())
        frame.screen = GuestScreen(labels:labels)
        if !tapped && ui.action != nil { frame.session = GuestSession(self) }
        return frame
    }
}
