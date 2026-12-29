import Foundation

extension UIKitGuest {
    // A single run owns an immutable text snapshot and optional attribute
    // dictionary. Range edits and attachments require a richer layout model.
    func attributedText(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        func snapshot(_ id:Int) throws -> Int {
            guard type(id) == "NSAttributedString" || type(id) == "NSMutableAttributedString",
                  let plain = attributes[id]?["plainString"], let value = stringValues[id] else {
                throw Stop("未初期化または不正な属性付き文字列")
            }
            if type(id) == "NSAttributedString" { return id }
            let copy = try make("NSAttributedString")
            stringValues[copy] = value
            attributes[copy] = ["plainString":plain,"textAttributes":attributes[id]?["textAttributes"] ?? 0]
            return copy
        }
        if kind == "UILabel" {
            switch selector {
            case "setText:":
                attributes[object]?["attributedText"] = nil
                return false
            case "attributedText":
                cpu.x[0] = attributes[object]?["attributedText"] ?? 0
            case "setAttributedText:":
                let ref = try arg == 0 ? 0 : snapshot(arg)
                let style = attributes[ref]?["textAttributes"] ?? 0
                if let font = collection.dictionaries[style]?["sNSFont"] {
                    _ = try foundation("setFont:",object,kind,font)
                }
                if let color = collection.dictionaries[style]?["sNSColor"] {
                    _ = try foundation("setTextColor:",object,kind,color)
                }
                attributes[object,default:[:]]["attributedText"] = ref
                attributes[object,default:[:]]["text"] = attributes[ref]?["plainString"] ?? 0
                labels[object,default:GuestLabel()].text = stringValues[ref] ?? ""
            default: return false
            }
            return true
        }
        guard kind == "NSAttributedString" || kind == "NSMutableAttributedString" else { return false }
        switch selector {
        case "initWithString:", "initWithString:attributes:":
            guard type(arg) == "NSString" || type(arg) == "NSMutableString",
                  objects[arg] == nil || stringValues[arg] != nil else {
                throw Stop("属性付き文字列には NSString が必要です")
            }
            let value = try text(arg), dict = selector == "initWithString:" ? 0 : cpu.x[3]
            guard value.utf8.count <= 65536 else { throw Stop("属性付き文字列のサイズ上限") }
            var style = 0
            if dict != 0 {
                guard ["NSDictionary","NSMutableDictionary","NSConstantDictionary"].contains(type(dict)),
                      try foundation("copy",dict,type(dict),0) else { throw Stop("文字属性の辞書が不正です") }
                style = cpu.x[0]
            }
            let plain = try make("NSString")
            stringValues[plain] = value
            stringValues[object] = value
            attributes[object,default:[:]]["plainString"] = plain
            attributes[object,default:[:]]["textAttributes"] = style
            cpu.x[0] = object
        case "copy","copyWithZone:": cpu.x[0] = try snapshot(object)
        case "string": cpu.x[0] = attributes[object]?["plainString"] ?? 0
        case "length": cpu.x[0] = stringValues[object]?.utf16.count ?? 0
        case "attributesAtIndex:effectiveRange:":
            let length = stringValues[object]?.utf16.count ?? 0
            guard (0..<length).contains(arg) else { throw Stop("文字属性の範囲外") }
            let range = cpu.x[3]
            if range != 0 {
                try cpu.write(range,0,8)
                try cpu.write(range &+ 8,length,8)
            }
            if attributes[object]?["textAttributes"] == 0 {
                let empty = try make("NSDictionary")
                collection.dictionaries[empty] = [:]
                attributes[object]?["textAttributes"] = empty
            }
            cpu.x[0] = attributes[object]?["textAttributes"] ?? 0
        default: return false
        }
        return true
    }
}
