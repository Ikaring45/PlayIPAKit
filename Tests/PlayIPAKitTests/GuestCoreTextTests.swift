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
