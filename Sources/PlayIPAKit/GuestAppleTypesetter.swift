#if canImport(CoreText)
import Foundation
import CoreGraphics
import CoreText

extension UIKitGuest {
    private func appleSystemFont(_ ref:Int) throws -> CTFont {
        // An unstyled run uses the guest's 17-point system font.
        let fields = ref == 0 ? nil : attributes[ref]
        let size = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["size"] ?? Int(17.0.bitPattern)))
        let weight = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["weight"] ?? 0))
        guard ref == 0 || type(ref) == "UIFont", size > 0, size <= 4096, weight.isFinite,
              var font = CTFontCreateUIFontForLanguage(.system,CGFloat(size),nil)
        else { throw Stop("Core Text のシステムフォントを作成できません") }
        if weight != 0 {
            let traits = [kCTFontWeightTrait as String:max(-1,min(1,weight))]
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute as String:traits] as CFDictionary)
            font = CTFontCreateCopyWithAttributes(font,0,nil,descriptor)
        }
        if fields?["italic"] == 1 {
            guard let italic = CTFontCreateCopyWithSymbolicTraits(font,0,nil,.traitItalic,.traitItalic)
            else { throw Stop("Core Text の斜体フォントを作成できません") }
            font = italic
        }
        return font
    }

    private func appleParagraph(_ ref:Int) throws -> CTParagraphStyle {
        let fields = attributes[ref] ?? [:]
        // UIKit and Core Text order the center and right enum cases differently.
        let alignments:[CTTextAlignment] = [.left,.center,.right,.justified,.natural]
        let alignment = fields["alignment"] ?? 4
        guard ["NSParagraphStyle","NSMutableParagraphStyle"].contains(type(ref)),
              alignments.indices.contains(alignment),
              let rawMode = UInt8(exactly:fields["lineBreakMode"] ?? 0),
              var mode = CTLineBreakMode(rawValue:rawMode),
              let rawDirection = Int8(exactly:fields["baseWritingDirection"] ?? -1),
              var direction = CTWritingDirection(rawValue:rawDirection)
        else { throw Stop("Core Text の段落設定が不正です") }
        var align = alignments[alignment]
        let scalars:[(String,CTParagraphStyleSpecifier)] = [
            ("firstLineHeadIndent",.firstLineHeadIndent), ("headIndent",.headIndent),
            ("tailIndent",.tailIndent), ("lineHeightMultiple",.lineHeightMultiple),
            ("minimumLineHeight",.minimumLineHeight), ("maximumLineHeight",.maximumLineHeight),
            ("lineSpacing",.lineSpacingAdjustment), ("paragraphSpacing",.paragraphSpacing),
            ("paragraphSpacingBefore",.paragraphSpacingBefore), ("defaultTabInterval",.defaultTabInterval)
        ]
        let values = try scalars.map { key,_ -> CGFloat in
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:fields[key] ?? 0))
            guard value.isFinite, abs(value) <= 1_048_576 else { throw Stop("Core Text の段落寸法が不正です") }
            return CGFloat(value)
        }
        // CTParagraphStyleCreate copies values, so all backing storage must
        // remain pinned until that call returns.
        return withUnsafePointer(to:&mode) { m in
            withUnsafePointer(to:&align) { a in
                withUnsafePointer(to:&direction) { d in
                    values.withUnsafeBufferPointer { buffer in
                        var settings = [
                            CTParagraphStyleSetting(spec:.lineBreakMode,valueSize:MemoryLayout<CTLineBreakMode>.size,value:m),
                            CTParagraphStyleSetting(spec:.alignment,valueSize:MemoryLayout<CTTextAlignment>.size,value:a),
                            CTParagraphStyleSetting(spec:.baseWritingDirection,valueSize:MemoryLayout<CTWritingDirection>.size,value:d)
                        ]
                        if let base = buffer.baseAddress {
                            for (i,field) in scalars.enumerated() where fields[field.0] != nil {
                                settings.append(CTParagraphStyleSetting(spec:field.1,valueSize:MemoryLayout<CGFloat>.size,
                                                                        value:base.advanced(by:i)))
                            }
                        }
                        return CTParagraphStyleCreate(settings,settings.count)
                    }
                }
            }
        }
    }

    // Rebuild only the supported formatting on a host-owned string. Guest
    // addresses and arbitrary attribute objects never reach Core Text.
    private func appleAttributedText(_ id:Int,_ first:Int,_ count:Int) throws -> NSAttributedString {
        guard let text = stringValues[id], text.utf8.count <= 65536,
              first >= 0, first <= text.utf16.count, count >= 0, count <= text.utf16.count-first
        else { throw Stop("Core Text の文字範囲が不正です") }
        let result = NSMutableAttributedString(string:text)
        if text.isEmpty { return result }
        let runs = guestTextRuns(id)
        guard runs.first?.start == 0, runs.count <= 256 else { throw Stop("Core Text の属性区間が不正です") }
        var fonts = [Int:CTFont]()
        let runIndexKey = NSAttributedString.Key("PlayIPAKit.TextRunIndex")
        for (i,run) in runs.enumerated() {
            let end = i+1 < runs.count ? runs[i+1].start : result.length
            guard run.start >= 0, run.start < end, end <= result.length else { throw Stop("Core Text の文字範囲が不正です") }
            let style = collection.dictionaries[run.style] ?? [:]
            var host = [NSAttributedString.Key:Any]()
            let font = style["sNSFont"] ?? 0
            let face = try fonts[font] ?? appleSystemFont(font)
            fonts[font] = face
            host[NSAttributedString.Key(kCTFontAttributeName as String)] = face
            host[NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)] = NSNumber(value:true)
            // Keep adjacent runs distinct when they differ only in ignored
            // attributes, e.g. foreground color. Expose no guest handles.
            if runs.count > 1 { host[runIndexKey] = NSNumber(value:i) }
            if let paragraph = style["sNSParagraphStyle"] {
                host[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = try appleParagraph(paragraph)
            }
            for (key,native) in [("sNSKern",kCTKernAttributeName),("sNSBaselineOffset",kCTBaselineOffsetAttributeName)] {
                guard let ref = style[key] else { continue }
                guard let value = try collection.floating[ref] ?? numberValue(ref).map({ Double($0) }),
                      value.isFinite, abs(value) <= 1_048_576 else { throw Stop("Core Text の文字間隔が不正です") }
                host[NSAttributedString.Key(native as String)] = NSNumber(value:value)
            }
            result.setAttributes(host,range:NSRange(location:run.start,length:end-run.start))
        }
        return result
    }

    private func appleLineMetrics(_ line:CTLine,_ start:Int,_ count:Int) throws -> GuestTypesetLine {
        var ascent:CGFloat = 0, descent:CGFloat = 0, leading:CGFloat = 0
        let advance = CTLineGetTypographicBounds(line,&ascent,&descent,&leading)
        guard advance.isFinite, ascent.isFinite, descent.isFinite, leading.isFinite
        else { throw Stop("Core Text の行計測結果が不正です") }
        var result = GuestTypesetLine(start:start,length:count,width:advance,ascent:Double(ascent),
                                     descent:Double(descent),leading:Double(leading))
        result.trailingWidth = CTLineGetTrailingWhitespaceWidth(line)
        return result
    }

    func appleNativeLine(_ id:Int,_ start:Int,_ length:Int) throws -> CTLine {
        let source = try appleAttributedText(id,start,length)
        let part = source.attributedSubstring(from:NSRange(location:start,length:length))
        let line = CTLineCreateWithAttributedString(part as CFAttributedString)
        // The single-line API shapes a substring. Rebase its UTF-16 range
        // into the caller's original string, including an empty suffix.
        let range = CTLineGetStringRange(line)
        guard range.location == 0, range.length == length else { throw Stop("Core Text の行範囲が不正です") }
        return line
    }

    func appleSingleLine(_ id:Int,_ start:Int,_ length:Int) throws -> GuestTypesetLine {
        try appleLineMetrics(appleNativeLine(id,start,length),start,length)
    }

    func appleGlyphSpans(_ id:Int,_ first:Int,_ count:Int) throws -> [GuestGlyphSpan] {
        let line = try appleNativeLine(id,first,count)
        guard count != 0 else { return [] }
        let runs = CTLineGetGlyphRuns(line)
        defer { withExtendedLifetime(runs) {} }
        let total = CFArrayGetCount(runs)
        guard total <= 256 else { throw Stop("Core Text のグリフ区間数上限") }
        var remaining = 65536, result = [GuestGlyphSpan]()
        // Runs follow visual order. Cluster indices may repeat or run
        // backwards, and glyph counts may differ from UTF-16 lengths.
        for i in 0..<total {
            guard let ref = CFArrayGetValueAtIndex(runs,i) else { throw Stop("Core Text のグリフ区間がありません") }
            let run = Unmanaged<CTRun>.fromOpaque(ref).takeUnretainedValue()
            let range = CTRunGetStringRange(run)
            let size = CTRunGetGlyphCount(run)
            guard range.location >= 0, range.location <= count, range.length >= 0,
                  range.length <= count-range.location, size >= 0, size <= remaining
            else { throw Stop("Core Text のグリフ範囲が不正です") }
            remaining -= size
            var glyphs = [CGGlyph](repeating:0,count:size)
            var indices = [CFIndex](repeating:0,count:size)
            var points = [CGPoint](repeating:.zero,count:size)
            var sizes = [CGSize](repeating:.zero,count:size)
            if size > 0 {
                let glyphRange = CFRange(location:0,length:size)
                CTRunGetGlyphs(run,glyphRange,&glyphs)
                CTRunGetStringIndices(run,glyphRange,&indices)
                CTRunGetPositions(run,glyphRange,&points)
                CTRunGetAdvances(run,glyphRange,&sizes)
            }
            var positions = [Double](), advances = [Double]()
            positions.reserveCapacity(size*2)
            advances.reserveCapacity(size*2)
            for j in 0..<size {
                let p = points[j], s = sizes[j]
                guard indices[j] >= 0, indices[j] < count, p.x.isFinite, p.y.isFinite,
                      s.width.isFinite, s.height.isFinite else { throw Stop("Core Text のグリフ計測結果が不正です") }
                indices[j] += first
                positions.append(Double(p.x))
                positions.append(Double(p.y))
                advances.append(Double(s.width))
                advances.append(Double(s.height))
            }
            result.append(GuestGlyphSpan(start:first+range.location,length:range.length,
                                         status:Int(CTRunGetStatus(run).rawValue),indices:indices,
                                         positions:positions,advances:advances,glyphs:glyphs))
        }
        return result
    }

    func appleTextLines(_ id:Int,_ first:Int,_ count:Int,_ width:Double,_ height:Double) throws -> [GuestTypesetLine] {
        guard width.isFinite, height.isFinite, width >= 0, height >= 0 else { throw Stop("Core Text のフレーム指定が不正です") }
        let attributed = try appleAttributedText(id,first,count)
        guard count > 0, width > 0, height > 0 else { return [] }
        let bounds = CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height))
        let path = CGPath(rect:bounds,transform:nil)
        let setter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let frame = CTFramesetterCreateFrame(setter,CFRange(location:first,length:count),path,nil)
        let lines = CTFrameGetLines(frame)
        let total = CFArrayGetCount(lines)
        guard total <= 256 else { throw Stop("Core Text の行数上限") }
        if total == 0 { return [] }
        var origins = [CGPoint](repeating:.zero,count:total)
        CTFrameGetLineOrigins(frame,CFRange(location:0,length:total),&origins)
        defer { withExtendedLifetime(lines) {} }
        var rows = [GuestTypesetLine]()
        var previous = first
        for i in 0..<total {
            guard let ref = CFArrayGetValueAtIndex(lines,i) else { throw Stop("Core Text の行を取得できません") }
            let line = Unmanaged<CTLine>.fromOpaque(ref).takeUnretainedValue()
            let range = CTLineGetStringRange(line)
            guard range.location >= previous, range.location <= first+count,
                  range.length > 0, range.length <= first+count-range.location,
                  origins[i].x.isFinite, origins[i].y.isFinite
            else { throw Stop("Core Text の行計測結果が不正です") }
            var row = try appleLineMetrics(line,range.location,range.length)
            row.originX = Double(origins[i].x)
            row.originY = Double(origins[i].y)
            rows.append(row)
            previous = range.location+range.length
        }
        return rows
    }
}
#endif
