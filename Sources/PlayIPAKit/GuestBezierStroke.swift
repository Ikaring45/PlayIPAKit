import Foundation

struct GuestBezierStroke {
    let width:Double, miter:Double
    let cap:Int, join:Int

    init(_ style:[String:Int]) {
        func number(_ key:String,_ fallback:Double) -> Double {
            guard let bits = style[key] else { return fallback }
            return Double(bitPattern:UInt64(truncatingIfNeeded:bits))
        }
        width = number("setLineWidth:",1)
        miter = number("setMiterLimit:",10)
        cap = style["setLineCapStyle:"] ?? 0
        join = style["setLineJoinStyle:"] ?? 0
    }

    // Emit consistently wound strips and joins into the fill scan converter.
    // Their union gets composited only once, even where a path crosses itself.
    func outline(_ points:[CGPoint],closed:Bool,sx:Double,sy:Double,
                 edge:(CGPoint,CGPoint) throws -> Void) throws {
        guard points.count > 1, sx != 0, sy != 0 else { return }
        typealias V = SIMD2<Double>
        let scale = width == 0 ? V(1,1) : V(sx,sy)
        let radius = scale * (width == 0 ? 0.5 : width/2)
        let extent = max(abs(radius.x),abs(radius.y))
        guard extent <= 1e8, miter.isFinite else { throw Stop("パスの線幅が描画範囲外です") }
        func point(_ i:Int) -> V {
            let p = points[i]
            return V(Double(p.x),Double(p.y))
        }
        func vertex(_ p:V) throws -> CGPoint {
            guard abs(p.x) <= 2e8, abs(p.y) <= 2e8 else { throw Stop("線の描画範囲外です") }
            return CGPoint(x:p.x,y:p.y)
        }
        func polygon(_ vertices:[V]) throws {
            var a = try vertex(vertices[vertices.count-1])
            for v in vertices {
                let b = try vertex(v)
                try edge(a,b)
                a = b
            }
        }
        func disc(_ center:V) throws {
            let count = max(12,4*Int(ceil(Double.pi*sqrt(extent)/2)))
            guard count <= 1024 else { throw Stop("線端の分割上限") }
            var a = try vertex(center+V(radius.x,0))
            for i in 1...count {
                let angle = 2*Double.pi*Double(i % count)/Double(count)
                let b = try vertex(center+radius*V(cos(angle),sin(angle)))
                try edge(a,b)
                a = b
            }
        }
        func normal(_ t:V) -> V { radius*V(-t.y,t.x) }
        func connect(_ p:V,_ before:V,_ after:V) throws {
            let cross = before.x*after.y - before.y*after.x
            let dot = before.x*after.x + before.y*after.y
            if join == 1 {
                if cross != 0 || dot < 0 { try disc(p) }
                return
            }
            guard cross != 0 else { return }
            let a = cross > 0 ? -normal(before) : normal(after)
            let b = cross > 0 ? -normal(after) : normal(before)
            if join == 0, 1+dot > 0, sqrt(2/(1+dot)) <= miter {
                try polygon([p,p+a,p+(a+b)/(1+dot),p+b])
            } else {
                try polygon([p,p+a,p+b])
            }
        }

        // Compute normals in user space before scaling, so a non-uniform CTM
        // scales horizontal and vertical borders independently. A zero-width
        // stroke is a device-space hairline.
        let count = points.count - (closed && points.first == points.last ? 1 : 0)
        let segments = closed ? count : count-1
        var first = V.zero, previous = V.zero
        for i in 0..<segments {
            var a = point(i), b = point((i+1)%count)
            let delta = (b-a)/scale
            let length = hypot(delta.x,delta.y)
            guard length.isFinite, length > 0 else { throw Stop("線の方向が不正です") }
            let t = delta/length, n = normal(t)
            if i == 0 { first = t } else { try connect(a,previous,t) }
            if !closed && cap == 2 {
                if i == 0 { a -= radius*t }
                if i == segments-1 { b += radius*t }
            }
            try polygon([a-n,b-n,b+n,a+n])
            previous = t
        }
        if closed { try connect(point(0),previous,first) }
        else if cap == 1 { try disc(point(0)); try disc(point(count-1)) }
    }
}
