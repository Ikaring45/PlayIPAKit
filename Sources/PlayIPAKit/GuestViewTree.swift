import Foundation

extension UIKitGuest {
    func resolvedColor(_ ref:Int,traits:Int = 0) throws -> Int {
        var current = ref
        for _ in 0..<8 {
            guard let entry = attributes[current]?["provider"], let block = attributes[current]?["context"] else { return current }
            let selected = traits == 0 ? collection.scopedTraits[localThreadID] ?? 0 : traits
            if selected == 0, collection.traits == 0 { collection.traits = try make("UITraitCollection") }
            let target = selected == 0 ? collection.traits : selected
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
        // The view can already have its final size when a guest first asks
        // for its backing layer. The layer still needs its first layout.
        attributes[layer]?["layoutDirty"] = 1
        return layer
    }

    // An existing backing layer shares its owner's bounds. Queue its own
    // layout callback, without allocating a layer just for invalidation.
    func requestViewLayout(_ view:Int) {
        attributes[view,default:[:]]["layoutDirty"] = 1
        if let layer = attributes[view]?["layer"], attributes[layer]?["owner"] == view {
            attributes[layer]?["layoutDirty"] = 1
        }
    }

    func clipsChildren(_ view:Int) -> Bool {
        if let flag = attributes[view]?["clip"] { return flag != 0 }
        return ["UIScrollView","UICollectionView","UITableView"].contains(type(view))
    }

    // Layout frames stay local to the parent. Layer transforms are applied at display time.
    func storeViewFrame(_ id:Int,kind:String) throws {
        let rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        var remaining = 4096
        try applyFrame(id,kind,rect,0,&remaining)
    }

    func applyFrame(_ id:Int,_ kind:String,_ rect:[Double],_ depth:Int,_ remaining:inout Int) throws {
        guard depth <= 64, remaining > 0 else { throw Stop("自動サイズ変更の上限") }
        remaining -= 1
        // Match the inclusive coordinate limit used by storyboard frames.
        guard rect.allSatisfy({ $0.isFinite && abs($0) <= 100000 }) else { throw Stop("不正なフレーム") }
        let previous = viewFrames[id] ?? labels[id]?.rect
        if previous?[2] != rect[2] || previous?[3] != rect[3] {
            requestViewLayout(id)
            if (previous?[2] ?? 0) != rect[2] || (previous?[3] ?? 0) != rect[3] {
                try invalidateLayerBounds(attributes[id]?["layer"] ?? id)
            }
        }
        viewFrames[id] = rect
        if attributes[id]?["inputKind"] != nil { try placeInputAccessories(id) }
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

    func windowForView(_ id:Int) throws -> Int {
        // A delegate's stored property is independent of the view tree.
        if let window = attributes[id]?["setWindow:"] { return window }
        let controller = attributes[visible]?["setRootViewController:"] ?? 0
        let root = attributes[controller]?["view"] ?? 0
        var current = id
        for _ in 0..<128 {
            guard current != 0 else { return 0 }
            if try isGuestWindow(current) { return current }
            if let parent = attributes[current]?["superview"], parent != 0 {
                current = parent
                continue
            }
            // The renderer starts at the installed root controller's view.
            // Its window is implicit unless it has an explicit superview.
            if let window = coveredGuestWindow(forRootView:current) { return window }
            if visible != 0, controller != 0, navigation.current != 0,
               current == attributes[navigation.current]?["view"],
               try presentationFront(controller).controller == navigation.current { return visible }
            guard visible != 0, controller != 0, current == root,
                  (attributes[controller]?["rootWindow"] ?? visible) == visible else { return 0 }
            return visible
        }
        throw Stop("ビュー階層の上限または循環参照")
    }

    func isDescendant(_ object:Int,of ancestor:Int) throws -> Bool {
        var current = object
        for _ in 0..<128 {
            if current == 0 { return false }
            if current == ancestor { return true }
            current = attributes[current]?["superview"] ?? 0
        }
        throw Stop("ビュー階層の上限")
    }

    // Only untransformed guest frames have a common coordinate space.
    // nil denotes that space's origin. A subview's frame is in its parent.
    func convertViewCoordinates(_ selector:String,_ view:Int,_ other:Int) throws {
        func origin(_ object:Int) throws -> (Double,Double) {
            var current = object, x = 0.0, y = 0.0
            for _ in 0..<128 {
                if current == 0 { return (x,y) }
                let frame = viewFrames[current] ?? labels[current]?.rect
                if let frame { x += frame[0]; y += frame[1] }
                current = attributes[current]?["superview"] ?? 0
            }
            throw Stop("座標変換の階層上限")
        }
        let a = try origin(view), b = try origin(other)
        let sign = selector.hasSuffix("toView:") ? 1.0 : -1.0
        for (i,d) in [a.0-b.0,a.1-b.1].enumerated() {
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[i])) + sign*d
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    func viewCenter(_ id:Int,kind:String,setting:Bool) throws {
        var rect = viewFrames[id] ?? labels[id]?.rect ?? [0,0,390,844]
        for axis in 0..<2 {
            let offset = rect[axis+2]/2
            if setting {
                rect[axis] = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis]))-offset
            } else {
                cpu.fp[axis] = Int(truncatingIfNeeded:(rect[axis]+offset).bitPattern)
                cpu.fpHigh[axis] = 0
            }
        }
        if setting {
            var remaining = 4096
            try applyFrame(id,kind,rect,0,&remaining)
        }
    }

    func readViewFrame(_ id:Int,bounds:Bool) {
        let rect = viewFrames[id] ?? labels[id]?.rect ?? [0,0,390,844]
        for i in 0..<4 {
            cpu.fp[i] = bounds && i < 2 ? (attributes[id]?["bounds\(i)"] ?? 0) : Int(truncatingIfNeeded:rect[i].bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    // The guest has a family and size approximation, not a native UIFont.
    // Match the line height used for SwiftUI labels and keep measurements
    // independent of the current frame. No automatic wrapping without a width.
    func guestIntrinsicSize(_ id:Int,kind:String,limit:Double? = nil) throws -> (width:Double,height:Double) {
        if kind == "UIImageView", let p = pictures[attributes[id]?["image"] ?? 0] ?? labels[id]?.picture {
            return (Double(p.width)/p.scale,Double(p.height)/p.scale)
        }
        if kind == "UIButton" {
            let edges = labels[id]?.contentInsets ?? [0,0,0,0]
            let state = attributes[id]?["controlState"] ?? 0
            let image = attributes[id]?["buttonImage"+String(state)] ?? attributes[id]?["buttonImage0"] ?? 0
            let picture = pictures[image]
            let w = picture.map { Double($0.width)/$0.scale } ?? 0
            let h = picture.map { Double($0.height)/$0.scale } ?? 0
            let horizontal = edges[1]+edges[3]
            let label = try guestIntrinsicSize(id,kind:"UILabel",limit:limit.map { $0-horizontal-w })
            return (max(0,label.width+w+horizontal),max(0,max(label.height,h)+edges[0]+edges[2]))
        }
        guard kind == "UILabel" else { return (-1,-1) }
        let label = labels[attributes[id]?["buttonOwner"] ?? id] ?? GuestLabel()
        guard !label.text.isEmpty else { return (0,0) }
        guard label.text.utf8.count <= 65536, label.fontSize.isFinite,
              (1...160).contains(label.fontSize) else { throw Stop("ラベルの計測上限") }
        if let limit, limit.isNaN { throw Stop("ラベルの幅が不正です") }
        let preferred = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[id]?["preferredMaxLayoutWidth"] ?? 0))
        let naturalLimit = label.lines != 1 && preferred > 0 ? preferred : Double.infinity
        let available = max(0,limit ?? naturalLimit) / label.fontSize
        var width = 0.0, line = 0.0, rows = 1
        for c in label.text {
            if c.isNewline {
                if label.lines > 0 && rows >= label.lines { break }
                rows += 1
                width = max(width,line)
                line = 0
            } else {
                let advance = c.isWhitespace ? 0.33 : (c.isASCII ? (label.bold ? 0.6 : 0.55) : 1.0)
                if line > 0 && line + advance > available {
                    if label.lines > 0 && rows >= label.lines { line = available; break }
                    rows += 1
                    width = max(width,line)
                    line = 0
                }
                line += advance
            }
        }
        return (ceil(min(available,max(width,line))*label.fontSize),Double(rows)*ceil(label.fontSize*1.28))
    }

    func buttonTextAlignment(_ object:Int) -> Int {
        // Guest interface direction is left-to-right.
        switch attributes[object]?["horizontalAlignment"] ?? 0 {
        case 1,4: return 0
        case 2,5: return 2
        default: return 1
        }
    }

    // UIKit asks for these rectangles while the button still has zero
    // bounds. Use the supplied coordinate space, not the current view frame.
    func buttonRect(_ id:Int,_ selector:String) throws {
        var rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        guard rect.allSatisfy({ $0.isFinite && abs($0) <= 100000 }) else { throw Stop("ボタンの座標が不正です") }
        var edges = labels[id]?.contentInsets ?? [0,0,0,0]
        if selector != "contentRectForBounds:" {
            let state = attributes[id]?["controlState"] ?? 0
            let image = attributes[id]?["buttonImage"+String(state)] ?? attributes[id]?["buttonImage0"] ?? 0
            let width = max(0,rect[2]), height = max(0,rect[3])
            let imageWidth = min(width,pictures[image].map { Double($0.width)/$0.scale } ?? 0)
            let imageHeight = min(height,pictures[image].map { Double($0.height)/$0.scale } ?? 0)
            let title = try guestIntrinsicSize(id,kind:"UILabel",limit:width-imageWidth)
            let align = attributes[id]?["horizontalAlignment"] ?? 0
            let vertical = attributes[id]?["verticalAlignment"] ?? 0
            let titleWidth = align == 3 ? width-imageWidth : min(width-imageWidth,title.width)
            let dx = width-imageWidth-titleWidth
            rect[0] += align == 2 || align == 5 ? dx : align == 0 ? dx/2 : 0
            let isTitle = selector == "titleRectForContentRect:"
            if isTitle { rect[0] += imageWidth }
            rect[2] = isTitle ? titleWidth : imageWidth
            rect[3] = vertical == 3 ? height : min(height,isTitle ? title.height : imageHeight)
            let dy = height-rect[3]
            rect[1] += vertical == 2 ? dy : vertical == 0 ? dy/2 : 0
            let prefix = isTitle ? "titleEdgeInsets" : "imageEdgeInsets"
            edges = (0..<4).map { Double(bitPattern:UInt64(truncatingIfNeeded:attributes[id]?[prefix+String($0)] ?? 0)) }
        }
        rect[0] += edges[1]
        rect[1] += edges[0]
        rect[2] = max(0,rect[2]-edges[1]-edges[3])
        rect[3] = max(0,rect[3]-edges[0]-edges[2])
        for i in 0..<4 {
            cpu.fp[i] = Int(truncatingIfNeeded:rect[i].bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    func buttonImageView(_ object:Int) throws -> Int {
        if let existing = attributes[object]?["imageView"] { return existing }
        let view = try make("UIImageView")
        attributes[view,default:[:]]["buttonOwner"] = object
        try attachView(view,to:object)
        attributes[object,default:[:]]["imageView"] = view
        return view
    }

    func refreshButtonImage(_ object:Int) throws {
        let state = attributes[object]?["controlState"] ?? 0
        let image = attributes[object]?["buttonImage"+String(state)] ?? attributes[object]?["buttonImage0"] ?? 0
        let view = try buttonImageView(object)
        _ = try pictureCall("setImage:",view,"UIImageView",image)
    }

    func gestureMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        if type(id) == "UITouch" {
            switch selector {
            case "view": cpu.x[0] = attributes[id]?["gestureView"] ?? 0
            case "window": cpu.x[0] = try windowForView(attributes[id]?["gestureView"] ?? 0)
            case "tapCount": cpu.x[0] = 1
            case "phase": cpu.x[0] = attributes[id]?["phase"] ?? 0
            case "locationInView:", "previousLocationInView:": try guestTapLocation(id,in:arg)
            default: return false
            }
            return true
        }
        switch selector {
        case "initWithTarget:action:","addTarget:action:":
            let initial = selector == "initWithTarget:action:"
            if initial { gestureTargets[id] = []; cpu.x[0] = id }
            // The initializer can leave target registration for addTarget:action:.
            if cpu.x[3] == 0 && initial { return true }
            guard cpu.x[3] != 0 else { throw Stop("ジェスチャーのアクションがありません") }
            let action = try selectorName(cpu.x[3])
            if gestureTargets[id]?.contains(where:{ $0.target == arg && $0.action == action }) != true {
                guard (gestureTargets[id]?.count ?? 0) < 256 else { throw Stop("ジェスチャーの登録上限") }
                gestureTargets[id,default:[]].append((arg,action))
            }
        case "removeTarget:action:":
            let action = try cpu.x[3] == 0 ? nil : selectorName(cpu.x[3])
            gestureTargets[id]?.removeAll { (arg == 0 || $0.target == arg) && (action == nil || $0.action == action) }
        case "setDelegate:": attributes[id,default:[:]]["delegate"] = arg
        case "delegate": cpu.x[0] = attributes[id]?["delegate"] ?? 0
        case "setEnabled:","setCancelsTouchesInView:","setDelaysTouchesBegan:","setDelaysTouchesEnded:":
            attributes[id,default:[:]][selector] = arg & 1
        case "isEnabled": cpu.x[0] = attributes[id]?["setEnabled:"] ?? 1
        case "cancelsTouchesInView": cpu.x[0] = attributes[id]?["setCancelsTouchesInView:"] ?? 1
        case "delaysTouchesBegan": cpu.x[0] = attributes[id]?["setDelaysTouchesBegan:"] ?? 0
        case "delaysTouchesEnded": cpu.x[0] = attributes[id]?["setDelaysTouchesEnded:"] ?? 1
        case "setEdges:":
            guard arg & ~15 == 0 else { throw Stop("画面の端の指定が不正です") }
            attributes[id,default:[:]]["edges"] = arg
        case "edges": cpu.x[0] = attributes[id]?["edges"] ?? 0
        case "minimumPressDuration","allowableMovement":
            let initial:Double = selector == "minimumPressDuration" ? 0.5 : 10
            cpu.fp[0] = attributes[id]?[selector] ?? Int(initial.bitPattern)
            cpu.fpHigh[0] = 0
        case "setMinimumPressDuration:","setAllowableMovement:":
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite && value >= 0 else { throw Stop("長押しの設定値が不正です") }
            let key = selector == "setMinimumPressDuration:" ? "minimumPressDuration" : "allowableMovement"
            attributes[id,default:[:]][key] = cpu.fp[0]
        case "setDirection:","direction":
            guard try inheritsSuffix(type(id),"UISwipeGestureRecognizer") else { return false }
            if selector == "direction" { cpu.x[0] = attributes[id]?["swipeDirection"] ?? 1 }
            else {
                guard arg & ~15 == 0 else { throw Stop("スワイプ方向が不正です") }
                attributes[id,default:[:]]["swipeDirection"] = arg
            }
        case "setNumberOfTouchesRequired:","setNumberOfTapsRequired:":
            guard arg >= 0 else { throw Stop("タッチ数の範囲外") }
            attributes[id,default:[:]][selector] = arg
        case "numberOfTouchesRequired": cpu.x[0] = attributes[id]?["setNumberOfTouchesRequired:"] ?? 1
        case "numberOfTapsRequired":
            cpu.x[0] = attributes[id]?["setNumberOfTapsRequired:"] ?? (type(id) == "UILongPressGestureRecognizer" ? 0 : 1)
        case "setMinimumNumberOfTouches:","setMaximumNumberOfTouches:":
            guard arg > 0 else { throw Stop("タッチ数の範囲外") }
            attributes[id,default:[:]][selector] = arg
        case "minimumNumberOfTouches": cpu.x[0] = attributes[id]?["setMinimumNumberOfTouches:"] ?? 1
        case "maximumNumberOfTouches": cpu.x[0] = attributes[id]?["setMaximumNumberOfTouches:"] ?? Int.max
        case "state": cpu.x[0] = attributes[id]?["tapState"] ?? 0
        case "numberOfTouches": cpu.x[0] = attributes[id]?["tapState"] == 3 ? 1 : 0
        case "locationInView:": try guestTapLocation(id,in:arg)
        default: return false
        }
        return true
    }

    // A recognizer can belong to only one view. It is not a subview.
    func setGesture(_ gesture:Int,on view:Int,adding:Bool) throws {
        guard gesture != 0, gesture != view, try inheritsSuffix(type(gesture),"GestureRecognizer") else {
            throw Stop("不明なジェスチャー認識オブジェクト " + type(gesture))
        }
        let previous = attributes[gesture]?["gestureView"]
        if adding {
            guard previous != view else { return }
            guard (gestures[view]?.count ?? 0) < 256 else { throw Stop("ジェスチャー数の上限") }
        } else if previous != view { return }
        if let previous { gestures[previous]?.removeAll { $0 == gesture } }
        attributes[gesture,default:[:]]["gestureView"] = adding ? view : nil
        if adding { gestures[view,default:[]].append(gesture) }
    }

    private func removeViewSlot(_ child:Int,from parent:Int) {
        guard let index = children[parent]?.firstIndex(of:child) else { return }
        children[parent]?.remove(at:index)
        guard let backing = attributes[parent]?["layer"] else { return }
        for layer in layerChildren[backing] ?? [] where viewsBefore(layer) > index {
            let count = viewsBefore(layer)
            attributes[layer]?["viewsBefore"] = count-1
        }
    }

    func detachView(_ child:Int) {
        guard let parent = attributes[child]?.removeValue(forKey:"superview") else { return }
        removeViewSlot(child,from:parent)
        if let group = constraints.groups[parent] {
            constraints.groups[parent] = group.filter { id in
                guard let rule = constraints.rules[id], rule.first == child || rule.second == child else { return true }
                constraints.owner[id] = nil
                constraints.installers[id] = nil
                return false
            }
        }
        // Local rules travel with the subtree. Rules installed above the
        // removed branch must no longer affect its descendants.
        for (id,installer) in constraints.installers {
            guard let root = constraints.owner[id], (try? isDescendant(root,of:installer)) != true else { continue }
            constraints.groups[root]?.removeAll { $0 == id }
            constraints.owner[id] = nil
            constraints.installers[id] = nil
            requestViewLayout(root)
        }
        requestViewLayout(parent)
    }

    func reorderView(_ selector:String,parent:Int,child:Int,relative:Int) throws {
        let current = children[parent] ?? []
        if selector == "exchangeSubviewAtIndex:withSubviewAtIndex:" {
            guard current.indices.contains(child), current.indices.contains(relative) else {
                throw Stop("サブビューの交換位置が不正です")
            }
            children[parent]?.swapAt(child,relative)
            requestViewLayout(parent)
            return
        }
        let remaining = current.filter { $0 != child }
        let extras = attributes[parent]?["layer"].flatMap { layerChildren[$0] } ?? []
        var index:Int
        switch selector {
        case "insertSubview:atIndex:":
            guard (0...(current.count+extras.count)).contains(relative) else {
                throw Stop("サブビューの挿入位置が不正です")
            }
            index = min(relative,remaining.count+extras.count)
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
        if selector == "bringSubviewToFront:" { return }
        // attachView first removes any previous slot, then appends above
        // every layer. Count only the preceding views for the final index.
        for (offset,layer) in extras.enumerated() {
            let count = viewsBefore(layer)
            if selector == "insertSubview:atIndex:" {
                if offset + count < relative { index -= 1; continue }
            } else if count < index || (count == index && selector == "insertSubview:belowSubview:") {
                continue
            }
            attributes[layer]?["viewsBefore"] = count+1
        }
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
        if attributes[child]?["superview"] == parent {
            removeViewSlot(child,from:parent)
        } else {
            detachView(child)
        }
        children[parent,default:[]].append(child)
        requestViewLayout(parent)
        attributes[child,default:[:]]["superview"] = parent
        if !appearance.proxies.isEmpty { try applyGuestAppearance(child) }
    }

    // Drawing and action validation use the same tree, including hidden ancestors.
    func displayedLabels(in root:Int) throws -> [GuestLabel] {
        var result = [GuestLabel]()
        var videoCount = 0, budget = GuestLayerBudget()
        var seen = Set<Int>()
        func visit(_ id:Int,_ parent:LayerPlacement,_ depth:Int,_ hidden:Bool,_ interactive:Bool,_ clip:[Double]?,_ opacity:Double,_ axHidden:Bool,hitClip:[Double],titleOwner:Int? = nil) throws {
            guard depth <= 64, seen.count < 4096, seen.insert(id).inserted else {
                throw Stop("ビュー階層の上限または循環参照")
            }
            let isHidden = hidden || (attributes[id]?["setHidden:"] ?? 0) != 0
            if isHidden && layout == nil { return }
            let enabled = attributes[id]?["interaction"] ?? (["UILabel","UIImageView"].contains(type(id)) ? 0 : 1)
            let backing = attributes[id]?["layer"]
            let sampled = try backing.flatMap { layer in
                layerAnimations.isEmpty ? nil : try projectedLayerValues(layer)["alpha"]
            }
            let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:sampled ?? attributes[id]?["alpha"] ?? Int(1.0.bitPattern)))
            let accessibilityHidden = axHidden || attributes[id]?["setAccessibilityElementsHidden:"] == 1
            let frame = viewFrames[id] ?? labels[id]?.rect
            let width = frame?[2] ?? 390.0, height = frame?[3] ?? 844.0
            let own = try displayPlacement(parent,layer:backing,x:depth == 0 ? 0 : frame?[0] ?? 0,
                                           y:depth == 0 ? 0 : frame?[1] ?? 0,width:width,height:height)
            let canInteract = interactive && enabled != 0 && alpha >= 0.01 && own.sx > 0 && own.sy > 0
            let bounds = [own.x,own.y,width*own.sx,height*own.sy]
            let hitArea = GuestLabel.intersection(hitClip,bounds)
            var inherited = clip
            if clipsChildren(id) {
                inherited = clip.map { GuestLabel.intersection($0,bounds) } ?? bounds
            }
            let contents = backing.flatMap { attributes[$0]?["layerContents"] }
            var ownerDrewContents = false
            var positionedTitle:Int?
            if depth > 0, var label = labels[titleOwner ?? id] {
                // UIButton stores its title and font on the control. A guest
                // can lay out titleLabel separately, even outside the bounds
                // of an unclipped button. Keep its hit area on the control.
                if titleOwner != nil, let frame {
                    label.rect = frame
                    label.button = nil
                    label.background = "clearColor"
                    label.buttonBackground = nil
                    label.contentInsets = [0,0,0,0]
                } else if layout == nil, !label.text.isEmpty,
                          let title = attributes[id]?["titleLabel"], viewFrames[title] != nil,
                          attributes[title]?["buttonOwner"] == id, attributes[title]?["superview"] == nil {
                    positionedTitle = title
                    label.accessibilityLabel = label.accessibilityLabel ?? label.text
                    label.text = ""
                }
                label.clipRect = inherited
                label.opacity = opacity * alpha
                label.accessibilityHidden = isHidden || accessibilityHidden || attributes[id]?["setIsAccessibilityElement:"] == 0
                if let name = attributes[id]?["setAccessibilityLabel:"], name != 0 {
                    label.accessibilityLabel = try text(name)
                }
                label.rect[0] = own.x
                label.rect[1] = own.y
                if own.sx != 1 || own.sy != 1 {
                    label.rect[2] = width*own.sx
                    label.rect[3] = height*own.sy
                    // GuestLabel has one em size. Nonuniform scaling uses the
                    // vertical size while preserving the mapped text box.
                    label.fontSize *= own.sy
                    for i in label.contentInsets.indices {
                        label.contentInsets[i] *= i % 2 == 0 ? own.sy : own.sx
                    }
                    guard (label.rect + label.contentInsets + [label.fontSize]).allSatisfy({
                        $0.isFinite && abs($0) <= 10_000_000
                    }) else { throw Stop("変換したラベルの表示範囲を超えています") }
                }
                if isHidden {
                    // Compiled constraints refer to the original array indices.
                    label.text = ""
                    label.background = "clearColor"
                    label.button = nil
                } else if let color = attributes[id]?["setBackgroundColor:"] {
                    label.background = color == 0 ? "clearColor" : try displayColor(color)
                }
                if !isHidden, let ref = attributes[id]?["image"], let source = pictures[ref] {
                    try budget.charge(source)
                    ownerDrewContents = contents == ref
                    label.picture = source
                    label.imageMode = attributes[id]?["setContentMode:"] ?? 0
                }
                let control = titleOwner ?? id
                let state = attributes[control]?["controlState"] ?? 0
                // Keep the title and background in one layout slot so compiled
                // constraint indices, clipping and hit testing all stay intact.
                if !isHidden, let ref = attributes[id]?["buttonBackground"+String(state)] ?? attributes[id]?["buttonBackground0"],
                   let source = pictures[ref] {
                    try budget.charge(source)
                    if label.picture == nil, contents == ref { ownerDrewContents = true }
                    label.buttonBackground = source
                }
                if positionedTitle == nil, let color = attributes[control]?["titleColor"+String(state)] ?? attributes[control]?["titleColor0"] {
                    label.color = try displayColor(color)
                }
                if !canInteract || state & 2 != 0 || (inherited != nil && layout == nil && !label.hasVisibleArea) {
                    label.button = nil
                }
                result.append(label)
            }
            let descendants = try displayPlacement(own,layer:backing,x:0,y:0,width:width,height:height,sublayers:true)
            let extras = backing.flatMap { layerChildren[$0] } ?? []
            var layerRows = [Int:[GuestLabel]]()
            if !isHidden, let backing {
                if contents != nil || attributes[backing]?["path"] != nil || !extras.isEmpty {
                    try appendGuestLayers(backing,own:own,size:(width,height),descendants:descendants,clip:inherited,
                                          opacity:opacity * alpha,ownerDrewContents:ownerDrewContents,to:&result,budget:&budget) {
                        layerRows[$0] = $1
                    }
                }
                for layer in [backing] + extras {
                    guard attributes[layer]?["player"] != nil, attributes[layer]?["setHidden:"] != 1,
                          let video = try videoForLayer(layer) else { continue }
                    guard layout == nil else { throw Stop("動画レイヤーの制約レイアウトは未対応です") }
                    var rect:[Double]
                    if layer == backing {
                        rect = [own.x,own.y,width*own.sx,height*own.sy]
                    } else {
                        guard let local = viewFrames[layer] else { continue }
                        let placement = try displayPlacement(descendants,layer:layer,x:local[0],y:local[1],
                                                             width:local[2],height:local[3])
                        rect = [placement.x,placement.y,local[2]*placement.sx,local[3]*placement.sy]
                    }
                    var surface = GuestLabel()
                    surface.rect = rect
                    surface.clipRect = inherited
                    surface.opacity = opacity * alpha
                    if layer != backing, let bits = try projectedLayerValues(layer)["alpha"] {
                        surface.opacity *= Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                    }
                    guard surface.hasVisibleArea, surface.opacity > 0 else { continue }
                    guard videoCount < 2 else { throw Stop("同時表示できる動画は2枚までです") }
                    videoCount += 1
                    surface.video = video
                    surface.accessibilityHidden = true
                    if layer == backing { result.append(surface) }
                    else { layerRows[layer,default:[]].append(surface) }
                }
            }
            // Retain the host view's hit area even when only its sublayers
            // draw pixels. Child controls stay above their parent's targets.
            if layout == nil, canInteract, !isHidden, opacity*alpha >= 0.01,
               depth == 0 || frame != nil, hitArea[2] > 0, hitArea[3] > 0,
               let recognizers = gestures[id] {
                for gesture in recognizers {
                    guard let region = try guestTapRegion(gesture,view:id,root:root,rect:bounds,
                                                         clip:hitClip,axHidden:accessibilityHidden) else { continue }
                    result.append(region)
                }
            }
            let siblings = children[id] ?? []
            let modal = siblings.last { child in
                attributes[child]?["setAccessibilityViewIsModal:"] == 1 && attributes[child]?["setHidden:"] != 1 &&
                    (attributes[child]?["alpha"] ?? Int(1.0.bitPattern)) != 0
            }
            var next = 0
            for slot in 0...siblings.count {
                while next < extras.count, viewsBefore(extras[next]) <= slot {
                    if let rows = layerRows[extras[next]] { result.append(contentsOf:rows) }
                    next += 1
                }
                guard slot < siblings.count else { break }
                let child = siblings[slot]
                let hiddenFromReader = accessibilityHidden || (modal != nil && modal != child)
                try visit(child,descendants,depth+1,isHidden,canInteract,inherited,opacity * alpha,hiddenFromReader,hitClip:hitArea)
            }
            if let title = positionedTitle {
                try visit(title,descendants,depth+1,isHidden,false,inherited,opacity * alpha,true,hitClip:hitArea,titleOwner:id)
            }
        }
        let viewport = viewFrames[visible] ?? viewFrames[root] ?? [0,0,390,844]
        try visit(root,(0,0,1,1),0,false,true,nil,1,false,hitClip:[0,0,viewport[2],viewport[3]])
        return result
    }
}
