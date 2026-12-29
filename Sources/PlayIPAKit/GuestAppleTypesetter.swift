#if canImport(CoreText)
import Foundation
import CoreGraphics
import CoreText

extension UIKitGuest {
    private func appleSystemFont(_ ref:Int) throws -> CTFont {
        let fields = attributes[ref]
        let size = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["size"] ?? Int(17.0.bitPattern)))
        let weight = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["weight"] ?? 0))
        guard type(ref) == "UIFont", size > 0, size <= 4096, weight.isFinite,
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
        for (i,run) in runs.enumerated() {
            let end = i+1 < runs.count ? runs[i+1].start : result.length
            guard run.start >= 0, run.start < end, end <= result.length else { throw Stop("Core Text の文字範囲が不正です") }
            let style = collection.dictionaries[run.style] ?? [:]
            var host = [NSAttributedString.Key:Any]()
            if let font = style["sNSFont"] {
                host[NSAttributedString.Key(kCTFontAttributeName as String)] = try appleSystemFont(font)
            }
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
        return GuestTypesetLine(start:start,length:count,width:advance,ascent:Double(ascent),
                                descent:Double(descent),leading:Double(leading))
    }

    func appleSingleLine(_ id:Int,_ start:Int,_ length:Int) throws -> GuestTypesetLine {
        let source = try appleAttributedText(id,start,length)
        let part = source.attributedSubstring(from:NSRange(location:start,length:length))
        let line = CTLineCreateWithAttributedString(part as CFAttributedString)
        // The single-line API shapes a substring. Rebase its UTF-16 range
        // into the caller's original string, including an empty suffix.
        let range = CTLineGetStringRange(line)
        guard range.location == 0, range.length == length else { throw Stop("Core Text の行範囲が不正です") }
        return try appleLineMetrics(line,start,length)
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
