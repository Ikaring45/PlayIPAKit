import Foundation

extension UIKitGuest {
    // Store guest identifiers and scalar options. The Foundation formatter
    // exists only for the duration of a lookup or conversion.
    func numberFormatterCall(_ selector:String,_ object:Int,_ arg:Int) throws -> Bool {
        func style(_ raw:Int) throws -> NumberFormatter.Style {
            // Imported Objective-C enums can retain unknown raw values.
            let supported:[NumberFormatter.Style] = [.none,.decimal,.currency,.percent,.scientific,
                .spellOut,.ordinal,.currencyISOCode,.currencyPlural,.currencyAccounting]
            guard let value = supported.first(where:{ Int($0.rawValue) == raw }) else {
                throw Stop("数値書式の種類が不正です")
            }
            return value
        }
        func rounding(_ raw:Int) throws -> NumberFormatter.RoundingMode {
            let supported:[NumberFormatter.RoundingMode] = [.ceiling,.floor,.down,.up,.halfEven,.halfDown,.halfUp]
            guard let value = supported.first(where:{ Int($0.rawValue) == raw }) else {
                throw Stop("丸め方法が不正です")
            }
            return value
        }
        func option(_ ref:Int) throws -> String {
            let value = try text(ref)
            guard value.utf8.count <= 128, !value.utf8.contains(0) else { throw Stop("数値書式の文字列上限") }
            return value
        }
        func string(_ value:String?) throws -> Int {
            guard let value else { return 0 }
            guard value.utf8.count <= 4096 else { throw Stop("数値文字列の上限") }
            let id = try make("NSString")
            stringValues[id] = value
            return id
        }
        func number(_ ref:Int) throws -> NSNumber? {
            guard ref != 0, let integer = try numberValue(ref) else { return nil }
            if let real = collection.floating[ref] {
                return collection.numberTypes[ref] == 102 ? NSNumber(value:Float(real)) : NSNumber(value:real)
            }
            if collection.numberTypes[ref] == 81 { return NSNumber(value:UInt(bitPattern:integer)) }
            return NSNumber(value:integer)
        }
        switch selector {
        case "init":
            attributes[object] = [:]
            cpu.x[0] = object
            return true
        case "copy","copyWithZone:":
            let copy = try make("NSNumberFormatter")
            attributes[copy] = attributes[object]
            cpu.x[0] = copy
            return true
        case "setNumberStyle:":
            _ = try style(arg)
        case "setRoundingMode:":
            _ = try rounding(arg)
        case "setLocale:":
            if arg != 0 {
                guard type(arg) == "NSLocale", let name = attributes[arg]?["localeIdentifier"] else {
                    throw Stop("ロケールが不正です")
                }
                _ = try option(name)
            }
        case "setMinimumIntegerDigits:","setMaximumIntegerDigits:",
             "setMinimumFractionDigits:","setMaximumFractionDigits:",
             "setGroupingSize:","setSecondaryGroupingSize:":
            guard (0...128).contains(arg) else { throw Stop("数値書式の桁数上限") }
        case "setUsesGroupingSeparator:","setAlwaysShowsDecimalSeparator:","setAllowsFloats:","setLenient:":
            attributes[object,default:[:]][selector] = arg & 255 == 0 ? 0 : 1
            return true
        case "setDecimalSeparator:","setGroupingSeparator:","setCurrencySymbol:","setCurrencyCode:",
             "setPositivePrefix:","setPositiveSuffix:","setNegativePrefix:","setNegativeSuffix:":
            if arg != 0 {
                let value = try option(arg)
                if selector == "setCurrencyCode:" {
                    guard value.utf8.count == 3, value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
                    else { throw Stop("通貨コードが不正です") }
                }
                attributes[object,default:[:]][selector] = try string(value)
            } else { attributes[object]?[selector] = nil }
            return true
        case "locale":
            if let locale = attributes[object]?["setLocale:"], locale != 0 { cpu.x[0] = locale }
            else { _ = try foundation("currentLocale",0,"NSLocale",0) }
            return true
        case "numberStyle","stringFromNumber:","stringForObjectValue:",
             "localizedStringFromNumber:numberStyle:","numberFromString:",
             "roundingMode","minimumIntegerDigits","maximumIntegerDigits",
             "minimumFractionDigits","maximumFractionDigits","groupingSize","secondaryGroupingSize",
             "usesGroupingSeparator","alwaysShowsDecimalSeparator","allowsFloats","isLenient",
             "decimalSeparator","groupingSeparator","currencyCode","currencySymbol",
             "positivePrefix","positiveSuffix","negativePrefix","negativeSuffix":
            break
        default: return false
        }
        if selector.hasPrefix("set") {
            attributes[object,default:[:]][selector] = arg
            return true
        }
        let opts = attributes[object] ?? [:]
        if selector == "numberStyle" { cpu.x[0] = opts["setNumberStyle:"] ?? 0; return true }
        guard collection.numberFormatOperations < 4096 else { throw Stop("数値変換の上限") }
        collection.numberFormatOperations += 1
        let formatter = NumberFormatter()
        if selector == "localizedStringFromNumber:numberStyle:" {
            formatter.numberStyle = try style(cpu.x[3])
        } else {
            if let ref = opts["setLocale:"], let name = attributes[ref]?["localeIdentifier"] {
                formatter.locale = Locale(identifier:try option(name))
            }
            if let n = opts["setNumberStyle:"] { formatter.numberStyle = try style(n) }
            if let n = opts["setRoundingMode:"] { formatter.roundingMode = try rounding(n) }
            if let n = opts["setMinimumIntegerDigits:"] { formatter.minimumIntegerDigits = n }
            if let n = opts["setMaximumIntegerDigits:"] { formatter.maximumIntegerDigits = n }
            if let n = opts["setMinimumFractionDigits:"] { formatter.minimumFractionDigits = n }
            if let n = opts["setMaximumFractionDigits:"] { formatter.maximumFractionDigits = n }
            if let n = opts["setGroupingSize:"] { formatter.groupingSize = n }
            if let n = opts["setSecondaryGroupingSize:"] { formatter.secondaryGroupingSize = n }
            if let n = opts["setUsesGroupingSeparator:"] { formatter.usesGroupingSeparator = n != 0 }
            if let n = opts["setAlwaysShowsDecimalSeparator:"] { formatter.alwaysShowsDecimalSeparator = n != 0 }
            if let n = opts["setAllowsFloats:"] { formatter.allowsFloats = n != 0 }
            if let n = opts["setLenient:"] { formatter.isLenient = n != 0 }
            if let n = opts["setDecimalSeparator:"] { formatter.decimalSeparator = try option(n) }
            if let n = opts["setGroupingSeparator:"] { formatter.groupingSeparator = try option(n) }
            if let n = opts["setCurrencyCode:"] { formatter.currencyCode = try option(n) }
            if let n = opts["setCurrencySymbol:"] { formatter.currencySymbol = try option(n) }
            if let n = opts["setPositivePrefix:"] { formatter.positivePrefix = try option(n) }
            if let n = opts["setPositiveSuffix:"] { formatter.positiveSuffix = try option(n) }
            if let n = opts["setNegativePrefix:"] { formatter.negativePrefix = try option(n) }
            if let n = opts["setNegativeSuffix:"] { formatter.negativeSuffix = try option(n) }
        }
        switch selector {
        case "stringFromNumber:","stringForObjectValue:","localizedStringFromNumber:numberStyle:":
            guard let value = try number(arg) else { cpu.x[0] = 0; return true }
            cpu.x[0] = try string(formatter.string(from:value))
        case "numberFromString:":
            guard arg != 0 else { cpu.x[0] = 0; return true }
            let input = try text(arg)
            guard input.utf8.count <= 4096 else { throw Stop("数値文字列の上限") }
            guard let value = formatter.number(from:input), value.doubleValue.isFinite else { cpu.x[0] = 0; return true }
            let id = try make("NSNumber")
            let code = UInt8(bitPattern:value.objCType.pointee)
            collection.numberTypes[id] = code
            collection.numbers[id] = value.intValue
            if code == 100 || code == 102 { collection.floating[id] = value.doubleValue }
            cpu.x[0] = id
        case "roundingMode": cpu.x[0] = Int(formatter.roundingMode.rawValue)
        case "minimumIntegerDigits": cpu.x[0] = formatter.minimumIntegerDigits
        case "maximumIntegerDigits": cpu.x[0] = formatter.maximumIntegerDigits
        case "minimumFractionDigits": cpu.x[0] = formatter.minimumFractionDigits
        case "maximumFractionDigits": cpu.x[0] = formatter.maximumFractionDigits
        case "groupingSize": cpu.x[0] = formatter.groupingSize
        case "secondaryGroupingSize": cpu.x[0] = formatter.secondaryGroupingSize
        case "usesGroupingSeparator": cpu.x[0] = formatter.usesGroupingSeparator ? 1 : 0
        case "alwaysShowsDecimalSeparator": cpu.x[0] = formatter.alwaysShowsDecimalSeparator ? 1 : 0
        case "allowsFloats": cpu.x[0] = formatter.allowsFloats ? 1 : 0
        case "isLenient": cpu.x[0] = formatter.isLenient ? 1 : 0
        case "decimalSeparator": cpu.x[0] = try string(formatter.decimalSeparator)
        case "groupingSeparator": cpu.x[0] = try string(formatter.groupingSeparator)
        case "currencyCode": cpu.x[0] = try string(formatter.currencyCode)
        case "currencySymbol": cpu.x[0] = try string(formatter.currencySymbol)
        case "positivePrefix": cpu.x[0] = try string(formatter.positivePrefix)
        case "positiveSuffix": cpu.x[0] = try string(formatter.positiveSuffix)
        case "negativePrefix": cpu.x[0] = try string(formatter.negativePrefix)
        case "negativeSuffix": cpu.x[0] = try string(formatter.negativeSuffix)
        default: return false
        }
        return true
    }
}
