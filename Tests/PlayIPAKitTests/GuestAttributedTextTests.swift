import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAttributedTextTests:XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ first:Int = 0,_ second:Int = 0,
                      _ third:Int = 0,_ fourth:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        g.cpu.x[4] = third
        g.cpu.x[5] = fourth
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testNestedEditingKeepsAttributesVisibleAndRequiresBalancedCalls() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let text = try g.make("NSMutableAttributedString")
        try send(g,text,"initWithString:",g.modelText("abc"))
        let key = try g.modelText("Highlight"), value = try g.modelText("Active")
        try send(g,text,"beginEditing")
        try send(g,text,"beginEditing")
        try send(g,text,"addAttribute:value:range:",key,value,1,1)
        try send(g,text,"endEditing")
        XCTAssertEqual(try send(g,text,"attribute:atIndex:effectiveRange:",key,1),value)
        try send(g,text,"endEditing")
        XCTAssertEqual(try send(g,text,"length"),3)
        XCTAssertThrowsError(try send(g,text,"endEditing"))
        let immutable = try send(g,text,"copy")
        XCTAssertThrowsError(try send(g,immutable,"beginEditing"))
    }

    func testTextSubclassesInheritAndExecuteGuestCategoryMethods() throws {
        let base = 4096
        var image = Data(count:32+128)
        func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
            for i in 0..<size { image[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(0,24)
        put(4,1)
        put(8,base+48,8)
        put(24,base+80,8)
        for (i,c) in "textTestValue".utf8.enumerated() { put(48+i,Int(c),1) }
        put(80,0x52800540) // mov w0,#42
        put(84,0xd65f03c0) // ret
        let g = try UIKitGuest(MachImage(image))
        g.image.segments.append((base,32,128))
        for name in ["AttributedString","CharacterSet","ParagraphStyle"] {
            g.categories["NS"+name] = [base]
            let target = try g.make("NSMutable"+name)
            try send(g,target,"textTestValue")
            let entry = try XCTUnwrap(g.cpu.continuation)
            XCTAssertEqual(entry,base+80)
            XCTAssertEqual(g.cpu.x[0],target)
            g.cpu.continuation = nil
            try g.cpu.execute(entry,call:g.dispatch)
            XCTAssertEqual(g.cpu.x[0],42)
            XCTAssertNil(try g.externalCategory("NSMutable"+name,"textTestValue",isClass:true))
        }
        XCTAssertNil(try g.externalCategory("NSMutableString","textTestValue",isClass:false))
    }

    func testLongestRangesClipToSearchRangeAndIgnoreUnrelatedStyles() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), out = try g.cpu.reserve(16)
        let font = try g.modelText("NSFont"), color = try g.modelText("NSColor")
        let typeface = try g.make("UIFont")
        try send(g,run,"initWithString:",g.modelText("東京🚃大阪"))
        try send(g,run,"addAttribute:value:range:",font,typeface,0,6)
        try send(g,run,"addAttribute:value:range:",color,g.make("UIColor"),4,2)

        let key = "attribute:atIndex:longestEffectiveRange:inRange:"
        g.cpu.x[6] = 4
        XCTAssertEqual(try send(g,run,key,font,4,out,1),typeface)
        XCTAssertEqual(try g.cpu.read(out,8),1)
        XCTAssertEqual(try g.cpu.read(out+8,8),4)
        let style = try send(g,run,"attributesAtIndex:longestEffectiveRange:inRange:",4,out,1,4)
        XCTAssertEqual(g.collection.dictionaries[style]?["sNSFont"],typeface)
        XCTAssertEqual(try g.cpu.read(out,8),4)
        XCTAssertEqual(try g.cpu.read(out+8,8),1)
        g.cpu.x[6] = 4
        XCTAssertThrowsError(try send(g,run,key,font,0,out,1))
        g.cpu.x[6] = Int.max
        XCTAssertThrowsError(try send(g,run,key,font,1,out,1))
    }

    func testUTF16SnapshotAndEffectiveRange() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSMutableString"), run = try g.make("NSAttributedString")
        g.stringValues[source] = "A🚆駅"
        XCTAssertEqual(try send(g,run,"initWithString:",source),run)
        g.stringValues[source] = "changed"
        XCTAssertEqual(try send(g,run,"length"),4)
        XCTAssertEqual(try g.text(send(g,run,"string")),"A🚆駅")
        XCTAssertEqual(try send(g,run,"copyWithZone:"),run)
        let range = try g.cpu.reserve(16)
        let style = try send(g,run,"attributesAtIndex:effectiveRange:",2,range)
        XCTAssertEqual(g.type(style),"NSDictionary")
        XCTAssertEqual(try g.cpu.read(range,8),0)
        XCTAssertEqual(try g.cpu.read(range+8,8),4)
        XCTAssertThrowsError(try send(g,run,"attributesAtIndex:effectiveRange:",4))
    }

    func testGuestLabelDisplaysSingleRunAndCanReturnToPlainText() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSString"), style = try g.make("NSMutableDictionary")
        let color = try g.make("UIColor"), font = try g.make("UIFont")
        let run = try g.make("NSMutableAttributedString"), label = try g.make("UILabel")
        g.stringValues[source] = "旅の記録"
        g.attributes[font] = ["size":Int(Double(21).bitPattern),"weight":Int(Double(0.4).bitPattern)]
        g.collection.rgba[color] = [0,0.5,1,1]
        g.collection.dictionaries[style] = ["sNSColor":color,"sNSFont":font]
        try send(g,run,"initWithString:attributes:",source,style)
        g.collection.dictionaries[style] = [:]
        try send(g,label,"setAttributedText:",run)
        let copy = try send(g,label,"attributedText")
        XCTAssertNotEqual(copy,run)
        XCTAssertEqual(g.type(copy),"NSAttributedString")
        XCTAssertEqual(try g.text(send(g,label,"text")),"旅の記録")
        XCTAssertEqual(g.labels[label]?.text,"旅の記録")
        XCTAssertEqual(g.labels[label]?.color,"#0080FFFF")
        XCTAssertEqual(g.labels[label]?.fontSize,21)
        XCTAssertEqual(g.labels[label]?.bold,true)
        let plain = try g.make("NSString")
        g.stringValues[plain] = "plain"
        try send(g,label,"setText:",plain)
        XCTAssertEqual(g.labels[label]?.text,"plain")
        XCTAssertEqual(try send(g,label,"attributedText"),0)
        try send(g,label,"setAttributedText:",copy)
        try send(g,label,"setAttributedText:",0)
        XCTAssertEqual(g.labels[label]?.text,"")
        XCTAssertEqual(try send(g,label,"text"),0)
    }

    func testMissingTextInvalidAttributesAndRanges() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), label = try g.make("UILabel")
        let source = try g.make("NSString")
        g.stringValues[source] = ""
        XCTAssertThrowsError(try send(g,run,"initWithString:",0))
        XCTAssertThrowsError(try send(g,run,"initWithString:",g.make("NSString")))
        XCTAssertThrowsError(try send(g,run,"initWithString:attributes:",source,label))
        XCTAssertThrowsError(try send(g,label,"setAttributedText:",source))
        try send(g,run,"initWithString:attributes:",source,0)
        XCTAssertEqual(try send(g,run,"length"),0)
        XCTAssertThrowsError(try send(g,run,"attributesAtIndex:effectiveRange:",0))
        XCTAssertThrowsError(try send(g,run,"addAttributes:range:",0,0,0))
        XCTAssertThrowsError(try send(g,run,"addAttributes:range:",label,0,0))
        XCTAssertThrowsError(try send(g,run,"removeAttribute:range:",source,-1,0))
        XCTAssertThrowsError(try send(g,run,"setAttributes:range:",0,1,Int.max))
        XCTAssertThrowsError(try send(g,run,"addAttribute:value:range:",source,label,0,1))
        try send(g,run,"setAttributes:range:",0,0,0)
    }

    func testUTF16RunSplitsWholeStyleAndSingleAttributeEffectiveRanges() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), plain = try g.make("NSString")
        g.stringValues[plain] = "A🚆駅B"
        try send(g,run,"initWithString:",plain)
        let color = try g.make("UIColor"), font = try g.make("UIFont")
        let colorKey = try g.make("NSString"), fontKey = try g.make("NSString")
        g.stringValues[colorKey] = "NSColor"
        g.stringValues[fontKey] = "NSFont"
        let range = try g.cpu.reserve(16)
        func check(_ start:Int,_ length:Int) throws {
            XCTAssertEqual(try g.cpu.read(range,8),start)
            XCTAssertEqual(try g.cpu.read(range+8,8),length)
        }
        try send(g,run,"addAttribute:value:range:",colorKey,color,1,3)
        try send(g,run,"addAttribute:value:range:",fontKey,font,3,2)
        let combined = try send(g,run,"attributesAtIndex:effectiveRange:",3,range)
        try check(3,1)
        XCTAssertEqual(try send(g,combined,"objectForKey:",fontKey),font)
        XCTAssertEqual(try send(g,combined,"objectForKey:",colorKey),color)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",colorKey,2,range),color)
        try check(1,3)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",fontKey,4,range),font)
        try check(3,2)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",fontKey,0,range),0)
        try check(0,3)
        try send(g,run,"removeAttribute:range:",colorKey,0,5)
        _ = try send(g,run,"attributesAtIndex:effectiveRange:",3,range)
        try check(3,2)
        XCTAssertEqual(try send(g,combined,"objectForKey:",colorKey),color)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",colorKey,1,range),0)
        try check(0,5)
        XCTAssertEqual(try g.text(send(g,run,"string")),"A🚆駅B")
    }

    func testAddReplaceAndCopiesDoNotMutateEarlierSnapshots() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), plain = try g.make("NSString")
        let key = try g.make("NSString"), other = try g.make("NSString")
        let first = try g.make("NSNumber"), second = try g.make("NSNumber")
        g.stringValues[plain] = "abcde"
        g.stringValues[key] = "Custom"
        g.stringValues[other] = "Other"
        try send(g,run,"initWithString:",plain)
        try send(g,run,"addAttribute:value:range:",key,first,0,5)
        let dict = try g.make("NSMutableDictionary")
        try send(g,dict,"setObject:forKey:",second,other)
        try send(g,run,"addAttributes:range:",dict,1,3)
        let snapshot = try send(g,run,"copy")
        let assigned = try send(g,g.make("NSAttributedString"),"initWithAttributedString:",run)
        let mutable = try send(g,snapshot,"mutableCopyWithZone:")
        let label = try g.make("UILabel")
        try send(g,label,"setAttributedText:",run)
        let labelValue = try send(g,label,"attributedText")
        try send(g,run,"setAttributes:range:",dict,2,1)
        try send(g,dict,"removeAllObjects")
        try send(g,mutable,"setAttributes:range:",0,1,3)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,2),0)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",other,2),second)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,3),first)
        XCTAssertEqual(try send(g,mutable,"attribute:atIndex:effectiveRange:",other,2),0)
        XCTAssertEqual(try send(g,mutable,"attribute:atIndex:effectiveRange:",key,0),first)
        for immutable in [snapshot,assigned,labelValue] {
            XCTAssertEqual(try send(g,immutable,"attribute:atIndex:effectiveRange:",key,2),first)
            XCTAssertEqual(try send(g,immutable,"attribute:atIndex:effectiveRange:",other,2),second)
            XCTAssertThrowsError(try send(g,immutable,"setAttributes:range:",0,0,1))
        }
        XCTAssertThrowsError(try send(g,run,"attribute:atIndex:effectiveRange:",key,5))
        XCTAssertThrowsError(try send(g,run,"addAttribute:value:range:",key,first,1,Int.max))
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",other,2),second)
    }

    func testTooManyAttributesFailWithoutReplacingTheOldRun() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let run = try g.make("NSMutableAttributedString"), plain = try g.make("NSString")
        let value = try g.make("NSNumber"), dictionary = try g.make("NSDictionary")
        g.stringValues[plain] = "text"
        try send(g,run,"initWithString:",plain)
        try send(g,run,"addAttribute:value:range:",plain,value,0,4)
        g.collection.dictionaries[dictionary] = Dictionary(uniqueKeysWithValues:(0..<65).map { ("s"+String($0),value) })
        XCTAssertThrowsError(try send(g,run,"setAttributes:range:",dictionary,0,4))
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",plain,0),value)
    }
}
