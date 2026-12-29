import Foundation

extension UIKitGuest {
    private func deviceColorSpace(gray:Bool) throws -> Int {
        let space = try make("CGColorSpace")
        attributes[space,default:[:]]["colorChannels"] = gray ? 1 : 3
        return space
    }

    func colorFunction(_ symbol:String,_ id:Int) throws {
        let other = cpu.x[1]
        switch symbol {
        case "_CGColorEqualToColor" where id == 0:
            // A layer may have no background color before or after an update.
            cpu.x[0] = other == 0 ? 1 : 0
        case "_CGColorSpaceCreateDeviceRGB","_CGColorSpaceCreateDeviceGray":
            cpu.x[0] = try deviceColorSpace(gray:symbol.hasSuffix("Gray"))
        case "_CGColorSpaceRetain","_CGColorSpaceRelease":
            guard id == 0 || type(id) == "CGColorSpace" else { throw Stop("不明な CGColorSpace") }
        case "_CGColorSpaceGetModel","_CGColorSpaceGetNumberOfComponents","_CGColorCreate":
            guard type(id) == "CGColorSpace", let count = attributes[id]?["colorChannels"],
                  count == 3 || count == 1 else { throw Stop("不明な CGColorSpace") }
            if symbol == "_CGColorSpaceGetModel" { cpu.x[0] = count == 1 ? 0 : 1; return }
            if symbol == "_CGColorSpaceGetNumberOfComponents" { cpu.x[0] = count; return }
            guard other != 0 else { throw Stop("CGColor の成分がありません") }
            let values = try (0...count).map { i in
                Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(other &+ i*8,8)))
            }
            guard values.allSatisfy({$0.isFinite}) else { throw Stop("不正な CGColor 成分") }
            let color = try make("CGColor")
            attributes[color,default:[:]]["colorSpace"] = id
            collection.rgba[color] = count == 3 ? values : [values[0],values[0],values[0],values[1]]
            cpu.x[0] = color
        default:
            guard type(id) == "CGColor", var rgba = collection.rgba[id], rgba.count == 4 else {
                throw Stop("不明な CGColor")
            }
            let space = attributes[id]?["colorSpace"] ?? 0
            let gray = attributes[space]?["colorChannels"] == 1
            switch symbol {
            case "_CGColorGetNumberOfComponents": cpu.x[0] = gray ? 2 : 4
            case "_CGColorGetColorSpace":
                if space == 0 { attributes[id,default:[:]]["colorSpace"] = try deviceColorSpace(gray:false) }
                cpu.x[0] = attributes[id]?["colorSpace"] ?? 0
            case "_CGColorEqualToColor":
                let rhs = attributes[other]?["colorSpace"] ?? 0
                cpu.x[0] = type(other) == "CGColor" && gray == (attributes[rhs]?["colorChannels"] == 1)
                    && collection.rgba[other] == rgba ? 1 : 0
            case "_CGColorCreateCopy": cpu.x[0] = id
            case "_CGColorCreateCopyWithAlpha":
                let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard alpha.isFinite else { throw Stop("不正な CGColor アルファ値") }
                rgba[3] = min(1,max(0,alpha))
                let copy = try make("CGColor")
                if space != 0 { attributes[copy,default:[:]]["colorSpace"] = space }
                collection.rgba[copy] = rgba
                cpu.x[0] = copy
            case "_CGColorGetComponents":
                if let buffer = attributes[id]?["colorComponents"] { cpu.x[0] = buffer; return }
                let values = gray ? [rgba[0],rgba[3]] : rgba
                let buffer = try cpu.reserve(values.count*8)
                for (i,value) in values.enumerated() {
                    try cpu.write(buffer+i*8,Int(truncatingIfNeeded:value.bitPattern),8)
                }
                attributes[id,default:[:]]["colorComponents"] = buffer
                cpu.x[0] = buffer
            default: throw Stop("未対応の CGColor 関数")
            }
        }
    }
}
