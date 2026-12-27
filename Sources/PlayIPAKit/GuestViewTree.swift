import Foundation

extension UIKitGuest {
    // Frames are local to the parent. This model assumes no transform or scroll offset.
    func storeViewFrame(_ id:Int,kind:String) throws {
        let rect = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        guard rect.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("不正なフレーム") }
        viewFrames[id] = rect
        if kind == "UILabel" || kind == "UIButton" {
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
                    label.background = type(color)
                }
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
