import Foundation

extension UIKitGuest {
    static let layerStrings = [
        "_kCAGravityResize":"resize", "_kCAGravityResizeAspect":"resizeAspect",
        "_kCAGravityResizeAspectFill":"resizeAspectFill", "_kCAGravityCenter":"center",
        "_kCAGravityTop":"top", "_kCAGravityBottom":"bottom",
        "_kCAGravityLeft":"left", "_kCAGravityRight":"right",
        "_kCAGravityTopLeft":"topLeft", "_kCAGravityTopRight":"topRight",
        "_kCAGravityBottomLeft":"bottomLeft", "_kCAGravityBottomRight":"bottomRight",
        "_kCALineCapButt":"butt","_kCALineCapRound":"round","_kCALineCapSquare":"square",
        "_kCALineJoinMiter":"miter","_kCALineJoinRound":"round","_kCALineJoinBevel":"bevel",
        "_kCAFillRuleNonZero":"non-zero","_kCAFillRuleEvenOdd":"even-odd",
        "_kCAFillModeBoth":"both","_kCAFillModeRemoved":"removed",
        "_kCAFillModeForwards":"forwards","_kCAFillModeBackwards":"backwards",
        "_kCAMediaTimingFunctionLinear":"linear","_kCAMediaTimingFunctionEaseIn":"easeIn",
        "_kCAMediaTimingFunctionEaseOut":"easeOut","_kCAMediaTimingFunctionEaseInEaseOut":"easeInEaseOut",
        "_kCAMediaTimingFunctionDefault":"default"
    ]

    func layerActions(_ selector:String,_ id:Int,_ arg:Int) throws {
        let saved = attributes[id]?["actions"] ?? 0
        if selector == "actions" { cpu.x[0] = saved; return }
        if selector == "actionForKey:" {
            let key = "s" + (try text(arg))
            let item = collection.dictionaries[saved]?[key] ?? 0
            cpu.x[0] = type(item) == "NSNull" ? 0 : item
            return
        }
        if arg == 0 { attributes[id]?["actions"] = nil; return }
        if type(arg) == "NSConstantDictionary" { _ = try foundation("count",arg,type(arg),0) }
        guard let values = collection.dictionaries[arg], values.count <= 4096,
              values.keys.allSatisfy({ $0.hasPrefix("s") }),
              collection.entries + values.count <= cpu.objectLimit*8
        else { throw Stop("レイヤーのアクション辞書が不正です") }
        let copy = try make("NSDictionary")
        collection.dictionaries[copy] = values
        originalKeys[copy] = originalKeys[arg]
        collection.entries += values.count
        attributes[id,default:[:]]["actions"] = copy
    }

    func shapeCall(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "setLineCap:", "setLineJoin:", "setFillRule:", "lineCap", "lineJoin", "fillRule":
            let key:String, choices:[String]
            switch selector {
            case "setLineCap:", "lineCap": key = "lineCap"; choices = ["butt","round","square"]
            case "setLineJoin:", "lineJoin": key = "lineJoin"; choices = ["miter","round","bevel"]
            default: key = "fillRule"; choices = ["non-zero","even-odd"]
            }
            if selector.hasPrefix("set") {
                guard arg != 0, choices.contains(try text(arg)) else { throw Stop("不正な CAShapeLayer \(key)") }
                if type(arg) == "NSMutableString" {
                    let copy = try make("NSString")
                    stringValues[copy] = try text(arg)
                    attributes[id,default:[:]][key] = copy
                } else { attributes[id,default:[:]][key] = arg }
            } else if let value = attributes[id]?[key] { cpu.x[0] = value }
            else {
                let ref = try make("NSString")
                stringValues[ref] = choices[0]
                attributes[id,default:[:]][key] = ref
                cpu.x[0] = ref
            }
        case "setStrokeStart:", "setStrokeEnd:", "setMiterLimit:", "setLineDashPhase:":
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正な線の描画値") }
            attributes[id,default:[:]][selector] = cpu.fp[0]
        case "strokeStart", "strokeEnd", "miterLimit", "lineDashPhase":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            let fallback:Double = selector == "miterLimit" ? 10 : (selector == "strokeEnd" ? 1 : 0)
            cpu.fp[0] = attributes[id]?[key] ?? Int(fallback.bitPattern)
            cpu.fpHigh[0] = 0
        case "setPath:":
            let path = try immutablePath(arg)
            attributes[id,default:[:]]["path"] = path == 0 ? nil : path
        case "path": cpu.x[0] = attributes[id]?["path"] ?? 0
        case "setLineDashPattern:":
            if arg == 0 { attributes[id]?["dash"] = nil; return true }
            if type(arg) == "NSConstantArray" { _ = try foundation("count",arg,type(arg),0) }
            guard let array = collection.arrays[arg], array.count <= 4096,
                  array.allSatisfy({ type($0) == "NSNumber" }),
                  collection.entries + array.count <= cpu.objectLimit*8 else { throw Stop("不正な破線の指定") }
            let copy = try make("NSArray")
            collection.arrays[copy] = array
            collection.entries += array.count
            attributes[id,default:[:]]["dash"] = copy
        case "lineDashPattern": cpu.x[0] = attributes[id]?["dash"] ?? 0
        default: return false
        }
        return true
    }
}
