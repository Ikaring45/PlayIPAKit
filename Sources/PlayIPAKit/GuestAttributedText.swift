import Foundation

extension UIKitGuest {
    private typealias TextRun = (start:Int,style:Int)

    // All offsets are UTF-16 units. Run tables and their style dictionaries
    // are immutable snapshots, so a mutable copy only pays for later edits.
    func guestTextRuns(_ id:Int) -> [(start:Int,style:Int)] { textRuns(id) }

    private func textRuns(_ id:Int) -> [TextRun] {
        guard let table = attributes[id]?["attributeRuns"], let pairs = collection.arrays[table] else {
            return [(0,attributes[id]?["textAttributes"] ?? 0)]
        }
        return stride(from:0,to:pairs.count,by:2).map { (pairs[$0],pairs[$0+1]) }
    }

    // Two equal strings may have been edited in a different order, leaving
    // different run boundaries. Compare each interval covered by either side.
    func equalAttributed(_ lhs:Int,_ rhs:Int,_ same:(Int,Int) throws -> Bool) rethrows -> Bool {
        guard let text = stringValues[lhs], let other = stringValues[rhs],
              text.utf16.elementsEqual(other.utf16) else { return false }
        if text.isEmpty { return true }
        let a = textRuns(lhs), b = textRuns(rhs)
        var i = 0, j = 0
        while true {
            let left = a[i].style, right = b[j].style
            if left != right {
                if left == 0 || right == 0 {
                    if !(collection.dictionaries[left == 0 ? right : left] ?? [:]).isEmpty { return false }
                } else if try !same(left,right) { return false }
            }
            let nextA = i+1 < a.count ? a[i+1].start : Int.max
            let nextB = j+1 < b.count ? b[j+1].start : Int.max
            if min(nextA,nextB) == Int.max { return true }
            if nextA <= nextB { i += 1 }
            if nextB <= nextA { j += 1 }
        }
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
        if let lower = attributes[id]?["enumeratingText"], let upper = attributes[id]?["enumeratingLimit"],
           first < lower || first+count > upper {
            throw Stop("列挙中の属性変更は現在の区間内に限られます")
        }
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

    private func readTextStyle(_ id:Int,_ index:Int,_ range:Int,key:String?,within bounds:(Int,Int)? = nil) throws -> Int {
        let length = stringValues[id]?.utf16.count ?? 0
        let (first,count) = bounds ?? (0,length)
        guard first >= 0, first <= length, count > 0, count <= length-first,
              index >= first, index-first < count else { throw Stop("文字属性の範囲外") }
        let runs = textRuns(id)
        guard let i = runs.lastIndex(where:{ $0.start <= index }) else { throw Stop("文字属性がありません") }
        func value(_ j:Int) -> Int {
            guard let key else { return runs[j].style }
            return collection.dictionaries[runs[j].style]?[key] ?? 0
        }
        let result = value(i)
        if range != 0 {
            var start = i, end = i+1
            func matches(_ other:Int) -> Bool {
                if result == other { return true }
                if key == nil { return (collection.dictionaries[result] ?? [:]) == (collection.dictionaries[other] ?? [:]) }
                return false
            }
            while start > 0 && matches(value(start-1)) { start -= 1 }
            while end < runs.count && matches(value(end)) { end += 1 }
            let location = max(first,runs[start].start)
            let limit = min(first+count,end < runs.count ? runs[end].start : length)
            try cpu.write(range,location,8)
            try cpu.write(range &+ 8,limit-location,8)
        }
        return try textStyleResult(id,result,key:key)
    }

    private func textStyleResult(_ id:Int,_ result:Int,key:String?) throws -> Int {
        if key != nil || result != 0 { return result }
        if let empty = attributes[id]?["emptyStyle"] { return empty }
        let empty = try make("NSDictionary")
        collection.dictionaries[empty] = [:]
        attributes[id]?["emptyStyle"] = empty
        return empty
    }

    private func enumerateTextStyles(_ id:Int,_ first:Int,_ count:Int,_ options:Int,_ block:Int,key:String?) throws {
        let reverse = 2, longestNotRequired = 1 << 20
        guard let length = stringValues[id]?.utf16.count, first >= 0, first <= length,
              count >= 0, count <= length-first, options & ~(reverse | longestNotRequired) == 0,
              block != 0 else { throw Stop("文字属性の列挙範囲または指定が不正です") }
        guard count != 0 else { return }
        let entry = try cpu.read(block &+ 16,8)
        guard entry != 0 else { throw Stop("文字属性の列挙ブロックが不正です") }
        let end = first + count, runs = textRuns(id)
        var spans = [(start:Int,end:Int,value:Int)]()
        for (i,run) in runs.enumerated() {
            let start = max(run.start,first)
            let limit = min(i+1 < runs.count ? runs[i+1].start : length,end)
            guard start < limit else { continue }
            let value = key.map { collection.dictionaries[run.style]?[$0] ?? 0 } ?? run.style
            // A change in a different attribute need not split this key's range.
            if options & longestNotRequired == 0, spans.last?.value == value {
                spans[spans.count-1].end = limit
            } else {
                spans.append((start,limit,value))
            }
        }
        let stop = try cpu.reserve(1)
        try cpu.write(stop,0,1)
        // The guest may restyle the current span without changing string
        // length. Later callbacks use the original immutable run snapshot.
        let prior = attributes[id]?["enumeratingText"], limit = attributes[id]?["enumeratingLimit"]
        defer {
            attributes[id]?["enumeratingText"] = prior
            attributes[id]?["enumeratingLimit"] = limit
        }
        for i in spans.indices {
            let span = spans[options & reverse == 0 ? i : spans.count-1-i]
            attributes[id,default:[:]]["enumeratingText"] = max(prior ?? 0,span.start)
            attributes[id]?["enumeratingLimit"] = min(limit ?? length,span.end)
            let value = try textStyleResult(id,span.value,key:key)
            try runBlockHelper(entry,block,value,span.start,span.end-span.start,stop)
            if try cpu.read(stop,1) != 0 { break }
        }
    }

    private func applyAttributedLabel(_ object:Int,_ ref:Int) throws {
        // GuestLabel has one style. Apply only attributes shared by
        // the whole string and preserve all runs on the original copy.
        let runs = textRuns(ref)
        func shared(_ key:String) -> Int? {
            guard let style = runs.first?.style, let first = collection.dictionaries[style]?[key],
                  runs.allSatisfy({ collection.dictionaries[$0.style]?[key] == first }) else { return nil }
            return first
        }
        if let font = shared("sNSFont") { _ = try foundation("setFont:",object,"UILabel",font) }
        if let color = shared("sNSColor") { _ = try foundation("setTextColor:",object,"UILabel",color) }
        attributes[object,default:[:]]["attributedText"] = ref
        attributes[object,default:[:]]["text"] = attributes[ref]?["plainString"] ?? 0
        labels[object,default:GuestLabel()].text = stringValues[ref] ?? ""
    }

    func refreshAttributedButtonTitle(_ object:Int) throws {
        let fields = attributes[object] ?? [:]
        let state = fields["controlState"] ?? 0
        let ref = fields["attributedTitle.\(state)"] ?? fields["attributedTitle.0"] ?? 0
        guard ref != (fields["displayedTitle"] ?? 0) else { return }
        if fields["plainTitle"] == nil {
            attributes[object,default:[:]]["plainTitle"] = try modelText(labels[object]?.text ?? "")
        }
        attributes[object]?["displayedTitle"] = ref
        labels[object,default:GuestLabel()].button = object
        labels[object]?.alignment = buttonTextAlignment(object)
        if ref == 0 {
            attributes[object]?["attributedText"] = nil
            attributes[object]?["text"] = fields["plainTitle"]
            labels[object]?.text = stringValues[fields["plainTitle"] ?? 0] ?? ""
        } else {
            try applyAttributedLabel(object,ref)
        }
        requestViewLayout(object)
    }

    func attributedText(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UIButton" {
            switch selector {
            case "setAttributedTitle:forState:":
                let state = cpu.x[3]
                guard state & ~15 == 0 else { throw Stop("ボタンの状態が不正です") }
                let title = try arg == 0 ? nil : copyAttributed(arg)
                attributes[object,default:[:]]["attributedTitle.\(state)"] = title
                attributes[object]?["hasTitleStates"] = 1
                try refreshAttributedButtonTitle(object)
            case "attributedTitleForState:","currentAttributedTitle":
                let state = selector == "currentAttributedTitle" ? (attributes[object]?["controlState"] ?? 0) : arg
                cpu.x[0] = attributes[object]?["attributedTitle.\(state)"] ?? attributes[object]?["attributedTitle.0"] ?? 0
            default: return false
            }
            return true
        }
        if kind == "UILabel" {
            switch selector {
            case "setText:":
                attributes[object]?["attributedText"] = nil
                return false
            case "attributedText":
                cpu.x[0] = attributes[object]?["attributedText"] ?? 0
            case "setAttributedText:":
                let ref = try arg == 0 ? 0 : copyAttributed(arg)
                try applyAttributedLabel(object,ref)
            default: return false
            }
            return true
        }
        guard kind == "NSAttributedString" || kind == "NSMutableAttributedString" else { return false }
        if attributes[object]?["enumeratingText"] != nil,
           !["addAttribute:value:range:","addAttributes:range:","removeAttribute:range:","setAttributes:range:"].contains(selector),
           ["init","add","remove","set","replace","append","insert","delete","mutableString"].contains(where:{ selector.hasPrefix($0) }) {
            throw Stop("列挙中の属性付き文字列の変更には未対応です")
        }
        switch selector {
        case "beginEditing","endEditing":
            guard kind == "NSMutableAttributedString" else { throw Stop("変更できない属性付き文字列") }
            // Attributes remain readable inside a batch. This bridge stores
            // runs eagerly, so there is no deferred text storage to flush.
            let depth = attributes[object]?["textEditingDepth"] ?? 0
            if selector == "beginEditing" {
                guard depth < 128 else { throw Stop("属性付き文字列の編集の深さ上限") }
                attributes[object,default:[:]]["textEditingDepth"] = depth+1
            } else {
                guard depth > 0 else { throw Stop("属性付き文字列の編集が開始されていません") }
                attributes[object]?["textEditingDepth"] = depth == 1 ? nil : depth-1
            }
            cpu.x[0] = 0
        case "enumerateAttribute:inRange:options:usingBlock:":
            try enumerateTextStyles(object,cpu.x[3],cpu.x[4],cpu.x[5],cpu.x[6],key:textAttributeKey(arg))
            cpu.x[0] = 0
        case "enumerateAttributesInRange:options:usingBlock:":
            try enumerateTextStyles(object,arg,cpu.x[3],cpu.x[4],cpu.x[5],key:nil)
            cpu.x[0] = 0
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
        case "attributesAtIndex:longestEffectiveRange:inRange:":
            cpu.x[0] = try readTextStyle(object,arg,cpu.x[3],key:nil,within:(cpu.x[4],cpu.x[5]))
        case "attribute:atIndex:longestEffectiveRange:inRange:":
            cpu.x[0] = try readTextStyle(object,cpu.x[3],cpu.x[4],key:textAttributeKey(arg),within:(cpu.x[5],cpu.x[6]))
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
