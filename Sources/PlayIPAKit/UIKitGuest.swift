import Foundation
import Dispatch

struct GuestLabel {
    var button: Int?
    var fontSize = 17.0, bold = false
    var background = "clearColor"
    var text = "", color = "blackColor", alignment = 0
    var rect = [0.0,0.0,390.0,844.0]
}
struct GuestScreen {
    var depth = 0
    var layout: ConstraintLayout?
    func rectangles(width:Double, height:Double) throws -> [[Double]] {
        let frames = labels.map { $0.rect }
        return try layout?.solve(width:width,height:height,frames:frames) ?? frames
    }
    var background = "whiteColor"
    var labels = [GuestLabel]()
}

final class UIKitGuest {
    let image: MachImage
    let cpu: GuestCPU
    let ui = SwiftUIRuntime()
    var stringValues = [Int:String]()
    var processInfo = 0, notificationCenter = 0, application = 0
    var collection = Collections()
    var locks = Set<Int>()
    var inBackgroundBlock = false
    private var pendingBlocks = [(entry:Int,context:Int,main:Bool)]()
    private func drainBlocks() throws {
        guard !pendingBlocks.isEmpty else { return }
        inBackgroundBlock = true
        defer { inBackgroundBlock = false }
        let registers = cpu.x, fp = cpu.fp, high = cpu.fpHigh
        defer { cpu.x = registers; cpu.fp = fp; cpu.fpHigh = high }
        var index = 0
        while index < pendingBlocks.count {
            let block = pendingBlocks[index]
            index += 1
            cpu.x[31] = argv
            inBackgroundBlock = !block.main
            cpu.x[0] = block.context
            do { try cpu.execute(block.entry,call:dispatch) }
            catch let error as Stop {
                throw Stop("非同期処理 \(index)・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
            }
        }
        pendingBlocks.removeAll()
    }
    var groups = [Int:Int]()
    var globalsByPriority = [Int:Int]()
    var queues = [Int:String]()
    var applicationState = 1
    var classIDs = [String:Int]()
    var classes = [Int:String]()
    var selectors = [Int:String]()
    var objects = [Int:String]()
    var associations = [Int:[Int:Int]]()
    var attributes = [Int:[String:Int]]()
    var children = [Int:[Int]]()
    var labels = [Int:GuestLabel]()
    var delegate = 0, visible = 0, appMain = false
    var actions = [Int:(target:Int, selector:String)]()
    var layout: ConstraintLayout?
    var navigation = GuestNavigation()
    var argv = 0, guestErrno = 0
    var pendingOutlets = [(Int,String,Int)]()

    init(_ image: MachImage) {
        self.image = image
        cpu = GuestCPU(image)
    }

    func make(_ type: String) throws -> Int {
        guard objects.count < 8192 else { throw Stop("オブジェクト数超過") }
        let next = cpu.allocate()
        objects[next] = type
        return next
    }
    func type(_ id: Int) -> String {
        if let section = image.sections["__cfstring"], id >= section.address,
           id < section.address + section.size, (id-section.address) % 32 == 0 { return "NSString" }
        if let name = objects[id] ?? classes[id] { return name }
        if let symbol = image.imports[id], symbol.hasPrefix("_OBJC_CLASS_$_") {
            return String(symbol.dropFirst("_OBJC_CLASS_$_".count))
        }
        return "?"
    }
    func ro(_ id: Int) throws -> Int { try image.load(id &+ 32) & ~7 }
    func method(_ id: Int, _ selector: String) throws -> Int? {
        let list = try image.load(ro(id) &+ 32) & ~3
        if list == 0 { return nil }
        let flags = try image.load(list,4), count = try image.load(list &+ 4,4)
        let relative = flags & 0x80000000 != 0, step = flags & 0xfffc
        guard count <= 16384, step >= (relative ? 12 : 24) else { throw Stop("メソッド一覧不正") }
        func relativeAddress(_ a: Int) throws -> Int {
            a &+ Int(Int32(truncatingIfNeeded: try image.load(a,4)))
        }
        for i in 0..<count {
            let p = list &+ 8 &+ (i*step)
            var key = try relative ? relativeAddress(p) : image.load(p)
            if relative && flags & 0x40000000 == 0 { key = try image.load(key) }
            if try image.cString(key) == selector {
                selectors[key] = selector
                cpu.x[1] = key
                return try relative ? relativeAddress(p &+ 8) : image.load(p &+ 16)
            }
        }
        return nil
    }
    func text(_ id: Int) throws -> String {
        if id == 0 { return "" }
        if let s = stringValues[id] { return s }
        if let s = objects[id] { return s }
        let chars = try image.load(id &+ 16), length = try image.load(id &+ 24)
        guard (0...8192).contains(length) else { throw Stop("NSString サイズ超過") }
        if try image.load(id &+ 8,4) & 16 != 0 {
            let units = try (0..<length).map { UInt16(try image.load(chars &+ (2*$0),2)) }
            return String(decoding: units, as: UTF16.self)
        }
        return try image.string(image.offset(chars),limit:length)
    }

    func encodeString(_ string:String) throws -> (Int,Int) {
        guard string.utf8.count <= 65536 else { throw Stop("Swift 文字列が大きすぎます") }
        let bytes = Array(string.utf8)
        var lo = 0, hi = 0
        if bytes.count <= 15 {
            hi = ((bytes.allSatisfy { $0 < 128 } ? 0xe0 : 0xa0) | bytes.count) << 56
            for (i,byte) in bytes.enumerated() {
                if i < 8 { lo |= Int(byte) << (8*i) }
                else { hi |= Int(byte) << (8*(i-8)) }
            }
        } else {
            lo = bytes.count
            hi = try make("NSString")
            stringValues[hi] = string
        }
        return (lo,hi)
    }

    func swiftString(_ lo: Int, _ hi: Int) throws -> String {
        if let value = stringValues[hi] { return value }
        if let value = objects[hi] { return value }
        if hi & (1<<61) != 0 {
            let count = hi>>56 & 15
            let bytes = (0..<count).map { i in UInt8(truncatingIfNeeded: (i < 8 ? lo : hi) >> (8*(i%8))) }
            return String(decoding:bytes,as:UTF8.self)
        }
        let length = lo & 0xffffffffffff
        guard length <= 65536 else { throw Stop("Swift 文字列が大きすぎます") }
        let address = (hi & 0x0fffffffffffffff) + 32
        return try image.string(image.offset(address),limit:length)
    }

    private func conforms(_ id:Int, to target:Int) throws -> Bool {
        guard id != 0, target != 0 else { return false }
        guard var cls = classIDs[type(id)] else { throw Stop("未知の準拠型") }
        // Different compilations may emit distinct copies of the same
        // Objective-C protocol. Canonicalize by its runtime name.
        func name(_ proto:Int) throws -> String? {
            guard proto != 0, image.imports[proto] == nil else { return nil }
            let value = try image.cString(image.load(proto &+ 8))
            return value.isEmpty ? nil : value
        }
        let expected = try name(target)
        var visited = Set<Int>()
        var lists = [Int]()
        while classes[cls] != nil {
            guard visited.insert(cls).inserted, visited.count <= 64 else { throw Stop("継承上限") }
            lists.append(try image.load(ro(cls) &+ 40))
            cls = try image.load(cls &+ 8)
        }
        var budget = 2048
        while let list = lists.popLast() {
            if list == 0 { continue }
            let count = try image.load(list)
            guard (0...budget).contains(count) else { throw Stop("プロトコル数超過") }
            budget -= count
            for i in 0..<count {
                let proto = try image.load(list &+ (8+8*i))
                if proto == target { return true }
                if let expected, try name(proto) == expected { return true }
                if proto != 0, visited.insert(proto).inserted, image.imports[proto] == nil {
                    lists.append(try image.load(proto &+ 16))
                }
            }
        }
        return false
    }

    private func matches(_ id:Int, _ target:Int) throws -> Bool {
        guard id != 0, target != 0 else { return false }
        let expected = type(target)
        guard expected != "?" else { return false }
        var actual = type(id)
        let supers = ["NSMutableDictionary":"NSDictionary","NSMutableArray":"NSArray",
                      "NSMutableString":"NSString","UIButton":"UIControl","UIControl":"UIView",
                      "UILabel":"UIView","UIWindow":"UIView","UIView":"UIResponder",
                      "UIViewController":"UIResponder","UINavigationController":"UIViewController"]
        for _ in 0..<64 {
            if actual == expected { return true }
            if let cls = classIDs[actual] {
                let parent = try image.load(cls &+ 8)
                if parent == target { return true }
                actual = type(parent)
            } else if let parent = supers[actual] { actual = parent }
            else { return actual != "?" && expected == "NSObject" }
        }
        throw Stop("クラス継承の上限")
    }

    func dispatch(_ symbol: String) throws {
        let id = cpu.x[0], arg = cpu.x[2]
        let kind = type(id)
        switch symbol {
        case "_objc_copyWeak","_objc_moveWeak","_swift_unknownObjectWeakCopyInit","_swift_unknownObjectWeakTakeInit":
            try cpu.write(id,cpu.read(cpu.x[1],8),8)
            if symbol == "_objc_moveWeak" || symbol.hasSuffix("TakeInit") { try cpu.write(cpu.x[1],0,8) }
        case "_objc_destroyWeak","_swift_unknownObjectWeakDestroy": try cpu.write(id,0,8)
        case "_objc_storeStrong", "_swift_unknownObjectWeakAssign", "_swift_unknownObjectWeakInit", "_objc_storeWeak", "_objc_initWeak":
            try cpu.write(id,cpu.x[1],8)
            if symbol.hasPrefix("_objc_") && symbol != "_objc_storeStrong" { cpu.x[0] = cpu.x[1] }
        case "_swift_unknownObjectWeakLoadStrong", "_objc_loadWeakRetained", "_objc_loadWeak":
            cpu.x[0] = try cpu.read(id,8)
        case "_objc_getAssociatedObject": cpu.x[0] = associations[id]?[cpu.x[1]] ?? 0
        case "_objc_removeAssociatedObjects": associations.removeValue(forKey:id)
        case "_objc_setAssociatedObject":
            guard [0,1,769].contains(cpu.x[3]) else { throw Stop("関連オブジェクトのコピーは未対応です") }
            associations[id,default:[:]][cpu.x[1]] = arg == 0 ? nil : arg
        case "_swift_dynamicCastObjCProtocolConditional":
            guard (1...32).contains(cpu.x[1]) else { throw Stop("未対応のプロトコル構成") }
            for i in 0..<cpu.x[1] {
                if try !conforms(id,to:cpu.read(arg &+ (8*i),8)) {
                    cpu.x[0] = 0
                    break
                }
            }
        case "_swift_dynamicCastObjCClass", "_swift_dynamicCastClass":
            cpu.x[0] = kind == type(cpu.x[1]) ? id : 0
        case "_swift_getObjectType":
            guard let metadata = classes.first(where: { $0.value == kind })?.key else {
                throw Stop("未対応のゲスト型 \(kind)")
            }
            cpu.x[0] = metadata
        case "_objc_msgSendSuper2":
            let selector = try image.cString(cpu.x[1])
            guard ["init","viewDidLoad","viewWillAppear:","viewDidAppear:","viewWillDisappear:","viewDidDisappear:"].contains(selector) else { throw Stop("未対応の super 呼び出し \(selector)") }
            cpu.x[0] = try cpu.read(id,8)
        case "_objc_opt_isKindOfClass":
            cpu.x[0] = try matches(id,cpu.x[1]) ? 1 : 0
        case "_objc_opt_self", "_swift_getObjCClassMetadata", "_swift_getObjCClassFromMetadata", "_swift_bridgeObjectRetain",
             "_swift_beginAccess", "_swift_endAccess", "_swift_bridgeObjectRelease", "_swift_release",
             "_swift_unknownObjectRetain", "_swift_unknownObjectRelease", "_swift_retain": break
        case "_$ss11CommandLineO10unsafeArgvSpySpys4Int8VGSgGvgZ": cpu.x[0] = argv
        case "_$ss11CommandLineO4argcs5Int32VvgZ": cpu.x[0] = 1
        case "_$sSS10FoundationE36_unconditionallyBridgeFromObjectiveCySSSo8NSStringCSgFZ",
             "_$sSS10FoundationE34_conditionallyBridgeFromObjectiveC_6resultSbSo8NSStringC_SSSgztFZ":
            let string = try text(id)
            let (lo,hi) = try encodeString(string)
            if symbol.contains("34_conditionally") {
                try cpu.write(cpu.x[1],lo,8)
                try cpu.write(cpu.x[1] &+ 8,hi,8)
                cpu.x[0] = 1
            } else { cpu.x[0] = lo; cpu.x[1] = hi }
        case "_$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF":
            let result = try make("NSString")
            stringValues[result] = try swiftString(id,cpu.x[1])
            cpu.x[0] = result
        case "_CFStringCreateWithBytesNoCopy","_CFStringCreateWithBytes":
            guard (0...8192).contains(arg) else { throw Stop("CFString サイズ超過") }
            let encoding:String.Encoding
            switch cpu.x[3] & 0xffffffff {
            case 0x08000100: encoding = .utf8
            case 0x0600: encoding = .ascii
            case 0x0100,0x14000100: encoding = .utf16LittleEndian
            default: throw Stop("未対応の CFString エンコード")
            }
            let bytes = try (0..<arg).map { UInt8(try cpu.read(cpu.x[1] &+ $0,1)) }
            guard let string = String(bytes:bytes,encoding:encoding) else { cpu.x[0] = 0; return }
            let result = try make("NSString")
            stringValues[result] = string
            cpu.x[0] = result
        case "_CFStringGetLength": cpu.x[0] = try text(id).utf16.count
        case "_CFRelease", "_CFRetain": break
        case "__Znwm","__Znam","_malloc": cpu.x[0] = try cpu.reserve(id)
        case "_calloc":
            let (size,overflow) = id.multipliedReportingOverflow(by:cpu.x[1])
            guard !overflow, id >= 0, cpu.x[1] >= 0 else { throw Stop("無効な領域サイズ") }
            cpu.x[0] = try cpu.reserve(size)
        case "__ZdlPv","__ZdaPv","__ZdlPvm","__ZdaPvm","_free": try cpu.release(id)
        case "_os_unfair_lock_lock", "_os_unfair_lock_trylock", "_os_unfair_lock_unlock":
            guard id != 0, id & 3 == 0 else { throw Stop("無効なロック") }
            if symbol == "_os_unfair_lock_unlock" {
                guard locks.remove(id) != nil else { throw Stop("未取得のロック") }
            } else {
                let acquired = locks.insert(id).inserted
                if symbol == "_os_unfair_lock_trylock" { cpu.x[0] = acquired ? 1 : 0 }
                else if !acquired { throw Stop("再入ロックは未対応です") }
            }
        case "_dispatch_group_create":
            let group = try make("OS_dispatch_group")
            groups[group] = 0
            cpu.x[0] = group
        case "_dispatch_group_enter","_dispatch_group_leave","_dispatch_group_wait":
            guard let count = groups[id] else { throw Stop("不明なグループ") }
            if symbol == "_dispatch_group_wait" {
                guard count == 0 || cpu.x[1] == 0 else { throw Stop("非同期グループの待機は未対応です") }
                cpu.x[0] = count == 0 ? 0 : 1
            } else {
                let next = count + (symbol.hasSuffix("enter") ? 1 : -1)
                guard next >= 0 else { throw Stop("不正なグループ退出") }
                groups[id] = next
            }
        case "_dispatch_get_global_queue":
            guard cpu.x[1] == 0 else { cpu.x[0] = 0; return }
            if let existing = globalsByPriority[id] { cpu.x[0] = existing }
            else {
                let queue = try make("OS_dispatch_queue")
                queues[queue] = "global.\(id)"
                globalsByPriority[id] = queue
                cpu.x[0] = queue
            }
        case "_dispatch_queue_create":
            let label = try id == 0 ? "" : image.cString(id)
            let queue = try make("OS_dispatch_queue")
            queues[queue] = label
            cpu.x[0] = queue
        case "_dispatch_queue_get_label":
            guard let label = queues[id] else { throw Stop("未対応のキュー参照") }
            guard label.utf8.count < 512 else { throw Stop("キュー名の容量超過") }
            let storage = try make("Dispatch.Label")
            for (i,b) in label.utf8.enumerated() { try cpu.write(storage+i,Int(b),1) }
            cpu.x[0] = storage
        case "_dispatch_async":
            guard pendingBlocks.count < 256, queues[id] != nil || image.imports[id] == "__dispatch_main_q" else {
                throw Stop("未対応の非同期キュー")
            }
            let block = cpu.x[1]
            let entry = try cpu.read(block &+ 16,8)
            let descriptor = try cpu.read(block &+ 24,8)
            let size = try cpu.read(descriptor &+ 8,8)
            guard entry != 0, (32...4096).contains(size) else { throw Stop("未対応の非同期ブロック") }
            let copy = try cpu.reserve(size)
            for i in stride(from:0,to:size,by:8) {
                let width = min(8,size-i)
                try cpu.write(copy+i,cpu.read(block &+ i,width),width)
            }
            pendingBlocks.append((entry,copy,image.imports[id] == "__dispatch_main_q"))
        case "_dispatch_sync","_dispatch_barrier_sync":
            guard queues[id] != nil else { throw Stop("未対応の同期キュー") }
            let block = cpu.x[1]
            let entry = try cpu.read(block &+ 16,8)
            guard entry != 0 else { throw Stop("無効な同期ブロック") }
            cpu.x[0] = block
            cpu.continuation = entry
        case "___error", "_sysctl", "_sysctlbyname":
            // Keep system queries inside the interpreter. No host sysctl access.
            if guestErrno == 0 { guestErrno = try make("errno") }
            if symbol == "___error" { cpu.x[0] = guestErrno }
            else {
                try cpu.write(guestErrno,45,4) // Darwin ENOTSUP
                cpu.x[0] = 0xffffffff
            }
        case "_gettimeofday":
            guard cpu.x[1] == 0 else { throw Stop("タイムゾーン照会は未対応です") }
            let microseconds = Int(Date().timeIntervalSince1970 * 1_000_000)
            try cpu.write(id,microseconds / 1_000_000,8)
            try cpu.write(id &+ 8,microseconds % 1_000_000,4)
            cpu.x[0] = 0
        case "_CFAbsoluteTimeGetCurrent":
            cpu.fp[0] = Int(truncatingIfNeeded:Date().timeIntervalSinceReferenceDate.bitPattern)
        case "_CACurrentMediaTime":
            cpu.fp[0] = Int(truncatingIfNeeded:ProcessInfo.processInfo.systemUptime.bitPattern)
        case "_mach_absolute_time","_mach_continuous_time":
            cpu.x[0] = Int(truncatingIfNeeded:DispatchTime.now().uptimeNanoseconds)
        case "_mach_timebase_info":
            try cpu.write(id,1,4)
            try cpu.write(id &+ 4,1,4)
            cpu.x[0] = 0
        case "_objc_autoreleasePoolPush": cpu.x[0] = 1
        case "_objc_autoreleasePoolPop", "_objc_release", "_objc_retain", "_objc_retainAutoreleasedReturnValue",
             "_objc_claimAutoreleasedReturnValue", "_objc_unsafeClaimAutoreleasedReturnValue", "_objc_autoreleaseReturnValue",
             "_objc_retainAutoreleaseReturnValue", "_objc_opt_class": break
        case "_objc_allocWithZone", "_objc_alloc", "_objc_alloc_init", "_objc_opt_new": cpu.x[0] = try make(kind)
        case "_NSStringFromClass": cpu.x[0] = try make(kind)
        case "_UIApplicationMain", "_$s5UIKit17UIApplicationMainys5Int32VAD_SpySpys4Int8VGGSgSSSgAJtF":
            let name = try symbol == "_UIApplicationMain" ? text(cpu.x[3]) : swiftString(cpu.x[4],cpu.x[5])
            guard let item = classes.first(where: { $0.value == name }) else { throw Stop("未対応の UIApplicationDelegate \(name)") }
            delegate = item.key
            appMain = true
            cpu.x[30] = 0
        default:
            if try swiftCall(symbol) { return }
            if symbol.hasPrefix("_objc_retain_x"),
               let r = Int(symbol.dropFirst("_objc_retain_x".count)), (0..<31).contains(r) {
                cpu.x[0] = cpu.x[r]
                return
            }
            if symbol.hasPrefix("_objc_release_x") { return }
            for prefix in ["_swift_release_x","_swift_retain_x"] where symbol.hasPrefix(prefix) {
                if let r = Int(symbol.dropFirst(prefix.count)), (0..<31).contains(r) { return }
            }
            guard symbol == "_objc_msgSend" || symbol.hasPrefix("_objc_msgSend$") else { throw Stop("未対応の外部関数 \(symbol)") }
            let selector = try symbol == "_objc_msgSend" ? image.cString(cpu.x[1]) : String(symbol.dropFirst(14))
            if id == 0 { return }
            if try foundation(selector,id,kind,arg) { return }
            if let value = try navigation.route(id,selector,arg) { cpu.x[0] = value; return }
            switch selector {
            case "conformsToProtocol:": cpu.x[0] = try conforms(id,to:arg) ? 1 : 0
            case "isKindOfClass:": cpu.x[0] = try matches(id,arg) ? 1 : 0
            case "class", "init", "retain", "release", "autorelease": break
            case "new", "alloc": cpu.x[0] = try make(kind)
            case "initWithWindowScene:":
                guard type(arg) == "UIWindowScene" else { throw Stop("UIWindowScene が必要です") }
                attributes[id,default:[:]]["windowScene"] = arg
            case "endEditing:": cpu.x[0] = 0 // Guest has no text input responder.
            case "setHidden:":
                attributes[id,default:[:]][selector] = arg
                if arg == 0, kind.hasSuffix("Window") { visible = id }
                if arg != 0, visible == id { visible = 0 }
            case "isHidden": cpu.x[0] = attributes[id]?["setHidden:"] ?? 0
            case "rootViewController": cpu.x[0] = attributes[id]?["setRootViewController:"] ?? 0
            case "windowScene": cpu.x[0] = attributes[id]?["windowScene"] ?? 0
            case "mainScreen": cpu.x[0] = try make("UIScreen")
            case "bounds", "frame":
                for (i,v) in [0.0,0.0,390.0,844.0].enumerated() { cpu.fp[i] = Int(bitPattern:UInt(v.bitPattern)) }
            case "initWithFrame:", "setFrame:":
                if kind == "UILabel" || kind == "UIButton" {
                    let rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(bitPattern:Int64($0))) }
                    guard rect.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("不正なフレーム") }
                    labels[id,default:GuestLabel()].rect = rect
                }
            case "view":
                if attributes[id]?["view"] == nil { attributes[id,default:[:]]["view"] = try make("UIView") }
                cpu.x[0] = attributes[id]?["view"] ?? 0
            case "buttonWithType:": cpu.x[0] = try make("UIButton")
            case "setTitle:forState:":
                if cpu.x[3] == 0 {
                    labels[id,default:GuestLabel()].text = try text(arg)
                    labels[id]?.button = id
                    labels[id]?.alignment = 1
                    labels[id]?.color = "whiteColor"
                }
            case "setTitleColor:forState:": labels[id,default:GuestLabel()].color = type(arg)
            case "addTarget:action:forControlEvents:":
                if cpu.x[4] & 64 != 0 { actions[id] = (arg,try image.cString(cpu.x[3])) }
            case "setText:": labels[id,default:GuestLabel()].text = try text(arg)
            case "setTextColor:": labels[id,default:GuestLabel()].color = type(arg)
            case "setTextAlignment:": labels[id,default:GuestLabel()].alignment = arg
            case "setBackgroundColor:", "setRootViewController:", "setWindow:":
                attributes[id,default:[:]][selector] = arg
            case "window": cpu.x[0] = attributes[id]?["setWindow:"] ?? 0
            case "addSubview:":
                guard children[id,default:[]].count < 2048 else { throw Stop("ビュー数超過") }
                children[id,default:[]].append(arg)
            case "makeKeyAndVisible", "makeKeyWindow": visible = id
            default:
                // Guest class methods are stored on the metaclass. Tail-call
                // their implementation with the caller's arguments and return PC.
                if let cls = classIDs[kind] {
                    let receiver = try classes[id] != nil ? image.load(id) : cls
                    if let implementation = try method(receiver,selector) {
                        cpu.x[1] = selectors.first(where: { $0.value == selector })?.key ?? cpu.x[1]
                        cpu.continuation = implementation
                        return
                    }
                }
                if kind == "UIColor" && selector.hasSuffix("Color") { cpu.x[0] = try make(selector) }
                else { throw Stop("未対応のメソッド [\(kind) \(selector)]") }
            }
        }
    }

    func run(storyboard: Storyboard?, sceneDelegate: String?) throws -> Frame {
        if let list = image.sections["__objc_classlist"] {
            guard list.size <= 8*131072, list.size % 8 == 0 else { throw Stop("クラス数超過") }
            for i in 0..<(list.size/8) {
                let pointer = try image.load(list.address+8*i)
                let name = try image.cString(image.load(ro(pointer) &+ 24))
                classes[pointer] = name
                classIDs[name] = pointer
            }
        }
        let sp = cpu.x[31]
        cpu.x[0] = 1
        argv = sp
        cpu.x[1] = sp
        try cpu.write(sp,sp+32,8)
        try cpu.write(sp+32,0x707061,4)
        do {
            try cpu.execute(image.start,call:dispatch)
            try drainBlocks()
        } catch let error as Stop {
            throw Stop("起動処理 \(cpu.steps) ステップ・\(classes.count) クラス・\(image.modules.count) Framework\n" + (error.errorDescription ?? "未対応"))
        }
        if ui.conformance != nil { return try swiftFrame(tapped:false) }
        if !appMain { return Frame(value:UInt32(truncatingIfNeeded:cpu.x[0]),steps:cpu.steps,pixels:Data()) }
        cpu.x[31] = sp
        cpu.x[0] = try make(type(delegate))
        if let initialize = try method(delegate,"init") {
            try initializeGuest(initialize,object:cpu.x[0])
            guard cpu.x[0] != 0 else { throw Stop("アプリデリゲート初期化失敗") }
        }
        if let storyboard, sceneDelegate == nil { try install(storyboard,owner:cpu.x[0]) }
        application = try make("UIApplication")
        attributes[application,default:[:]]["delegate"] = cpu.x[0]
        cpu.x[2] = application
        cpu.x[3] = 0
        if let launch = try method(delegate,"application:didFinishLaunchingWithOptions:") {
            do {
                try cpu.execute(launch,call:dispatch)
            } catch let error as Stop {
                throw Stop("\(type(delegate)).didFinishLaunching・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
            }
        } else if storyboard != nil || sceneDelegate != nil {
            cpu.x[0] = 1
        } else { throw Stop("起動メソッドがありません") }
        let launched = cpu.x[0]
        if let sceneDelegate {
            let parts = sceneDelegate.split(separator:".")
            let mangled = "_TtC" + parts.map { String($0.utf8.count) + $0 }.joined()
            guard let name = classes.values.first(where:{ $0 == sceneDelegate || $0 == mangled }) else {
                throw Stop("SceneDelegate が見つかりません " + sceneDelegate)
            }
            var owner = try make(name)
            if let cls = classIDs[name], let initialize = try method(cls,"init") {
                cpu.x[0] = owner
                try initializeGuest(initialize,object:cpu.x[0])
                owner = cpu.x[0]
                guard owner != 0 else { throw Stop("シーンデリゲート初期化失敗") }
            }
            let scene = try make("UIWindowScene")
            attributes[scene,default:[:]]["delegate"] = owner
            if let storyboard {
                try install(storyboard,owner:owner)
                try invoke(owner,"setWindow:",visible,optional:true)
            }
            cpu.x[4] = try make("UISceneConnectionOptions")
            try invoke(owner,"scene:willConnectToSession:options:",scene,optional:storyboard != nil,
                       second:try make("UISceneSession"))
            try invoke(owner,"sceneWillEnterForeground:",scene,optional:true)
            applicationState = 0
            try invoke(owner,"sceneDidBecomeActive:",scene,optional:true)
        }
        applicationState = 0
        for (controller,setter,value) in pendingOutlets {
            try invoke(controller,setter,value)
        }
        try drainBlocks()
        try updateController()
        try drainBlocks()
        cpu.x[0] = launched
        var frame = try snapshot()
        if !actions.isEmpty { frame.session = GuestSession(self) }
        return frame
    }
    private func initializeGuest(_ entry:Int,object:Int) throws {
        do { try cpu.execute(entry,call:dispatch) }
        catch let error as Stop {
            throw Stop("\(type(object)).init・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
        }
    }

    func invoke(_ target:Int, _ selector:String, _ argument:Int, optional:Bool = false, second:Int = 0) throws {
        guard let cls = classes.first(where: { $0.value == type(target) })?.key,
              let entry = try method(cls,selector) else {
            if optional { return }
            throw Stop("メソッドがありません [\(type(target)) \(selector)]")
        }
        cpu.x[31] = cpu.low + cpu.stack.count - 256
        cpu.x[0] = target
        cpu.x[2] = argument
        cpu.x[3] = second
        do { try cpu.execute(entry,call:dispatch) }
        catch let error as Stop {
            throw Stop("\(type(target)).\(selector)・\(cpu.steps) ステップ\n" + (error.errorDescription ?? "未対応"))
        }
    }
    func tap(_ button: Int) throws -> Frame {
        if ui.conformance != nil { return try swiftTap(button) }
        guard let view = attributes[navigation.current]?["view"], children[view]?.contains(button) == true,
              let action = actions[button] else { throw Stop("未対応のボタン操作です") }
        try invoke(action.target,action.selector,button)
        try drainBlocks()
        try updateController()
        try drainBlocks()
        cpu.x[0] = 0
        return try snapshot()
    }
    private func snapshot() throws -> Frame {
        guard visible != 0, let view = attributes[navigation.current]?["view"] else { throw Stop("表示可能なルートビューがありません") }
        var screen = GuestScreen(depth:navigation.depth,layout:layout)
        if let color = attributes[view]?["setBackgroundColor:"] { screen.background = type(color) }
        for child in children[view] ?? [] {
            if var label = labels[child] {
                if let color = attributes[child]?["setBackgroundColor:"] { label.background = type(color) }
                screen.labels.append(label)
            }
        }
        if layout != nil {
            let rects = try screen.rectangles(width:390,height:844)
            for i in screen.labels.indices { screen.labels[i].rect = rects[i] }
        }
        var frame = Frame(value:UInt32(truncatingIfNeeded:cpu.x[0]),steps:cpu.steps,pixels:Data())
        frame.frameworkCalls = cpu.frameworkCalls
        frame.screen = screen
        return frame
    }
}

actor GuestSession {
    private let runtime: UIKitGuest
    init(_ runtime: UIKitGuest) { self.runtime = runtime }
    func tap(_ button: Int) throws -> Frame {
        var result = try runtime.tap(button)
        result.session = self
        return result
    }
}
