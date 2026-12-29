import Foundation

// Keep paths in guest coordinates. Core Graphics commands put the control
// points first, while UIBezierPath sends the destination point first.
enum GuestPathElement: Equatable {
    case move(CGPoint), line(CGPoint), quad(CGPoint,CGPoint), cubic(CGPoint,CGPoint,CGPoint), close

    func map(_ f:(CGPoint) throws -> CGPoint) rethrows -> GuestPathElement {
        switch self {
        case .move(let p): return try .move(f(p))
        case .line(let p): return try .line(f(p))
        case .quad(let c,let p): return try .quad(f(c),f(p))
        case .cubic(let c,let d,let p): return try .cubic(f(c),f(d),f(p))
        case .close: return .close
        }
    }
}

struct GuestPathStore {
    var elements = [Int:[GuestPathElement]]()
    private var total = 0
    private var snapshots = [Int:Int]()

    // Copies are charged in full even when the host shares their storage.
    mutating func write(_ id:Int,_ commands:[GuestPathElement],append:Bool = false) throws {
        let prior = elements[id]?.count ?? 0
        let count = (append ? prior : 0) + commands.count
        guard count <= 16384, total - prior + count <= 262144 else { throw Stop("パスの要素数超過") }
        if append { elements[id,default:[]].append(contentsOf:commands) }
        else { elements[id] = commands }
        total += count - prior
        snapshots[id] = nil
    }

    mutating func remember(_ source:Int,_ snapshot:Int) { snapshots[source] = snapshot }
    func snapshot(_ source:Int) -> Int? { snapshots[source] }
}

private struct PathTransform {
    let values:[Double]

    func point(_ p:CGPoint) throws -> CGPoint {
        let x = values[0]*Double(p.x) + values[2]*Double(p.y) + values[4]
        let y = values[1]*Double(p.x) + values[3]*Double(p.y) + values[5]
        guard abs(x) <= 10_000_000, abs(y) <= 10_000_000 else { throw Stop("パスの座標が不正です") }
        return CGPoint(x:x,y:y)
    }
}

extension UIKitGuest {
    private func pathTransform(_ pointer:Int) throws -> PathTransform {
        if pointer == 0 { return PathTransform(values:[1,0,0,1,0,0]) }
        guard pointer > 0, pointer <= Int.max-48 else { throw Stop("パスの行列アドレスが不正です") }
        let values = try (0..<6).map {
            Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(pointer+8*$0,8)))
        }
        guard values.allSatisfy({ $0.isFinite }) else { throw Stop("パスの行列が不正です") }
        return PathTransform(values:values)
    }

    private func pathNumber(_ index:Int) -> Double {
        Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[index]))
    }

    private func pathPoint(_ index:Int) -> CGPoint {
        CGPoint(x:pathNumber(index),y:pathNumber(index+1))
    }

    private func pathOutput(_ values:[Double]) {
        for (i,value) in values.enumerated() {
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    private func pathElements(_ id:Int) throws -> [GuestPathElement] {
        guard type(id) == "CGPath" || type(id) == "CGMutablePath" || type(id) == "UIBezierPath"
            else { throw Stop("パスが必要です") }
        return paths.elements[id] ?? []
    }

    private func newPath(_ kind:String,_ elements:[GuestPathElement]) throws -> Int {
        let result = try make(kind)
        try paths.write(result,elements)
        return result
    }

    func immutablePath(_ id:Int) throws -> Int {
        if id == 0 || type(id) == "CGPath" { return id }
        if let copy = paths.snapshot(id) { return copy }
        let copy = try newPath("CGPath",pathElements(id))
        paths.remember(id,copy)
        return copy
    }

    private func pathEdit(_ id:Int,_ items:[GuestPathElement],_ matrix:Int = 0,replace:Bool = false) throws {
        guard type(id) == "CGMutablePath" || type(id) == "UIBezierPath" else { throw Stop("変更可能なパスが必要です") }
        let transform = try pathTransform(matrix)
        let result = try items.map { try $0.map(transform.point) }
        try paths.write(id,result,append:!replace)
    }

    private func pathCoordinate(_ id:Int) throws -> CGPoint {
        let commands = try pathElements(id)
        switch commands.last {
        case .move(let p), .line(let p), .quad(_,let p), .cubic(_,_,let p): return p
        case .close:
            for command in commands.reversed() {
                if case let .move(start) = command { return start }
            }
        case nil: break
        }
        return .zero
    }

    private func closePath(_ id:Int) throws {
        guard let last = try pathElements(id).last, last != .close else { return }
        try pathEdit(id,[.close])
    }

    // UIKit's positive y axis points down, so increasing angles run clockwise.
    // Split into at most four quarter-turn cubics, keeping tangents continuous.
    private func pathArc(clockwise:Bool,from current:CGPoint?) throws -> [GuestPathElement] {
        let x = pathNumber(0), y = pathNumber(1), r = pathNumber(2)
        let start = pathNumber(3), end = pathNumber(4), tau = 2 * Double.pi
        var sweep = end - start
        guard [x,y,r,start,end,sweep].allSatisfy({ $0.isFinite }), r >= 0 else { throw Stop("円弧の引数が不正です") }
        if abs(sweep) >= tau { sweep = clockwise ? tau : -tau }
        else if clockwise && sweep < 0 { sweep += tau }
        else if !clockwise && sweep > 0 { sweep -= tau }
        func point(_ t:Double,_ k:Double = 0) -> CGPoint {
            CGPoint(x:x+r*(cos(t)-k*sin(t)),y:y+r*(sin(t)+k*cos(t)))
        }
        let a = start.truncatingRemainder(dividingBy:tau)
        let first = point(a)
        var result = [GuestPathElement]()
        if current == nil { result.append(.move(first)) }
        else if current != first { result.append(.line(first)) }
        guard r > 0, sweep != 0 else { return result }
        let count = max(1,Int(ceil(abs(sweep) / (Double.pi/2))))
        let step = sweep/Double(count), k = (4.0/3.0) * tan(step/4)
        for i in 0..<count {
            let t = a+step*Double(i), u = a+step*Double(i+1)
            result.append(.cubic(point(t,k),point(u,-k),i+1 == count && abs(sweep) == tau ? first : point(u)))
        }
        return result
    }

    private func pathBox(_ rounded:Bool,_ oval:Bool = false,corners:Int = 15) throws -> [GuestPathElement] {
        let x = pathNumber(0), y = pathNumber(1), w = pathNumber(2), h = pathNumber(3)
        let rx = oval ? w/2 : rounded ? pathNumber(4) : 0
        let ry = oval ? h/2 : rounded ? pathNumber(5) : 0
        guard [x,y,w,h,rx,ry].allSatisfy({ abs($0) <= 5_000_000 }),
              w >= 0, h >= 0, rx >= 0, ry >= 0 else { throw Stop("パスの矩形が不正です") }
        let a = min(rx,w/2), b = min(ry,h/2)
        func p(_ x:Double,_ y:Double) -> CGPoint { CGPoint(x:x,y:y) }
        if a == 0 || b == 0 || corners & 15 == 0 {
            return [.move(p(x,y)),.line(p(x+w,y)),.line(p(x+w,y+h)),.line(p(x,y+h)),.close]
        }
        // Cubic approximation of a quarter ellipse.
        let dx = a*0.5522847498307936, dy = b*0.5522847498307936
        // UIRectCorner order is top-left, top-right, bottom-left, bottom-right.
        let tl = corners & 1 != 0, tr = corners & 2 != 0
        let bl = corners & 4 != 0, br = corners & 8 != 0
        var result:[GuestPathElement] = [.move(p(x+w,y+(tr ? b : 0)))]
        if !tr || !br || h > 2*b { result.append(.line(p(x+w,y+h-(br ? b : 0)))) }
        if br { result.append(.cubic(p(x+w,y+h-b+dy),p(x+w-a+dx,y+h),p(x+w-a,y+h))) }
        if !br || !bl || w > 2*a { result.append(.line(p(x+(bl ? a : 0),y+h))) }
        if bl { result.append(.cubic(p(x+a-dx,y+h),p(x,y+h-b+dy),p(x,y+h-b))) }
        if !bl || !tl || h > 2*b { result.append(.line(p(x,y+(tl ? b : 0)))) }
        if tl { result.append(.cubic(p(x,y+b-dy),p(x+a-dx,y),p(x+a,y))) }
        if !tl || !tr || w > 2*a { result.append(.line(p(x+w-(tr ? a : 0),y))) }
        if tr { result.append(.cubic(p(x+w-a+dx,y),p(x+w,y+b-dy),p(x+w,y+b))) }
        result.append(.close)
        return result
    }

    // The geometric bounds evaluate the curve at the interior roots of its
    // derivatives. CGPathGetBoundingBox includes the control points instead.
    private func pathBounds(_ id:Int,controls:Bool) throws {
        let items = try pathElements(id)
        guard !items.isEmpty else { pathOutput([.infinity,.infinity,0,0]); return }
        var minimum = [Double.infinity,Double.infinity], maximum = [-Double.infinity,-Double.infinity]
        var current = CGPoint.zero, start = CGPoint.zero
        func include(_ p:CGPoint) {
            minimum[0] = min(minimum[0],Double(p.x))
            minimum[1] = min(minimum[1],Double(p.y))
            maximum[0] = max(maximum[0],Double(p.x))
            maximum[1] = max(maximum[1],Double(p.y))
        }
        func extrema(_ axis:Int,_ p:Double,_ c:Double,_ d:Double,_ q:Double) {
            let a = q-p+3*(c-d), b = 2*(p-2*c+d), f = c-p
            func test(_ t:Double) {
                guard t > 0, t < 1 else { return }
                let v = ((a*t+1.5*b)*t+3*f)*t+p
                minimum[axis] = min(minimum[axis],v)
                maximum[axis] = max(maximum[axis],v)
            }
            if a == 0 {
                if b != 0 { test(-f/b) }
                return
            }
            let discriminant = b*b-4*a*f
            if discriminant < 0 { return }
            let r = discriminant.squareRoot()
            let root = -0.5*(b+(b<0 ? -r : r))
            test(root/a)
            if root != 0 { test(f/root) }
        }
        func curve(_ c:CGPoint,_ d:CGPoint,_ q:CGPoint) {
            extrema(0,Double(current.x),Double(c.x),Double(d.x),Double(q.x))
            extrema(1,Double(current.y),Double(c.y),Double(d.y),Double(q.y))
        }
        for item in items {
            switch item {
            case .move(let p): start = p; current = p
            case .line(let p): current = p
            case .quad(let c,let p):
                if controls { include(c) }
                else {
                    let first = CGPoint(x:(current.x+2*c.x)/3,y:(current.y+2*c.y)/3)
                    let second = CGPoint(x:(p.x+2*c.x)/3,y:(p.y+2*c.y)/3)
                    curve(first,second,p)
                }
                current = p
            case .cubic(let c,let d,let p):
                if controls { include(c); include(d) }
                else { curve(c,d,p) }
                current = p
            case .close: current = start
            }
            include(current)
        }
        pathOutput([minimum[0],minimum[1],maximum[0]-minimum[0],maximum[1]-minimum[1]])
    }

    private func applyPath(_ id:Int,context:Int,block:Bool) throws {
        // Both callbacks take their context (info or block) in x0 and a
        // CGPathElement pointer in x1. The element and all CGPoint values
        // are guest memory valid only during the synchronous callback.
        let entry:Int
        if block {
            guard context > 0, context <= Int.max-24 else { throw Stop("パスのブロックが不正です") }
            entry = try cpu.read(context+16,8)
        } else { entry = cpu.x[2] }
        guard entry != 0, image.containsInstruction(entry) else { throw Stop("パスの列挙関数が不正です") }
        let commands = try pathElements(id)
        guard !commands.isEmpty else { return }
        guard commands.count <= 16384 else { throw Stop("パスの列挙数超過") }
        let element = try cpu.reserve(64)
        defer { try? cpu.release(element) }
        for command in commands {
            let kind:Int, points:[CGPoint]
            switch command {
            case .move(let p): kind = 0; points = [p]
            case .line(let p): kind = 1; points = [p]
            case .quad(let c,let p): kind = 2; points = [c,p]
            case .cubic(let c,let d,let p): kind = 3; points = [c,d,p]
            case .close: kind = 4; points = []
            }
            try cpu.write(element,kind,8)
            try cpu.write(element+8,points.isEmpty ? 0 : element+16,8)
            for (index,p) in points.enumerated() {
                let address = element+16+index*16
                try cpu.write(address,Int(truncatingIfNeeded:Double(p.x).bitPattern),8)
                try cpu.write(address+8,Int(truncatingIfNeeded:Double(p.y).bitPattern),8)
            }
            try runBlockHelper(entry,context,element)
        }
    }

    func pathCall(_ symbol:String) throws -> Bool {
        let id = cpu.x[0], transform = cpu.x[1]
        switch symbol {
        case "_CGPathApply","_CGPathApplyWithBlock":
            try applyPath(id,context:cpu.x[1],block:symbol == "_CGPathApplyWithBlock")
        case "_CGPathCreateMutable": cpu.x[0] = try newPath("CGMutablePath",[])
        case "_CGPathCreateCopy": cpu.x[0] = try immutablePath(id)
        case "_CGPathCreateMutableCopy": cpu.x[0] = try newPath("CGMutablePath",pathElements(id))
        case "_CGPathCreateCopyByTransformingPath","_CGPathCreateMutableCopyByTransformingPath":
            let t = try pathTransform(transform)
            let items = try pathElements(id).map { try $0.map(t.point) }
            cpu.x[0] = try newPath(symbol.contains("Mutable") ? "CGMutablePath" : "CGPath",items)
        case "_CGPathCreateWithRect","_CGPathCreateWithEllipseInRect","_CGPathCreateWithRoundedRect":
            let t = try pathTransform(id)
            let items = try pathBox(symbol.contains("Rounded"),symbol.contains("Ellipse"))
            cpu.x[0] = try newPath("CGPath",items.map { try $0.map(t.point) })
        case "_CGPathMoveToPoint": try pathEdit(id,[.move(pathPoint(0))],transform)
        case "_CGPathAddLineToPoint": try pathEdit(id,[.line(pathPoint(0))],transform)
        case "_CGPathAddQuadCurveToPoint": try pathEdit(id,[.quad(pathPoint(0),pathPoint(2))],transform)
        case "_CGPathAddCurveToPoint": try pathEdit(id,[.cubic(pathPoint(0),pathPoint(2),pathPoint(4))],transform)
        case "_CGPathAddRect","_CGPathAddEllipseInRect","_CGPathAddRoundedRect":
            try pathEdit(id,pathBox(symbol.contains("Rounded"),symbol.contains("Ellipse")),transform)
        case "_CGPathCloseSubpath": try closePath(id)
        case "_CGPathAddPath": try pathEdit(id,pathElements(cpu.x[2]),transform)
        case "_CGPathRetain","_CGPathRelease":
            if id != 0 { _ = try pathElements(id) }
        case "_CGPathIsEmpty": cpu.x[0] = try pathElements(id).isEmpty ? 1 : 0
        case "_CGPathEqualToPath": cpu.x[0] = try pathElements(id) == pathElements(cpu.x[1]) ? 1 : 0
        case "_CGPathGetBoundingBox","_CGPathGetPathBoundingBox": try pathBounds(id,controls:symbol == "_CGPathGetBoundingBox")
        case "_CGPathGetCurrentPoint":
            let point = try pathCoordinate(id)
            pathOutput([Double(point.x),Double(point.y)])
        default: return false
        }
        return true
    }

    func bezierCall(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "addClip":
            try paintGuestPath(pathElements(id),stroke:nil,
                               evenOdd:attributes[id]?["setUsesEvenOddFillRule:"] == 1,
                               blend:nil,alpha:1,clip:true)
        case "fill","fillWithBlendMode:alpha:","stroke","strokeWithBlendMode:alpha:":
            let stroke = selector.hasPrefix("stroke") ? GuestBezierStroke(attributes[id] ?? [:]) : nil
            let explicit = selector.hasSuffix("alpha:")
            try paintGuestPath(pathElements(id),stroke:stroke,
                               evenOdd:stroke == nil && attributes[id]?["setUsesEvenOddFillRule:"] == 1,
                               blend:explicit ? arg & 0xffffffff : nil,alpha:explicit ? pathNumber(0) : 1)
        case "bezierPath": cpu.x[0] = try newPath("UIBezierPath",[])
        case "bezierPathWithRoundedRect:byRoundingCorners:cornerRadii:":
            cpu.x[0] = try newPath("UIBezierPath",pathBox(true,corners:arg))
        case "bezierPathWithRect:","bezierPathWithOvalInRect:","bezierPathWithRoundedRect:cornerRadius:":
            if selector.contains("Rounded") { cpu.fp[5] = cpu.fp[4] }
            cpu.x[0] = try newPath("UIBezierPath",pathBox(selector.contains("Rounded"),selector.contains("Oval")))
        case "bezierPathWithArcCenter:radius:startAngle:endAngle:clockwise:":
            cpu.x[0] = try newPath("UIBezierPath",pathArc(clockwise:arg & 1 != 0,from:nil))
        case "addArcWithCenter:radius:startAngle:endAngle:clockwise:":
            let current = try pathElements(id).isEmpty ? nil : pathCoordinate(id)
            try pathEdit(id,pathArc(clockwise:arg & 1 != 0,from:current))
        case "bezierPathWithCGPath:": cpu.x[0] = try newPath("UIBezierPath",pathElements(arg))
        case "copy","copyWithZone:":
            let copy = try newPath("UIBezierPath",pathElements(id))
            attributes[copy] = attributes[id]
            cpu.x[0] = copy
        case "setCGPath:": try paths.write(id,pathElements(arg))
        case "CGPath": cpu.x[0] = try immutablePath(id)
        case "moveToPoint:": try pathEdit(id,[.move(pathPoint(0))])
        case "addLineToPoint:": try pathEdit(id,[.line(pathPoint(0))])
        case "addQuadCurveToPoint:controlPoint:": try pathEdit(id,[.quad(pathPoint(2),pathPoint(0))])
        case "addCurveToPoint:controlPoint1:controlPoint2:": try pathEdit(id,[.cubic(pathPoint(2),pathPoint(4),pathPoint(0))])
        case "appendPath:": try pathEdit(id,pathElements(arg))
        case "closePath": try closePath(id)
        case "removeAllPoints": try paths.write(id,[])
        case "applyTransform:": try pathEdit(id,pathElements(id),arg,replace:true)
        case "bounds": try pathBounds(id,controls:false)
        case "currentPoint":
            let point = try pathCoordinate(id)
            pathOutput([Double(point.x),Double(point.y)])
        case "isEmpty": cpu.x[0] = try pathElements(id).isEmpty ? 1 : 0
        case "setLineCapStyle:","setLineJoinStyle:","setUsesEvenOddFillRule:":
            guard (0...2).contains(arg) else { throw Stop("パスの線の種類が不正です") }
            attributes[id,default:[:]][selector] = selector == "setUsesEvenOddFillRule:" ? arg & 1 : arg
        case "lineCapStyle","lineJoinStyle","usesEvenOddFillRule":
            let key = "set"+selector.prefix(1).uppercased()+selector.dropFirst()+":"
            cpu.x[0] = attributes[id]?[key] ?? 0
        case "setLineWidth:","setMiterLimit:","setFlatness:":
            guard pathNumber(0).isFinite, pathNumber(0) >= 0 else { throw Stop("パスの線幅が不正です") }
            attributes[id,default:[:]][selector] = cpu.fp[0]
        case "lineWidth","miterLimit","flatness":
            let key = "set"+selector.prefix(1).uppercased()+selector.dropFirst()+":"
            let defaultValue:Double = selector == "lineWidth" ? 1 : selector == "flatness" ? 0.6 : 10
            cpu.fp[0] = attributes[id]?[key] ?? Int(defaultValue.bitPattern)
            cpu.fpHigh[0] = 0
        default: return false
        }
        return true
    }
}
