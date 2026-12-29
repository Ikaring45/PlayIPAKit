import Foundation

extension UIKitGuest {
    // The layer owns a copy of the animation. Its delegate receives that
    // copy, including any app-specific metadata, on a main run-loop turn.
    struct GuestLayerAnimation {
        let layer:Int, key:String?, start:Double, end:Double
        let duration:Double, offset:Double, scalar:LayerScalar?
        let traversals:Double, reverses:Bool

        func fraction(at now:Double) -> Double {
            let done = now >= end
            let t = done ? traversals : max(0,min(traversals,(now-start+offset)/duration))
            if reverses {
                let phase = t.truncatingRemainder(dividingBy:2)
                return phase <= 1 ? phase : 2-phase
            }
            let phase = t.truncatingRemainder(dividingBy:1)
            return done && phase == 0 && t > 0 ? 1 : phase
        }

        var progress = 0.0
        var nextSample:Double?
        var started = false, finished = false, cancelled = false
    }

    var hasLayerAnimationWork:Bool { !dirtyDisplayLayers.isEmpty || layerAnimations.values.contains { !$0.finished } }

    func layerAnimationDue(now:Double) -> Bool {
        !dirtyDisplayLayers.isEmpty || layerAnimations.values.contains {
            !$0.finished && ($0.cancelled || ($0.started ? ($0.nextSample ?? $0.end) : $0.start) <= now)
        }
    }

    private func animationMessage(_ copy:Int,_ name:String,_ finished:Bool = false) throws {
        guard let target = attributes[copy]?["delegate"], target != 0, let cls = classIDs[type(target)] else { return }
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        guard let imp = try inheritedMethod(cls,name,isClass:false) else { return }
        try runBlockHelper(imp,target,registerSelector(name),copy,finished ? 1 : 0)
    }

    func runLayerAnimations(now:Double) throws {
        guard layerAnimationDue(now:now) else { return }
        let pending = dirtyDisplayLayers.sorted()
        // A callback can cancel its animation, replace it, or create new ones.
        // Recheck membership and state after each guest call.
        for copy in layerAnimations.keys.sorted() {
            guard let entry = layerAnimations[copy], !entry.finished else { continue }
            if !entry.cancelled && !entry.started && entry.start <= now {
                layerAnimations[copy]?.started = true
                try animationMessage(copy,"animationDidStart:")
            }
            if let item = layerAnimations[copy], item.started, !item.cancelled, !item.finished,
               item.scalar != nil, (item.nextSample ?? item.start) <= now {
                layerAnimations[copy]?.progress = item.fraction(at:now)
                layerAnimations[copy]?.nextSample = min(item.end,now+1.0/60)
                if item.scalar?.redraw == true { try redrawLayer(item.layer) }
            }
            guard let current = layerAnimations[copy], !current.finished,
                  current.cancelled || (current.started && current.end <= now) else { continue }
            if current.cancelled || attributes[copy]?["removedOnCompletion"] != 0 {
                layerAnimations.removeValue(forKey:copy)
            } else {
                layerAnimations[copy]?.finished = true
            }
            try animationMessage(copy,"animationDidStop:finished:",!current.cancelled)
        }
        for layer in pending where dirtyDisplayLayers.contains(layer) { try redrawLayer(layer) }
        try flushTransactionCompletions()
    }

    private func animationString(_ text:String) throws -> Int {
        let ref = try make("NSString")
        stringValues[ref] = text
        return ref
    }

    private func animationKey(_ ref:Int) throws -> String {
        guard ["NSString","NSMutableString"].contains(type(ref)) else { throw Stop("アニメーションのキーには文字列が必要です") }
        let key = try text(ref)
        guard key.utf8.count <= 1024 else { throw Stop("アニメーションのキーが長すぎます") }
        return key
    }

    private func copyAnimation(_ id:Int) throws -> Int {
        let copy = try make(type(id))
        attributes[copy] = attributes[id]
        return copy
    }

    private func timingFunctionCall(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "functionWithName:","functionWithControlPoints::::","initWithControlPoints::::":
            let points:[Float]
            if selector == "functionWithName:" {
                let name = try guestStringKey(arg)
                switch name {
                case "_kCAMediaTimingFunctionLinear","linear": points = [0,0,1,1]
                case "_kCAMediaTimingFunctionEaseIn","easeIn": points = [0.42,0,1,1]
                case "_kCAMediaTimingFunctionEaseOut","easeOut": points = [0,0,0.58,1]
                case "_kCAMediaTimingFunctionEaseInEaseOut","easeInEaseOut": points = [0.42,0,0.58,1]
                case "_kCAMediaTimingFunctionDefault","default": points = [0.25,0.1,0.25,1]
                default: throw Stop("未対応の補間曲線です")
                }
            } else {
                points = cpu.fp.prefix(4).map { Float(bitPattern:UInt32(truncatingIfNeeded:$0)) }
                guard points.allSatisfy({ $0.isFinite }) else { throw Stop("補間曲線の座標が不正です") }
            }
            let ref = try selector.hasPrefix("init") ? id : make("CAMediaTimingFunction")
            for i in 0..<4 { attributes[ref,default:[:]]["point"+String(i)] = Int(points[i].bitPattern) }
            cpu.x[0] = ref
        case "getControlPointAtIndex:values:":
            guard (0...3).contains(arg), cpu.x[3] != 0 else { throw Stop("補間曲線の参照が不正です") }
            for i in 0..<2 {
                let value = attributes[id]?["point"+String(2*arg-2+i)] ?? (arg == 3 ? Int(Float(1).bitPattern) : 0)
                try cpu.write(cpu.x[3] &+ 4*i,value,4)
            }
        case "copy","copyWithZone:": cpu.x[0] = id
        default: return false
        }
        return true
    }

    func animationCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "CAMediaTimingFunction" { return try timingFunctionCall(selector,id,arg) }
        switch selector {
        case "animation","animationWithKeyPath:":
            if selector == "animationWithKeyPath:" && kind == "CAAnimation" { return false }
            let ref = try make(kind)
            if selector == "animationWithKeyPath:", arg != 0 {
                attributes[ref,default:[:]]["keyPath"] = try animationString(animationKey(arg))
            }
            cpu.x[0] = ref
        case "copy","copyWithZone:": cpu.x[0] = try copyAnimation(id)
        case "setValue:forKey:","valueForKey:":
            let write = selector == "setValue:forKey:"
            let field = "animationMeta:" + (try animationKey(write ? cpu.x[3] : arg))
            if write {
                guard (attributes[id]?.count ?? 0) < 128 || attributes[id]?[field] != nil else { throw Stop("アニメーションの追加属性上限") }
                attributes[id,default:[:]][field] = arg == 0 ? nil : arg
            } else { cpu.x[0] = attributes[id]?[field] ?? 0 }
        default:
            let write = selector.hasPrefix("set") && selector.hasSuffix(":")
            let field:String
            if write {
                let name = selector.dropFirst(3).dropLast()
                field = name.prefix(1).lowercased() + name.dropFirst()
            } else {
                switch selector {
                case "isRemovedOnCompletion": field = "removedOnCompletion"
                case "isAdditive": field = "additive"
                case "isCumulative": field = "cumulative"
                default: field = selector
                }
            }
            switch field {
            case "duration","timeOffset","beginTime","repeatDuration":
                if write {
                    let t = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                    guard t.isFinite && (field == "beginTime" || field == "timeOffset" || t >= 0) else {
                        throw Stop("アニメーション時刻が不正です")
                    }
                    attributes[id,default:[:]][field] = cpu.fp[0]
                } else { cpu.fp[0] = attributes[id]?[field] ?? 0; cpu.fpHigh[0] = 0 }
            case "speed","repeatCount":
                if write {
                    let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                    guard value.isFinite && (field == "speed" || value >= 0) else { throw Stop("アニメーションの速度または回数が不正です") }
                    attributes[id,default:[:]][field] = Int(value.bitPattern)
                } else {
                    cpu.fp[0] = attributes[id]?[field] ?? (field == "speed" ? Int(Float(1).bitPattern) : 0)
                    cpu.fpHigh[0] = 0
                }
            case "removedOnCompletion","autoreverses","additive","cumulative":
                if write { attributes[id,default:[:]][field] = arg & 1 }
                else { cpu.x[0] = attributes[id]?[field] ?? (field == "removedOnCompletion" ? 1 : 0) }
            case "delegate","timingFunction","fromValue","toValue","byValue","keyPath","fillMode","valueFunction":
                if write {
                    if field == "timingFunction", arg != 0, type(arg) != "CAMediaTimingFunction" { throw Stop("補間曲線が不正です") }
                    let value = try field == "keyPath" && arg != 0 ? animationString(animationKey(arg)) : arg
                    attributes[id,default:[:]][field] = value
                } else if field == "fillMode", attributes[id]?[field] == nil {
                    cpu.x[0] = try image.imports.first(where:{ $0.value == "_kCAFillModeRemoved" })?.key ?? animationString("removed")
                } else { cpu.x[0] = attributes[id]?[field] ?? 0 }
            default: return false
            }
        }
        return true
    }

    private func cancelLayerAnimation(_ copy:Int) {
        guard let item = layerAnimations[copy] else { return }
        if item.finished || (attributes[copy]?["delegate"] ?? 0) == 0 {
            layerAnimations.removeValue(forKey:copy)
        } else {
            layerAnimations[copy]?.cancelled = true
        }
    }

    private func animationClock(_ layer:Int,_ begin:Double) throws -> (start:Double,scale:Double) {
        let fp = cpu.fp, high = cpu.fpHigh
        defer { cpu.fp = fp; cpu.fpHigh = high }
        func toMedia(_ instant:Double) throws -> Double {
            cpu.fp[0] = Int(truncatingIfNeeded:instant.bitPattern)
            _ = try layerTime("convertTime:toLayer:",layer,0)
            return Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
        }
        let scale = try toMedia(1) - toMedia(0)
        guard scale.isFinite, scale > 0 else { throw Stop("停止中・逆再生のレイヤーは未対応です") }
        let now = Date().timeIntervalSinceReferenceDate
        let delay = try begin == 0 ? 0 : toMedia(begin) - ProcessInfo.processInfo.systemUptime
        return (now + delay,scale)
    }

    private func scheduleLayerAnimation(_ layer:Int,_ source:Int,_ key:String?) throws {
        guard ["CABasicAnimation","CAPropertyAnimation","CAAnimation"].contains(type(source)),
              layerAnimations.count < 256 else { throw Stop("未対応のアニメーションまたは登録数超過") }
        let props = attributes[source] ?? [:]
        func seconds(_ name:String) -> Double { Double(bitPattern:UInt64(truncatingIfNeeded:props[name] ?? 0)) }
        let speed = Double(Float(bitPattern:UInt32(truncatingIfNeeded:props["speed"] ?? Int(Float(1).bitPattern))))
        let count = Float(bitPattern:UInt32(truncatingIfNeeded:props["repeatCount"] ?? 0))
        guard speed > 0 else { throw Stop("一時停止中・負の速度のアニメーションは未対応です") }
        let reverses = (props["autoreverses"] ?? 0) != 0
        // Convert the layer's local clock (including ancestor speed) to the
        // run-loop epoch. Explicit animations never overwrite model values.
        let (start,scale) = try animationClock(layer,seconds("beginTime"))
        let transaction = layerTransactions[localThreadID]?.last
        let value = seconds("duration")
        let duration = (value == 0 ? (transaction?.duration ?? 0.25) : value) * scale / speed
        let offset = seconds("timeOffset") * scale / speed
        // A zero repeat count still plays once. A nonzero count is the
        // total number of cycles, including a reverse leg if requested.
        let repeatDuration = seconds("repeatDuration") * scale / speed
        let traversals = repeatDuration > 0 ? repeatDuration / duration :
            (count == 0 ? 1 : Double(count)) * (reverses ? 2 : 1)
        let end = start + duration*traversals - offset
        guard duration > 0, traversals.isFinite, start.isFinite, end.isFinite else { throw Stop("アニメーションの終了時刻が不正です") }
        let copy = try copyAnimation(source)
        if (props["timingFunction"] ?? 0) == 0, let timing = transaction?.timing, timing != 0 {
            attributes[copy,default:[:]]["timingFunction"] = timing
        }
        let scalar = try layerScalar(layer,copy)
        if let key, let old = layerAnimations.first(where:{ !$0.value.cancelled && $0.value.layer == layer && $0.value.key == key }) {
            cancelLayerAnimation(old.key)
        }
        if var stack = layerTransactions[localThreadID] {
            for i in stack.indices where stack[i].completion != 0 { stack[i].animations.insert(copy) }
            layerTransactions[localThreadID] = stack
        }
        layerAnimations[copy] = GuestLayerAnimation(layer:layer,key:key,start:start,end:max(start,end),
            duration:duration,offset:offset,scalar:scalar,traversals:traversals,reverses:reverses)
    }

    // Core Animation exposes @dynamic properties on CALayer subclasses.
    // Only declared numeric and object fields can resolve to accessors here.
    private func dynamicLayerType(_ id:Int,_ key:String) throws -> Character? {
        guard !key.isEmpty, key.utf8.count <= 255, !key.contains(":"),
              var cls = classIDs[type(id)] else { return nil }
        for _ in 0..<64 {
            guard classes[cls] != nil else { break }
            let list = try image.load(ro(cls) &+ 64)
            if list != 0 {
                let stride = try image.load(list,4), count = try image.load(list &+ 4,4)
                guard (16...1024).contains(stride), count <= 2048 else { throw Stop("レイヤー属性一覧が不正です") }
                for i in 0..<count {
                    let item = list &+ 8 &+ (i*stride)
                    guard try image.cString(image.load(item)) == key else { continue }
                    let attrs = try image.cString(image.load(item &+ 8)).split(separator:",")
                    guard attrs.contains("D"), let first = attrs.first, first.first == "T",
                          let code = first.dropFirst().first, "df@B".contains(code) else { return nil }
                    return code
                }
            }
            cls = try image.load(cls &+ 8)
        }
        return nil
    }

    func animationNumber(_ ref:Int) throws -> Double? {
        if let value = collection.floating[ref] ?? constantFloatingValue(ref) { return value }
        if let value = try numberValue(ref) { return Double(value) }
        return nil
    }

    func boxedScalar(_ value:Double) throws -> Int {
        let ref = try make("NSNumber")
        collection.floating[ref] = value
        collection.numberTypes[ref] = 100
        collection.numbers[ref] = NSNumber(value:value).intValue
        return ref
    }

    private func layerPropertyCall(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        let kvc = ["setValue:forKey:", "valueForKey:", "setValue:forKeyPath:", "valueForKeyPath:"].contains(selector)
        let write = selector.hasPrefix("set") && selector.hasSuffix(":")
        let key:String
        if kvc { key = try animationKey(write ? cpu.x[3] : arg) }
        else if write {
            let suffix = selector.dropFirst(3).dropLast()
            key = suffix.prefix(1).lowercased() + suffix.dropFirst()
        } else { key = selector }
        if kvc {
            switch key {
            case "lineWidth","strokeStart","strokeEnd","lineDashPhase","cornerRadius","borderWidth","zPosition":
                let field = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
                if write {
                    guard let value = try animationNumber(arg), value.isFinite else { throw Stop("レイヤーの値が不正です") }
                    cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
                    return try layerCall(field,id,type(id),0)
                }
                let initial:Double = (key == "lineWidth" || key == "strokeEnd") ? 1 : 0
                let bits = attributes[id]?[field] ?? Int(initial.bitPattern)
                cpu.x[0] = try boxedScalar(Double(bitPattern:UInt64(truncatingIfNeeded:bits)))
                return true
            case "opacity","shadowOpacity":
                // CALayer exposes Float here, even for a double-valued NSNumber.
                if write {
                    guard let value = try animationNumber(arg), Float(value).isFinite else { throw Stop("レイヤーの不透明度が不正です") }
                    cpu.fp[0] = Int(Float(value).bitPattern)
                    return try layerCall(key == "opacity" ? "setOpacity:" : "setShadowOpacity:",id,type(id),0)
                }
                guard try layerCall(key,id,type(id),0) else { return false }
                cpu.x[0] = try boxedScalar(Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))))
                return true
            case "position.x","position.y":
                let axis = key.last == "x" ? 0 : 1
                try layerGeometry("position",id)
                if write {
                    guard let value = try animationNumber(arg), value.isFinite else { throw Stop("レイヤーの座標が不正です") }
                    cpu.fp[axis] = Int(truncatingIfNeeded:value.bitPattern)
                    try layerGeometry("setPosition:",id)
                } else {
                    cpu.x[0] = try boxedScalar(Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[axis])))
                }
                return true
            case "transform.translation.x","transform.translation.y","transform.translation.z":
                let axis = key.last == "x" ? 12 : (key.last == "y" ? 13 : 14)
                if write {
                    guard let value = try animationNumber(arg), abs(value) < 100000 else { throw Stop("レイヤーの移動量が不正です") }
                    attributes[id,default:[:]]["layerMatrix"+String(axis)] = Int(truncatingIfNeeded:value.bitPattern)
                } else { cpu.x[0] = try boxedScalar(storedMatrix(id,"layerMatrix")[axis]) }
                return true
            case "transform.rotation","transform.rotation.z":
                let matrix = storedMatrix(id,"layerMatrix")
                let old = atan2(matrix[1],matrix[0])
                if write {
                    guard let angle = try animationNumber(arg), angle.isFinite else { throw Stop("回転角が不正です") }
                    let turn = try LayerMatrix.rotation(angle-old,0,0,1)
                    let values = LayerMatrix.product(matrix,turn)
                    for i in values.indices { attributes[id,default:[:]]["layerMatrix"+String(i)] = Int(truncatingIfNeeded:values[i].bitPattern) }
                } else { cpu.x[0] = try boxedScalar(old) }
                return true
            default: break
            }
        }
        guard let kind = try dynamicLayerType(id,key) else { return false }
        let field = "layerProperty:"+key
        // Objective-C BOOL (TB) uses w2/w0, including on a guest where
        // floating-point argument registers still contain earlier geometry.
        if kind == "B" {
            if write {
                let flag:Bool
                if kvc {
                    guard let n = try animationNumber(arg) else { throw Stop("真偽値のレイヤー属性が必要です") }
                    flag = n != 0
                } else { flag = UInt8(truncatingIfNeeded:arg) != 0 }
                attributes[id,default:[:]][field] = flag ? 1 : 0
                if try layerRedraws(id,key) { try markDisplay(id) }
            } else {
                let flag = attributes[id]?[field] ?? 0
                if kvc {
                    let ref = try make("NSNumber")
                    collection.numbers[ref] = flag
                    collection.numberTypes[ref] = 99
                    attributes[ref,default:[:]]["boolean"] = 1
                    cpu.x[0] = ref
                } else { cpu.x[0] = flag }
            }
            return true
        }
        if write {
            if kind == "@" {
                attributes[id,default:[:]][field] = arg
            } else {
                let value:Double
                if kvc {
                    guard let n = try animationNumber(arg) else { throw Stop("数値のレイヤー属性が必要です") }
                    value = n
                } else if kind == "f" { value = Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))) }
                else { value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])) }
                guard value.isFinite else { throw Stop("レイヤー属性値が不正です") }
                attributes[id,default:[:]][field] = Int(truncatingIfNeeded:value.bitPattern)
            }
            if try layerRedraws(id,key) { try markDisplay(id) }
        } else if kind == "@" { cpu.x[0] = attributes[id]?[field] ?? 0 }
        else {
            let raw = attributes[id]?[field] ?? 0
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:raw))
            if kvc { cpu.x[0] = try boxedScalar(value) }
            else { cpu.fp[0] = kind == "f" ? Int(Float(value).bitPattern) : raw; cpu.fpHigh[0] = 0 }
        }
        return true
    }

    private func layerRedraws(_ id:Int,_ path:String) throws -> Bool {
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        let method = "needsDisplayForKey:"
        guard let cls = classIDs[type(id)], let imp = try inheritedMethod(cls,method,isClass:true) else { return false }
        return try runBlockHelper(imp,cls,registerSelector(method),animationString(path)) & 1 != 0
    }

    private func markDisplay(_ layer:Int) throws {
        guard dirtyDisplayLayers.count < 2048 || dirtyDisplayLayers.contains(layer) else { throw Stop("再描画待ちのレイヤー数上限") }
        dirtyDisplayLayers.insert(layer)
    }

    // A completed main-queue turn can present a screen before the next
    // timer tick. Flush only already requested, attached layers after layout.
    // New requests created by a display callback belong to a later turn.
    func displayAttachedLayers(_ root:Int) throws {
        guard !dirtyDisplayLayers.isEmpty else { return }
        let pending = dirtyDisplayLayers
        var stack = [(root,false)], visited = Set<Int>()
        var targets = [Int]()
        while let (id,layer) = stack.popLast() {
            guard visited.count < 12288, visited.insert(id).inserted else {
                throw Stop("再描画するレイヤーの階層が不正です")
            }
            if attributes[id]?["setHidden:"] == 1 { continue }
            if layer {
                if pending.contains(id) { targets.append(id) }
                for child in (layerChildren[id] ?? []).reversed() { stack.append((child,true)) }
            } else {
                for child in (children[id] ?? []).reversed() { stack.append((child,false)) }
                if let backing = attributes[id]?["layer"] { stack.append((backing,true)) }
            }
        }
        for id in targets where dirtyDisplayLayers.contains(id) {
            try redrawLayer(id)
        }
    }

    private func redrawLayer(_ id:Int,override:Bool = true) throws {
        dirtyDisplayLayers.remove(id)
        guard attributes[id]?["displaying"] != 1 else { return }
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        attributes[id,default:[:]]["displaying"] = 1
        defer { attributes[id]?["displaying"] = nil }
        if override, let cls = classIDs[type(id)], let imp = try inheritedMethod(cls,"display",isClass:false) {
            try runBlockHelper(imp,id,registerSelector("display"))
        } else if let delegate = attributes[id]?["delegate"], let cls = classIDs[type(delegate)],
                  let imp = try inheritedMethod(cls,"displayLayer:",isClass:false) {
            try runBlockHelper(imp,delegate,registerSelector("displayLayer:"),id)
        }
    }

    struct LayerScalar {
        let field:String, object:Bool, from:Double, to:Double, redraw:Bool
        let curve:[Double]
        // The control points give x and y as functions of the Bezier parameter,
        // so first invert x to obtain the eased y at the requested time.
        func value(at t:Double) -> Double {
            if t <= 0 { return from }
            if t >= 1 { return to }
            var progress = t
            if curve.count == 4 {
                func cubic(_ x:Double,_ a:Double,_ b:Double) -> Double {
                    let y = 1-x
                    return x*x*x + 3*y*x*(y*a + x*b)
                }
                var lo = 0.0, hi = 1.0
                for _ in 0..<24 {
                    let m = (lo+hi)/2
                    if cubic(m,curve[0],curve[2]) < t { lo = m } else { hi = m }
                }
                progress = cubic((lo+hi)/2,curve[1],curve[3])
            }
            return from*(1-progress) + to*progress
        }
    }

    private func layerScalar(_ layer:Int,_ copy:Int) throws -> LayerScalar? {
        let props = attributes[copy] ?? [:]
        guard let key = props["keyPath"], key != 0 else { return nil }
        let path = try animationKey(key)
        let model:Double, field:String, object:Bool
        switch path {
        case "opacity":
            field = "alpha"; object = false
            let owner = attributes[layer]?["owner"] ?? layer
            model = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[owner]?[field] ?? Int(1.0.bitPattern)))
        case "lineWidth","strokeStart","strokeEnd","lineDashPhase","cornerRadius","borderWidth","zPosition":
            field = "set" + path.prefix(1).uppercased() + path.dropFirst() + ":"
            object = false
            let initial:Double = (path == "lineWidth" || path == "strokeEnd") ? 1 : 0
            model = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[layer]?[field] ?? Int(initial.bitPattern)))
        default:
            guard let kind = try dynamicLayerType(layer,path), kind != "B" else { return nil }
            object = kind == "@"
            field = "layerProperty:"+path
            let raw = attributes[layer]?[field] ?? 0
            model = try object ? (animationNumber(raw) ?? 0) : Double(bitPattern:UInt64(truncatingIfNeeded:raw))
        }
        let from = try animationNumber(props["fromValue"] ?? 0)
        let to = try animationNumber(props["toValue"] ?? 0)
        let by = try animationNumber(props["byValue"] ?? 0)
        guard from != nil || to != nil || by != nil else { return nil }
        let a:Double, b:Double
        if let by, let to { a = to - by; b = to }
        else if let by { a = from ?? model; b = a + by }
        else { a = from ?? model; b = to ?? model }
        guard a.isFinite, b.isFinite else { throw Stop("アニメーション値が不正です") }
        var curve = [Double]()
        if let timing = props["timingFunction"], timing != 0 {
            for i in 0..<4 {
                guard let p = attributes[timing]?["point"+String(i)] else { throw Stop("補間曲線が不正です") }
                curve.append(Double(Float(bitPattern:UInt32(truncatingIfNeeded:p))))
            }
        }
        return try LayerScalar(field:field,object:object,from:a,to:b,redraw:layerRedraws(layer,path),curve:curve)
    }

    private func presentationLayer(_ layer:Int) throws -> Int {
        if attributes[layer]?["presentationModel"] != nil { return layer }
        guard layerAnimations.values.contains(where:{ $0.layer == layer && !$0.cancelled }) else { return 0 }
        let ref:Int
        if let old = attributes[layer]?["presentation"] { ref = old }
        else {
            ref = try make(type(layer))
            attributes[layer,default:[:]]["presentation"] = ref
        }
        var fields = try projectedLayerValues(layer,includeObjects:true)
        fields["presentationModel"] = layer
        fields["presentation"] = nil
        fields["displaying"] = nil
        let owner = fields.removeValue(forKey:"owner") ?? layer
        viewFrames[ref] = viewFrames[owner]
        attributes[ref] = fields
        return ref
    }

    // The vector renderer and guest getters share one projection. Do not
    // allocate boxed guest objects for fields the renderer cannot use.
    func projectedLayerValues(_ layer:Int,includeObjects:Bool = false) throws -> [String:Int] {
        var fields = attributes[layer] ?? [:]
        if includeObjects, let owner = fields["owner"] { fields["alpha"] = attributes[owner]?["alpha"] }
        let active = layerAnimations.compactMap { copy,entry in
            entry.layer == layer && !entry.cancelled && entry.scalar != nil ? copy : nil
        }.sorted()
        for copy in active {
            guard let entry = layerAnimations[copy], let scalar = entry.scalar,
                  includeObjects || !scalar.object else { continue }
            if !entry.started || entry.finished {
                let mode = try text(attributes[copy]?["fillMode"] ?? 0)
                if mode != "both" && mode != (entry.finished ? "forwards" : "backwards") { continue }
            }
            let value = scalar.value(at:entry.progress)
            guard value.isFinite else { throw Stop("補間結果が不正です") }
            let bounded = scalar.field == "alpha" ? min(1,max(0,value)) : value
            fields[scalar.field] = try scalar.object ? boxedScalar(bounded) : Int(truncatingIfNeeded:bounded.bitPattern)
        }
        return fields
    }

    func layerAnimationCall(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "setNeedsDisplay": try markDisplay(id)
        case "needsDisplay": cpu.x[0] = dirtyDisplayLayers.contains(id) ? 1 : 0
        case "needsDisplayForKey:": cpu.x[0] = 0
        case "displayIfNeeded":
            if dirtyDisplayLayers.contains(id) { try redrawLayer(id) }
        case "display": try redrawLayer(id,override:false)
        case "presentationLayer": cpu.x[0] = try presentationLayer(id)
        case "modelLayer": cpu.x[0] = attributes[id]?["presentationModel"] ?? id
        case "addAnimation:forKey:":
            let key = try cpu.x[3] == 0 ? nil : animationKey(cpu.x[3])
            try scheduleLayerAnimation(id,arg,key)
        case "animationForKey:","removeAnimationForKey:":
            let key = try animationKey(arg)
            let copy = layerAnimations.first { !$0.value.cancelled && $0.value.layer == id && $0.value.key == key }?.key
            if selector == "animationForKey:" { cpu.x[0] = copy ?? 0 }
            else if let copy { cancelLayerAnimation(copy) }
        case "removeAllAnimations":
            for (copy,item) in layerAnimations where item.layer == id { cancelLayerAnimation(copy) }
        case "animationKeys":
            let names = layerAnimations.keys.sorted().compactMap { copy -> String? in
                guard let entry = layerAnimations[copy], !entry.cancelled, entry.layer == id else { return nil }
                return entry.key
            }
            guard !names.isEmpty else { cpu.x[0] = 0; return true }
            guard collection.entries + names.count <= cpu.objectLimit*8 else { throw Stop("アニメーション一覧の上限") }
            let array = try make("NSArray")
            collection.arrays[array] = try names.map { try animationString($0) }
            collection.entries += names.count
            cpu.x[0] = array
        default: return try layerPropertyCall(selector,id,arg)
        }
        return true
    }
}
