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
        attributes[layer,default:[:]]["owner"] = view
        attributes[layer,default:[:]]["delegate"] = view
        attributes[view,default:[:]]["layer"] = layer
        return layer
    }

    // Frames are local to the parent. This model assumes no transform or scroll offset.
    func storeViewFrame(_ id:Int,kind:String) throws {
        let rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        guard rect.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("不正なフレーム") }
        viewFrames[id] = rect
        if kind == "UILabel" || kind == "UIButton" || labels[id] != nil {
            labels[id,default:GuestLabel()].rect = rect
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
        attributes[child,default:[:]]["superview"] = parent
    }

    // Drawing and action validation use the same tree, including hidden ancestors.
    func displayedLabels(in root:Int) throws -> [GuestLabel] {
        var result = [GuestLabel]()
        var seen = Set<Int>()
        func visit(_ id:Int,_ x:Double,_ y:Double,_ depth:Int,_ hidden:Bool) throws {
            guard depth <= 64, seen.count < 4096, seen.insert(id).inserted else {
                throw Stop("ビュー階層の上限または循環参照")
            }
            let isHidden = hidden || (attributes[id]?["setHidden:"] ?? 0) != 0
            if isHidden && layout == nil { return }
            let frame = viewFrames[id] ?? labels[id]?.rect
            let left = x + (depth == 0 ? 0 : frame?[0] ?? 0)
            let top = y + (depth == 0 ? 0 : frame?[1] ?? 0)
            if depth > 0, var label = labels[id] {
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
                let state = attributes[id]?["controlState"] ?? 0
                if let color = attributes[id]?["titleColor"+String(state)] ?? attributes[id]?["titleColor0"] {
                    label.color = try displayColor(color)
                }
                if state & 2 != 0 { label.button = nil }
                result.append(label)
            }
            for child in children[id] ?? [] {
                try visit(child,left,top,depth+1,isHidden)
            }
        }
        try visit(root,0,0,0,false)
        return result
    }
}
