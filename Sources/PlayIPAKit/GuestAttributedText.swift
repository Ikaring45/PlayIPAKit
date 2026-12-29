import Foundation

extension UIKitGuest {
    private typealias TextRun = (start:Int,style:Int)

    // All offsets are UTF-16 units. Run tables and their style dictionaries
    // are immutable snapshots, so a mutable copy only pays for later edits.
    private func textRuns(_ id:Int) -> [TextRun] {
        guard let table = attributes[id]?["attributeRuns"], let pairs = collection.arrays[table] else {
            return [(0,attributes[id]?["textAttributes"] ?? 0)]
        }
        return stride(from:0,to:pairs.count,by:2).map { (pairs[$0],pairs[$0+1]) }
    }

    private func copyAttributed(_ id:Int,into destination:Int? = nil,mutable:Bool = false) throws -> Int {
        guard type(id) == "NSAttributedString" || type(id) == "NSMutableAttributedString",
              let plain = attributes[id]?["plainString"], let value = stringValues[id] else {
            throw Stop("未初期化または不正な属性付き文字列")
        }
        if destination == nil && !mutable && type(id) == "NSAttributedString" { return id }
        let copy = try destination ?? make(mutable ? "NSMutableAttributedString" : "NSAttributedString")
        stringValues[copy] = value
        attributes[copy,default:[:]]["plainString"] = plain
        let original = attributes[id]
        attributes[copy]?["textAttributes"] = original?["textAttributes"] ?? 0
        attributes[copy]?["attributeRuns"] = original?["attributeRuns"]
        return copy
    }

    private func textAttributeKey(_ ref:Int) throws -> String {
        guard type(ref) == "NSString" || type(ref) == "NSMutableString",
              objects[ref] == nil || stringValues[ref] != nil else { throw Stop("文字属性名が不正です") }
        let name = try text(ref)
        guard name.utf8.count <= 2048 else { throw Stop("文字属性名の長さ上限") }
        return "s"+name
    }

    private func textStyle(_ dict:Int) throws -> Int {
        if dict == 0 { return 0 }
        guard ["NSDictionary","NSMutableDictionary","NSConstantDictionary"].contains(type(dict)),
              try foundation("copy",dict,type(dict),0) else { throw Stop("文字属性の辞書が不正です") }
        let style = cpu.x[0], values = collection.dictionaries[style] ?? [:]
        guard values.count <= 64, values.allSatisfy({ $0.key.first == "s" && $0.key.utf8.count <= 2049 && $0.value != 0 })
        else { throw Stop("文字属性の数または形式が不正です") }
        return style
    }

    private func editTextStyle(_ selector:String,_ id:Int,_ arg:Int) throws {
        let single = selector == "addAttribute:value:range:"
        let first = cpu.x[single ? 4 : 3], count = cpu.x[single ? 5 : 4], value = cpu.x[3]
        guard let text = stringValues[id] else { throw Stop("属性付き文字列がありません") }
        let length = text.utf16.count
        guard first >= 0, first <= length, count >= 0, count <= length-first else { throw Stop("文字属性の範囲外") }
        let remove = selector == "removeAttribute:range:", replace = selector == "setAttributes:range:"
        guard (!single || value != 0) && (arg != 0 || replace) else { throw Stop("文字属性が空です") }
        let key = try single || remove ? textAttributeKey(arg) : nil
        let style = try key == nil ? textStyle(arg) : 0
        guard count != 0 else { return }
        let end = first + count, old = textRuns(id)
        var next = [TextRun](), changed = [Int:Int]()
        func add(_ start:Int,_ style:Int) {
            if let last = next.last, (collection.dictionaries[last.style] ?? [:]) == (collection.dictionaries[style] ?? [:]) { return }
            next.append((start,style))
        }
        func update(_ prior:Int) throws -> Int {
            if replace { return style }
            if let saved = changed[prior] { return saved }
            let original = collection.dictionaries[prior] ?? [:]
            var values = original, keys = originalKeys[prior] ?? [:]
            if let key {
                values[key] = remove ? nil : value
                keys[key] = remove ? nil : arg
            } else {
                for (name,ref) in collection.dictionaries[style] ?? [:] {
                    values[name] = ref
                    keys[name] = originalKeys[style]?[name]
                }
            }
            if values == original { return prior }
            if values.isEmpty { return 0 }
            guard values.count <= 64, collection.entries + values.count <= cpu.objectLimit*8 else {
                throw Stop("文字属性の数の上限")
            }
            let result = try make("NSDictionary")
            collection.entries += values.count
            collection.dictionaries[result] = values
            originalKeys[result] = keys
            changed[prior] = result
            return result
        }
        for (i,run) in old.enumerated() {
            let limit = i+1 < old.count ? old[i+1].start : length
            if limit <= first || run.start >= end { add(run.start,run.style); continue }
            if run.start < first { add(run.start,run.style) }
            add(max(first,run.start),try update(run.style))
            if limit > end { add(end,run.style) }
        }
        guard next.count <= 256, collection.entries + next.count*2 <= cpu.objectLimit*8 else {
            throw Stop("文字属性の区間数上限")
        }
        if next.elementsEqual(old,by:{ $0.start == $1.start && $0.style == $1.style }) { return }
        var table:Int?
        if next.count > 1 {
            let ref = try make("GuestTextRuns")
            collection.arrays[ref] = next.flatMap { [$0.start,$0.style] }
            collection.entries += next.count*2
            table = ref
        }
        attributes[id]?["attributeRuns"] = table
        attributes[id]?["textAttributes"] = next[0].style
    }

    private func readTextStyle(_ id:Int,_ index:Int,_ range:Int,key:String?) throws -> Int {
        let length = stringValues[id]?.utf16.count ?? 0
        guard (0..<length).contains(index) else { throw Stop("文字属性の範囲外") }
        let runs = textRuns(id)
        guard let i = runs.lastIndex(where:{ $0.start <= index }) else { throw Stop("文字属性がありません") }
        func value(_ j:Int) -> Int {
            guard let key else { return runs[j].style }
            return collection.dictionaries[runs[j].style]?[key] ?? 0
        }
        let result = value(i)
        if range != 0 {
            var start = i, end = i+1
            while start > 0 && value(start-1) == result { start -= 1 }
            while end < runs.count && value(end) == result { end += 1 }
            let limit = end < runs.count ? runs[end].start : length
            try cpu.write(range,runs[start].start,8)
            try cpu.write(range &+ 8,limit-runs[start].start,8)
        }
        if key != nil || result != 0 { return result }
        if let empty = attributes[id]?["emptyStyle"] { return empty }
        let empty = try make("NSDictionary")
        collection.dictionaries[empty] = [:]
        attributes[id]?["emptyStyle"] = empty
        return empty
    }

    func attributedText(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UILabel" {
            switch selector {
            case "setText:":
                attributes[object]?["attributedText"] = nil
                return false
            case "attributedText":
                cpu.x[0] = attributes[object]?["attributedText"] ?? 0
            case "setAttributedText:":
                let ref = try arg == 0 ? 0 : copyAttributed(arg)
                // GuestLabel has one style. Apply only attributes shared by
                // the whole string and preserve all runs on the original copy.
                let runs = textRuns(ref)
                func shared(_ key:String) -> Int? {
                    guard let first = collection.dictionaries[runs[0].style]?[key],
                          runs.allSatisfy({ collection.dictionaries[$0.style]?[key] == first }) else { return nil }
                    return first
                }
                if let font = shared("sNSFont") { _ = try foundation("setFont:",object,kind,font) }
                if let color = shared("sNSColor") { _ = try foundation("setTextColor:",object,kind,color) }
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
            let value = try text(arg)
            guard value.utf8.count <= 65536 else { throw Stop("属性付き文字列のサイズ上限") }
            let style = try textStyle(selector == "initWithString:" ? 0 : cpu.x[3])
            let plain = try make("NSString")
            stringValues[plain] = value
            stringValues[object] = value
            attributes[object,default:[:]]["plainString"] = plain
            attributes[object]?["textAttributes"] = style
            attributes[object]?["attributeRuns"] = nil
            cpu.x[0] = object
        case "initWithAttributedString:": cpu.x[0] = try copyAttributed(arg,into:object)
        case "copy","copyWithZone:": cpu.x[0] = try copyAttributed(object)
        case "mutableCopy","mutableCopyWithZone:": cpu.x[0] = try copyAttributed(object,mutable:true)
        case "string": cpu.x[0] = attributes[object]?["plainString"] ?? 0
        case "length": cpu.x[0] = stringValues[object]?.utf16.count ?? 0
        case "attributesAtIndex:effectiveRange:":
            cpu.x[0] = try readTextStyle(object,arg,cpu.x[3],key:nil)
        case "attribute:atIndex:effectiveRange:":
            cpu.x[0] = try readTextStyle(object,cpu.x[3],cpu.x[4],key:textAttributeKey(arg))
        case "addAttribute:value:range:", "addAttributes:range:", "setAttributes:range:", "removeAttribute:range:":
            guard kind == "NSMutableAttributedString" else { throw Stop("変更できない属性付き文字列") }
            try editTextStyle(selector,object,arg)
            cpu.x[0] = 0
        default: return false
        }
        return true
    }
}
