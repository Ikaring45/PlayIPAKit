import Foundation

struct GuestVector {
    let elements:[GuestPathElement]
    let placement:UIKitGuest.LayerPlacement
    let fill:[Double]?, stroke:[Double]?
    let evenOdd:Bool
    let lineWidth:Double, lineCap:String, lineJoin:String, miterLimit:Double
    let dash:[Double], phase:Double
    let start:Double, end:Double
}

struct GuestLayerBudget {
    var layers = 8192, surfaces = 512, elements = 131072, pixels = 32_000_000

    mutating func charge(_ picture:GuestPicture) throws {
        pixels -= picture.width * picture.height
        guard pixels >= 0 else { throw Stop("画像の合計画素数の上限") }
    }
}

extension UIKitGuest {
    // Sublayers may draw beyond a zero-size frame unless masksToBounds is
    // enabled. Clip the vector surface to its paint bounds and the viewport.
    private func vectorSurface(_ fields:[String:Int],_ commands:[GuestPathElement],placement:LayerPlacement,
                               clip:[Double],opacity:Double,budget:inout GuestLayerBudget) throws -> GuestLabel? {
        budget.elements -= commands.count
        guard budget.elements >= 0 else { throw Stop("描画パスの合計要素数超過") }
        func value(_ key:String,_ fallback:Double) -> Double {
            guard let bits = fields[key] else { return fallback }
            return Double(bitPattern:UInt64(truncatingIfNeeded:bits))
        }
        func color(_ key:String,_ fallback:[Double]? = nil) -> [Double]? {
            guard let ref = fields[key] else { return fallback }
            guard let c = collection.rgba[ref], c.count == 4, c[3] > 0,
                  c.allSatisfy({ $0.isFinite }) else { return nil }
            return c.map { max(0,min(1,$0)) }
        }
        func name(_ key:String,_ fallback:String) throws -> String {
            guard let ref = fields[key] else { return fallback }
            return try text(ref)
        }
        var fill = color("setFillColor:",[0,0,0,1])
        let width = value("setLineWidth:",1)
        let start = max(0,value("setStrokeStart:",0)), end = min(1,value("setStrokeEnd:",1))
        let stroke = width > 0 && start < end ? color("setStrokeColor:") : nil
        guard fill != nil || stroke != nil else { return nil }
        let miter = max(1,value("setMiterLimit:",10))
        let join = try name("lineJoin","miter")
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        var segments = 0, curved = false
        func include(_ p:CGPoint) {
            minX = min(minX,Double(p.x))
            minY = min(minY,Double(p.y))
            maxX = max(maxX,Double(p.x))
            maxY = max(maxY,Double(p.y))
        }
        for element in commands {
            switch element {
            case .move(let p): include(p)
            case .line(let p): include(p); segments += 1
            case .quad(let c,let p): include(c); include(p); segments += 1; curved = true
            case .cubic(let c,let d,let p): include(c); include(d); include(p); segments += 1; curved = true
            case .close: break
            }
        }
        guard segments > 0 else { return nil }
        if (!curved && segments < 2) || minX >= maxX || minY >= maxY { fill = nil }
        guard fill != nil || stroke != nil else { return nil }
        let outset = stroke == nil ? 0 : width * (join == "miter" && segments > 1 ? miter : 1)
        let rect = [placement.x+(minX-outset)*placement.sx,placement.y+(minY-outset)*placement.sy,
                    (maxX-minX+2*outset)*placement.sx,(maxY-minY+2*outset)*placement.sy]
        guard rect.allSatisfy({ abs($0) <= 10_000_000 }), miter <= 10_000 else { throw Stop("パスの表示範囲超過") }
        let area = GuestLabel.intersection(clip,rect)
        guard area[2] > 0, area[3] > 0 else { return nil }
        var pattern = [Double]()
        if stroke != nil, let ref = fields["dash"], let values = collection.arrays[ref] {
            budget.elements -= values.count
            guard budget.elements >= 0 else { throw Stop("描画パスの破線数超過") }
            for n in values {
                let d = try collection.floating[n] ?? Double(numberValue(n) ?? 0)
                guard d >= 0, d <= 1_000_000 else { throw Stop("破線の幅が不正です") }
                pattern.append(d)
            }
            if !pattern.contains(where:{ $0 > 0 }) { pattern.removeAll() }
        }
        budget.surfaces -= 1
        guard budget.surfaces >= 0 else { throw Stop("パス描画のレイヤー数超過") }
        var result = GuestLabel()
        result.rect = rect
        result.clipRect = clip
        result.opacity = opacity
        result.accessibilityHidden = true
        result.vector = try GuestVector(elements:commands,placement:placement,fill:fill,stroke:stroke,
                                        evenOdd:name("fillRule","non-zero") == "even-odd",
                                        lineWidth:width,lineCap:name("lineCap","butt"),lineJoin:join,
                                        miterLimit:miter,dash:pattern,phase:value("setLineDashPhase:",0),
                                        start:start,end:end)
        return result
    }

    func appendGuestLayers(_ backing:Int,own:LayerPlacement,size:(Double,Double),descendants:LayerPlacement,
                           clip:[Double]?,opacity:Double,ownerDrewContents:Bool,
                           to result:inout [GuestLabel],budget:inout GuestLayerBudget,
                           collectChild:((Int,[GuestLabel]) -> Void)? = nil) throws {
        guard layout == nil, opacity > 0 else { return }
        let viewport = [0.0,0.0,390.0,844.0]
        func visit(_ id:Int,_ fields:[String:Int],_ placement:LayerPlacement,_ size:(Double,Double),
                   _ children:LayerPlacement,_ area:[Double],_ alpha:Double,_ depth:Int) throws {
            guard area[2] > 0, area[3] > 0, placement.sx > 0, placement.sy > 0, alpha > 0 else { return }
            budget.layers -= 1
            guard depth <= 64, budget.layers >= 0 else { throw Stop("レイヤーの表示階層上限") }
            let target = fields["owner"] ?? id
            func number(_ key:String) -> Double {
                Double(bitPattern:UInt64(truncatingIfNeeded:attributes[target]?[key] ?? 0))
            }
            let dx = number("bounds0"), dy = number("bounds1")
            func local(_ p:LayerPlacement) -> LayerPlacement {
                (p.x-dx*p.sx,p.y-dy*p.sy,p.sx,p.sy)
            }
            // The backing image fills the layer's bounds. Paths and child
            // coordinates additionally account for the local bounds origin.
            if (depth > 0 || !ownerDrewContents), let ref = fields["layerContents"], let picture = pictures[ref] {
                let slices = try contentsSurfaces(picture,fields,size:size,placement:placement,clip:area,opacity:alpha)
                budget.surfaces -= slices.count
                guard budget.surfaces >= 0 else { throw Stop("描画レイヤー数超過") }
                if !slices.isEmpty { try budget.charge(picture) }
                result.append(contentsOf:slices)
            }
            if let path = fields["path"], let commands = paths.elements[path], !commands.isEmpty,
               let surface = try vectorSurface(fields,commands,placement:local(placement),clip:area,opacity:alpha,budget:&budget) {
                result.append(surface)
            }
            for child in layerChildren[id] ?? [] {
                if attributes[child]?["setHidden:"] == 1 { continue }
                let childFields = try projectedLayerValues(child)
                let childAlpha = Double(bitPattern:UInt64(truncatingIfNeeded:childFields["alpha"] ?? Int(1.0.bitPattern)))
                if childAlpha <= 0 { continue }
                let f = viewFrames[child] ?? [0,0,0,0]
                let p = try displayPlacement(local(children),layer:child,x:f[0],y:f[1],width:f[2],height:f[3])
                let next = try displayPlacement(p,layer:child,x:0,y:0,width:f[2],height:f[3],sublayers:true)
                let clipped = clipsChildren(child) ? GuestLabel.intersection(area,[p.x,p.y,p.sx*f[2],p.sy*f[3]]) : area
                let start = result.count
                try visit(child,childFields,p,(f[2],f[3]),next,clipped,alpha*childAlpha,depth+1)
                // Keep each complete standalone subtree together when the
                // view renderer interleaves it with view-backed siblings.
                if depth == 0, let collectChild, start < result.count {
                    collectChild(child,Array(result[start...]))
                    result.removeSubrange(start...)
                }
            }
        }
        try visit(backing,projectedLayerValues(backing),own,size,descendants,
                  clip.map { GuestLabel.intersection(viewport,$0) } ?? viewport,opacity,0)
    }
}

#if canImport(SwiftUI)
import SwiftUI

struct GuestVectorSurface: View {
    let vector:GuestVector
    let area:[Double]

    var body: some View {
        Canvas { context,_ in
            let p = vector.placement
            context.translateBy(x:p.x-area[0],y:p.y-area[1])
            context.scaleBy(x:p.sx,y:p.sy)
            var path = Path()
            for element in vector.elements {
                switch element {
                case .move(let point): path.move(to:point)
                case .line(let point): path.addLine(to:point)
                case .quad(let c,let point): path.addQuadCurve(to:point,control:c)
                case .cubic(let c,let d,let point): path.addCurve(to:point,control1:c,control2:d)
                case .close: path.closeSubpath()
                }
            }
            func color(_ rgba:[Double]) -> Color {
                Color(.sRGB,red:rgba[0],green:rgba[1],blue:rgba[2],opacity:rgba[3])
            }
            if let fill = vector.fill {
                context.fill(path,with:.color(color(fill)),style:FillStyle(eoFill:vector.evenOdd))
            }
            if let stroke = vector.stroke {
                let cap:CGLineCap = vector.lineCap == "round" ? .round : vector.lineCap == "square" ? .square : .butt
                let join:CGLineJoin = vector.lineJoin == "round" ? .round : vector.lineJoin == "bevel" ? .bevel : .miter
                let style = StrokeStyle(lineWidth:vector.lineWidth,lineCap:cap,lineJoin:join,miterLimit:vector.miterLimit,
                                        dash:vector.dash.map { CGFloat($0) },dashPhase:vector.phase)
                if vector.start > 0 || vector.end < 1 { path = path.trimmedPath(from:vector.start,to:vector.end) }
                context.stroke(path,with:.color(color(stroke)),style:style)
            }
        }
    }
}
#endif
