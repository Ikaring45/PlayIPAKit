import Foundation

extension UIKitGuest {
    func resolvedColor(_ ref:Int,traits:Int = 0) throws -> Int {
        var current = ref
        for _ in 0..<8 {
            guard let entry = attributes[current]?["provider"], let block = attributes[current]?["context"] else { return current }
            if traits == 0, collection.traits == 0 { collection.traits = try make("UITraitCollection") }
            let target = traits == 0 ? collection.traits : traits
            guard type(target) == "UITraitCollection" else { throw Stop("不明なカラー特性") }
            current = try runBlockHelper(entry,block,target)
            guard current != 0 else { throw Stop("動的カラーが空です") }
        }
        throw Stop("動的カラーの参照上限")
    }

    func displayColor(_ value:Int) throws -> String {
        let ref = try resolvedColor(value)
        guard let values = collection.rgba[ref] else { return type(ref) }
        return "#" + values.map { String(format:"%02X",Int((min(1,max(0,$0))*255).rounded())) }.joined()
    }

    // A view owns one layer. Geometry, visibility and hierarchy are shared
    // with the same view tree used by the renderer and hit testing.
    func backingLayer(_ view:Int) throws -> Int {
        if let layer = attributes[view]?["layer"] { return layer }
        let layer = try makeViewLayer(view)
        // A custom layer may already have set its mask in -init.
        if let mask = attributes[layer]?.removeValue(forKey:"clip"), attributes[view]?["clip"] == nil {
            attributes[view,default:[:]]["clip"] = mask
        }
        if let alpha = attributes[layer]?.removeValue(forKey:"alpha"), attributes[view]?["alpha"] == nil {
            attributes[view,default:[:]]["alpha"] = alpha
        }
        attributes[layer,default:[:]]["owner"] = view
        attributes[layer,default:[:]]["delegate"] = view
        attributes[view,default:[:]]["layer"] = layer
        return layer
    }

    func clipsChildren(_ view:Int) -> Bool {
        if let flag = attributes[view]?["clip"] { return flag != 0 }
        return ["UIScrollView","UICollectionView","UITableView"].contains(type(view))
    }

    // Frames are local to the parent. This model assumes no transform or scroll offset.
    func storeViewFrame(_ id:Int,kind:String) throws {
        let rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        var remaining = 4096
        try applyFrame(id,kind,rect,0,&remaining)
    }

    private func applyFrame(_ id:Int,_ kind:String,_ rect:[Double],_ depth:Int,_ remaining:inout Int) throws {
        guard depth <= 64, remaining > 0 else { throw Stop("自動サイズ変更の上限") }
        remaining -= 1
        guard rect.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("不正なフレーム") }
        let previous = viewFrames[id] ?? labels[id]?.rect
        if previous?[2] != rect[2] || previous?[3] != rect[3] { attributes[id,default:[:]]["layoutDirty"] = 1 }
        viewFrames[id] = rect
        if kind == "UILabel" || kind == "UIButton" || labels[id] != nil {
            labels[id,default:GuestLabel()].rect = rect
        }
        guard let old = previous, rect[2] != old[2] || rect[3] != old[3],
              attributes[id]?["autoresizesSubviews"] != 0 else { return }
        for child in children[id] ?? [] {
            guard let mask = attributes[child]?["autoresizingMask"], mask != 0,
                  var next = viewFrames[child] ?? labels[child]?.rect else { continue }
            for axis in 0...1 {
                let bits = (mask >> (3*axis)) & 7
                guard bits != 0 else { continue }
                let delta = rect[axis+2] - old[axis+2]
                // Flexible margins and extent share the change in proportion
                // to their initial lengths. Split evenly if all are zero.
                let lengths = [next[axis],next[axis+2],old[axis+2]-next[axis]-next[axis+2]]
                let weights = (0...2).map { bits & (1 << $0) == 0 ? 0.0 : max(0,lengths[$0]) }
                let sum = weights.reduce(0,+)
                func share(_ i:Int) -> Double {
                    guard bits & (1 << i) != 0 else { return 0 }
                    return sum > 0 ? delta * weights[i] / sum : delta / Double(bits.nonzeroBitCount)
                }
                next[axis] += share(0)
                next[axis+2] = max(0,next[axis+2] + share(1))
            }
            try applyFrame(child,type(child),next,depth+1,&remaining)
        }
    }

    func readViewFrame(_ id:Int,bounds:Bool) {
        let rect = viewFrames[id] ?? labels[id]?.rect ?? [0,0,390,844]
        for i in 0..<4 {
            cpu.fp[i] = bounds && i < 2 ? 0 : Int(truncatingIfNeeded:rect[i].bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    func detachView(_ child:Int) {
        guard let parent = attributes[child]?.removeValue(forKey:"superview") else { return }
        children[parent]?.removeAll(where:{ $0 == child })
        attributes[parent,default:[:]]["layoutDirty"] = 1
    }

    func reorderView(_ selector:String,parent:Int,child:Int,relative:Int) throws {
        let current = children[parent] ?? []
        if selector == "exchangeSubviewAtIndex:withSubviewAtIndex:" {
            guard current.indices.contains(child), current.indices.contains(relative) else {
                throw Stop("サブビューの交換位置が不正です")
            }
            children[parent]?.swapAt(child,relative)
            attributes[parent,default:[:]]["layoutDirty"] = 1
            return
        }
        let remaining = current.filter { $0 != child }
        let index:Int
        switch selector {
        case "insertSubview:atIndex:":
            guard (0...current.count).contains(relative) else { throw Stop("サブビューの挿入位置が不正です") }
            index = min(relative,remaining.count)
        case "insertSubview:belowSubview:","insertSubview:aboveSubview:":
            guard let position = remaining.firstIndex(of:relative) else {
                throw Stop("指定された兄弟ビューがありません")
            }
            index = position + (selector == "insertSubview:aboveSubview:" ? 1 : 0)
        default:
            guard current.contains(child) else { return }
            index = selector == "sendSubviewToBack:" ? 0 : remaining.count
        }
        try attachView(child,to:parent)
        children[parent]?.removeLast()
        children[parent]?.insert(child,at:index)
    }

    func attachView(_ child:Int,to parent:Int) throws {
        guard child != 0, parent != 0 else { throw Stop("無効なビュー") }
        var ancestor = parent
        var depth = 0
        while ancestor != 0 {
            guard ancestor != child, depth < 64 else { throw Stop("ビューの循環参照または階層の上限") }
            ancestor = attributes[ancestor]?["superview"] ?? 0
            depth += 1
        }
        if attributes[child]?["superview"] != parent, (children[parent]?.count ?? 0) >= 2048 {
            throw Stop("ビュー数超過")
        }
        // Re-adding an existing subview moves it to the front of the paint order.
        detachView(child)
        children[parent,default:[]].append(child)
        attributes[parent,default:[:]]["layoutDirty"] = 1
        attributes[child,default:[:]]["superview"] = parent
    }

    // Drawing and action validation use the same tree, including hidden ancestors.
    func displayedLabels(in root:Int) throws -> [GuestLabel] {
        var result = [GuestLabel]()
        var videoCount = 0, pixelBudget = 32_000_000
        var seen = Set<Int>()
        func visit(_ id:Int,_ x:Double,_ y:Double,_ depth:Int,_ hidden:Bool,_ interactive:Bool,_ clip:[Double]?,_ opacity:Double,_ axHidden:Bool) throws {
            guard depth <= 64, seen.count < 4096, seen.insert(id).inserted else {
                throw Stop("ビュー階層の上限または循環参照")
            }
            let isHidden = hidden || (attributes[id]?["setHidden:"] ?? 0) != 0
            if isHidden && layout == nil { return }
            let enabled = attributes[id]?["interaction"] ?? (["UILabel","UIImageView"].contains(type(id)) ? 0 : 1)
            let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[id]?["alpha"] ?? Int(1.0.bitPattern)))
            let accessibilityHidden = axHidden || attributes[id]?["setAccessibilityElementsHidden:"] == 1
            let canInteract = interactive && enabled != 0 && alpha >= 0.01
            let frame = viewFrames[id] ?? labels[id]?.rect
            let left = x + (depth == 0 ? 0 : frame?[0] ?? 0)
            let top = y + (depth == 0 ? 0 : frame?[1] ?? 0)
            var inherited = clip
            if clipsChildren(id) {
                let bounds:[Double] = [left,top,frame?[2] ?? 390.0,frame?[3] ?? 844.0]
                inherited = clip.map { GuestLabel.intersection($0,bounds) } ?? bounds
            }
            if depth > 0, var label = labels[id] {
                label.clipRect = inherited
                label.opacity = opacity * alpha
                label.accessibilityHidden = isHidden || accessibilityHidden || attributes[id]?["setIsAccessibilityElement:"] == 0
                if let name = attributes[id]?["setAccessibilityLabel:"], name != 0 {
                    label.accessibilityLabel = try text(name)
                }
                label.rect[0] = left
                label.rect[1] = top
                if isHidden {
                    // Compiled constraints refer to the original array indices.
                    label.text = ""
                    label.background = "clearColor"
                    label.button = nil
                } else if let color = attributes[id]?["setBackgroundColor:"] {
                    label.background = try displayColor(color)
                }
                if !isHidden, let ref = attributes[id]?["image"], let source = pictures[ref] {
                    pixelBudget -= source.width * source.height
                    guard pixelBudget >= 0 else { throw Stop("画像の合計画素数の上限") }
                    label.picture = source
                    label.imageMode = attributes[id]?["setContentMode:"] ?? 0
                }
                let state = attributes[id]?["controlState"] ?? 0
                if let color = attributes[id]?["titleColor"+String(state)] ?? attributes[id]?["titleColor0"] {
                    label.color = try displayColor(color)
                }
                if !canInteract || state & 2 != 0 || (inherited != nil && layout == nil && !label.hasVisibleArea) {
                    label.button = nil
                }
                result.append(label)
            }
            if !isHidden, let backing = attributes[id]?["layer"] {
                for layer in [backing] + (layerChildren[backing] ?? []) {
                    guard attributes[layer]?["player"] != nil, attributes[layer]?["setHidden:"] != 1,
                          let video = try videoForLayer(layer) else { continue }
                    guard layout == nil else { throw Stop("動画レイヤーの制約レイアウトは未対応です") }
                    var rect:[Double]
                    if layer == backing {
                        rect = [0,0,frame?[2] ?? 390,frame?[3] ?? 844]
                    } else {
                        guard let local = viewFrames[layer] else { continue }
                        rect = local
                    }
                    rect[0] += left
                    rect[1] += top
                    var surface = GuestLabel()
                    surface.rect = rect
                    surface.clipRect = inherited
                    surface.opacity = opacity * alpha
                    if let bits = attributes[layer]?["alpha"], layer != backing {
                        surface.opacity *= Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                    }
                    guard surface.hasVisibleArea, surface.opacity > 0 else { continue }
                    guard videoCount < 2 else { throw Stop("同時表示できる動画は2枚までです") }
                    videoCount += 1
                    surface.video = video
                    surface.accessibilityHidden = true
                    result.append(surface)
                }
            }
            for child in children[id] ?? [] {
                try visit(child,left,top,depth+1,isHidden,canInteract,inherited,opacity * alpha,accessibilityHidden)
            }
        }
        try visit(root,0,0,0,false,true,nil,1,false)
        return result
    }
}
