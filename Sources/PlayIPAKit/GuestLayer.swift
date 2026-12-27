import Foundation

extension UIKitGuest {
    // Standalone layers are kept separate from the view hierarchy. A backing
    // layer always follows the owner view and cannot be reparented directly.
    private func removeLayer(_ id:Int) {
        guard let parent = attributes[id]?.removeValue(forKey:"layerParent") else { return }
        layerChildren[parent]?.removeAll(where:{ $0 == id })
    }

    func layerCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        switch selector {
        case "layer":
            cpu.x[0] = try make(kind)
        case "addSublayer:":
            guard objects[arg] != nil, attributes[arg]?["owner"] == nil else { throw Stop("独立したレイヤーが必要です") }
            var current = id
            for _ in 0..<64 {
                guard current != arg else { throw Stop("レイヤーの循環参照") }
                current = attributes[current]?["layerParent"] ?? 0
                if current == 0 { break }
            }
            guard current == 0, (layerChildren[id]?.count ?? 0) < 2048 else { throw Stop("レイヤー数の上限") }
            removeLayer(arg)
            layerChildren[id,default:[]].append(arg)
            attributes[arg,default:[:]]["layerParent"] = id
        case "removeFromSuperlayer":
            guard attributes[id]?["owner"] == nil else { throw Stop("ビューのレイヤーは取り外せません") }
            removeLayer(id)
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
        case "setOpacity:", "setShadowOpacity:":
            let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正なレイヤー不透明度") }
            let amount = min(1,max(0,value))
            if selector == "setOpacity:" {
                let target = attributes[id]?["owner"] ?? id
                attributes[target,default:[:]]["alpha"] = Int(Double(amount).bitPattern)
            } else { attributes[id,default:[:]][selector] = Int(amount.bitPattern) }
        case "opacity","shadowOpacity":
            let target = attributes[id]?["owner"] ?? id
            let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[target]?["alpha"] ?? Int(1.0.bitPattern)))
            cpu.fp[0] = selector == "opacity" ? Int(Float(alpha).bitPattern) : (attributes[id]?["setShadowOpacity:"] ?? 0)
            cpu.fpHigh[0] = 0
        case "setLineWidth:", "setCornerRadius:", "setBorderWidth:", "setShadowRadius:", "setZPosition:", "setContentsScale:":
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正なレイヤー寸法") }
            attributes[id,default:[:]][selector] = cpu.fp[0]
        case "lineWidth", "cornerRadius", "borderWidth", "shadowRadius", "zPosition", "contentsScale":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            let fallback:Double = ["lineWidth","contentsScale"].contains(selector) ? 1 : selector == "shadowRadius" ? 3 : 0
            cpu.fp[0] = attributes[id]?[key] ?? Int(fallback.bitPattern)
            cpu.fpHigh[0] = 0
        default: return false
        }
        return true
    }
}
