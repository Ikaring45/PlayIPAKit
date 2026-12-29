import Foundation

/// Interpreted SwiftUI entry points. All closures and metadata are guest addresses.
final class SwiftUIRuntime {
    struct Closure {
        let entry, context: Int
        init(_ entry: Int, _ context: Int) { self.entry = entry; self.context = context }
    }
    // Direct native retain counts for closure lifetime queries. Storage is
    // still arena-backed and reclaimed with the rest of the guest.
    static let immortalRefCounts = Int(bitPattern:0x80000004ffffffff)
    var staticObjects = [Int:Int]()
    var identityBox:(metadata:Int,witness:Int,source:Int)?
    var nativeCounts = [Int:Int]()
    var classAllocations = [Int:(metadata:Int,size:Int,alignmentMask:Int)]()
    func updateNativeCount(_ ref:Int,by amount:Int) {
        guard let count = nativeCounts[ref] else { return }
        // A later retain cannot restore a reliable lifetime after a final release.
        nativeCounts[ref] = count > 0 ? count+amount : 0
    }
    var bridgedClasses = [String:Int]()
    var importedClassForMetadata = [Int:Int]()
    var specializations = Set<Int>()
    var genericClasses = [Int:[Int:Int]]()
    var existentialTypes = [Int:Int]()
    var compositions = [String:Int]()
    var constrainedTypes = [Int:(superclass:Int,proto:Int)]()
    var swiftProtocols = [Int:(descriptor:Int,classOnly:Bool)]()
    var protocolTypes = [Int:Int]()
    var objcExistentials = [Int:Int]()
    var anyMetadata = [String:Int]()
    var optionalObject = 0, nullObject = 0
    var emptySet = 0
    var referenceSetTypes = [Int:Int]()
    var referenceSets = [Int:GuestReferenceSet]()
    var mainDispatchQueue:Int?
    var mainActorType = 0, mainActor = 0
    var defaultActors = Set<Int>()
    var actorCandidates = Set<Int>()
    var conformance: Int?
    var objectArrayCapacity = [Int:Int]()
    var arrayMetadata = 0, anyArrayMetadata = 0
    var priorityType = 0
    var stringArrayType = 0, stringArrayStorage = 0
    var objectArrayTypes = Set<Int>()
    var guestObjectArrays = [Int:(metadata:Int,limit:Int)]()
    var foreignTypes = [Int:Int]()
    var foreignCFStrings = [Int:Int]()
    var dictionarySources = [Int:Int]()
    var dictionaryLayouts = [Int:GuestDictionaryLayout]()
    var numberProtocolTuples = [String:Int]()
    var weakTypes = [GuestWeakShape:Int]()
    var errorBoxes = [Int:(payload:Int,metadata:Int,witness:Int)]()
    var errorExistential = 0
    var groupObserverType = 0
    var eligibilityPublishers = [Int:Int]()
    var dictionaries = [Int:GuestDictionaryStorage]()
    var hashValues = [Int:Hasher]()
    var staticConformances:[Int:[Int]]?
    var content: Closure?
    var action: Closure?
    var body = 0, app = 0, result = 0, metadata = 0
    var viewBody = 0, instance = 0, textStorage = 0
    var vertical = 0, insideLabel = false
    struct Style {
        var size = 17.0
        var color = "blackColor"
    }
    var styles = [Int:Style]()
    enum Destination {
        case text(GuestLabel)
        case view(Closure)
    }
    struct Page {
        let screen: GuestScreen
        let body, instance, result: Int
        let action: Closure?
        let destination: Destination?
    }
    var stack = false
    var destination: Destination?
    var pages = [Page]()
    var current: GuestScreen?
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
        guard (image.imports[modifiers] == "__swiftEmptyArrayStorage" || modifiers == ui.textStorage || ui.styles[modifiers] != nil),
              try cpu.read(address &+ 16,1) == 0 else {
            throw Stop("未対応の SwiftUI View または Text 修飾子")
        }
        return try swiftString(cpu.read(address,8),cpu.read(address &+ 8,8))
    }

    private func captureTitle(_ closure:SwiftUIRuntime.Closure) throws -> String {
        guard !ui.insideLabel else { throw Stop("ボタンの入れ子は未対応です") }
        ui.insideLabel = true
        let registers = cpu.x, floatRegisters = cpu.fp, high = cpu.fpHigh, position = cpu.pc
        defer {
            ui.insideLabel = false
            cpu.x = registers
            cpu.fp = floatRegisters
            cpu.fpHigh = high
            cpu.pc = position
        }
        let buffer = try make("SwiftUI.Label")
        cpu.x[20] = closure.context
        cpu.x[8] = buffer
        try cpu.execute(closure.entry,call:dispatch)
        return try textValue(buffer)
    }

    private func guestTypeName(_ descriptor:Int) throws -> String {
        var current = descriptor, path = [String]()
        for _ in 0..<8 {
            let kind = try image.load(current,4) & 0x1f
            guard kind == 0 || (16...18).contains(kind) else { break }
            let site = current &+ 8
            let offset = Int(Int32(truncatingIfNeeded:try image.load(site,4)))
            guard offset != 0 else { break }
            let component = try image.cString(site &+ offset)
            guard !component.isEmpty, component.utf8.count <= 512 else { break }
            path.append(component)
            if kind == 0 { break }
            let link = current &+ 4
            let delta = Int(Int32(truncatingIfNeeded:try image.load(link,4)))
            if delta == 0 { break }
            let target = link &+ (delta & ~1)
            current = try delta & 1 == 0 ? target : image.load(target,8)
        }
        guard !path.isEmpty else { throw Stop("Swift 型名がありません") }
        return path.reversed().joined(separator:".")
    }

    // Foreign class metadata has a different descriptor and witness layout
    // from a struct wrapping NSString. Accept only a complete CFString root
    // with a preinstalled, pointer-sized reference value witness table.
    private func foreignMetadata(_ candidate:Int) throws -> Int {
        guard candidate != 0, try cpu.read(candidate,8) == 0x203 else {
            return try foreignReferenceType(candidate)
        }
        let desc = try cpu.read(candidate &+ 8,8)
        guard try image.load(desc,4) == 0x60010,
              try image.load(desc &+ 20,4) == 0,
              try image.load(desc &+ 36,4) == 0,
              try image.load(desc &+ 44,4) == 0,
              try cpu.read(candidate &+ 16,8) == 0,
              try guestTypeName(desc) == "__C.CFString" else { throw Stop("未対応の Swift 外部クラス") }
        let table = try cpu.read(candidate &- 8,8)
        // A complete, inline, non-POD reference aligned to eight bytes.
        guard table != 0, try cpu.read(table &+ 64,8) == 8, try cpu.read(table &+ 72,8) == 8,
              try cpu.read(table &+ 80,4) & 0x004300ff == 0x10007 else { throw Stop("CFString の値型情報が不正です") }
        if let existing = ui.foreignCFStrings[desc] { return existing }
        ui.foreignCFStrings[desc] = candidate
        return candidate
    }

    func mainActorMetadata() throws -> Int {
        if ui.mainActorType == 0 {
            let storage = try make("Swift.MainActor.Type")
            try installReferenceTable(storage)
            let metadata = storage+8
            try cpu.write(metadata,metadata,8)
            objects[metadata] = "Swift.MainActor.Type"
            ui.mainActorType = metadata
        }
        return ui.mainActorType
    }

    func swiftCall(_ symbol: String) throws -> Bool {
        if (symbol.hasPrefix("_swift_task_") || symbol.hasPrefix("_swift_continuation_") ||
            symbol == GuestSwiftTasks.checkedInit || symbol == GuestSwiftTasks.checkedResume ||
            symbol == GuestSwiftTasks.checkedError ||
            symbol == GuestSwiftTasks.valueFunction || symbol == GuestSwiftTasks.yieldFunction ||
            symbol == "PlayIPA.asyncComplete"),
           try asyncCall(symbol) { return true }
        let x = cpu.x
        switch symbol {
        case "_$sSo8NSNumberC10FoundationE14integerLiteralABSi_tcfC":
            return try foundation("numberWithInteger:",0,"NSNumber",x[0])
        case "_$s7SwiftUI4FontV5titleACvgZ":
            cpu.x[0] = try make("title")
        case "_$s7SwiftUI5ColorV5greenACvgZ", "_$s7SwiftUI5ColorV6orangeACvgZ":
            cpu.x[0] = try make(symbol.contains("green") ? "systemGreenColor" : "systemOrangeColor")
        case "_$s7SwiftUI4TextV4fontyAcA4FontVSgF", "_$s7SwiftUI4TextV15foregroundColoryAcA0E0VSgF":
            guard ui.styles[x[4]] != nil || x[4] == ui.textStorage || image.imports[x[4]] == "__swiftEmptyArrayStorage"
                else { throw Stop("未対応の Text 修飾子") }
            var style = ui.styles[x[4]] ?? .init()
            switch type(x[0]) {
            case "title": style.size = 28
            case "systemGreenColor","systemOrangeColor": style.color = type(x[0])
            default: throw Stop("未対応の書式")
            }
            let token = try make("Text.Style")
            ui.styles[token] = style
            cpu.x[0] = x[1]
            cpu.x[1] = x[2]
            cpu.x[2] = x[3]
            cpu.x[3] = token
        case "_$s7SwiftUI15NavigationStackV4rootACyAA0C4PathVq_Gq_yXE_tcAFRszrlufC":
            guard !ui.stack, x[0] != 0 else { throw Stop("未対応の NavigationStack") }
            ui.stack = true
            cpu.x[20] = x[1]
            cpu.continuation = x[0]
        case "_$s7SwiftUI14NavigationLinkV11destination5labelACyxq_Gq__xyXEtcfC":
            guard ui.stack, ui.buttonTitle == nil else { throw Stop("未対応の NavigationLink") }
            if image.imports[x[4]] == "_$s7SwiftUI4TextVN" {
                ui.destination = .text(try textLabel(x[0]))
            } else {
                let body = try viewMethod(x[6])
                guard body != 0 else { throw Stop("未対応の遷移先 View") }
                // Copy the guest value before its temporary stack storage expires.
                let table = try cpu.read(x[4] &- 8,8)
                let size = try image.imports[table] == "_$sytWV" ? 0 : cpu.read(table &+ 64,8)
                guard (0...512).contains(size) else { throw Stop("遷移先 View のサイズ超過") }
                let instance = try make("SwiftUI.Destination")
                for i in 0..<size { try cpu.write(instance+i,cpu.read(x[0] &+ i,1),1) }
                ui.destination = .view(.init(body,instance))
            }
            ui.buttonTitle = try captureTitle(.init(x[1],x[2]))
            try cpu.write(x[8],try make("NavigationLink"),8)
        case "_$sSo17OS_dispatch_queueC8DispatchE4mainABvgZ":
            cpu.x[0] = try swiftMainQueue()
        case "_$s8Dispatch25_dispatchPreconditionTestySbAA0A9PredicateOF":
            cpu.x[0] = try dispatchPredicateResult(x[0]) ? 1 : 0
        case Self.dispatchPredicate, "_$sSo17OS_dispatch_queueC8DispatchE20AutoreleaseFrequencyOMa",
             "_$sSo17OS_dispatch_queueC8DispatchE10AttributesVMa",
             "_$s8Dispatch0A3QoSVMa", "_$s8Dispatch0A3QoSV0B6SClassOMa",
             "_$s8Dispatch0A13WorkItemFlagsVMa", "_$s8Dispatch0A4TimeVMa":
            if dispatchMetadata[symbol] == nil {
                let record = try make("Swift.Dispatch.Type")
                let table = record + 128
                let size = (symbol == "_$s8Dispatch0A3QoSVMa" || symbol == Self.dispatchPredicate) ? 16 : 8
                try cpu.write(record,table,8)
                try cpu.write(record+8,symbol.hasSuffix("OMa") ? 0x201 : 0x200,8)
                image.imports[0x500000100] = "PlayIPA.destroy"
                image.imports[0x500000160] = "PlayIPA.dispatchCopy"
                image.imports[0x500000168] = "PlayIPA.dispatchInject"
                image.imports[0x500000170] = "PlayIPA.dispatchTag"
                for i in [0,2,3,4,5] { try cpu.write(table+i*8,0x500000160,8) }
                try cpu.write(table+8,0x500000100,8)
                try cpu.write(table+64,size,8)
                try cpu.write(table+72,size,8)
                try cpu.write(table+80,symbol.hasSuffix("OMa") ? 0x200007 : 7,4)
                try cpu.write(table+88,0x500000170,8)
                try cpu.write(table+96,0x500000100,8)
                try cpu.write(table+104,0x500000168,8)
                dispatchMetadata[symbol] = record+8
            }
            cpu.x[0] = dispatchMetadata[symbol] ?? 0
            cpu.x[1] = 0
        case "PlayIPA.dispatchCopy":
            try cpu.write(x[0],cpu.read(x[1],8),8)
            if dispatchMetadata["_$s8Dispatch0A3QoSVMa"] == x[2] || dispatchMetadata[Self.dispatchPredicate] == x[2] {
                try cpu.write(x[0] &+ 8,cpu.read(x[1] &+ 8,8),8)
            }
        case "PlayIPA.dispatchInject":
            let offset = dispatchMetadata[Self.dispatchPredicate] == x[2] ? 8 : 0
            try cpu.write(x[0] &+ offset,x[1] & 0xffffffff,8)
        case "PlayIPA.dispatchTag":
            let offset = dispatchMetadata[Self.dispatchPredicate] == x[1] ? 8 : 0
            cpu.x[0] = try cpu.read(x[0] &+ offset,4)
        case "_$ss10SetAlgebraPyxqd__ncSTRd__7ElementQyd__ACRtzlufCTj":
            let storage = try cpu.read(x[0],8)
            guard dispatchMetadata.values.contains(x[3]), image.imports[storage] == "__swiftEmptyArrayStorage"
            else { throw Stop("未対応の Dispatch オプション配列") }
            try cpu.write(x[8],0,8)
        case "_$ss10SetAlgebraPxycfCTj":
            guard dispatchMetadata.values.contains(x[0]) || dispatchMetadata.values.contains(x[20]) else { throw Stop("未対応の SetAlgebra") }
            try cpu.write(x[8],0,8)
        case let qos where qos.hasPrefix("_$s8Dispatch0A3QoSV") && qos.hasSuffix("ACvgZ"):
            let priorities = ["background":9,"utility":17,"default":21,"userInitiated":25,"unspecified":0]
            guard let priority = priorities.first(where:{ qos.contains($0.key + "ACvgZ") }) else { throw Stop("未対応の QoS") }
            try cpu.write(x[8],priority.value,8)
            try cpu.write(x[8] &+ 8,0,8)
        case "_$sSo17OS_dispatch_queueC8DispatchE10AttributesV10concurrentAEvgZ":
            try cpu.write(x[8],1,8)
        case "_$sSo17OS_dispatch_queueC8DispatchE5label3qos10attributes20autoreleaseFrequency6targetABSS_AC0D3QoSVAbCE10AttributesVAbCE011AutoreleaseI0OABSgtcfC":
            let queue = try make("OS_dispatch_queue")
            queues[queue] = try swiftString(x[0],x[1])
            attributes[queue] = ["target":x[5],"qos":try cpu.read(x[2],8),"flags":try cpu.read(x[3],8)]
            cpu.x[0] = queue
        case "_$sSo17OS_dispatch_queueC8DispatchE5labelSSvg":
            guard let label = queues[x[20]] else { throw Stop("不明な Swift キュー") }
            let encoded = try encodeString(label)
            cpu.x[0] = encoded.0
            cpu.x[1] = encoded.1
        case "_$s15GroupActivities0A13StateObserverCMa":
            if ui.groupObserverType == 0 { ui.groupObserverType = try make("GroupStateObserver.Type") }
            cpu.x[0] = ui.groupObserverType
            cpu.x[1] = 0
        case "_$s15GroupActivities0A13StateObserverCACycfC":
            guard ui.groupObserverType != 0, x[20] == ui.groupObserverType else {
                throw Stop("グループ状態の監視型が不正です")
            }
            let observer = try make("GroupStateObserver")
            try cpu.write(observer,ui.groupObserverType,8)
            ui.nativeCounts[observer] = 1
            cpu.x[0] = observer
        case "_$s15GroupActivities0A13StateObserverC014$isEligibleForA7Session7Combine9PublishedV9PublisherVySb_Gvg":
            let owner = x[20]
            guard type(owner) == "GroupStateObserver" else { throw Stop("グループ状態の監視元が不正です") }
            if ui.eligibilityPublishers[owner] == nil {
                let ref = try make("Published<Bool>.Publisher")
                // No host session exists in the guest. Eligibility starts false.
                attributes[ref] = ["eligible":0]
                ui.eligibilityPublishers[owner] = ref
            }
            try cpu.write(x[8],ui.eligibilityPublishers[owner] ?? 0,8)
        case "_$sScMMa":
            cpu.x[0] = try mainActorMetadata()
            cpu.x[1] = 0
        case "_$sScM6sharedScMvgZ":
            if ui.mainActor == 0 { ui.mainActor = try make("Swift.MainActor") }
            cpu.x[0] = ui.mainActor
        case "_swift_defaultActor_initialize":
            // The executor identity is the guest object. Keep runtime state
            // outside its storage to leave the guest's own fields untouched.
            guard objects[x[0]] != nil, (ui.nativeCounts[x[0]] ?? 0) > 0,
                  ui.actorCandidates.remove(x[0]) != nil else { throw Stop("Actor の初期化対象が不正です") }
            ui.defaultActors.insert(x[0])
        case "_swift_defaultActor_destroy":
            guard ui.defaultActors.remove(x[0]) != nil else { throw Stop("未初期化の Actor です") }
        case "_$sScA15unownedExecutorScevgTj":
            guard x[20] != 0, x[20] == ui.mainActor || ui.defaultActors.contains(x[20]) else { throw Stop("未対応の Swift Actor") }
            cpu.x[0] = x[20]
            cpu.x[1] = 0
        case "_swift_task_isCurrentExecutor":
            guard x[0] != 0, x[1] == 0, x[0] == ui.mainActor || ui.defaultActors.contains(x[0]) else {
                throw Stop("未対応の Swift Executor")
            }
            let executor = swiftTasks.active?.executor ?? (localThreadID == 1 ? ui.mainActor : 0)
            cpu.x[0] = x[0] == executor ? 1 : 0
        case "_swift_getForeignTypeMetadata":
            cpu.x[0] = try foreignMetadata(x[1])
            cpu.x[1] = 0
        case "_swift_getWitnessTable":
            // A conformance descriptor is the guest handle for these witness lookups.
            guard x[0] != 0 else { throw Stop("空のプロトコル準拠です") }
        case "_$s7SwiftUI3AppPAAE4mainyyFZ":
            ui.conformance = x[1]
            ui.metadata = x[0]
            cpu.x[30] = 0
        case "_swift_getGenericMetadata":
            guard let instances = ui.genericClasses[x[2]], let cls = instances[try cpu.read(x[1],8)] else {
                throw Stop("未登録の Swift ジェネリック型です")
            }
            cpu.x[0] = cls
            cpu.x[1] = 0 // MetadataState.complete
        case "_swift_getTypeByMangledNameInContext2", "_swift_getTypeByMangledNameInContext","_swift_getTypeByMangledNameInContextInMetadataState":
            if let target = try taskClassArrayType(x[0],length:x[1]) {
                cpu.x[0] = target
                return true
            }
            if let target = try taskDictionaryType(x[0],length:x[1]) {
                cpu.x[0] = target
                return true
            }
            if let target = try swiftProtocolType(reference:x[0],length:x[1]) {
                cpu.x[0] = target
                return true
            }
            if let cls = try objcGenericClass(reference:x[0],length:x[1]) {
                cpu.x[0] = cls
                return true
            }
            if let desc = try? referenceSetDescriptor(x[0],length:x[1]) {
                cpu.x[0] = try referenceSetMetadata(desc)
                return true
            }
            if let shape = try? weakShape(x[0],length:x[1]) {
                cpu.x[0] = try weakMetadata(shape)
                return true
            }
            if let tuple = try numberProtocolTupleMetadata(x[0],length:x[1]) {
                cpu.x[0] = tuple
                return true
            }
            if x[1] == 6, (try? image.string(image.offset(x[0]),limit:6)) == "SaySSG" {
                if ui.stringArrayType == 0 {
                    let storage = try make("Swift.Array<String>.Type")
                    try installWitnesses(storage,optional:false)
                    try cpu.write(storage+8,0x200,8)
                    ui.stringArrayType = storage+8
                }
                cpu.x[0] = ui.stringArrayType
                return true
            }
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
            try cpu.write(storage+8+48,32 + 56 * max(0,ui.vertical-1),4)
            if (4...256).contains(x[1]), let p = try? image.offset(x[0]),
               let raw = try? image.string(p,limit:x[1]), raw.hasPrefix("So"), raw.hasSuffix("_p") {
                let body = raw.dropFirst(2).dropLast(2)
                let digits = body.prefix(while:{ $0.isNumber })
                let name = String(body.dropFirst(digits.count))
                if !name.isEmpty, Int(digits) == name.utf8.count {
                    objects[storage+8] = name
                    try indexGuestProtocols()
                    if let proto = protocolIDs[name] { ui.objcExistentials[storage+8] = proto }
                }
            }
            if x[1] == 10, (try? image.load(x[0],1)) == 2,
               (try? image.string(image.offset(x[0] &+ 5),limit:5)) == "yyXlG" {
                let site = x[0] &+ 1
                let relative = Int(Int32(truncatingIfNeeded:try image.load(site,4)))
                if relative != 0, image.imports[site &+ relative] == "_$ss23_ContiguousArrayStorageCMn" {
                    ui.objectArrayTypes.insert(storage+8)
                }
            }
            ui.dictionaryLayouts[storage+8] = try dictionaryLayout(x[0],length:x[1])
            cpu.x[0] = storage+8
        case "_swift_arrayInitWithCopy","_swift_arrayInitWithTakeNoAlias","_swift_arrayInitWithTakeFrontToBack",
             "_swift_arrayInitWithTakeBackToFront","_swift_arrayDestroy":
            try guestArrayOperation(symbol)
        case let name where name.hasPrefix("PlayIPA.weak.") || name.hasPrefix("PlayIPA.weakOptional."):
            try weakOperation(name)
        case "PlayIPA.destroy": break
        case "PlayIPA.protocolCopy", "PlayIPA.classProtocolCopy":
            let size = symbol == "PlayIPA.protocolCopy" ? 40 : 16
            for i in stride(from:0,to:size,by:8) {
                try cpu.write(x[0] &+ i,cpu.read(x[1] &+ i,8),8)
            }
        case "PlayIPA.copy":
            for i in stride(from:0,to:32,by:8) {
                try cpu.write(x[0] &+ i,cpu.read(x[1] &+ i,8),8)
            }
        case "_$s7SwiftUI19HorizontalAlignmentV6centerACvgZ":
            ui.vertical += 1
            cpu.x[0] = 0
        case "_$s7SwiftUI18LocalizedStringKeyV13stringLiteralACSS_tcfC":
            cpu.x[2] = 0
            cpu.x[3] = ui.textStorage
        case let name where name.hasPrefix("_$s7SwiftUI4TextV_9tableName6bundle7comment"):
            cpu.x[2] = 0
            cpu.x[3] = ui.textStorage
        case "___chkstk_darwin":
            guard x[9] >= 0, x[9] <= cpu.stack.count else { throw Stop("Swift スタック容量超過") }
        // Single-word TaskLocal values in this synchronous guest context.
        case "_$ss9TaskLocalC12wrappedValueAByxGx_tcfc":
            guard type(x[20]) == "Swift.Context" else { throw Stop("TaskLocal 初期化エラー") }
            taskDefaults[x[20]] = try cpu.read(x[0],8)
            cpu.x[0] = x[20]
        case "_swift_task_localValueGet":
            cpu.x[0] = taskBindings.last(where:{ $0.key == x[0] })?.value ?? 0
        case "_swift_task_localValuePush":
            guard taskBindings.count < 256 else { throw Stop("TaskLocal の深さ上限") }
            taskBindings.append((x[0],x[1]))
        case "_swift_task_localValuePop":
            guard taskBindings.popLast() != nil else { throw Stop("TaskLocal の範囲外") }
        case "_$ss9TaskLocalC3getxyF":
            guard let initial = taskDefaults[x[20]] else { throw Stop("未初期化の TaskLocal") }
            let binding = taskBindings.last(where:{ $0.key == x[20] })
            let value = try binding.map { try cpu.read($0.value,8) } ?? initial
            try cpu.write(x[8],value,8)
        case "_$ss21_findStringSwitchCase5cases6stringSiSays06StaticB0VG_SStF":
            cpu.x[0] = try staticStringCase(in:x[0],matching:swiftString(x[1],x[2]))
        case "PlayIPA.anyHashableCopy":
            _ = try hashableIdentity(at:x[1])
            let words = try (0..<5).map { try cpu.read(x[1] &+ (8*$0),8) }
            for (i,word) in words.enumerated() { try cpu.write(x[0] &+ (8*i),word,8) }
        case "PlayIPA.anyHashableDestroy":
            // Like other guest existential values, storage lives in the session arena.
            _ = try hashableIdentity(at:x[0])
        case "_$ss11AnyHashableV13_rawHashValue4seedS2i_tF":
            _ = try hashableIdentity(at:x[20])
            try hashableIdentityOperation("PlayIPA.hashableSeeded")
        case "_$ss11AnyHashableV2eeoiySbAB_ABtFZ":
            cpu.x[0] = try hashableIdentity(at:x[0]) == hashableIdentity(at:x[1]) ? 1 : 0
        case "PlayIPA.hashableCanonical", "PlayIPA.hashableEqual",
             "PlayIPA.hashableValue", "PlayIPA.hashableCombine",
             "PlayIPA.hashableSeeded", "PlayIPA.hashableBase":
            try hashableIdentityOperation(symbol)
        case "_$ss11AnyHashableVyABxcSHRzlufC":
            try boxHashableObject(at:x[0],metadata:x[1],conformance:x[2],into:x[8])
        case "_swift_initStackObject":
            let p = x[1]
            guard knownHeapMetadata(x[0]), p & 7 == 0, p >= cpu.low, p >= x[31],
                  p <= cpu.low + cpu.stack.count - 16 else {
                throw Stop("Swift スタックオブジェクトの型または範囲が不正です")
            }
            // initForNotFreeing: extra strong 0, unowned 2, pure Swift bit 1.
            // These slots are reusable and have no preceding once token.
            try cpu.write(p,x[0],8)
            try cpu.write(p+8,5,8)
            ui.nativeCounts[p] = 1
            cpu.x[0] = p
        case "_swift_setDeallocating":
            let p = x[0]
            guard ui.nativeCounts[p] == 1, p >= cpu.low, p <= cpu.low+cpu.stack.count-16,
                  try cpu.read(p+8,8) == 5 else {
                throw Stop("Swift スタックオブジェクトの最後の参照を確認できません")
            }
            // decrementFromOneNonAtomic marks the header as deinitializing.
            // The caller still owns the stack bytes and runs the destructor.
            try cpu.write(p+8,(1 << 32) | 5,8)
            ui.nativeCounts[p] = 0
        case "_swift_verifyEndOfLifetime":
            guard x[0] >= cpu.low, ui.nativeCounts[x[0]] == 0 else {
                throw Stop("Swift スタックオブジェクトが解放されていません")
            }
            ui.nativeCounts[x[0]] = nil
        case "_swift_initStaticObject":
            cpu.x[0] = try initializeStaticObject(metadata:x[0],at:x[1])
            cpu.frameworkCalls[symbol,default:0] += 1
        case "_swift_allocError":
            // The returned pair contains the error reference and writable
            // payload. A null source lets the caller initialize the latter.
            let meta = x[0]
            guard meta >= 8, meta & 7 == 0, image.imports[meta-8] == "_$sBi64_WV",
                  try image.load(meta,8) == 0x201, x[1] != 0, x[3] == 0 || (x[2] != 0 && x[3] == 1) else {
                throw Stop("未対応の Swift エラー型")
            }
            let descriptor = try image.load(meta &+ 8,8)
            guard try image.load(descriptor,4) & 0x9f == 18,
                  try image.load(descriptor &+ 20,4) == 0 else { throw Stop("未対応の Swift エラー列挙型") }
            let ref = try make("Swift.Error"), payload = ref+32
            if x[2] != 0 { try cpu.write(payload,cpu.read(x[2],8),8) }
            ui.errorBoxes[ref] = (payload,meta,x[1])
            cpu.x[0] = ref
            cpu.x[1] = payload
        case "_swift_willThrow":
            // The debugger hook leaves the error register (x21) intact.
            guard ui.errorBoxes[x[21]] != nil || type(x[21]) == "NSError" else { throw Stop("未登録の Swift エラー送出") }
        case "_swift_getErrorValue":
            guard let box = ui.errorBoxes[x[0]] else { throw Stop("未登録の Swift エラー値") }
            try cpu.write(x[2],box.payload,8)
            try cpu.write(x[2] &+ 8,box.metadata,8)
            try cpu.write(x[2] &+ 16,box.witness,8)
        case "_$s10Foundation22_convertNSErrorToErrorys0E0_pSo0C0CSgF":
            guard x[0] != 0, type(x[0]) == "NSError" else { throw Stop("NSError が必要です") }
            // NSError is already a reference and round-trips the same box.
            cpu.x[0] = x[0]
        case "_$s10Foundation22_convertErrorToNSErrorySo0E0Cs0C0_pF":
            let ref = x[0]
            if type(ref) == "NSError" { return true }
            guard let box = ui.errorBoxes[ref] else { throw Stop("未対応の Swift エラー変換") }
            let desc = try image.load(box.metadata &+ 8,8)
            let domain = try make("NSString")
            stringValues[domain] = try guestTypeName(desc)
            let info = try make("NSDictionary")
            collection.dictionaries[info] = [:]
            // Imported word enums use their raw integer as the guest code.
            // CustomNSError domains and userInfo providers are not modeled.
            attributes[ref] = ["domain":domain,"code":try cpu.read(box.payload,8),"userInfo":info]
            objects[ref] = "NSError"
        case "_swift_deallocError":
            guard ui.errorBoxes[x[0]]?.metadata == x[1] else { throw Stop("Swift エラーの型が一致しません") }
            ui.errorBoxes[x[0]] = nil
            objects[x[0]] = nil
            attributes[x[0]] = nil
        case "_swift_allocObject":
            guard (0...512).contains(x[1]) else { throw Stop("Swift オブジェクト容量超過") }
            // Swift allocates both closure contexts and ordinary class instances
            // here. Preserve the class for guest Objective-C method lookup.
            let obj = try make(classes[x[0]] ?? "Swift.Context")
            try cpu.write(obj,x[0],8)
            ui.nativeCounts[obj] = 1
            if x[1] >= 16 && !ui.objectArrayTypes.contains(x[0]) { ui.actorCandidates.insert(obj) }
            if ui.objectArrayTypes.contains(x[0]) {
                guard x[1] >= 32 else { throw Stop("Swift オブジェクト配列の領域が不足しています") }
                ui.guestObjectArrays[obj] = (x[0],(x[1]-32)/8)
            }
            if classes[x[0]] != nil { ui.classAllocations[obj] = (x[0],x[1],x[2]) }
            cpu.x[0] = obj
        case "_swift_deallocPartialClassInstance":
            // Failable initializer for the allocated class itself. A superclass
            // boundary would require walking and executing ivar destroyers.
            let p = x[0]
            if p == 0 { break }
            guard let allocation = ui.classAllocations[p],
                  let kind = objects[p], classes[allocation.metadata] == kind,
                  x[1] == allocation.metadata || ui.bridgedClasses[kind] == x[1],
                  x[2] == allocation.size, x[3] == allocation.alignmentMask,
                  (8...512).contains(x[2]), [0,1,3,7,15].contains(x[3]),
                  ui.nativeCounts[p] == 1, try cpu.read(p,8) == allocation.metadata else {
                throw Stop("Swift の部分初期化オブジェクトを解放できません")
            }
            // Guest arena addresses are never reused. Clear the failed object
            // and retire its registration without invoking a full deinit.
            for offset in stride(from:0,to:allocation.size,by:8) {
                try cpu.write(p+offset,0,min(8,allocation.size-offset))
            }
            ui.classAllocations[p] = nil
            ui.nativeCounts[p] = nil
            attributes[p] = nil
            objects[p] = nil
        case "_dispatch_once":
            if try cpu.read(x[0],8) != -1 {
                let entry = try cpu.read(x[1] &+ 16,8)
                guard entry != 0 else { throw Stop("無効な初期化ブロック") }
                try cpu.write(x[0],-1,8)
                cpu.x[0] = x[1]
                cpu.continuation = entry
            }
        case "_$ss11_StringGutsV4growyySiF", "_$sSS15reserveCapacityyySiF":
            // Guest strings use copy-on-append storage.
            guard (0...65536).contains(x[0]) else { throw Stop("Swift 文字列の容量上限") }
        case "_$sSS6appendyySSF", "_$sSS2peoiyySSz_SStFZ":
            let address = symbol.contains("append") ? x[20] : x[0]
            let i = symbol.contains("append") ? 0 : 1
            let lhs = try swiftString(cpu.read(address,8),cpu.read(address &+ 8,8))
            let (lo,hi) = try encodeString(lhs + swiftString(x[i],x[i+1]))
            try cpu.write(address,lo,8)
            try cpu.write(address &+ 8,hi,8)
        case "_$sSS1poiyS2S_SStFZ":
            let (lo,hi) = try encodeString(swiftString(x[0],x[1]) + swiftString(x[2],x[3]))
            cpu.x[0] = lo
            cpu.x[1] = hi
        case "_$sSh15minimumCapacityShyxGSi_tcfC":
            guard classes[x[1]] != nil, x[2] != 0 else { throw Stop("未対応の Swift Set 要素型") }
            let meta = try referenceSetMetadata(image.load(x[1] &+ 64,8))
            cpu.x[0] = try allocateReferenceSet(meta,minimum:x[0])
        case "_$ss11_SetStorageC4copy8originalAByxGs05__RawaB0C_tFZ":
            cpu.x[0] = try copyReferenceSet(x[0],metadata:x[20],minimum:nil)
        case "_$ss11_SetStorageC6resize8original8capacity4moveAByxGs05__RawaB0C_SiSbtFZ":
            cpu.x[0] = try copyReferenceSet(x[0],metadata:x[20],minimum:x[1])
        case "_$ss11_SetStorageC8allocate8capacityAByxGSi_tFZ":
            cpu.x[0] = try allocateReferenceSet(x[20],minimum:x[0])
        case "_$sSh10FoundationE36_unconditionallyBridgeFromObjectiveCyShyxGSo5NSSetCSgFZ":
            guard x[0] == 0 || (objects[x[0]] == "NSSet" && collection.arrays[x[0],default:[]].isEmpty) else { throw Stop("未対応の NSSet") }
            // Only empty connection options are produced by the guest scene.
            if ui.emptySet == 0 { ui.emptySet = try make("Swift.EmptySet") }
            cpu.x[0] = ui.emptySet
        case "_$ss018_bridgeAnyObjectToB0yypyXlSgF":
            try bridgeObject(x[0],into:x[8])
        case "_$ss27_bridgeAnythingToObjectiveCyyXlxlF", "_$ss38_bridgeAnythingNonVerbatimToObjectiveCyyXlxnlF":
            var metadata = x[1]
            if image.imports[metadata] == "_$sypN" {
                // Any has a three-word inline buffer followed by its dynamic type.
                metadata = try cpu.read(x[0] &+ 24,8)
            }
            cpu.x[0] = try objectiveCValue(at:x[0],metadata:metadata)
        // TaskPriority is a one-byte struct with no spare values.
        // Optional<TaskPriority> stores a separate tag in the next byte.
        case "_$sScPMa":
            if ui.priorityType == 0 {
                let record = try make("Swift.TaskPriority.Type")
                let table = record+128
                try cpu.write(record,table,8)
                try cpu.write(record+8,0x200,8)
                for (i,op) in ["Copy","Destroy","Copy","Copy","Copy","Copy","GetTag","SetTag"].enumerated() {
                    let slot = record+256+i*8
                    image.imports[slot] = "PlayIPA.priority" + op
                    try cpu.write(table+i*8,slot,8)
                }
                try cpu.write(table+64,1,8)
                try cpu.write(table+72,1,8)
                ui.priorityType = record+8
            }
            cpu.x[0] = ui.priorityType
            cpu.x[1] = 0
        case "PlayIPA.priorityCopy":
            try cpu.write(x[0],cpu.read(x[1],1),1)
        case "PlayIPA.priorityDestroy": break
        case "PlayIPA.priorityGetTag":
            guard x[1] == 1 else { throw Stop("未対応の優先度タグ") }
            let tag = try cpu.read(x[0] &+ 1,1)
            guard tag <= 1 else { throw Stop("優先度タグが不正です") }
            cpu.x[0] = tag
        case "PlayIPA.prioritySetTag":
            guard x[2] == 1, x[1] == 0 || x[1] == 1 else { throw Stop("未対応の優先度タグ") }
            if x[1] == 1 { try cpu.write(x[0],0,1) }
            try cpu.write(x[0] &+ 1,x[1],1)
        case "PlayIPA.objectCopy":
            try cpu.write(x[0],cpu.read(x[1],8),8)
        case "PlayIPA.storeReferenceTag":
            guard x[2] == 1, x[1] == 0 || x[1] == 1 else { throw Stop("未対応の Swift 列挙型タグ") }
            if x[1] == 1 { try cpu.write(x[0],0,8) }
        case "PlayIPA.loadReferenceTag":
            guard x[1] == 1 else { throw Stop("未対応の Swift 列挙型タグ") }
            cpu.x[0] = try cpu.read(x[0],8) == 0 ? 1 : 0
        case "PlayIPA.objectTag":
            cpu.x[0] = try cpu.read(x[0],8) == 0 ? 1 : 0
        case "_$ss12StaticStringV11descriptionSSvg":
            let value = try staticStringValue(x[0],x[1],x[2] & 255)
            let words = try encodeString(value)
            cpu.x[0] = words.0
            cpu.x[1] = words.1
        case "_$ss9_typeName_9qualifiedSSypXp_SbtF":
            let name = type(x[0])
            guard name != "?" else { throw Stop("未対応の型名") }
            let (lo,hi) = try encodeString(name)
            cpu.x[0] = lo
            cpu.x[1] = hi
        case "_$ss17_assertionFailure__4file4line5flagss5NeverOs12StaticStringV_SSAHSus6UInt32VtF":
            let message = (try? swiftString(x[3],x[4])) ?? "Swift assertion failure"
            throw Stop("アプリ側で停止: " + String(message.prefix(240)))
        case "_$sSo8NSObjectC10ObjectiveCE2eeoiySbAB_ABtFZ":
            let lhs = x[0], rhs = x[1], kind = type(lhs)
            guard lhs != 0, rhs != 0, kind != "?", type(rhs) != "?" else {
                throw Stop("Swift のオブジェクト比較対象が不正です")
            }
            if let cls = classIDs[kind], let imp = try inheritedMethod(cls,"isEqual:",isClass:false) {
                cpu.x[0] = try runBlockHelper(imp,lhs,registerSelector("isEqual:"),rhs) & 1
            } else if kind == "NSString", type(rhs) == kind {
                cpu.x[0] = try text(lhs) == text(rhs) ? 1 : 0
            } else if let number = collection.numbers[lhs] {
                cpu.x[0] = collection.numbers[rhs] == number ? 1 : 0
            } else { cpu.x[0] = lhs == rhs ? 1 : 0 }
        case "_$sSo8NSObjectC10ObjectiveCE13_rawHashValue4seedS2i_tF":
            let object = x[20], kind = type(object)
            guard object != 0, kind != "?" else { throw Stop("ハッシュの対象が不明です") }
            let value:Int
            if let cls = classIDs[kind], let imp = try inheritedMethod(cls,"hash",isClass:false) {
                value = try runBlockHelper(imp,object,registerSelector("hash"))
            } else if kind == "NSString" { value = try text(object).hashValue }
            else { value = collection.numbers[object]?.hashValue ?? object }
            // Reuse the guest table's seed throughout this session.
            var hasher = Hasher()
            if x[0] != 0 { hasher.combine(x[0]) }
            hasher.combine(value)
            cpu.x[0] = hasher.finalize()
        case "_$ss6HasherV5_seedABSi_tcfC","_$ss6HasherVABycfC":
            var hasher = Hasher()
            // Guest-local table domain, never persisted across sessions.
            if symbol == "_$ss6HasherV5_seedABSi_tcfC", x[0] != 0 { hasher.combine(x[0]) }
            try storeHasher(hasher,at:x[8])
        case "_$ss18_DictionaryStorageC6resize8original8capacity4moveAByxq_Gs05__RawaB0C_SiSbtFZ":
            cpu.x[0] = try resizeDictionary(x[20],original:x[0],capacity:x[1])
        case "_$ss18_DictionaryStorageC4copy8originalAByxq_Gs05__RawaB0C_tFZ":
            let (source,_) = try checkedDictionary(x[0])
            guard source.layout == ui.dictionaryLayouts[x[20]] else { throw Stop("Swift 辞書のコピー先が不正です") }
            cpu.x[0] = try allocateDictionary(x[20],capacity:min(source.capacity,4096),copying:x[0])
        case "_$ss18_DictionaryStorageC8allocate8capacityAByxq_GSi_tFZ":
            cpu.x[0] = try allocateDictionary(x[20],capacity:x[0])
        case "_$ss6HasherV8_combineyySuF","_$ss6HasherV8_combineyys6UInt64VF",
             "_$ss6HasherV8_combineyys5UInt8VF","_$ss6HasherV8_combineyys6UInt16VF",
             "_$ss6HasherV8_combineyys6UInt32VF":
            var value = try guestHasher(at:x[20])
            if symbol.contains("UInt8") { value.combine(UInt8(truncatingIfNeeded:x[0])) }
            else if symbol.contains("UInt16") { value.combine(UInt16(truncatingIfNeeded:x[0])) }
            else if symbol.contains("UInt32") { value.combine(UInt32(truncatingIfNeeded:x[0])) }
            else { value.combine(UInt(bitPattern:x[0])) }
            try storeHasher(value,at:x[20])
        case "_$ss27_stringCompareWithSmolCheck__9expectingSbs11_StringGutsV_ADs01_G16ComparisonResultOtF":
            let lhs = try swiftString(x[0],x[1]), rhs = try swiftString(x[2],x[3])
            // The ABI has two comparison predicates, equal and less.
            cpu.x[0] = (x[4] & 1 == 0 ? lhs == rhs : lhs < rhs) ? 1 : 0
        case "_$sSS4hash4intoys6HasherVz_tF":
            var value = try guestHasher(at:x[0])
            try swiftString(x[1],x[2]).hash(into:&value)
            try storeHasher(value,at:x[0])
        case "_$ss6HasherV8finalizeSiyF", "_$ss6HasherV9_finalizeSiyF":
            // These instance methods use the Swift self register.
            cpu.x[0] = try guestHasher(at:x[20]).finalize()
        case "_swift_isUniquelyReferenced_nonNull_native","_swift_isUniquelyReferenced_native",
             "_swift_isUniquelyReferenced_nonNull_bridgeObject","_swift_isUniquelyReferenced_bridgeObject":
            // Guest ARC tracking is partial across bridges. Let Swift copy
            // instead of granting an unverified exclusive in-place mutation.
            cpu.x[0] = 0
        case "_$ss15ContiguousArrayV15reserveCapacityyySiFyXl_Ts5":
            try copyObjectArray(at:x[20],minimum:x[0])
        case "_$ss15ContiguousArrayV36_reserveCapacityAssumingUniqueBuffer8oldCountySi_tFyXl_Ts5":
            let storage = try cpu.read(x[20],8)
            let capacity = try objectArrayLimit(storage)
            guard (0...capacity).contains(x[0]), try cpu.read(storage+16,8) == x[0] else {
                throw Stop("Swift 配列の要素数が不正です")
            }
            if x[0] == capacity { try copyObjectArray(at:x[20],minimum:x[0]+1) }
        case "_$ss15ContiguousArrayV12_endMutationyyFyXl_Ts5":
            // Eager copies mean there is no outstanding mutation lock.
            let storage = try cpu.read(x[20],8)
            let capacity = try objectArrayLimit(storage)
            guard (0...capacity).contains(try cpu.read(storage+16,8)) else { throw Stop("Swift 配列の要素数が不正です") }
        case "_$sSa034_makeUniqueAndReserveCapacityIfNotB0yyFyXl_Ts5",
             "_$ss15ContiguousArrayV034_makeUniqueAndReserveCapacityIfNotD0yyFyXl_Ts5":
            try copyObjectArray(at:x[20],minimum:nil)
        case "_$sSa16_createNewBuffer14bufferIsUnique15minimumCapacity13growForAppendySb_SiSbtFyXl_Ts5":
            try copyObjectArray(at:x[20],minimum:x[1])
        case "_$sSa37_appendElementAssumeUniqueAndCapacity_03newB0ySi_xntFyXl_Ts5",
             "_$ss15ContiguousArrayV37_appendElementAssumeUniqueAndCapacity_03newD0ySi_xntFyXl_Ts5":
            let storage = try cpu.read(x[20],8)
            guard let capacity = ui.objectArrayCapacity[storage], (0..<capacity).contains(x[0]),
                  try cpu.read(storage+16,8) == x[0], x[1] != 0 else { throw Stop("Swift 配列の追加位置が不正です") }
            try cpu.write(storage+32+x[0]*8,x[1],8)
            try cpu.write(storage+16,x[0]+1,8)
        case "_swift_conformsToProtocol2", "_swift_conformsToProtocol":
            cpu.x[0] = try classWitness(metadata:x[0],protocolDescriptor:x[1])
        case "_swift_getFunctionReplacement":
            // This interpreter does not install dynamic replacements.
            guard image.sections["__swift5_replace"] == nil else { throw Stop("動的置換は未対応です") }
            cpu.x[0] = 0
        case "_swift_once":
            if try cpu.read(x[0],8) != -1 {
                guard x[1] != 0 else { throw Stop("Swift 初期化関数がありません") }
                try cpu.write(x[0],-1,8)
                cpu.x[0] = x[2]
                cpu.continuation = x[1]
            }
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

    private func textLabel(_ address:Int) throws -> GuestLabel {
        var label = GuestLabel()
        label.text = try textValue(address)
        label.alignment = 1
        if let style = ui.styles[try cpu.read(address &+ 24,8)] {
            label.fontSize = style.size
            label.color = style.color
        }
        let height = ceil(label.fontSize * 1.28)
        label.rect = [15,422-height/2,360,height]
        return label
    }

    private func displayPage(_ labels:[GuestLabel], initial:Bool = false) -> Frame {
        var screen = GuestScreen(depth:ui.pages.count,labels:labels)
        if !ui.pages.isEmpty {
            var back = GuestLabel()
            back.text = "‹ 戻る"
            back.color = "systemBlueColor"
            back.rect = [16,20,100,44]
            back.button = 2
            screen.labels.append(back)
        }
        ui.current = screen
        var frame = Frame(value:0,steps:cpu.steps,pixels:Data())
        frame.screen = screen
        frame.frameworkCalls = cpu.frameworkCalls
        if initial && (ui.action != nil || ui.destination != nil) { frame.session = GuestSession(self) }
        return frame
    }

    func swiftTap(_ button:Int) throws -> Frame {
        guard let screen = ui.current, screen.labels.contains(where:{ $0.button == button }) else {
            throw Stop("無効な画面操作")
        }
        if button == 2, let previous = ui.pages.popLast() {
            ui.viewBody = previous.body
            ui.instance = previous.instance
            ui.result = previous.result
            ui.action = previous.action
            ui.destination = previous.destination
            return displayPage(previous.screen.labels.filter { $0.button != 2 })
        }
        guard let target = ui.destination else { return try swiftFrame(tapped:true) }
        guard ui.pages.count < 32 else { throw Stop("SwiftUI の画面階層が上限です") }
        ui.pages.append(.init(screen:screen,body:ui.viewBody,instance:ui.instance,result:ui.result,
                              action:ui.action,destination:target))
        switch target {
        case .text(let detail):
            ui.destination = nil
            ui.action = nil
            return displayPage([detail])
        case .view(let closure):
            ui.viewBody = closure.entry
            ui.instance = closure.context
            ui.result = try make("SwiftUI.ViewBody")
            return try renderBody(initial:false)
        }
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
        if pendingWorkCount > 0 { try drainBlocks() }
        return try renderBody(initial:!tapped)
    }

    private func renderBody(initial:Bool) throws -> Frame {
        ui.content = nil
        ui.action = nil
        ui.buttonTitle = nil
        ui.vertical = 0
        ui.stack = !ui.pages.isEmpty
        ui.destination = nil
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
        // A nested leading VStack contributes one header per level,
        // followed by the innermost Text and its siblings in tuple order.
        guard ui.vertical <= 8 else { throw Stop("VStack の階層が上限です") }
        var gaps = [Double]()
        for level in 0..<ui.vertical {
            let bits = try cpu.read(ui.result+24*level+8,8)
            let gap = Double(bitPattern:UInt64(bitPattern:Int64(bits)))
            guard gap.isFinite, abs(gap) < 400 else { throw Stop("VStack の間隔が不正です") }
            gaps.append(gap)
        }
        var labels = [GuestLabel]()
        let start = ui.result + 24*ui.vertical
        for i in 0..<ui.vertical { labels.append(try textLabel(start + i*32)) }
        if let title = ui.buttonTitle {
            var item = GuestLabel()
            item.alignment = 1
            item.rect = [15,0,360,22]
            item.text = title
            item.button = 1
            item.color = "systemBlueColor"
            labels.append(item)
        } else { labels.append(try textLabel(start + 32*ui.vertical)) }
        var y = 422 - (labels.reduce(0.0) { $0 + $1.rect[3] } + gaps.reduce(0,+))/2
        for i in labels.indices {
            labels[i].rect[1] = y
            y += labels[i].rect[3] + (gaps.popLast() ?? 0)
        }
        return displayPage(labels,initial:initial)
    }
}

extension UIKitGuest {
    private func staticStringValue(_ ptr:Int,_ n:Int,_ flags:Int) throws -> String {
        if flags == 1 || flags == 3 {
            guard n == 0, let scalar = Unicode.Scalar(ptr), flags != 3 || scalar.isASCII else {
                throw Stop("Swift の静的文字列のスカラー値が不正です")
            }
            return String(scalar)
        }
        guard flags == 0 || flags == 2, (0...65536).contains(n),
              ptr > 0, ptr <= Int.max-n, n <= cpu.remainingTransfer else {
            throw Stop("Swift の静的文字列が不正です")
        }
        cpu.remainingTransfer -= n
        let bytes = try (0..<n).map { UInt8(try cpu.read(ptr+$0,1)) }
        guard flags != 2 || bytes.allSatisfy({ $0 < 128 }),
              let candidate = String(bytes:bytes,encoding:.utf8) else {
            throw Stop("Swift の静的文字列の UTF-8 が不正です")
        }
        return candidate
    }

    // arm64 StaticString has two words, a flag byte and seven padding bytes.
    // Compare as Swift Strings, including canonical Unicode equivalence.
    private func staticStringCase(in p:Int,matching target:String) throws -> Int {
        if image.imports[p] == "__swiftEmptyArrayStorage" { return -1 }
        guard let metadata = ui.staticObjects[p], try cpu.read(p,8) == metadata,
              try cpu.read(p+8,8) == SwiftUIRuntime.immortalRefCounts,
              p <= Int.max - 32 else { throw Stop("Swift の静的な文字列配列がありません") }
        let count = try cpu.read(p+16,8), capacity = try cpu.read(p+24,8) >> 1
        guard (0...4096).contains(count), count <= capacity, capacity <= 4096,
              cpu.isGlobal(p,32+count*24), cpu.remainingTransfer >= count*24 else {
            throw Stop("Swift の文字列分岐表の範囲が不正です")
        }
        cpu.remainingTransfer -= count*24
        for i in 0..<count {
            let entry = p+32+24*i
            let ptr = try cpu.read(entry,8), n = try cpu.read(entry+8,8)
            let flags = try cpu.read(entry+16,1)
            let candidate = try staticStringValue(ptr,n,flags)
            if candidate == target { return i }
        }
        return -1
    }

    private func knownHeapMetadata(_ metadata:Int) -> Bool {
        metadata >= 8 && metadata & 7 == 0 &&
            (objects[metadata-8] == "Swift.Type" || classes[metadata] != nil)
    }

    // ARM64 swift_initStaticObject takes metadata, then a preallocated
    // object. The preceding word is the once token. No guest callbacks or
    // suspension occur between validation and publication of the header.
    private func initializeStaticObject(metadata:Int,at object:Int) throws -> Int {
        guard knownHeapMetadata(metadata), object >= 8, object & 7 == 0, object <= Int.max-16 else {
            throw Stop("Swift 静的オブジェクトの型またはアドレスが不正です")
        }
        let token = object-8
        if let installed = ui.staticObjects[object] {
            guard installed == metadata, try cpu.read(token,8) == -1,
                  try cpu.read(object,8) == installed,
                  try cpu.read(object+8,8) == SwiftUIRuntime.immortalRefCounts else {
                throw Stop("Swift 静的オブジェクトの再初期化が不正です")
            }
            return object
        }
        guard ui.staticObjects.count < cpu.objectLimit, objects.count < cpu.handleLimit,
              objects[object] == nil, try cpu.read(token,8) == 0,
              try cpu.read(object,8) == 0, try cpu.read(object+8,8) == 0 else {
            throw Stop("Swift 静的オブジェクトを初期化できません")
        }
        try cpu.prepareGlobalWrite(token,size:24)
        try cpu.write(object,metadata,8)
        try cpu.write(object+8,SwiftUIRuntime.immortalRefCounts,8)
        try cpu.write(token,-1,8)
        ui.staticObjects[object] = metadata
        objects[object] = classes[metadata] ?? "Swift.StaticObject"
        return object
    }

    // Imported globals are addresses of objects. Reading count at +16 must
    // never read the next two entries in the image's pointer table.
    func installEmptyCollections() throws {
        var refs = [String:Int]()
        for (slot,symbol) in image.imports where image.relocated[slot] == slot {
            let bytes:Int
            switch symbol {
            case "__swiftEmptyArrayStorage": bytes = 32
            case "__swiftEmptyDictionarySingleton": bytes = 72
            case "__swiftEmptySetSingleton": bytes = 64
            default: continue
            }
            if refs[symbol] == nil {
                let ref = try cpu.reserve(bytes)
                let metadata = try make("Swift.EmptyCollection.Type")
                try cpu.write(ref,metadata,8)
                try cpu.write(ref+8,SwiftUIRuntime.immortalRefCounts,8)
                if bytes == 32 {
                    try cpu.write(ref+24,1,8)
                } else {
                    try cpu.write(ref+48,1,8)
                    if bytes == 72 { try cpu.write(ref+56,1,8) }
                    try cpu.write(ref+bytes-8,~1,8)
                }
                refs[symbol] = ref
            }
            image.relocated[slot] = refs[symbol]
        }
        for (symbol,ref) in refs { image.imports[ref] = symbol }
    }
}

extension UIKitGuest {
    // A guest NSArray subclass may keep its backing storage entirely in guest
    // memory. Read the two NSArray primitives without caching a mutable snapshot.
    private func subclassArraySnapshot(_ source:Int) throws -> [Int] {
        guard let name = objects[source], let cls = classIDs[name] else { throw Stop("NSArray が必要です") }
        var base = cls
        for _ in 0..<64 {
            guard classes[base] != nil else { break }
            base = try image.load(base &+ 8)
        }
        guard classes[base] == nil, ["NSArray","NSMutableArray"].contains(type(base)) else {
            throw Stop("NSArray が必要です")
        }
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        func primitive(_ selector:String) throws -> (entry:Int,cmd:Int) {
            cpu.x[1] = 0
            guard let entry = try inheritedMethod(cls,selector,isClass:false) else {
                throw Stop("NSArray の取得メソッドがありません")
            }
            let cmd = cpu.x[1] == 0 ? try registerSelector(selector) : cpu.x[1]
            return (entry,cmd)
        }
        let countMethod = try primitive("count")
        let count = try runBlockHelper(countMethod.entry,source,countMethod.cmd)
        guard (0...4096).contains(count) else { throw Stop("NSArray の要素数の上限") }
        if count == 0 { return [] }
        let item = try primitive("objectAtIndex:")
        var result = [Int]()
        result.reserveCapacity(count)
        for index in 0..<count {
            let ref = try runBlockHelper(item.entry,source,item.cmd,index)
            guard ref != 0, type(ref) != "?" else { throw Stop("NSArray の要素が不正です") }
            result.append(ref)
        }
        return result
    }

    // Snapshot the Objective-C container. [Any] stores a three-word buffer
    // and dynamic type for each element, unlike [AnyObject]'s single word.
    func importAnyArray(_ source:Int,elementType:Int) throws -> Int {
        let any = image.imports[elementType] == "_$sypN"
        let objectsOnly = image.imports[elementType] == "_$syXlN"
        // A single Objective-C protocol uses one reference per element.
        // Native Swift protocol existentials also carry witness tables.
        let objcProtocol = ui.objcExistentials[elementType]
        guard any || objectsOnly || objcProtocol != nil || classes[elementType] != nil ||
              image.imports[elementType]?.hasPrefix("_OBJC_CLASS_$_") == true ||
              ui.bridgedClasses.values.contains(elementType) else { throw Stop("未対応の Swift 配列要素型") }
        let kind = type(source)
        let elements:[Int]
        if source == 0 { elements = [] }
        else if ["NSArray","NSMutableArray","NSConstantArray"].contains(kind) {
            if kind == "NSConstantArray", collection.arrays[source] == nil {
                _ = try foundation("count",source,kind,0)
            }
            elements = collection.arrays[source] ?? []
        } else {
            elements = try subclassArraySnapshot(source)
        }
        guard elements.count <= 4096, !elements.contains(0) else { throw Stop("NSArray の要素が不正です") }
        if elements.isEmpty, let empty = image.imports.first(where:{
            $0.value == "__swiftEmptyArrayStorage" && $0.key >= cpu.heapBase
        })?.key { return empty }
        if !any {
            for object in elements {
                let valid:Bool
                if let objcProtocol { valid = try conforms(object,to:objcProtocol) }
                else { valid = try objectsOnly || matches(object,elementType) }
                guard type(object) != "?", valid else {
                    throw Stop("Swift 配列の要素型が一致しません")
                }
            }
            let p = try newObjectArray(capacity:elements.count,count:elements.count)
            for (i,object) in elements.enumerated() { try cpu.write(p+32+i*8,object,8) }
            return p
        }
        if ui.anyArrayMetadata == 0 { ui.anyArrayMetadata = try make("Swift.AnyArray.Type") }
        let p = try cpu.reserve(32 + elements.count*32)
        try cpu.write(p,ui.anyArrayMetadata,8)
        try cpu.write(p+8,3,8)
        try cpu.write(p+16,elements.count,8)
        try cpu.write(p+24,elements.count << 1,8)
        for (i,object) in elements.enumerated() { try bridgeObject(object,into:p+32+i*32) }
        return p
    }

    // A [String] buffer contains two words per element. Only publish the
    // result after all Objective-C elements have passed the conditional cast.
    func importStringArray(_ source:Int) throws -> Int? {
        let kind = type(source)
        guard ["NSArray","NSMutableArray","NSConstantArray"].contains(kind) else { return nil }
        if kind == "NSConstantArray", collection.arrays[source] == nil {
            _ = try foundation("count",source,kind,0)
        }
        let elements = collection.arrays[source] ?? []
        guard elements.count <= 4096 else { throw Stop("Swift 配列の要素数の上限") }
        guard elements.allSatisfy({ ["NSString","NSMutableString","NSConstantString"].contains(type($0)) }) else { return nil }
        if elements.isEmpty, let empty = image.imports.first(where:{
            $0.value == "__swiftEmptyArrayStorage" && $0.key >= cpu.heapBase
        })?.key { return empty }
        if ui.stringArrayStorage == 0 { ui.stringArrayStorage = try make("Swift.StringArray.Storage") }
        let p = try cpu.reserve(32+elements.count*16)
        try cpu.write(p,ui.stringArrayStorage,8)
        try cpu.write(p+8,3,8)
        try cpu.write(p+16,elements.count,8)
        try cpu.write(p+24,elements.count << 1,8)
        for (i,ref) in elements.enumerated() {
            let (lo,hi) = try encodeString(text(ref))
            try cpu.write(p+32+16*i,lo,8)
            try cpu.write(p+40+16*i,hi,8)
        }
        return p
    }

    // Only the canonical empty storage and object arrays allocated by this
    // interpreter have a known element stride. Keep a snapshot for NSArray.
    func objectArrayLimit(_ storage:Int) throws -> Int {
        if let record = ui.guestObjectArrays[storage] {
            let flags = try cpu.read(storage+24,8), capacity = flags >> 1
            guard try cpu.read(storage,8) == record.metadata,
                  flags & 1 == 1, (0...record.limit).contains(capacity) else {
                throw Stop("Swift オブジェクト配列のヘッダが不正です")
            }
            return capacity
        }
        let empty = image.imports[storage] == "__swiftEmptyArrayStorage"
        guard let capacity = empty ? 0 : ui.objectArrayCapacity[storage],
              (0...4096).contains(capacity),
              try cpu.read(storage &+ 24,8) == (capacity << 1 | 1) else {
            throw Stop("未対応の Swift 配列ストレージ")
        }
        if !empty {
            guard ui.arrayMetadata != 0, try cpu.read(storage,8) == ui.arrayMetadata else {
                throw Stop("Swift 配列の要素型が不明です")
            }
        }
        return capacity
    }

    func bridgeObjectArray(_ storage:Int) throws -> Int {
        let capacity = try objectArrayLimit(storage)
        let count = try cpu.read(storage &+ 16,8)
        guard (0...capacity).contains(count), collection.entries + count <= cpu.objectLimit*8 else {
            throw Stop("Swift 配列の容量上限")
        }
        var elements = [Int]()
        for i in 0..<count {
            let ref = try cpu.read(storage &+ (32+i*8),8)
            guard ref != 0, type(ref) != "?" else { throw Stop("不明な Swift 配列要素") }
            elements.append(ref)
        }
        let array = try make("NSArray")
        collection.arrays[array] = elements
        collection.entries += count
        return array
    }

    // [AnyObject] specialization. Without host ARC for guest references,
    // copy on every mutation to preserve other owners' array values.
    func copyObjectArray(at address:Int,minimum:Int?) throws {
        let source = try cpu.read(address,8)
        let limit = try objectArrayLimit(source)
        let count = try cpu.read(source+16,8)
        guard (0...limit).contains(count), (0...4096).contains(minimum ?? (count+1)) else {
            throw Stop("Swift 配列の容量上限")
        }
        let capacity = max(count,minimum ?? (count+1))
        let dest = try newObjectArray(capacity:capacity,count:count)
        for i in 0..<count { try cpu.write(dest+32+i*8,cpu.read(source+32+i*8,8),8) }
        try cpu.write(address,dest,8)
    }

    private func newObjectArray(capacity:Int,count:Int) throws -> Int {
        guard (0...4096).contains(capacity), (0...capacity).contains(count) else {
            throw Stop("Swift 配列の容量上限")
        }
        let dest = try cpu.reserve(32+capacity*8)
        if ui.arrayMetadata == 0 { ui.arrayMetadata = try make("Swift.AnyObjectArray.Type") }
        try cpu.write(dest,ui.arrayMetadata,8)
        try cpu.write(dest+8,3,8)
        try cpu.write(dest+16,count,8)
        try cpu.write(dest+24,(capacity<<1)|1,8)
        ui.objectArrayCapacity[dest] = capacity
        return dest
    }
}

extension UIKitGuest {
    // Keep Swift.Hasher values opaque. Only a guest token is copied by the CPU.
    func storeHasher(_ value:Hasher,at address:Int) throws {
        guard ui.hashValues.count < 8192 else { throw Stop("Swift Hasher の上限") }
        let token = 0x510000000 + ui.hashValues.count*8
        ui.hashValues[token] = value
        try cpu.write(address,token,8)
    }
    func guestHasher(at address:Int) throws -> Hasher {
        guard let value = try ui.hashValues[cpu.read(address,8)] else { throw Stop("未対応の Swift Hasher") }
        return value
    }
}
