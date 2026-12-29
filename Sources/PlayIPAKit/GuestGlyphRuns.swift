import Foundation

struct GuestGlyphSpan {
    let start:Int, length:Int, status:Int
    let indices:[Int]
    let positions:[Double]
    let advances:[Double]
    let glyphs:[UInt16]
}

extension UIKitGuest {
    private func lineGlyphRuns(_ line:Int) throws -> Int {
        guard type(line) == "CTLine", let params = attributes[line],
              let text = params["text"], let value = stringValues[text],
              let start = params["start"], let count = params["length"] else { throw Stop("文字行が不正です") }
        if let array = params["glyphRuns"] { return array }
        let styles = guestTextRuns(text)
        #if canImport(CoreText)
        let spans = try count == 0 ? [] : appleGlyphSpans(text,start,count)
        #else
        // Portable layout has no font-specific glyph identifiers. A cluster
        // contributes one advance. Never hand its Unicode value to a glyph API.
        var spans = [GuestGlyphSpan](), x = 0.0
        for (i,style) in styles.enumerated() {
            let lower = max(style.start,start)
            let upper = min(i+1 < styles.count ? styles[i+1].start : start+count,start+count)
            if lower >= upper { continue }
            let font = collection.dictionaries[style.style]?["sNSFont"] ?? 0
            let size = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[font]?["size"] ?? Int(17.0.bitPattern)))
            let weight = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[font]?["weight"] ?? 0))
            var offsets = [Int](), points = [Double](), deltas = [Double](), cursor = lower
            for c in (value as NSString).substring(with:NSRange(location:lower,length:upper-lower)) {
                let dx = c.isNewline ? 0 : size * (c.isWhitespace ? 0.33 : (c.isASCII ? (weight >= 0.35 ? 0.6 : 0.55) : 1))
                offsets.append(cursor)
                points += [x,0]
                deltas += [dx,0]
                cursor += c.utf16.count
                x += dx
            }
            spans.append(GuestGlyphSpan(start:lower,length:upper-lower,status:0,indices:offsets,positions:points,advances:deltas,glyphs:[]))
        }
        #endif
        var refs = [Int](), total = 0
        for (ordinal,span) in spans.enumerated() {
            let n = span.indices.count
            guard n <= 65536-total, span.positions.count == 2*n, span.advances.count == 2*n,
                  span.glyphs.isEmpty || span.glyphs.count == n, span.start >= start, span.start <= start+count,
                  span.length >= 0, span.length <= start+count-span.start,
                  collection.entries+6*n+1 <= cpu.objectLimit*8 else { throw Stop("グリフの数または範囲が不正です") }
            let run = try make("CTRun")
            var style = styles.last(where: { $0.start <= span.start })?.style ?? 0
            if style == 0 {
                style = try make("NSDictionary")
                collection.dictionaries[style] = [:]
            }
            var fields = ["start":span.start,"length":span.length,"status":span.status,"count":n,"style":style,"line":line,"ordinal":ordinal]
            for name in ["ascent","descent","leading"] { fields[name] = params[name] }
            attributes[run] = fields
            var record = span.indices
            record.append(contentsOf:span.positions.map { Int(truncatingIfNeeded:$0.bitPattern) })
            record.append(contentsOf:span.advances.map { Int(truncatingIfNeeded:$0.bitPattern) })
            record.append(contentsOf:span.glyphs.map(Int.init))
            collection.arrays[run] = record
            collection.entries += record.count+1
            refs.append(run)
            total += n
        }
        let array = try make("NSArray")
        collection.arrays[array] = refs
        attributes[line]?["glyphRuns"] = array
        attributes[line]?["glyphCount"] = total
        return array
    }

    func glyphCall(_ symbol:String) throws -> Bool {
        let id = cpu.x[0], first = cpu.x[1], count = cpu.x[2], pointer = cpu.x[3]
        if symbol == "_CTLineGetGlyphRuns" || symbol == "_CTLineGetGlyphCount" {
            let array = try lineGlyphRuns(id)
            cpu.x[0] = symbol == "_CTLineGetGlyphRuns" ? array : (attributes[id]?["glyphCount"] ?? 0)
            return true
        }
        guard symbol.hasPrefix("_CTRunGet") || symbol == "_CTRunDraw", type(id) == "CTRun", let fields = attributes[id],
              let n = fields["count"], let data = collection.arrays[id] else { return false }
        func interval() throws -> Range<Int> {
            guard first >= 0, first <= n, count >= 0, count <= n-first else { throw Stop("グリフの範囲外") }
            return first..<(count == 0 ? n : first+count)
        }
        switch symbol {
        case "_CTRunGetTextMatrix":
            // Guest lines currently use horizontal fonts without an
            // individual font transform. This six-double result is indirect.
            let destination = cpu.x[8]
            guard destination != 0 else { throw Stop("文字変換の出力先がありません") }
            for (i,v) in [1.0,0,0,1,0,0].enumerated() {
                try cpu.write(destination &+ i*8,Int(truncatingIfNeeded:v.bitPattern),8)
            }
        case "_CTRunDraw":
            // x1 is the context here. CFRange is in x2 and x3 and uses
            // glyph indices, not UTF-16 positions.
            guard count >= 0, count <= n, pointer >= 0, pointer <= n-count,
                  let line = fields["line"], let ordinal = fields["ordinal"],
                  let start = fields["start"], let length = fields["length"],
                  let style = fields["style"], data.count >= 5*n else { throw Stop("グリフの範囲外") }
            let end = pointer == 0 ? n : count+pointer
            if count == end { return true }
            var draw = GuestRunDraw(ordinal:ordinal,glyphs:count..<end,style:style,first:start,length:length)
            #if !canImport(CoreText)
            // The portable typesetter records one glyph per cluster.
            draw.first = data[count]
            let limit = end == n ? start+length : data[end]
            guard draw.first >= start, draw.first <= limit, limit <= start+length else { throw Stop("文字範囲が不正です") }
            draw.length = limit-draw.first
            draw.x = Double(bitPattern:UInt64(truncatingIfNeeded:data[n+2*count]))
            draw.y = Double(bitPattern:UInt64(truncatingIfNeeded:data[n+2*count+1]))
            #endif
            try drawGuestText(line,first,frame:false,run:draw)
        case "_CTRunGetAttributes": cpu.x[0] = fields["style"] ?? 0
        case "_CTRunGetStatus": cpu.x[0] = fields["status"] ?? 0
        case "_CTRunGetGlyphCount": cpu.x[0] = n
        case "_CTRunGetStringRange":
            cpu.x[0] = fields["start"] ?? 0
            cpu.x[1] = fields["length"] ?? 0
        case "_CTRunGetTypographicBounds":
            var width = 0.0
            for i in try interval() { width += Double(bitPattern:UInt64(truncatingIfNeeded:data[3*n+2*i])) }
            for (i,key) in ["ascent","descent","leading"].enumerated() where cpu.x[3+i] != 0 {
                try cpu.write(cpu.x[3+i],fields[key] ?? 0,8)
            }
            cpu.fp[0] = Int(truncatingIfNeeded:width.bitPattern)
            cpu.fpHigh[0] = 0
        case "_CTRunGetStringIndicesPtr","_CTRunGetPositionsPtr","_CTRunGetAdvancesPtr","_CTRunGetGlyphsPtr":
            // No direct guest mapping for host-owned storage. The copying
            // variants below are available to callers needing the data.
            cpu.x[0] = 0
        case "_CTRunGetStringIndices","_CTRunGetPositions","_CTRunGetAdvances","_CTRunGetGlyphs":
            let range = try interval()
            let base:Int, components:Int, size:Int
            switch symbol {
            case "_CTRunGetStringIndices": (base,components,size) = (0,1,8)
            case "_CTRunGetPositions": (base,components,size) = (n,2,8)
            case "_CTRunGetAdvances": (base,components,size) = (3*n,2,8)
            default:
                guard data.count == 6*n else { throw Stop("この環境では実フォントのグリフを取得できません") }
                (base,components,size) = (5*n,1,2)
            }
            let cost = range.count*components*size
            guard (cost == 0 || pointer > 0), pointer <= Int.max-cost, cost <= cpu.remainingTransfer else { throw Stop("グリフの転送範囲外") }
            cpu.remainingTransfer -= cost
            for i in 0..<(range.count*components) {
                try cpu.write(pointer+i*size,data[base+first*components+i],size)
            }
        default: return false
        }
        return true
    }
}
