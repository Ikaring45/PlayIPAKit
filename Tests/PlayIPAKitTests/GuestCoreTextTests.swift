import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCoreTextTests:XCTestCase {
    // Darwin arm64 assigns homogeneous floating-point aggregates to d0...
    // independently of the arguments already occupying x0... .
    @discardableResult
    private func call(_ g:UIKitGuest,_ symbol:String,_ args:[Int],_ values:[Double] = []) throws -> Int {
        for (i,value) in args.enumerated() { g.cpu.x[i] = value }
        for (i,value) in values.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        try g.dispatch(symbol)
        return g.cpu.x[0]
    }

    private func number(_ bits:Int) -> Double {
        Double(bitPattern:UInt64(truncatingIfNeeded:bits))
    }

    private func input(_ g:UIKitGuest,_ value:String) throws -> Int {
        let run = try g.make("NSMutableAttributedString")
        return try call(g,"_objc_msgSend$initWithString:",[run,0,g.modelText(value)])
    }

    private func frame(_ g:UIKitGuest,_ setter:Int,_ start:Int = 0,_ count:Int = 0,_ height:Double = 200) throws -> Int {
        let path = try call(g,"_CGPathCreateWithRect",[0],[0,0,500,height])
        return try call(g,"_CTFramesetterCreateFrame",[setter,start,count,path,0])
    }

    func testDiscontinuousAttributeConstantsAreDistinctGuestKeys() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let names = ["_kCTSuperscriptAttributeName","_kCTRunDelegateAttributeName",
                     "_kCTRubyAnnotationAttributeName","_kCTGlyphInfoAttributeName",
                     "_NSAttachmentAttributeName","_NSLinkAttributeName","_NSVerticalGlyphFormAttributeName"]
        var keys = Set<String>()
        for (i,name) in names.enumerated() {
            let address = 8192+i*8
            g.image.imports[address] = name
            keys.insert(try g.text(address))
        }
        XCTAssertEqual(keys.count,names.count)
        XCTAssertTrue(keys.contains("NSAttachment"))
        XCTAssertEqual(UIKitGuest.typographyConstant("_kCTFontAttributeName"),"NSFont")
        XCTAssertEqual(UIKitGuest.typographyConstant("_kCTForegroundColorAttributeName"),"NSColor")
    }

    func testPortableWordBreakPreservesUTF16AndParagraphAlignment() throws {
        #if !canImport(CoreText)
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let string = try input(g,"AB CDXY")
        let style = try g.make("NSMutableParagraphStyle")
        try call(g,"_objc_msgSend$setAlignment:",[style,0,1])
        try call(g,"_objc_msgSend$addAttribute:value:range:",[string,0,g.modelText("NSParagraphStyle"),style,0,7])
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[string])
        let path = try call(g,"_CGPathCreateWithRect",[0],[0,0,45,100])
        let f = try call(g,"_CTFramesetterCreateFrame",[setter,0,0,path,0])
        let lines = try call(g,"_CTFrameGetLines",[f])
        XCTAssertEqual(try call(g,"_CFArrayGetCount",[lines]),2)
        let line = try call(g,"_CFArrayGetValueAtIndex",[lines,1])
        XCTAssertEqual(try call(g,"_CTLineGetStringRange",[line]),3)
        XCTAssertEqual(g.cpu.x[1],4)
        let origin = try g.cpu.reserve(16)
        try call(g,"_CTFrameGetLineOrigins",[f,1,1,origin])
        XCTAssertEqual(number(try g.cpu.read(origin,8)),(45-4*17*0.55)/2,accuracy:0.01)
        #endif
    }

    func testLastLineNeedsRoomForDescentButNotExtraLeading() throws {
        #if !canImport(CoreText)
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try input(g,"Word")
        let font = try call(g,"_objc_msgSend$systemFontOfSize:",[g.make("UIFont"),0],[16])
        try call(g,"_objc_msgSend$addAttribute:value:range:",[run,0,g.modelText("NSFont"),font,0,4])
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[run])
        for (height,expected) in [(20.0,1),(19.0,0)] {
            let f = try frame(g,setter,0,0,height)
            let lines = try call(g,"_CTFrameGetLines",[f])
            XCTAssertEqual(try call(g,"_CFArrayGetCount",[lines]),expected)
        }
        #endif
    }

    func testFramesetterSnapshotsMutableStylesAndReturnsUTF16Fit() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try input(g,"A🚃B"), key = try g.modelText("NSFont"), fit = try g.cpu.reserve(24)
        let cls = try g.make("UIFont")
        func fontSize(_ size:Double) throws {
            let font = try call(g,"_objc_msgSend$systemFontOfSize:",[cls,0],[size])
            try call(g,"_objc_msgSend$addAttribute:value:range:",[run,0,key,font,0,4])
        }
        try fontSize(14)
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[run])
        try fontSize(48)
        let changed = try call(g,"_CTFramesetterCreateWithAttributedString",[run])
        try g.cpu.write(fit+16,123,8)
        let suggest = "_CTFramesetterSuggestFrameSizeWithConstraints"
        try call(g,suggest,[setter,0,0,0,fit],[500,200])
        let width = number(g.cpu.fp[0]), height = number(g.cpu.fp[1])
        XCTAssertTrue(width.isFinite && width > 0 && width < 500)
        XCTAssertTrue(height.isFinite && height > 0 && height < 200)
        XCTAssertEqual(try g.cpu.read(fit,8),0)
        XCTAssertEqual(try g.cpu.read(fit+8,8),4)
        XCTAssertEqual(try g.cpu.read(fit+16,8),123)
        try call(g,suggest,[changed,0,0,0,0],[500,200])
        XCTAssertGreaterThan(number(g.cpu.fp[0]),width)
        try call(g,suggest,[setter,1,2,0,fit],[500,200])
        XCTAssertEqual(try g.cpu.read(fit,8),1)
        XCTAssertEqual(try g.cpu.read(fit+8,8),2)
    }

    func testLineMetricsAndRangesAreRelativeToOriginalString() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[input(g,".東京🚃A.")])
        let f = try frame(g,setter,1,5)
        XCTAssertEqual(try call(g,"_CTFrameGetVisibleStringRange",[f]),1)
        XCTAssertEqual(g.cpu.x[1],5)
        let lines = try call(g,"_CTFrameGetLines",[f])
        XCTAssertEqual(try call(g,"_objc_msgSend$count",[lines,0]),1)
        let line = try call(g,"_objc_msgSend$objectAtIndex:",[lines,0,0])
        XCTAssertEqual(try call(g,"_CTLineGetStringRange",[line]),1)
        XCTAssertEqual(g.cpu.x[1],5)
        let metrics = try g.cpu.reserve(32)
        for i in 0..<3 { try g.cpu.write(metrics+i*8,-1,8) }
        try g.cpu.write(metrics+24,123,8)
        try call(g,"_CTLineGetTypographicBounds",[line,metrics,metrics+8,metrics+16])
        let width = number(g.cpu.fp[0])
        XCTAssertTrue(width.isFinite && width > 0 && width <= 500)
        let values = try (0..<3).map { number(try g.cpu.read(metrics+$0*8,8)) }
        XCTAssertTrue(values.allSatisfy { $0.isFinite && $0 >= 0 })
        XCTAssertGreaterThan(values[0],0)
        XCTAssertEqual(try g.cpu.read(metrics+24,8),123)
        try call(g,"_CTLineGetTypographicBounds",[line,0,0,0])
        XCTAssertEqual(number(g.cpu.fp[0]),width)
    }

    func testLineOriginsUseRequestedSliceAndRespectClipping() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[input(g,"AB\nCD")])
        let f = try frame(g,setter), lines = try call(g,"_CTFrameGetLines",[f])
        XCTAssertEqual(try call(g,"_objc_msgSend$count",[lines,0]),2)
        let p = try g.cpu.reserve(56)
        try g.cpu.write(p+48,123,8)
        try call(g,"_CTFrameGetLineOrigins",[f,0,0,p])
        let xy = try (0..<4).map { number(try g.cpu.read(p+$0*8,8)) }
        XCTAssertTrue(xy.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(xy[1],xy[3])
        try call(g,"_CTFrameGetLineOrigins",[f,1,1,p+32])
        XCTAssertEqual(number(try g.cpu.read(p+32,8)),xy[2])
        XCTAssertEqual(number(try g.cpu.read(p+40,8)),xy[3])
        XCTAssertEqual(try g.cpu.read(p+48,8),123)
        let small = try frame(g,setter,0,0,1)
        let clipped = try call(g,"_CTFrameGetLines",[small])
        XCTAssertEqual(try call(g,"_objc_msgSend$count",[clipped,0]),0)
        try call(g,"_CTFrameGetVisibleStringRange",[small])
        XCTAssertEqual(g.cpu.x[1],0)
    }

    func testDirectLinePreservesGuestAttributesAfterSourceEdit() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let text = try input(g,"ABC"), key = try g.modelText("NSFont")
        let font = try call(g,"_objc_msgSend$systemFontOfSize:",[g.make("UIFont"),0],[16])
        try call(g,"_objc_msgSend$addAttribute:value:range:",[text,0,key,font,0,3])
        let line = try call(g,"_CTLineCreateWithAttributedString",[text])
        try call(g,"_objc_msgSend$removeAttribute:range:",[text,0,key,0,3])
        XCTAssertEqual(try call(g,"_CTLineGetStringRange",[line]),0)
        XCTAssertEqual(g.cpu.x[1],3)
        let runs = try call(g,"_CTLineGetGlyphRuns",[line])
        let count = try call(g,"_CFArrayGetCount",[runs])
        XCTAssertGreaterThan(count,0)
        var total = 0
        for i in 0..<count {
            let run = try call(g,"_CFArrayGetValueAtIndex",[runs,i])
            let style = try call(g,"_CTRunGetAttributes",[run])
            XCTAssertEqual(try call(g,"_CFDictionaryGetValue",[style,key]),font)
            total += try call(g,"_CTRunGetGlyphCount",[run])
        }
        XCTAssertEqual(total,3)
        XCTAssertEqual(try call(g,"_CTLineGetGlyphCount",[line]),total)
    }

    func testTypesetterSliceUsesOriginalUTF16IndicesAndExcludesSurroundingGlyphs() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let owner = try call(g,"_CTFramesetterCreateWithAttributedString",[input(g,"🚃ABC.")])
        let setter = try call(g,"_CTFramesetterGetTypesetter",[owner])
        let line = try call(g,"_CTTypesetterCreateLine",[setter,2,3])
        XCTAssertEqual(try call(g,"_CTLineGetStringRange",[line]),2)
        XCTAssertEqual(g.cpu.x[1],3)
        let runs = try call(g,"_CTLineGetGlyphRuns",[line])
        let count = try call(g,"_CFArrayGetCount",[runs])
        var indices = [Int]()
        for i in 0..<count {
            let run = try call(g,"_CFArrayGetValueAtIndex",[runs,i])
            let n = try call(g,"_CTRunGetGlyphCount",[run])
            let start = try call(g,"_CTRunGetStringRange",[run])
            XCTAssertEqual(start,2+indices.count)
            XCTAssertEqual(g.cpu.x[1],n)
            let p = try g.cpu.reserve(8*n+8)
            try g.cpu.write(p+8*n,123,8)
            try call(g,"_CTRunGetStringIndices",[run,0,0,p])
            for j in 0..<n { indices.append(try g.cpu.read(p+8*j,8)) }
            XCTAssertEqual(try g.cpu.read(p+8*n,8),123)
        }
        XCTAssertEqual(indices,[2,3,4])
        XCTAssertThrowsError(try call(g,"_CTTypesetterCreateLine",[setter,2,Int.max]))
        XCTAssertThrowsError(try call(g,"_CTTypesetterCreateLine",[setter,6,1]))
    }

    func testRunCopiesClipToGlyphRangeAndReportMatchingTypographicBounds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let line = try call(g,"_CTLineCreateWithAttributedString",[input(g,"ABC")])
        let runs = try call(g,"_CTLineGetGlyphRuns",[line])
        let run = try call(g,"_CFArrayGetValueAtIndex",[runs,0])
        let n = try call(g,"_CTRunGetGlyphCount",[run])
        XCTAssertGreaterThan(n,0)
        guard n > 0 else { return }
        let p = try g.cpu.reserve(16*n+32)
        try call(g,"_CTRunGetAdvances",[run,0,0,p])
        let widths = try (0..<n).map { number(try g.cpu.read(p+16*$0,8)) }
        XCTAssertTrue(widths.allSatisfy { $0.isFinite && $0 > 0 })
        try call(g,"_CTRunGetTypographicBounds",[run,0,0,p,p+8,p+16])
        XCTAssertEqual(number(g.cpu.fp[0]),widths.reduce(0,+),accuracy:0.001)
        for i in 0..<3 {
            let value = number(try g.cpu.read(p+i*8,8))
            XCTAssertTrue(value.isFinite && value >= 0)
        }
        // A nonzero first glyph writes the requested slice at buffer offset 0.
        try g.cpu.write(p+16,123,8)
        try call(g,"_CTRunGetAdvances",[run,n-1,1,p])
        XCTAssertEqual(number(try g.cpu.read(p,8)),widths[n-1])
        XCTAssertEqual(try g.cpu.read(p+16,8),123)
        try call(g,"_CTRunGetTypographicBounds",[run,n-1,1,0,0,0])
        XCTAssertEqual(number(g.cpu.fp[0]),widths[n-1],accuracy:0.001)
        try call(g,"_CTRunGetPositions",[run,n-1,0,p])
        XCTAssertTrue(number(try g.cpu.read(p,8)).isFinite)
        XCTAssertTrue(number(try g.cpu.read(p+8,8)).isFinite)
        XCTAssertEqual(try g.cpu.read(p+16,8),123)
        #if canImport(CoreText)
        try g.cpu.write(p,0,8)
        try g.cpu.write(p+2,123,2)
        try call(g,"_CTRunGetGlyphs",[run,0,1,p])
        XCTAssertNotEqual(try g.cpu.read(p,2),0)
        XCTAssertEqual(try g.cpu.read(p+2,2),123)
        #endif
        XCTAssertThrowsError(try call(g,"_CTRunGetTypographicBounds",[run,n,1,0,0,0]))
        XCTAssertThrowsError(try call(g,"_CTRunGetStringIndices",[run,0,Int.max,p]))
        XCTAssertThrowsError(try call(g,"_CTRunGetPositions",[run,-1,1,p]))
        XCTAssertThrowsError(try call(g,"_CTRunGetAdvances",[run,0,1,0]))
    }

    func testRunTextMatrixWritesExactlySixDoublesThroughX8() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let line = try call(g,"_CTLineCreateWithAttributedString",[input(g,"AB")])
        let runs = try call(g,"_CTLineGetGlyphRuns",[line])
        let run = try call(g,"_CFArrayGetValueAtIndex",[runs,0])
        let buffer = try g.cpu.reserve(64)
        for i in 0..<8 { try g.cpu.write(buffer+i*8,123,8) }
        g.cpu.x[8] = buffer+8
        try call(g,"_CTRunGetTextMatrix",[run])
        let values = try (0..<6).map { number(try g.cpu.read(buffer+8+$0*8,8)) }
        XCTAssertEqual(values,[1,0,0,1,0,0])
        XCTAssertEqual(try g.cpu.read(buffer,8),123)
        XCTAssertEqual(try g.cpu.read(buffer+56,8),123)
        g.cpu.x[8] = 0
        XCTAssertThrowsError(try call(g,"_CTRunGetTextMatrix",[run]))
    }

    func testWhitespacePenOffsetAndTextMatrixRoundTrip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let line = try call(g,"_CTLineCreateWithAttributedString",[input(g,"Test    ")])
        try call(g,"_CTLineGetTrailingWhitespaceWidth",[line])
        let spaces = number(g.cpu.fp[0])
        XCTAssertGreaterThan(spaces,0)
        try call(g,"_CTLineGetTypographicBounds",[line,0,0,0])
        let width = number(g.cpu.fp[0])
        try call(g,"_CTLineGetPenOffsetForFlush",[line],[0.5,200])
        XCTAssertEqual(number(g.cpu.fp[0]),(200-width+spaces)/2,accuracy:0.001)
        try call(g,"_UIGraphicsBeginImageContext",[0],[120,90])
        let context = try call(g,"_UIGraphicsGetCurrentContext",[])
        let pointer = try g.cpu.reserve(96)
        let matrix = [1.0,0,0,-1,4.5,3]
        for (i,x) in matrix.enumerated() { try g.cpu.write(pointer+i*8,Int(truncatingIfNeeded:x.bitPattern),8) }
        try call(g,"_CGContextSetTextMatrix",[context,pointer])
        g.cpu.x[8] = pointer+48
        try call(g,"_CGContextGetTextMatrix",[context])
        for i in 0..<6 { XCTAssertEqual(number(try g.cpu.read(pointer+48+i*8,8)),matrix[i]) }
        try call(g,"_UIGraphicsEndImageContext",[])
        XCTAssertThrowsError(try call(g,"_CGContextGetTextMatrix",[context]))
    }

    #if canImport(CoreText) || os(Windows)
    func testRunDrawSelectsSecondRunAndRespectsGlyphRange() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let text = try input(g,"MMMMHHH")
        let font = try call(g,"_objc_msgSend$systemFontOfSize:",[g.make("UIFont"),0],[22])
        try call(g,"_objc_msgSend$addAttribute:value:range:",[text,0,g.modelText("NSFont"),font,4,3])
        try call(g,"_objc_msgSend$addAttribute:value:range:",[text,0,g.modelText("NSColor"),g.make("redColor"),4,3])
        let line = try call(g,"_CTLineCreateWithAttributedString",[text])
        let runs = try call(g,"_CTLineGetGlyphRuns",[line])
        XCTAssertEqual(try call(g,"_CFArrayGetCount",[runs]),2)
        let run = try call(g,"_CFArrayGetValueAtIndex",[runs,1])
        XCTAssertEqual(try call(g,"_CTRunGetStringRange",[run]),4)
        XCTAssertEqual(try call(g,"_CTRunGetGlyphCount",[run]),3)
        let point = try g.cpu.reserve(16)
        try call(g,"_CTRunGetPositions",[run,1,1,point])
        let startX = 8 + number(try g.cpu.read(point,8))
        func draw(_ count:Int) throws -> [Int] {
            try call(g,"_UIGraphicsBeginImageContextWithOptions",[0],[192,72,1])
            let context = try call(g,"_UIGraphicsGetCurrentContext",[])
            let canvas = try XCTUnwrap(g.artwork.active.last)
            try call(g,"_CGContextTranslateCTM",[context],[0,72])
            try call(g,"_CGContextScaleCTM",[context],[1,-1])
            try call(g,"_CGContextSetTextPosition",[context],[8,32])
            for (first,length) in [(-1,1),(3,1),(1,-1),(1,Int.max)] {
                XCTAssertThrowsError(try call(g,"_CTRunDraw",[run,context,first,length]))
            }
            XCTAssertTrue(canvas.image.pixels.allSatisfy { $0 == 0 })
            try call(g,"_CTRunDraw",[run,context,1,count])
            let pixels = canvas.image.pixels
            let ink = stride(from:0,to:pixels.count,by:4).filter { pixels[$0+3] > 0 }
            XCTAssertGreaterThan(ink.count,12)
            XCTAssertTrue(ink.allSatisfy { pixels[$0] == 255 && pixels[$0+1] == 0 && pixels[$0+2] == 0 })
            let xs = ink.map { ($0/4) % canvas.image.width }
            XCTAssertTrue(xs.allSatisfy { Double($0) >= startX-2 })
            try call(g,"_UIGraphicsEndImageContext",[])
            return xs
        }
        let single = try draw(1), remainder = try draw(0)
        XCTAssertGreaterThan(remainder.count,single.count)
        XCTAssertGreaterThan(try XCTUnwrap(remainder.max()),try XCTUnwrap(single.max()))
    }

    func testLineDrawRequiresGuestCallAndRespectsContextAndFlip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let line = try call(g,"_CTLineCreateWithAttributedString",[input(g,"Guest")])
        try call(g,"_UIGraphicsBeginImageContextWithOptions",[0],[160,96,2])
        let context = try call(g,"_UIGraphicsGetCurrentContext",[])
        let canvas = try XCTUnwrap(g.artwork.active.last)
        try call(g,"_CGContextTranslateCTM",[context],[0,96])
        try call(g,"_CGContextScaleCTM",[context],[1,-1])
        try call(g,"_CGContextSetTextPosition",[context],[9,70])
        XCTAssertThrowsError(try call(g,"_CTLineDraw",[line,context+1]))
        XCTAssertTrue(canvas.image.pixels.allSatisfy { $0 == 0 })
        try call(g,"_CTLineDraw",[line,context])
        let ink = stride(from:3,to:canvas.image.pixels.count,by:4).filter { canvas.image.pixels[$0] > 0 }
        XCTAssertGreaterThan(ink.count,48)
        XCTAssertTrue(ink.allSatisfy { $0/4/canvas.image.width < 85 })
        XCTAssertTrue(ink.allSatisfy { ($0/4)%canvas.image.width >= 14 })
        try call(g,"_CGContextGetTextPosition",[context])
        XCTAssertGreaterThan(number(g.cpu.fp[0]),10)
        try call(g,"_UIGraphicsEndImageContext",[])
        XCTAssertThrowsError(try call(g,"_CTLineDraw",[line,context]))
    }
    #endif

    func testBadRangesAndOutputPointersThrow() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let setter = try call(g,"_CTFramesetterCreateWithAttributedString",[input(g,"Test")])
        let suggest = "_CTFramesetterSuggestFrameSizeWithConstraints"
        XCTAssertThrowsError(try call(g,suggest,[setter,-1,1,0,0],[500,200]))
        XCTAssertThrowsError(try call(g,suggest,[setter,2,Int.max,0,0],[500,200]))
        XCTAssertThrowsError(try call(g,suggest,[setter,0,0,0,1],[500,200]))
        XCTAssertThrowsError(try frame(g,setter,3,2))
        let f = try frame(g,setter), lines = try call(g,"_CTFrameGetLines",[f])
        let line = try call(g,"_objc_msgSend$objectAtIndex:",[lines,0,0])
        let p = try g.cpu.reserve(16)
        XCTAssertThrowsError(try call(g,"_CTFrameGetLineOrigins",[f,0,2,p]))
        XCTAssertThrowsError(try call(g,"_CTFrameGetLineOrigins",[f,0,1,0]))
        XCTAssertThrowsError(try call(g,"_CTFrameGetLineOrigins",[f,0,1,1]))
        XCTAssertThrowsError(try call(g,"_CTLineGetTypographicBounds",[line,0,1,0]))
    }
}
