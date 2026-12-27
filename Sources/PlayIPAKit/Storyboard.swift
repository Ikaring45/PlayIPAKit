import Foundation

struct Storyboard {
    struct Element {
        var label: GuestLabel
        var selector: String?
        var outlet: String?
        let isButton: Bool
    }
    let controller: String
    let background: String
    var layout: ConstraintLayout?
    var elements = [Element]()

    init(read: (String) throws -> Data) throws {
        guard let info = try PropertyListSerialization.propertyList(from: read("Info.plist"),format:nil) as? [String:Any],
              let index = info["UIViewControllerIdentifiersToNibNames"] as? [String:String],
              let first = info["UIStoryboardDesignatedEntryPointIdentifier"] as? String, let file = index[first]
        else { throw Stop("Storyboard の初期画面が見つかりません") }
        let scene = try NibArchive(read(file + ".nib"))
        guard let vc = scene.records.first(where: { $0.ref("UINibName") != nil }),
              let viewName = scene.string(vc.ref("UINibName")) else { throw Stop("未対応の Storyboard シーンです") }
        controller = scene.string(vc.ref("UIClassName")) ?? vc.type
        let nib = try NibArchive(read(viewName + ".nib"))
        guard let outlet = nib.records.first(where: { $0.type == "UIRuntimeOutletConnection" && nib.string($0.ref("UILabel")) == "view" }),
              let root = nib[outlet.ref("UIDestination")] else { throw Stop("Storyboard に view がありません") }
        background = nib.color(root.ref("UIBackgroundColor")) ?? "whiteColor"
        let bounds = try root.components("UIBounds",4)
        guard bounds[2] >= 1, bounds[3] >= 1 else { throw Stop("Storyboard サイズ不正") }
        let sx = 390/bounds[2], sy = 844/bounds[3]
        var events = [Int:String]()
        for event in nib.records where event.type == "UIRuntimeEventConnection" && event.number("UIEventMask") == 64 {
            guard let source = event.ref("UISource"), let name = nib.string(event.ref("UILabel")),
                  let dest = nib[event.ref("UIDestination")],
                  let target = nib.string(dest.ref("UIProxiedObjectIdentifier")),
                  target == "IBFilesOwner" || target.hasPrefix("UpstreamPlaceholder-") else { continue }
            events[source] = name
        }
        var outlets = [Int:String]()
        for link in nib.records where link.type == "UIRuntimeOutletConnection" {
            if let key = nib.string(link.ref("UILabel")), key != "view",
               let source = nib[link.ref("UISource")],
               let owner = nib.string(source.ref("UIProxiedObjectIdentifier")),
               owner == "IBFilesOwner" || owner.hasPrefix("UpstreamPlaceholder-"),
               let id = link.ref("UIDestination") {
                outlets[id] = key
            }
        }
        let ids = nib.members(root.ref("UISubviews")).filter { nib[$0]?.type != "_UILayoutGuide" }
        if let rootID = outlet.ref("UIDestination") {
            var rules = [ConstraintLayout.Rule]()
            let views = Set(ids)
            for c in nib.records where c.type == "NSLayoutConstraint" {
                guard let first = c.ref("NSFirstItem") else { continue }
                let second = c.ref("NSSecondItem")
                guard views.contains(first) || views.contains(second ?? -1) else { continue }
                guard c.number("NSPriority",1000) >= 1000 else { continue }
                guard c.number("NSRelation") == 0 else { throw Stop("Auto Layout の不等式は未対応です") }
                let a = c.number("NSFirstAttributeV2",c.number("NSFirstAttribute"))
                let b = c.number("NSSecondAttributeV2",c.number("NSSecondAttribute"))
                guard (1...10).contains(a), (0...10).contains(b) else { throw Stop("未対応の制約属性です") }
                rules.append(.init(first:first,attribute:Int(a),second:second,other:Int(b),
                    multiplier:c.number("NSMultiplierV2",c.number("NSMultiplier",1)),
                    constant:c.number("NSConstantV2",c.number("NSConstant"))))
            }
            if !rules.isEmpty { layout = ConstraintLayout(root:rootID,children:ids,rules:rules) }
        }
        guard ids.count <= 1024 else { throw Stop("ビュー数超過") }
        for id in ids {
            guard let item = nib[id] else { continue }
            let isButton = item.type == "UIButton"
            guard isButton || item.type == "UILabel" else { throw Stop("Storyboard 未対応のビュー \(item.type)") }
            let box = try item.components("UIBounds",4), center = try item.components("UICenter",2)
            var label = GuestLabel()
            label.rect = [(center[0]-box[2]/2)*sx,(center[1]-box[3]/2)*sy,box[2]*sx,box[3]*sy]
            label.background = nib.color(item.ref("UIBackgroundColor")) ?? "clearColor"
            if let font = nib[item.ref("UIFont")] {
                label.fontSize = min(160,max(1,font.number("UIFontPointSize",17)))
                label.bold = font.number("UIFontTraits") == 2
            }
            if isButton {
                let states = nib.members(item.ref("UIButtonStatefulContent"))
                let normal = stride(from:0,to:max(0,states.count-1),by:2).first { nib[states[$0]]?.number("NS.intval") == 0 }
                guard let key = normal, let content = nib[states[key+1]] else { throw Stop("未対応のボタン構成です") }
                label.text = nib.string(content.ref("UITitle")) ?? ""
                label.alignment = 1
                label.color = nib.color(content.ref("UITitleColor")) ?? "whiteColor"
            } else {
                label.text = nib.string(item.ref("UIText")) ?? ""
                label.alignment = Int(max(0,min(4,item.number("UITextAlignment"))))
                label.color = nib.color(item.ref("UITextColor")) ?? "blackColor"
            }
            elements.append(Element(label:label,selector:events[id],outlet:outlets[id],isButton:isButton))
        }
    }
}

private extension NibArchive {
    func members(_ id: Int?) -> [Int] {
        guard let record = self[id] else { return [] }
        return record.fields.compactMap { key,value in
            if key == "UINibEncoderEmptyKey", case .ref(let i) = value { return i }
            return nil
        }
    }
    func color(_ id: Int?) -> String? {
        guard let record = self[id] else { return nil }
        if let name = string(record.ref("UISystemColorName")) { return name }
        let gray = record.number("UIWhite")
        let values = ["UIRed","UIGreen","UIBlue","UIAlpha"].map { key in
            record.number(key+"-Double",record.number(key,key == "UIAlpha" ? 1 : gray))
        }
        return "#" + values.map { String(format:"%02X",Int((min(1,max(0,$0))*255).rounded())) }.joined()
    }
}

private extension NibArchive.Record {
    func components(_ key: String, _ count: Int) throws -> [Double] {
        guard case .data(let data) = self[key], let tag = data.first, tag == 6 || tag == 7,
              data.count == 1 + count*(tag == 7 ? 8 : 4) else { throw Stop("未対応の \(key)") }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Double] in
            try (0..<count).map { i in
                let value = tag == 7 ? bytes.loadUnaligned(fromByteOffset:1+i*8,as:Double.self)
                    : Double(bytes.loadUnaligned(fromByteOffset:1+i*4,as:Float.self))
                guard value.isFinite, abs(value) <= 100000 else { throw Stop("座標が範囲外です") }
                return value
            }
        }
    }
}

extension UIKitGuest {
    func install(_ scene: Storyboard, owner: Int) throws {
        layout = scene.layout
        let controller = try make(scene.controller), view = try make("UIView")
        visible = try make("UIWindow")
        attributes[owner,default:[:]]["setWindow:"] = visible
        attributes[visible] = ["setRootViewController:":controller]
        attributes[controller] = ["view":view]
        attributes[view] = ["setBackgroundColor:":try make(scene.background)]
        for element in scene.elements {
            let id = try make(element.isButton ? "UIButton" : "UILabel")
            labels[id] = element.label
            if let key = element.outlet, !key.isEmpty {
                let setter = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
                pendingOutlets.append((controller,setter,id))
            }
            if let selector = element.selector {
                labels[id]?.button = id
                actions[id] = (controller,selector)
            }
            children[view,default:[]].append(id)
        }
    }
}
