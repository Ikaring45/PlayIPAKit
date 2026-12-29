import Foundation

// Core Graphics uses row vectors [x y 1]. Concatenating a then b maps
// a point through a first. The Translate/Scale/Rotate helpers prepend.
private struct GuestAffineMatrix: Equatable {
    var a:Double = 1, b:Double = 0, c:Double = 0, d:Double = 1
    var tx:Double = 0, ty:Double = 0

    func then(_ t:GuestAffineMatrix) -> GuestAffineMatrix {
        GuestAffineMatrix(a:a*t.a + b*t.c, b:a*t.b + b*t.d,
                          c:c*t.a + d*t.c, d:c*t.b + d*t.d,
                          tx:tx*t.a + ty*t.c + t.tx, ty:tx*t.b + ty*t.d + t.ty)
    }

    func inverted() throws -> GuestAffineMatrix {
        let determinant = a*d - b*c
        guard determinant.isFinite else { throw Stop("アフィン変換の行列式が範囲外です") }
        if determinant == 0 { return self }
        let x = d/determinant, y = -b/determinant, z = -c/determinant, w = a/determinant
        return GuestAffineMatrix(a:x,b:y,c:z,d:w,tx:-(tx*x+ty*z),ty:-(tx*y+ty*w))
    }

    func apply(_ x:Double,_ y:Double,translate:Bool = true) throws -> (Double,Double) {
        let u = a*x + c*y + (translate ? tx : 0)
        let v = b*x + d*y + (translate ? ty : 0)
        guard u.isFinite, v.isFinite else { throw Stop("アフィン変換後の座標が範囲外です") }
        return (u,v)
    }
}

extension UIKitGuest {
    // Six doubles exceed the arm64 homogeneous aggregate limit. Arguments
    // use indirect x0/x1 and the result buffer is in x8, even for aliases.
    private func guestAffineInput(_ address:Int) throws -> GuestAffineMatrix {
        guard address > 0, address <= Int.max-48 else { throw Stop("アフィン変換の入力先が不正です") }
        let m = try (0..<6).map { i in
            Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(address+i*8,8)))
        }
        guard m.allSatisfy({ $0.isFinite }) else { throw Stop("アフィン変換の入力値が不正です") }
        return GuestAffineMatrix(a:m[0],b:m[1],c:m[2],d:m[3],tx:m[4],ty:m[5])
    }

    private func guestAffineOutput(_ t:GuestAffineMatrix) throws {
        let address = cpu.x[8], m = [t.a,t.b,t.c,t.d,t.tx,t.ty]
        guard address > 0, address <= Int.max-48, m.allSatisfy({ $0.isFinite }) else {
            throw Stop("アフィン変換の出力が不正です")
        }
        // Validate the complete result before overwriting any guest bytes.
        if address >= cpu.heapBase, address-cpu.heapBase <= cpu.heap.count-48 {
            let first = address & ~16383, last = (address+47) & ~16383
            guard (cpu.anonymousPages[first] ?? 3) == 3, (cpu.anonymousPages[last] ?? 3) == 3 else {
                throw Stop("アフィン変換の出力先に書き込めません")
            }
        } else if !cpu.guestStackRanges.contains(where:{ address >= $0.0 && address-$0.0 <= $0.1-48 }) {
            try cpu.prepareGlobalWrite(address,size:48)
        }
        for i in m.indices { try cpu.write(address+8*i,Int(truncatingIfNeeded:m[i].bitPattern),8) }
    }

    func affineCall(_ symbol:String) throws -> Bool {
        func number(_ index:Int) throws -> Double {
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[index]))
            guard value.isFinite else { throw Stop("アフィン変換の引数が不正です") }
            return value
        }
        func coordinates(_ values:[Double]) throws {
            guard values.allSatisfy({ $0.isFinite }) else { throw Stop("アフィン変換後の寸法が範囲外です") }
            for i in values.indices {
                cpu.fp[i] = Int(truncatingIfNeeded:values[i].bitPattern)
                cpu.fpHigh[i] = 0
            }
        }
        var t = GuestAffineMatrix()
        switch symbol {
        case "_CGAffineTransformMake":
            t = try GuestAffineMatrix(a:number(0),b:number(1),c:number(2),d:number(3),tx:number(4),ty:number(5))
        case "_CGAffineTransformMakeTranslation", "_CGAffineTransformTranslate":
            t.tx = try number(0)
            t.ty = try number(1)
        case "_CGAffineTransformMakeScale", "_CGAffineTransformScale":
            t.a = try number(0)
            t.d = try number(1)
        case "_CGAffineTransformMakeRotation", "_CGAffineTransformRotate":
            let angle = try number(0)
            t.a = cos(angle)
            t.b = sin(angle)
            t.c = -t.b
            t.d = t.a
        case "_CGAffineTransformConcat":
            t = try guestAffineInput(cpu.x[0]).then(guestAffineInput(cpu.x[1]))
        case "_CGAffineTransformInvert":
            t = try guestAffineInput(cpu.x[0]).inverted()
        case "_CGAffineTransformIsIdentity", "_CGAffineTransformEqualToTransform":
            if symbol == "_CGAffineTransformEqualToTransform" { t = try guestAffineInput(cpu.x[1]) }
            cpu.x[0] = try guestAffineInput(cpu.x[0]) == t ? 1 : 0
            return true
        case "_CGPointApplyAffineTransform", "_CGSizeApplyAffineTransform", "_CGRectApplyAffineTransform":
            t = try guestAffineInput(cpu.x[0])
            let x = try number(0), y = try number(1)
            let p = try t.apply(x,y,translate:symbol != "_CGSizeApplyAffineTransform")
            if symbol == "_CGRectApplyAffineTransform" {
                let u = try x + number(2), v = try y + number(3)
                let q = try t.apply(u,y), r = try t.apply(x,v), s = try t.apply(u,v)
                let left = min(p.0,q.0,r.0,s.0), top = min(p.1,q.1,r.1,s.1)
                try coordinates([left,top,max(p.0,q.0,r.0,s.0)-left,max(p.1,q.1,r.1,s.1)-top])
            } else { try coordinates([p.0,p.1]) }
            return true
        default: return false
        }
        if symbol == "_CGAffineTransformTranslate" || symbol == "_CGAffineTransformScale" || symbol == "_CGAffineTransformRotate" {
            t = try t.then(guestAffineInput(cpu.x[0]))
        }
        try guestAffineOutput(t)
        return true
    }
}
