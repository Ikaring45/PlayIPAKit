import Foundation

extension UIKitGuest {
    private enum ParagraphField {
        case scalar, factor, flag, integer(ClosedRange<Int>,Int)

        var initial:Int {
            if case let .integer(_,value) = self { return value }
            return 0
        }
    }

    private static let paragraphFields:[String:ParagraphField] = [
        "alignment":.integer(0...4,4), "baseWritingDirection":.integer(-1...1,-1),
        "lineBreakMode":.integer(0...5,0), "lineBreakStrategy":.integer(0...Int.max,0),
        "allowsDefaultTighteningForTruncation":.flag, "usesDefaultHyphenation":.flag,
        "hyphenationFactor":.factor, "lineSpacing":.scalar, "paragraphSpacing":.scalar,
        "paragraphSpacingBefore":.scalar, "firstLineHeadIndent":.scalar, "headIndent":.scalar,
        "tailIndent":.scalar, "minimumLineHeight":.scalar, "maximumLineHeight":.scalar,
        "lineHeightMultiple":.scalar, "defaultTabInterval":.scalar
    ]

    func paragraphStyleCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let mutable = kind == "NSMutableParagraphStyle"
        guard mutable || kind == "NSParagraphStyle" else { return false }
        func isStyle(_ ref:Int) -> Bool {
            let name = type(ref)
            return name == "NSParagraphStyle" || name == "NSMutableParagraphStyle"
        }
        // Store only deviations from the system defaults. Explicit defaults compare
        // equal to an untouched style, including when a guest resets a property.
        func fields(_ ref:Int) -> [String:Int] {
            (attributes[ref] ?? [:]).filter { Self.paragraphFields[$0.key] != nil }
        }
        switch selector {
        case "defaultParagraphStyle":
            if let ref = attributes[object]?["defaultParagraphStyle"] { cpu.x[0] = ref }
            else {
                let ref = try make("NSParagraphStyle")
                attributes[object,default:[:]]["defaultParagraphStyle"] = ref
                cpu.x[0] = ref
            }
        case "init":
            cpu.x[0] = object
        case "setParagraphStyle:":
            guard mutable, isStyle(arg) else { throw Stop("段落スタイルの代入が不正です") }
            let values = fields(arg)
            attributes[object] = values
            cpu.x[0] = 0
        case "copy","copyWithZone:","mutableCopy","mutableCopyWithZone:":
            let wantsMutable = selector.hasPrefix("mutable")
            if !mutable && !wantsMutable { cpu.x[0] = object; return true }
            let ref = try make(wantsMutable ? "NSMutableParagraphStyle" : "NSParagraphStyle")
            let values = fields(object)
            attributes[ref] = values
            cpu.x[0] = ref
        case "isEqual:","isEqualToParagraphStyle:":
            cpu.x[0] = isStyle(arg) && fields(object) == fields(arg) ? 1 : 0
        case "hash":
            cpu.x[0] = fields(object).hashValue
        default:
            let setter = selector.hasPrefix("set") && selector.hasSuffix(":")
            let stem = selector.dropFirst(3).dropLast()
            let key = setter ? stem.prefix(1).lowercased() + stem.dropFirst() : selector
            guard let field = Self.paragraphFields[key] else { return false }
            if !setter {
                let bits = attributes[object]?[key] ?? field.initial
                switch field {
                case .scalar,.factor:
                    cpu.fp[0] = bits
                    cpu.fpHigh[0] = 0
                default: cpu.x[0] = bits
                }
                return true
            }
            guard mutable else { throw Stop("変更不可の段落スタイルです") }
            let value:Int
            switch field {
            case .scalar:
                let number = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard number.isFinite else { throw Stop("段落スタイルの数値が不正です") }
                value = number == 0 ? 0 : cpu.fp[0]
            case .factor:
                // hyphenationFactor is a Float in s0, unlike the CGFloat fields in d0.
                let factor = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                guard (0...1).contains(factor) else { throw Stop("ハイフネーション係数が不正です") }
                value = factor == 0 ? 0 : Int(factor.bitPattern)
            case .flag:
                value = arg & 0xff == 0 ? 0 : 1
            case let .integer(range,_):
                guard range.contains(arg) else { throw Stop("段落スタイルの指定が範囲外です") }
                value = arg
            }
            attributes[object,default:[:]][key] = value == field.initial ? nil : value
            cpu.x[0] = 0
        }
        return true
    }
}
