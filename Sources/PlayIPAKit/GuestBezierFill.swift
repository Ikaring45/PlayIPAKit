import Foundation

extension UIKitGuest {
    // Rasterize into a coverage mask in device space. The existing compositor
    // applies that mask after the blend operation, including for clear/copy.
    func paintGuestPath(_ elements:[GuestPathElement],stroke:GuestBezierStroke?,evenOdd:Bool,
                        blend:Int?,alpha:Double,clip:Bool = false) throws {
        guard let canvas = artwork.active.last else { throw Stop("パスの描画先がありません") }
        let state = canvas.state, mode = blend ?? state.blend
        guard clip || ([0,16,17,18,20,22,23].contains(mode) && alpha.isFinite) else {
            throw Stop("未対応のパス合成モードまたは不正な透明度")
        }
        guard clip || !elements.isEmpty else { return }
        let w = canvas.image.width, h = canvas.image.height
        let count = w*h, scale = canvas.renderer.format.scale
        guard state.mask == nil || state.mask?.count == count else { throw Stop("描画マスクの寸法が不正です") }
        try consumePixels(count)
        let samples = state.antialias && state.allowsAntialias ? 4 : 1
        let rate = Double(samples)
        typealias Edge = (a:CGPoint,b:CGPoint)
        var edges = [Edge](), start:CGPoint?, last:CGPoint?
        var polyline = [CGPoint]()
        func point(_ p:CGPoint) throws -> CGPoint {
            let x = (Double(p.x)*state.sx+state.x)*scale
            let y = (Double(p.y)*state.sy+state.y)*scale
            guard abs(x) <= 1e8, abs(y) <= 1e8 else { throw Stop("描画範囲外のパス") }
            return CGPoint(x:x,y:y)
        }
        func edge(_ a:CGPoint,_ b:CGPoint) throws {
            guard a.y != b.y else { return }
            guard edges.count < 65536 else { throw Stop("曲線の分割上限") }
            edges.append((a,b))
        }
        func line(_ p:CGPoint) throws {
            if let q = last, q != p {
                if stroke != nil {
                    if polyline.isEmpty { polyline.append(q) }
                    polyline.append(p)
                } else { try edge(q,p) }
            }
            if start == nil { start = p }
            last = p
        }
        func finish(closed:Bool) throws {
            if let stroke {
                try stroke.outline(polyline,closed:closed,sx:state.sx*scale,sy:state.sy*scale,edge:edge)
                polyline.removeAll(keepingCapacity:true)
                if closed { last = start }
            } else if let origin = start { try line(origin) }
        }
        func midpoint(_ a:CGPoint,_ b:CGPoint) -> CGPoint {
            CGPoint(x:(a.x+b.x)*0.5,y:(a.y+b.y)*0.5)
        }
        var subdivisions = 65536
        func curve(_ a:CGPoint,_ b:CGPoint,_ c:CGPoint,_ d:CGPoint,_ depth:Int) throws {
            guard subdivisions > 0 else { throw Stop("曲線の計算上限") }
            subdivisions -= 1
            // De Casteljau subdivision, with a flatness test in pixels.
            func near(_ p:CGPoint,_ q:CGPoint,_ r:CGPoint) -> Bool {
                abs(p.x-2*q.x+r.x) <= 0.125 && abs(p.y-2*q.y+r.y) <= 0.125
            }
            if depth >= 10 || (near(a,b,c) && near(b,c,d)) { try line(d); return }
            let ab = midpoint(a,b), bc = midpoint(b,c), cd = midpoint(c,d)
            let l = midpoint(ab,bc), r = midpoint(bc,cd), m = midpoint(l,r)
            try curve(a,ab,l,m,depth+1)
            try curve(m,r,cd,d,depth+1)
        }
        for element in elements {
            switch element {
            case .move(let p):
                try finish(closed:false)
                start = try point(p)
                last = start
            case .line(let p): try line(point(p))
            case .quad(let c,let p):
                guard let a = last else { throw Stop("曲線の開始点がありません") }
                let b = try point(c), d = try point(p)
                func control(_ q:CGPoint) -> CGPoint {
                    CGPoint(x:(q.x+2*b.x)/3,y:(q.y+2*b.y)/3)
                }
                try curve(a,control(a),control(d),d,0)
            case .cubic(let b,let c,let d):
                guard let a = last else { throw Stop("曲線の開始点がありません") }
                try curve(a,point(b),point(c),point(d),0)
            case .close:
                try finish(closed:true)
            }
        }
        try finish(closed:false)
        guard !edges.isEmpty else {
            if clip { canvas.state.mask = [UInt8](repeating:0,count:count) }
            return
        }
        guard edges.count*h*samples <= 16_777_216 else { throw Stop("パスの走査上限") }
        var mask = [UInt8](repeating:0,count:count)
        var events = [(x:Double,delta:Int)]()
        func subpixel(_ x:Double) -> Int { Int(max(0,min(Double(w*samples),ceil(x*rate-0.5)))) }
        for row in 0..<(h*samples) {
            let y = (Double(row)+0.5)/rate
            events.removeAll(keepingCapacity:true)
            for (a,b) in edges {
                guard (a.y <= y && y < b.y) || (b.y <= y && y < a.y) else { continue }
                let x = a.x+(y-a.y)*(b.x-a.x)/(b.y-a.y)
                events.append((Double(x),b.y > a.y ? 1 : -1))
            }
            events.sort { $0.x < $1.x }
            var winding = 0, left = 0
            let base = (row/samples)*w
            for event in events {
                let right = subpixel(event.x)
                if evenOdd ? winding & 1 != 0 : winding != 0 {
                    for i in left..<right { mask[base+i/samples] += 1 }
                }
                winding += event.delta
                left = right
            }
        }
        let n = samples*samples
        for i in mask.indices {
            let clipped = Int(state.mask?[i] ?? 255)
            mask[i] = UInt8((Int(mask[i])*clipped+n/2)/n)
        }
        // A clip intersects the device-space mask without changing any pixels.
        // The graphics state stack will restore the previous mask on pop.
        if clip {
            canvas.state.mask = mask
            return
        }
        let color = stroke == nil ? state.fill : state.stroke
        guard var solid = GuestRaster(width:1,height:1), color.count == 4 else {
            throw Stop("描画色が不正です")
        }
        solid.pixels = color
        canvas.image.draw(solid,rect:[0,0,Double(w),Double(h)],alpha:state.alpha*min(1,max(0,alpha)),
                          blend:mode,mask:mask)
    }
}
