import Foundation

struct GuestTypesetLine {
    let start:Int, length:Int
    let width:Double, ascent:Double, descent:Double, leading:Double
    var originX:Double? = nil, originY:Double? = nil
    var trailingWidth = 0.0
    var height:Double { ascent+descent+leading }
}

extension UIKitGuest {
    private func typesetLines(_ id:Int,_ start:Int,_ count:Int,_ width:Double,_ height:Double) throws -> [GuestTypesetLine] {
        guard let value = stringValues[id], width.isFinite, height.isFinite, width >= 0, height >= 0,
              count >= 0, count <= 65536 else { throw Stop("文字組みの制約が不正です") }
        if width == 0 || height == 0 || count == 0 { return [] }
        let w = min(width,5_000_000), h = min(height,5_000_000)
        #if canImport(CoreText)
        return try appleTextLines(id,start,count,w,h)
        #else
        // Match the portable UILabel estimates, keeping offsets in UTF-16
        // while breaking only at grapheme boundaries.
        let text = (value as NSString).substring(with:NSRange(location:start,length:count))
        let runs = guestTextRuns(id)
        var result = [GuestTypesetLine](), offset = start, first = start, index = 0
        var advance = 0.0, points = 0.0, used = 0.0
        var trailing = 0.0
        var cursor = text.startIndex
        var split:(cursor:String.Index, offset:Int, index:Int, advance:Double, points:Double, trailing:Double)?
        var alignment = 4, breakMode = 0
        func emit() throws -> Bool {
            let box = ceil(points*1.28)
            // Leading separates baselines. A final line still fits when its
            // ascent and descent fit but there is no room for extra leading.
            guard used+points*1.2 <= h else { return false }
            guard result.count < 256 else { throw Stop("文字組みの行数上限") }
            result.append(GuestTypesetLine(start:first,length:offset-first,width:advance,
                                           ascent:points*0.96,descent:points*0.24,leading:box-points*1.2))
            result[result.count-1].trailingWidth = trailing
            if alignment == 1 || alignment == 2 {
                let remaining = max(0,w-(advance-trailing))
                result[result.count-1].originX = alignment == 1 ? remaining/2 : remaining
            }
            split = nil
            trailing = 0
            used += box
            first = offset
            points = 0
            advance = 0
            return true
        }
        while cursor < text.endIndex {
            let c = text[cursor]
            while index+1 < runs.count && runs[index+1].start <= offset { index += 1 }
            if offset == first {
                let style = collection.dictionaries[runs[index].style]?["sNSParagraphStyle"] ?? 0
                alignment = attributes[style]?["alignment"] ?? 4
                breakMode = attributes[style]?["lineBreakMode"] ?? 0
            }
            let font = collection.dictionaries[runs[index].style]?["sNSFont"] ?? 0
            let size = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[font]?["size"] ?? Int(17.0.bitPattern)))
            let weight = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[font]?["weight"] ?? 0))
            guard size > 0, size <= 4096 else { throw Stop("文字組みのフォントサイズが不正です") }
            let unit = c.isWhitespace ? 0.33 : (c.isASCII ? (weight >= 0.35 ? 0.6 : 0.55) : 1.0)
            let dx = c.isNewline ? 0.0 : unit * size
            if advance > 0 && advance+dx > w {
                // Resume after the last breakable space so a word that fits
                // a fresh line stays intact. Oversized words still advance by
                // at least one grapheme per line.
                if breakMode != 1, !c.isWhitespace, let word = split {
                    (cursor,offset,index,advance,points,trailing) = word
                }
                if try !emit() { return result }
                continue
            }
            cursor = text.index(after:cursor)
            trailing = c.isWhitespace ? trailing+dx : 0
            advance += dx
            points = max(points,size)
            offset += c.utf16.count
            if c.isNewline {
                if try !emit() { return result }
            } else if c == " " || c == "\t" {
                split = (cursor,offset,index,advance,points,trailing)
            }
        }
        if offset > first { _ = try emit() }
        return result
        #endif
    }

    func textFrameRect(_ path:Int) throws -> CGRect {
        guard let p = paths.elements[path], p.count == 5,
              case .move(let a) = p[0], case .line(let b) = p[1],
              case .line(let c) = p[2], case .line(let d) = p[3], p[4] == .close,
              (a.y == b.y && b.x == c.x && c.y == d.y && d.x == a.x) ||
              (a.x == b.x && b.y == c.y && c.x == d.x && d.y == a.y) else {
            throw Stop("文字フレームには矩形のパスが必要です")
        }
        return CGRect(x:min(a.x,c.x),y:min(a.y,c.y),width:abs(c.x-a.x),height:abs(c.y-a.y))
    }

    private func storeTypesetLine(_ line:GuestTypesetLine,_ text:Int,_ origin:Double) throws -> Int {
        let x = line.originX ?? 0, y = line.originY ?? origin
        guard x.isFinite, y.isFinite else { throw Stop("文字行の原点が不正です") }
        let ref = try make("CTLine")
        attributes[ref] = ["text":text,"start":line.start,"length":line.length,
                           "trailing":Int(truncatingIfNeeded:line.trailingWidth.bitPattern),
                           "width":Int(truncatingIfNeeded:line.width.bitPattern),"ascent":Int(truncatingIfNeeded:line.ascent.bitPattern),
                           "descent":Int(truncatingIfNeeded:line.descent.bitPattern),"leading":Int(truncatingIfNeeded:line.leading.bitPattern),
                           "originX":Int(truncatingIfNeeded:x.bitPattern),"originY":Int(truncatingIfNeeded:y.bitPattern)]
        return ref
    }

    func coreTextCall(_ symbol:String) throws -> Bool {
        if symbol.hasPrefix("_CTRun") || symbol.hasPrefix("_CTLineGetGlyph"), try glyphCall(symbol) { return true }
        let id = cpu.x[0], arg = cpu.x[1], second = cpu.x[2], third = cpu.x[3], fourth = cpu.x[4]
        func integer(_ key:String) throws -> Int {
            guard let result = attributes[id]?[key] else { throw Stop("文字組みの属性がありません") }
            return result
        }
        func scalar(_ key:String) throws -> Double {
            Double(bitPattern:UInt64(truncatingIfNeeded:try integer(key)))
        }
        func output(_ numbers:Double...) {
            for (i,v) in numbers.enumerated() {
                cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern)
                cpu.fpHigh[i] = 0
            }
        }
        func span(_ size:Int) throws -> Int {
            guard arg >= 0, arg <= size, second >= 0, second <= size-arg else { throw Stop("文字組みの範囲外") }
            return second == 0 ? size-arg : second
        }
        func snapshot() throws -> Int {
            guard try attributedText("copy",id,type(id),0), stringValues[cpu.x[0]] != nil else {
                throw Stop("属性付き文字列が必要です")
            }
            return cpu.x[0]
        }
        switch symbol {
        case "_CTLineDraw","_CTFrameDraw":
            try drawGuestText(id,arg,frame:symbol == "_CTFrameDraw")
        case "_CTTypesetterCreateWithAttributedString","_CTTypesetterCreateWithAttributedStringAndOptions":
            guard !symbol.hasSuffix("AndOptions") || arg == 0 || collection.dictionaries[arg]?.isEmpty == true else {
                throw Stop("未対応の文字組みオプション")
            }
            let text = try snapshot(), setter = try make("CTTypesetter")
            attributes[setter] = ["text":text]
            cpu.x[0] = setter
        case "_CTFramesetterGetTypesetter":
            guard type(id) == "CTFramesetter" else { throw Stop("文字フレームの作成元が不正です") }
            if let old = attributes[id]?["typesetter"] { cpu.x[0] = old }
            else {
                let text = try integer("text"), setter = try make("CTTypesetter")
                attributes[setter] = ["text":text]
                attributes[id]?["typesetter"] = setter
                cpu.x[0] = setter
            }
        case "_CTLineCreateWithAttributedString","_CTTypesetterCreateLine":
            let direct = symbol == "_CTLineCreateWithAttributedString"
            guard direct || type(id) == "CTTypesetter" else { throw Stop("文字組みの作成元が不正です") }
            let text = try direct ? snapshot() : integer("text")
            let size = stringValues[text]?.utf16.count ?? 0
            let start = direct ? 0 : arg, count = try direct ? size : span(size)
            let line:GuestTypesetLine
            if count == 0 {
                line = GuestTypesetLine(start:start,length:0,width:0,ascent:0,descent:0,leading:0)
            } else {
                #if canImport(CoreText)
                line = try appleSingleLine(text,start,count)
                #else
                let items = try typesetLines(text,start,count,5_000_000,5_000_000)
                guard let first = items.first, items.count == 1 else { throw Stop("文字行が複数行に分割されました") }
                line = first
                #endif
            }
            cpu.x[0] = try storeTypesetLine(line,text,0)
        case "_CTFramesetterCreateWithAttributedString":
            let text = try snapshot(), setter = try make("CTFramesetter")
            attributes[setter] = ["text":text]
            cpu.x[0] = setter
        case "_CTFramesetterSuggestFrameSizeWithConstraints","_CTFramesetterCreateFrame":
            let suggesting = symbol.hasSuffix("Constraints")
            guard type(id) == "CTFramesetter", let text = attributes[id]?["text"], let value = stringValues[text] else {
                throw Stop("文字フレームの作成元が不正です")
            }
            let options = suggesting ? third : fourth
            if options != 0 {
                guard let dict = collection.dictionaries[options], dict.isEmpty else { throw Stop("未対応の文字フレーム属性") }
            }
            let width:Double, height:Double
            if suggesting {
                width = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                height = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1]))
            } else {
                let bounds = try textFrameRect(third)
                width = Double(bounds.width)
                height = Double(bounds.height)
            }
            let count = try span(value.utf16.count)
            let lines = try typesetLines(text,arg,count,width,height)
            var used = 0.0, extent = 0.0, visible = 0
            for line in lines {
                guard line.start == arg+visible, line.length > 0, line.length <= count-visible,
                      line.width.isFinite, line.height.isFinite, line.height >= 0 else { throw Stop("文字組みの結果が不正です") }
                visible += line.length
                used += line.height
                extent = max(extent,line.width)
            }
            if suggesting {
                if fourth != 0 {
                    try cpu.write(fourth,arg,8)
                    try cpu.write(fourth &+ 8,visible,8)
                }
                output(min(width,extent),min(height,used))
                return true
            }
            guard collection.entries + lines.count <= cpu.objectLimit*8 else { throw Stop("文字行の上限") }
            let ref = try make("CTFrame"), array = try make("NSArray"), path = try immutablePath(third)
            var y = height, refs = [Int]()
            for line in lines {
                refs.append(try storeTypesetLine(line,text,y-line.ascent))
                y -= line.height
            }
            collection.entries += refs.count
            collection.arrays[array] = refs
            attributes[ref] = ["text":text,"lines":array,"path":path,"start":arg,"length":count,"visible":visible]
            cpu.x[0] = ref
        case "_CTFrameGetLines","_CTFrameGetPath","_CTFrameGetStringRange","_CTFrameGetVisibleStringRange","_CTFrameGetLineOrigins":
            guard type(id) == "CTFrame" else { throw Stop("文字フレームが必要です") }
            switch symbol {
            case "_CTFrameGetLines": cpu.x[0] = try integer("lines")
            case "_CTFrameGetPath": cpu.x[0] = try integer("path")
            case "_CTFrameGetLineOrigins":
                let lines = collection.arrays[try integer("lines")] ?? []
                let count = try span(lines.count)
                guard count == 0 || (third > 0 && third <= Int.max-16*count) else { throw Stop("行の原点の出力先が不正です") }
                for i in 0..<count {
                    let line = lines[arg+i]
                    try cpu.write(third+16*i,attributes[line]?["originX"] ?? 0,8)
                    try cpu.write(third+16*i+8,attributes[line]?["originY"] ?? 0,8)
                }
            default:
                cpu.x[0] = try integer("start")
                cpu.x[1] = try integer(symbol == "_CTFrameGetStringRange" ? "length" : "visible")
            }
        case "_CTLineGetTrailingWhitespaceWidth","_CTLineGetPenOffsetForFlush":
            guard type(id) == "CTLine" else { throw Stop("文字行が必要です") }
            if symbol == "_CTLineGetTrailingWhitespaceWidth" {
                output(try scalar("trailing"))
            } else {
                let fraction = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                let width = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1]))
                guard fraction.isFinite, width.isFinite, width >= 0 else { throw Stop("行揃えの指定が不正です") }
                output(try (width-scalar("width")+scalar("trailing"))*min(1,max(0,fraction)))
            }
        case "_CTLineGetTypographicBounds","_CTLineGetStringRange","_CTLineGetBoundsWithOptions":
            guard type(id) == "CTLine" else { throw Stop("文字行が必要です") }
            if symbol == "_CTLineGetStringRange" {
                cpu.x[0] = try integer("start")
                cpu.x[1] = try integer("length")
            } else if symbol == "_CTLineGetTypographicBounds" {
                for (key,p) in [("ascent",arg),("descent",second),("leading",third)] where p != 0 {
                    try cpu.write(p,integer(key),8)
                }
                output(try scalar("width"))
            } else {
                guard arg & ~1 == 0 else { throw Stop("未対応の文字行境界オプション") }
                let lead = try arg == 0 ? scalar("leading") : 0
                let descent = try scalar("descent")
                output(0,-descent,try scalar("width"),try scalar("ascent")+descent+lead)
            }
        case "_CFArrayGetCount","_CFArrayGetValueAtIndex":
            guard let items = collection.arrays[id] else { throw Stop("CFArray が必要です") }
            if symbol == "_CFArrayGetCount" { cpu.x[0] = items.count }
            else {
                guard items.indices.contains(arg) else { throw Stop("CFArray の範囲外") }
                cpu.x[0] = items[arg]
            }
        default: return false
        }
        return true
    }
}
