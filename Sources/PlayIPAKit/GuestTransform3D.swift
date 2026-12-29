import Foundation

// Core Animation stores the 16 CGFloat values row by row. Translation lives
// in m41...m43. Both this matrix and CGAffineTransform are indirect on arm64.
private enum LayerMatrix {
    static let identity:[Double] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]
    static let affine = [0,1,4,5,12,13]

    static func product(_ a:[Double],_ b:[Double]) -> [Double] {
        var result = [Double](repeating:0,count:16)
        for row in 0..<4 {
            for col in 0..<4 {
                for k in 0..<4 { result[row*4+col] += a[row*4+k] * b[k*4+col] }
            }
        }
        return result
    }

    static func rotation(_ angle:Double,_ a:Double,_ b:Double,_ c:Double) throws -> [Double] {
        guard angle.isFinite, a.isFinite, b.isFinite, c.isFinite else { throw Stop("回転軸または角度が不正です") }
        // Scale before normalizing so a large or tiny axis keeps its direction.
        let scale = max(abs(a),abs(b),abs(c))
        if scale == 0 { return identity }
        let u = a/scale, v = b/scale, w = c/scale
        let length = (u*u + v*v + w*w).squareRoot()
        let x = u/length, y = v/length, z = w/length
        let cosine = cos(angle), s = sin(angle), t = 1-cosine
        return [
            cosine+t*x*x, t*x*y+s*z, t*x*z-s*y, 0,
            t*x*y-s*z, cosine+t*y*y, t*y*z+s*x, 0,
            t*x*z+s*y, t*y*z-s*x, cosine+t*z*z, 0,
            0, 0, 0, 1
        ]
    }

    // Gauss-Jordan elimination with row pivoting also handles perspective.
    // Core Animation returns the original matrix for a singular transform.
    static func inverse(_ input:[Double]) -> [Double] {
        var a = input, b = identity
        for k in 0..<4 {
            var pivot = k
            for row in k..<4 where abs(a[4*row+k]) > abs(a[4*pivot+k]) { pivot = row }
            let divisor = a[4*pivot+k]
            if divisor == 0 { return input }
            for col in 0..<4 {
                let i = k*4+col, j = pivot*4+col
                if i != j { a.swapAt(i,j); b.swapAt(i,j) }
                a[i] /= divisor
                b[i] /= divisor
            }
            for row in 0..<4 where row != k {
                let factor = a[row*4+k]
                for col in 0..<4 {
                    a[row*4+col] -= factor*a[k*4+col]
                    b[row*4+col] -= factor*b[k*4+col]
                }
            }
        }
        return b
    }
}

extension UIKitGuest {
    private func readLayerMatrix(_ pointer:Int,affine:Bool = false) throws -> [Double] {
        guard pointer > 0, pointer <= Int.max-128 else { throw Stop("変換行列のアドレスが不正です") }
        var values = LayerMatrix.identity
        for i in 0..<(affine ? 6 : 16) {
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(pointer+i*8,8)))
            guard value.isFinite else { throw Stop("変換行列の値が不正です") }
            values[affine ? LayerMatrix.affine[i] : i] = value
        }
        return values
    }

    private func writeLayerMatrix(_ values:[Double],at pointer:Int,affine:Bool = false) throws {
        guard pointer > 0, pointer <= Int.max-128, values.allSatisfy({ $0.isFinite }) else {
            throw Stop("変換行列の出力が不正です")
        }
        for i in 0..<(affine ? 6 : 16) {
            let value = values[affine ? LayerMatrix.affine[i] : i]
            try cpu.write(pointer+i*8,Int(truncatingIfNeeded:value.bitPattern),8)
        }
    }

    func storeTransform3DIdentity(at address:Int) throws {
        try writeLayerMatrix(LayerMatrix.identity,at:address)
    }

    private func storedMatrix(_ layer:Int,_ key:String) -> [Double] {
        var values = LayerMatrix.identity
        for i in values.indices {
            if let bits = attributes[layer]?[key+String(i)] {
                values[i] = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
            }
        }
        return values
    }

    func layerTransform(_ selector:String,_ layer:Int,_ argument:Int) throws {
        let affine = selector == "affineTransform" || selector == "setAffineTransform:"
        let key = selector == "sublayerTransform" || selector == "setSublayerTransform:" ? "sublayerMatrix" : "layerMatrix"
        if selector.hasPrefix("set") {
            let values = try readLayerMatrix(argument,affine:affine)
            for i in values.indices {
                attributes[layer,default:[:]][key+String(i)] = Int(truncatingIfNeeded:values[i].bitPattern)
            }
        } else {
            try writeLayerMatrix(storedMatrix(layer,key),at:cpu.x[8],affine:affine)
        }
    }

    typealias LayerPlacement = (x:Double,y:Double,sx:Double,sy:Double)

    // Only the final display tree is transformed. Compiled storyboard
    // constraints are solved later by GuestScreen. Mirroring, rotation,
    // shear and perspective cannot be represented by its rectangles.
    func displayPlacement(_ parent:LayerPlacement,layer:Int?,x:Double,y:Double,
                          width:Double,height:Double,sublayers:Bool = false) throws -> LayerPlacement {
        var result:LayerPlacement = (parent.x+parent.sx*x,parent.y+parent.sy*y,parent.sx,parent.sy)
        let key = sublayers ? "sublayerMatrix" : "layerMatrix"
        if layout == nil, let layer, let fields = attributes[layer], fields[key+"0"] != nil {
            let m = storedMatrix(layer,key)
            if m[0] >= 0, m[5] >= 0, m[15] == 1,
               [1,2,3,4,6,7,8,9,11].allSatisfy({ m[$0] == 0 }) {
                let ax = fields["anchor0"].map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) } ?? 0.5
                let ay = fields["anchor1"].map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) } ?? 0.5
                result.x += parent.sx * (m[12] + width*ax*(1-m[0]))
                result.y += parent.sy * (m[13] + height*ay*(1-m[5]))
                result.sx *= m[0]
                result.sy *= m[5]
            }
        }
        // Bound accumulated scale as well as mapped geometry, including
        // degenerate frames and the far edges of clipping rectangles.
        let w = result.sx*width, h = result.sy*height
        guard result.sx <= 10000, result.sy <= 10000,
              [result.x,result.y,w,h,result.x+w,result.y+h].allSatisfy({ $0.isFinite && abs($0) <= 10_000_000 })
        else { throw Stop("レイヤー変換の表示範囲を超えています") }
        return result
    }

    func transform3DCall(_ symbol:String) throws -> Bool {
        func number(_ i:Int) -> Double { Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[i])) }
        var t = LayerMatrix.identity
        switch symbol {
        case "_CATransform3DMakeScale", "_CATransform3DScale":
            t[0] = number(0)
            t[5] = number(1)
            t[10] = number(2)
        case "_CATransform3DMakeTranslation", "_CATransform3DTranslate":
            for i in 0..<3 { t[12+i] = number(i) }
        case "_CATransform3DMakeRotation", "_CATransform3DRotate":
            t = try LayerMatrix.rotation(number(0),number(1),number(2),number(3))
        case "_CATransform3DInvert":
            t = try LayerMatrix.inverse(readLayerMatrix(cpu.x[0]))
        case "_CATransform3DConcat":
            t = try LayerMatrix.product(readLayerMatrix(cpu.x[0]),readLayerMatrix(cpu.x[1]))
        case "_CATransform3DMakeAffineTransform":
            t = try readLayerMatrix(cpu.x[0],affine:true)
        case "_CATransform3DGetAffineTransform":
            try writeLayerMatrix(readLayerMatrix(cpu.x[0]),at:cpu.x[8],affine:true)
            return true
        case "_CATransform3DIsIdentity", "_CATransform3DEqualToTransform", "_CATransform3DIsAffine":
            let value = try readLayerMatrix(cpu.x[0])
            if symbol == "_CATransform3DEqualToTransform" { t = try readLayerMatrix(cpu.x[1]) }
            if symbol == "_CATransform3DIsAffine" {
                for i in LayerMatrix.affine { t[i] = value[i] }
            }
            cpu.x[0] = value == t ? 1 : 0
            return true
        default: return false
        }
        if ["_CATransform3DScale","_CATransform3DTranslate","_CATransform3DRotate"].contains(symbol) {
            t = try LayerMatrix.product(t,readLayerMatrix(cpu.x[0]))
        }
        try writeLayerMatrix(t,at:cpu.x[8])
        return true
    }
}
