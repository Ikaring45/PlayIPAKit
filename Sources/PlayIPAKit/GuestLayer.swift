import Foundation

extension UIKitGuest {
    // Standalone layers are kept separate from the view hierarchy. A backing
    // layer always follows the owner view and cannot be reparented directly.
    private func removeLayer(_ id:Int) {
        guard let parent = attributes[id]?.removeValue(forKey:"layerParent") else { return }
        layerChildren[parent]?.removeAll(where:{ $0 == id })
        attributes[id]?["viewsBefore"] = nil
    }

    // Each independent layer occupies a gap between view-backed layers.
    // Layers in the same gap retain their order in layerChildren.
    func viewsBefore(_ layer:Int) -> Int { attributes[layer]?["viewsBefore"] ?? 0 }

    func mixedSublayers(_ backing:Int,_ subviews:[Int],_ extras:[Int]) throws -> [Int] {
        guard attributes[backing]?["owner"] != nil, !subviews.isEmpty else { return extras }
        var layers = [Int](), next = 0
        for extra in extras {
            let slot = viewsBefore(extra)
            guard (next...subviews.count).contains(slot) else { throw Stop("サブレイヤーの順序が不正です") }
            for i in next..<slot { layers.append(try backingLayer(subviews[i])) }
            layers.append(extra)
            next = slot
        }
        for i in next..<subviews.count { layers.append(try backingLayer(subviews[i])) }
        return layers
    }

    // Map a real guest CGImage to the layer's bounds. Keep the full image
    // geometry, then clip the selected part, so a partially visible image
    // never gets scaled to the smaller intersection.
    func contentsSurfaces(_ picture:GuestPicture,_ fields:[String:Int],size:(Double,Double),
                         placement p:LayerPlacement,clip:[Double],opacity:Double) throws -> [GuestLabel] {
        let (w,h) = size
        guard w > 0, h > 0 else { return [] }
        let bounds = [p.x,p.y,w*p.sx,h*p.sy]
        let area = GuestLabel.intersection(clip,bounds)
        guard area[2] > 0, area[3] > 0 else { return [] }
        func value(_ key:String,_ fallback:Double) -> Double {
            guard let bits = fields[key] else { return fallback }
            return Double(bitPattern:UInt64(truncatingIfNeeded:bits))
        }
        let full = [0.0,0.0,1.0,1.0]
        let crop = full.indices.map { value("contentsRect"+String($0),full[$0]) }
        guard crop[2] > 0, crop[3] > 0 else { return [] }
        let center = full.indices.map { value("contentsCenter"+String($0),full[$0]) }
        guard crop.allSatisfy({ $0.isFinite }), center.allSatisfy({ $0.isFinite }) else {
            throw Stop("レイヤー画像の切り出し範囲が不正です")
        }
        let gravity:String
        if let ref = fields["contentsGravity"], ref != 0 {
            if let symbol = image.imports[ref], symbol.hasPrefix("_kCAGravity") {
                let name = symbol.dropFirst("_kCAGravity".count)
                gravity = name.prefix(1).lowercased()+name.dropFirst()
            } else { gravity = try text(ref) }
        } else { gravity = "resize" }
        let scale = value("setContentsScale:",1)
        guard scale > 0 else { throw Stop("不正なレイヤー画像の倍率") }
        var width = Double(picture.width)*crop[2]/scale, height = Double(picture.height)*crop[3]/scale
        var ax = 0.5, ay = 0.5
        switch gravity {
        case "resize": width = w; height = h
        case "resizeAspect","resizeAspectFill":
            let ratio = gravity == "resizeAspect" ? min(w/width,h/height) : max(w/width,h/height)
            width *= ratio; height *= ratio
        case "center","left","right","top","bottom","topLeft","topRight","bottomLeft","bottomRight":
            if gravity == "left" || gravity.hasSuffix("Left") { ax = 0 }
            if gravity == "right" || gravity.hasSuffix("Right") { ax = 1 }
            if gravity.hasPrefix("top") { ay = 0 }
            if gravity.hasPrefix("bottom") { ay = 1 }
        default: throw Stop("未対応のレイヤー画像配置")
        }
        let x = p.x+(w-width)*ax*p.sx, y = p.y+(h-height)*ay*p.sy
        // Keep each edge at its native size. If the destination is smaller
        // than both caps combined, shrink the two caps proportionately.
        // Each segment references the same image, clipped to its own slice.
        func spans(_ axis:Int,_ length:Double,_ start:Double,_ pixels:Int,_ factor:Double) -> [(Double,Double,Double,Double)] {
            let lo = crop[axis], hi = lo+crop[axis+2]
            let a = min(hi,max(lo,center[axis]))
            let b = min(hi,max(a,center[axis]+center[axis+2]))
            let leading = (a-lo)*Double(pixels)/scale
            let trailing = (hi-b)*Double(pixels)/scale
            let caps = leading + trailing
            let k = caps > 0 ? (a == b ? length/caps : min(1,length/caps)) : 1
            let src = [lo,a,b,hi], dst = [0,leading*k,length-trailing*k,length]
            var parts = [(Double,Double,Double,Double)]()
            for i in 0..<3 {
                let lower = max(0,src[i]), upper = min(1,src[i+1])
                guard upper > lower, dst[i+1] > dst[i] else { continue }
                let extent = factor*(dst[i+1]-dst[i])/(src[i+1]-src[i])
                let origin = start + dst[i]*factor-src[i]*extent
                parts.append((origin,extent,origin+lower*extent,(upper-lower)*extent))
            }
            return parts
        }
        let columns = spans(0,width,x,picture.width,p.sx)
        let rows = spans(1,height,y,picture.height,p.sy)
        var result = [GuestLabel]()
        for row in rows {
            for column in columns {
                let rect = [column.0,row.0,column.1,row.1]
                guard rect.allSatisfy({ abs($0) <= 10_000_000 }) else { throw Stop("レイヤー画像の表示範囲超過") }
                let visible = GuestLabel.intersection(area,[column.2,row.2,column.3,row.3])
                guard visible[2] > 0, visible[3] > 0 else { continue }
                var label = GuestLabel()
                label.picture = picture
                label.rect = rect
                label.clipRect = visible
                label.opacity = opacity
                label.accessibilityHidden = true
                result.append(label)
            }
        }
        return result
    }

    func invalidateLayerBounds(_ layer:Int) throws {
        guard attributes[layer]?["setNeedsDisplayOnBoundsChange:"] == 1 else { return }
        // The display queue coalesces multiple bounds changes in one pass.
        _ = try layerAnimationCall("setNeedsDisplay",layer,0)
    }

    // Untransformed layers have a position in their parent's space and a
    // local bounds origin. Changing the bounds size preserves the position.
    func layerGeometry(_ selector:String,_ id:Int) throws {
        let view = attributes[id]?["owner"] ?? id
        var frame = viewFrames[view] ?? labels[view]?.rect ?? [0,0,0,0]
        let anchor = (0..<2).map { i in
            Double(bitPattern:UInt64(truncatingIfNeeded:attributes[id]?["anchor\(i)"] ?? Int(0.5.bitPattern)))
        }
        let position = (0..<2).map { frame[$0] + anchor[$0] * frame[$0+2] }
        let input = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        if selector == "position" || selector == "anchorPoint" {
            let point = selector == "position" ? position : anchor
            for i in 0..<2 {
                cpu.fp[i] = Int(truncatingIfNeeded:point[i].bitPattern)
                cpu.fpHigh[i] = 0
            }
            return
        }
        let bounds = selector == "setBounds:"
        guard input.prefix(bounds ? 4 : 2).allSatisfy({ $0.isFinite && abs($0) < 100000 }),
              !bounds || (input[2] >= 0 && input[3] >= 0) else { throw Stop("レイヤーの座標が不正です") }
        for i in 0..<2 {
            let next = selector == "setPosition:" ? input[i] : position[i]
            let pivot = selector == "setAnchorPoint:" ? input[i] : anchor[i]
            if bounds { frame[i+2] = input[i+2] }
            frame[i] = next - pivot * frame[i+2]
        }
        for i in 0..<4 { cpu.fp[i] = Int(truncatingIfNeeded:frame[i].bitPattern) }
        try storeViewFrame(view,kind:type(view))
        if bounds {
            let moved = (0..<2).contains { i in
                let old = attributes[view]?["bounds" + String(i)] ?? 0
                return Double(bitPattern:UInt64(truncatingIfNeeded:old)) != input[i]
            }
            if moved { try invalidateLayerBounds(id) }
        }
        if bounds || selector == "setAnchorPoint:" {
            for i in 0..<2 {
                let field = (bounds ? "bounds" : "anchor") + String(i)
                attributes[bounds ? view : id,default:[:]][field] = Int(truncatingIfNeeded:input[i].bitPattern)
            }
        }
    }

    private func convertLayerGeometry(_ selector:String,_ layer:Int,_ other:Int) throws {
        func shift(_ x:Double,_ y:Double) -> [Double] {
            var matrix = LayerMatrix.identity
            matrix[12] = x
            matrix[13] = y
            return matrix
        }
        func space(_ start:Int) throws -> [Double] {
            var current = start, matrix = LayerMatrix.identity, child = false
            var visited = Set<Int>()
            while current != 0 {
                guard visited.count < 128, visited.insert(current).inserted else { throw Stop("レイヤー階層が不正です") }
                let view = attributes[current]?["owner"] ?? current
                let backing = attributes[view]?["layer"] ?? current
                let frame = viewFrames[view] ?? labels[view]?.rect ?? [0,0,0,0]
                func value(_ id:Int,_ key:String,_ fallback:Double = 0) -> Double {
                    Double(bitPattern:UInt64(truncatingIfNeeded:attributes[id]?[key] ?? Int(fallback.bitPattern)))
                }
                let ax = value(backing,"anchor0",0.5)*frame[2], ay = value(backing,"anchor1",0.5)*frame[3]
                matrix = LayerMatrix.product(matrix,shift(-value(view,"bounds0")-ax,-value(view,"bounds1")-ay))
                if child { matrix = LayerMatrix.product(matrix,storedMatrix(backing,"sublayerMatrix")) }
                matrix = LayerMatrix.product(matrix,storedMatrix(backing,"layerMatrix"))
                matrix = LayerMatrix.product(matrix,shift(frame[0]+ax,frame[1]+ay))
                current = attributes[backing]?["layerParent"] ?? attributes[view]?["superview"] ?? 0
                child = true
            }
            return matrix
        }
        let to = selector.hasSuffix("toLayer:")
        let source = try space(to ? layer : other), target = try space(to ? other : layer)
        let t = LayerMatrix.product(source,LayerMatrix.inverse(target))
        let v = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        func point(_ x:Double,_ y:Double) throws -> CGPoint {
            let w = x*t[3]+y*t[7]+t[15]
            let p = CGPoint(x:(x*t[0]+y*t[4]+t[12])/w,y:(x*t[1]+y*t[5]+t[13])/w)
            guard p.x.isFinite, p.y.isFinite else { throw Stop("レイヤー座標が不正です") }
            return p
        }
        let origin = try point(v[0],v[1])
        var values = [Double(origin.x),Double(origin.y)]
        if selector.hasPrefix("convertRect:") {
            var box = CGRect(origin:origin,size:.zero)
            for i in 1...3 {
                let p = try point(v[0]+(i & 1 == 0 ? 0 : v[2]),v[1]+(i & 2 == 0 ? 0 : v[3]))
                box = box.union(CGRect(origin:p,size:.zero))
            }
            values = [Double(box.minX),Double(box.minY),Double(box.width),Double(box.height)]
        }
        for (i,value) in values.enumerated() {
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    func layerCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "CAShapeLayer", try shapeCall(selector,id,arg) { return true }
        switch selector {
        case "convertPoint:toLayer:", "convertPoint:fromLayer:", "convertRect:toLayer:", "convertRect:fromLayer:":
            try convertLayerGeometry(selector,id,arg)
        case "superlayer":
            if let parent = attributes[id]?["layerParent"] { cpu.x[0] = parent }
            else if let view = attributes[id]?["owner"], let parent = attributes[view]?["superview"], parent != 0 {
                cpu.x[0] = try backingLayer(parent)
            } else { cpu.x[0] = 0 }
        // Rasterization and edge antialiasing are rendering hints. The guest
        // keeps the requested values even when the host redraws the path.
        case "setShouldRasterize:","setDrawsAsynchronously:","setNeedsDisplayOnBoundsChange:",
             "setDoubleSided:","setGeometryFlipped:":
            attributes[id,default:[:]][selector] = arg & 1
        case "shouldRasterize","drawsAsynchronously","needsDisplayOnBoundsChange","isDoubleSided","isGeometryFlipped":
            let field = selector.hasPrefix("is") ? String(selector.dropFirst(2)) : selector
            let key = "set" + field.prefix(1).uppercased() + field.dropFirst() + ":"
            cpu.x[0] = attributes[id]?[key] ?? (selector == "isDoubleSided" ? 1 : 0)
        case "setRasterizationScale:":
            let scale = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard scale.isFinite && scale > 0 else { throw Stop("不正なラスタライズ倍率") }
            attributes[id,default:[:]]["rasterScale"] = cpu.fp[0]
        case "rasterizationScale":
            cpu.fp[0] = attributes[id]?["rasterScale"] ?? Int(1.0.bitPattern)
            cpu.fpHigh[0] = 0
        case "contents":
            cpu.x[0] = attributes[id]?["layerContents"] ?? 0
        case "setContents:":
            guard arg == 0 || objects[arg] != nil else { throw Stop("レイヤーの内容が不正です") }
            attributes[id,default:[:]]["layerContents"] = arg == 0 ? nil : arg
        case "setContentsGravity:":
            attributes[id,default:[:]]["contentsGravity"] = arg
        case "contentsGravity":
            if let value = attributes[id]?["contentsGravity"] { cpu.x[0] = value }
            else {
                let value = try make("NSString")
                stringValues[value] = "resize"
                attributes[id,default:[:]]["contentsGravity"] = value
                cpu.x[0] = value
            }
        case "setContentsRect:","setContentsCenter:":
            guard cpu.fp.prefix(4).allSatisfy({ Double(bitPattern:UInt64(truncatingIfNeeded:$0)).isFinite }) else {
                throw Stop("レイヤーの内容矩形が不正です")
            }
            let key = selector == "setContentsRect:" ? "contentsRect" : "contentsCenter"
            for i in 0..<4 { attributes[id,default:[:]][key+String(i)] = cpu.fp[i] }
        case "contentsRect","contentsCenter":
            for i in 0..<4 {
                cpu.fp[i] = attributes[id]?[selector+String(i)] ?? (i < 2 ? 0 : Int(1.0.bitPattern))
                cpu.fpHigh[i] = 0
            }
        case "setActions:","actions","actionForKey:":
            try layerActions(selector,id,arg)
        case "layer":
            cpu.x[0] = try make(kind)
        case "setStartPoint:","setEndPoint:","startPoint","endPoint":
            guard kind == "CAGradientLayer" else { return false }
            let start = selector == "setStartPoint:" || selector == "startPoint"
            let key = start ? "gradientStart" : "gradientEnd"
            if selector.hasPrefix("set") {
                guard cpu.fp.prefix(2).allSatisfy({ Double(bitPattern:UInt64(truncatingIfNeeded:$0)).isFinite })
                    else { throw Stop("グラデーションの座標が不正です") }
                for i in 0..<2 { attributes[id,default:[:]][key+String(i)] = cpu.fp[i] }
            } else {
                for i in 0..<2 {
                    let fallback = i == 0 ? 0.5 : (start ? 0.0 : 1.0)
                    cpu.fp[i] = attributes[id]?[key+String(i)] ?? Int(fallback.bitPattern)
                    cpu.fpHigh[i] = 0
                }
            }
        case "setColors:","setLocations:","colors","locations":
            guard kind == "CAGradientLayer" else { return false }
            let colors = selector == "setColors:" || selector == "colors"
            let key = colors ? "gradientColors" : "gradientLocations"
            if !selector.hasPrefix("set") { cpu.x[0] = attributes[id]?[key] ?? 0 }
            else if arg == 0 { attributes[id]?[key] = nil }
            else {
                if type(arg) == "NSConstantArray" { _ = try foundation("count",arg,type(arg),0) }
                guard let values = collection.arrays[arg], values.count <= 4096,
                      values.allSatisfy({ type($0) == (colors ? "CGColor" : "NSNumber") }),
                      collection.entries + values.count <= cpu.objectLimit*8
                else { throw Stop("グラデーションの配列が不正です") }
                let copy = try make("NSArray")
                collection.arrays[copy] = values
                collection.entries += values.count
                attributes[id,default:[:]][key] = copy
            }
        case "setType:","type":
            guard kind == "CAGradientLayer" else { return false }
            if selector == "setType:" { attributes[id,default:[:]]["gradientType"] = arg }
            else { cpu.x[0] = attributes[id]?["gradientType"] ?? image.imports.first(where:{ $0.value == "_kCAGradientLayerAxial" })?.key ?? 0 }

        case "transform","setTransform:","sublayerTransform","setSublayerTransform:",
             "affineTransform","setAffineTransform:":
            try layerTransform(selector,id,arg)
        case "position", "setPosition:", "anchorPoint", "setAnchorPoint:", "setBounds:":
            try layerGeometry(selector,id)
        case "addSublayer:", "insertSublayer:atIndex:":
            guard objects[arg] != nil, attributes[arg]?["owner"] == nil else { throw Stop("独立したレイヤーが必要です") }
            var current = id
            for _ in 0..<64 {
                guard current != arg else { throw Stop("レイヤーの循環参照") }
                current = attributes[current]?["layerParent"] ?? 0
                if current == 0 { break }
            }
            let siblings = (layerChildren[id] ?? []).filter { $0 != arg }
            guard current == 0, siblings.count < 2048 else { throw Stop("レイヤー数の上限") }
            let viewCount = attributes[id]?["owner"].flatMap { children[$0]?.count } ?? 0
            let total = siblings.count + viewCount
            let position = selector == "addSublayer:" ? total : Int(UInt32(truncatingIfNeeded:cpu.x[3]))
            guard position <= total else { throw Stop("サブレイヤーの挿入位置が不正です") }
            let index = siblings.indices.first { $0 + viewsBefore(siblings[$0]) >= position } ?? siblings.count
            removeLayer(arg)
            layerChildren[id,default:[]].insert(arg,at:index)
            attributes[arg,default:[:]]["layerParent"] = id
            attributes[arg]?["viewsBefore"] = position-index
        case "removeFromSuperlayer":
            guard attributes[id]?["owner"] == nil else { throw Stop("ビューのレイヤーは取り外せません") }
            removeLayer(id)
        case "setShadowPath:":
            guard arg == 0 || type(arg) == "CGPath" || type(arg) == "CGMutablePath" else {
                throw Stop("レイヤーの影には CGPath が必要です")
            }
            attributes[id,default:[:]]["shadowPath"] = arg == 0 ? nil : arg
        case "shadowPath": cpu.x[0] = attributes[id]?["shadowPath"] ?? 0
        case "setFillColor:", "setStrokeColor:", "setBackgroundColor:", "setBorderColor:", "setShadowColor:":
            guard arg == 0 || type(arg) == "CGColor" else { throw Stop("不明な CGColor") }
            attributes[id,default:[:]][selector] = arg
        case "fillColor", "strokeColor", "backgroundColor", "borderColor", "shadowColor":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            if attributes[id]?[key] == nil, selector == "fillColor" || selector == "shadowColor" {
                let black = try make("CGColor")
                collection.rgba[black] = [0,0,0,1]
                attributes[id,default:[:]][key] = black
            }
            cpu.x[0] = attributes[id]?[key] ?? 0
        case "setShadowOffset:":
            for i in 0..<2 {
                guard Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[i])).isFinite else {
                    throw Stop("影の位置が不正です")
                }
            }
            attributes[id,default:[:]]["shadowX"] = cpu.fp[0]
            attributes[id,default:[:]]["shadowY"] = cpu.fp[1]
        case "shadowOffset":
            cpu.fp[0] = attributes[id]?["shadowX"] ?? 0
            cpu.fp[1] = attributes[id]?["shadowY"] ?? Int(truncatingIfNeeded:Double(-3).bitPattern)
            cpu.fpHigh[0] = 0
            cpu.fpHigh[1] = 0
        case "setOpacity:", "setShadowOpacity:":
            let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正なレイヤー不透明度") }
            let amount = min(1,max(0,value))
            if selector == "setOpacity:" {
                let target = attributes[id]?["owner"] ?? id
                attributes[target,default:[:]]["alpha"] = Int(Double(amount).bitPattern)
                if guestWindows.shown.contains(target) { refreshGuestWindows() }
            } else { attributes[id,default:[:]][selector] = Int(amount.bitPattern) }
        case "opacity","shadowOpacity":
            let target = attributes[id]?["owner"] ?? id
            let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[target]?["alpha"] ?? Int(1.0.bitPattern)))
            cpu.fp[0] = selector == "opacity" ? Int(Float(alpha).bitPattern) : (attributes[id]?["setShadowOpacity:"] ?? 0)
            cpu.fpHigh[0] = 0
        case "setMaskedCorners:": attributes[id,default:[:]]["maskedCorners"] = arg & 15
        case "maskedCorners": cpu.x[0] = attributes[id]?["maskedCorners"] ?? 15
        case "setLineWidth:", "setCornerRadius:", "setBorderWidth:", "setShadowRadius:", "setZPosition:", "setContentsScale:":
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正なレイヤー寸法") }
            attributes[id,default:[:]][selector] = cpu.fp[0]
        case "lineWidth", "cornerRadius", "borderWidth", "shadowRadius", "zPosition", "contentsScale":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            let fallback:Double = ["lineWidth","contentsScale"].contains(selector) ? 1 : selector == "shadowRadius" ? 3 : 0
            cpu.fp[0] = attributes[id]?[key] ?? Int(fallback.bitPattern)
            cpu.fpHigh[0] = 0
        default:
            if try layerTime(selector,id,arg) { return true }
            return try layerAnimationCall(selector,id,arg)
        }
        return true
    }
}
