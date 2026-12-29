import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNumberFormatterTests: XCTestCase {
    private let formatterClass = 0x4000, numberClass = 0x4008, localeClass = 0x4010

    private func fixture() throws -> (UIKitGuest,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[formatterClass] = "_OBJC_CLASS_$_NSNumberFormatter"
        g.image.imports[numberClass] = "_OBJC_CLASS_$_NSNumber"
        g.image.imports[localeClass] = "_OBJC_CLASS_$_NSLocale"
        g.cpu.x[0] = formatterClass
        try g.dispatch("_objc_alloc_init")
        return (g,g.cpu.x[0])
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ target:Int,_ name:String,_ arg:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = target
        g.cpu.x[1] = try g.registerSelector(name)
        g.cpu.x[2] = arg
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend")
        return g.cpu.x[0]
    }

    private func string(_ g:UIKitGuest,_ value:String) throws -> Int {
        let ref = try g.make("NSString")
        g.stringValues[ref] = value
        return ref
    }

    func testDecimalFormattingAndParsingWithExplicitLocale() throws {
        let (g,f) = try fixture()
        XCTAssertEqual(try send(g,f,"numberStyle"),0)
        let locale = try send(g,localeClass,"localeWithLocaleIdentifier:",string(g,"en_US"))
        try send(g,f,"setLocale:",locale)
        XCTAssertEqual(try send(g,f,"locale"),locale)
        try send(g,f,"setNumberStyle:",1)
        try send(g,f,"setUsesGroupingSeparator:",1)
        try send(g,f,"setGroupingSize:",3)
        try send(g,f,"setMinimumFractionDigits:",2)
        try send(g,f,"setMaximumFractionDigits:",2)
        XCTAssertEqual(try send(g,f,"numberStyle"),1)
        XCTAssertEqual(try send(g,f,"minimumFractionDigits"),2)
        XCTAssertEqual(try send(g,f,"maximumFractionDigits"),2)
        g.cpu.fp[0] = Int(bitPattern:UInt(12345.5.bitPattern))
        let number = try send(g,numberClass,"numberWithDouble:")
        let text = try send(g,f,"stringFromNumber:",number)
        XCTAssertEqual(try g.text(text),"12,345.50")
        let parsed = try send(g,f,"numberFromString:",text)
        XCTAssertEqual(g.type(parsed),"NSNumber")
        XCTAssertEqual(g.collection.floating[parsed],12345.5)
        XCTAssertEqual(try send(g,f,"numberFromString:",string(g,"invalid")),0)
    }

    func testIndependentCopyAndQueryingSeparatorDefaults() throws {
        let (g,f) = try fixture()
        try send(g,f,"setLocale:",send(g,localeClass,"localeWithLocaleIdentifier:",string(g,"en_US")))
        try send(g,f,"setNumberStyle:",1)
        try send(g,f,"setMinimumFractionDigits:",1)
        let copy = try send(g,f,"copyWithZone:")
        XCTAssertNotEqual(copy,f)
        try send(g,copy,"setDecimalSeparator:",string(g,","))
        try send(g,copy,"setUsesGroupingSeparator:",0)
        try send(g,copy,"setPositiveSuffix:",string(g," units"))
        XCTAssertEqual(try g.text(send(g,copy,"decimalSeparator")),",")
        XCTAssertEqual(try g.text(send(g,f,"decimalSeparator")),".")
        let number = try send(g,numberClass,"numberWithInteger:",7000)
        XCTAssertEqual(try g.text(send(g,copy,"stringForObjectValue:",number)),"7000,0 units")
        XCTAssertEqual(try g.text(send(g,f,"stringFromNumber:",number)),"7,000.0")
    }

    func testLocalizedClassMethodUsesStyleArgumentAndSignedness() throws {
        let (g,_) = try fixture()
        let n = try send(g,numberClass,"numberWithUnsignedLongLong:",-1)
        let expected = NumberFormatter()
        expected.numberStyle = .decimal
        let actual = try send(g,formatterClass,"localizedStringFromNumber:numberStyle:",n,1)
        XCTAssertEqual(try g.text(actual),expected.string(from:NSNumber(value:UInt.max)))
        for style in [2,3,4,5] {
            let value = try send(g,numberClass,"numberWithInt:",42)
            let s = try send(g,formatterClass,"localizedStringFromNumber:numberStyle:",value,style)
            XCTAssertEqual(g.type(s),"NSString")
            XCTAssertFalse(try g.text(s).isEmpty)
        }
    }

    func testUnsupportedSelectorsFallThroughWithoutConsumingQuota() throws {
        let (g,f) = try fixture()
        for used in [0,4096] {
            g.collection.numberFormatOperations = used
            for selector in ["class","respondsToSelector:","unknownFormat","setUnknownFormat:"] {
                XCTAssertFalse(try g.foundation(selector,f,"NSNumberFormatter",0))
                XCTAssertEqual(g.collection.numberFormatOperations,used)
            }
        }
    }

    func testInvalidOptionsAndInputsAreBounded() throws {
        let (g,f) = try fixture()
        XCTAssertThrowsError(try send(g,f,"setNumberStyle:",-1))
        XCTAssertThrowsError(try send(g,f,"setNumberStyle:",999))
        XCTAssertThrowsError(try send(g,f,"setMinimumFractionDigits:",-1))
        XCTAssertThrowsError(try send(g,f,"setMaximumFractionDigits:",Int.max))
        XCTAssertThrowsError(try send(g,f,"setRoundingMode:",-1))
        XCTAssertThrowsError(try send(g,f,"setRoundingMode:",999))
        XCTAssertEqual(try send(g,f,"numberStyle"),0)
        XCTAssertThrowsError(try send(g,f,"setLocale:",string(g,"en_US")))
        XCTAssertThrowsError(try send(g,f,"setGroupingSeparator:",string(g,String(repeating:"X",count:129))))
        XCTAssertThrowsError(try send(g,f,"numberFromString:",string(g,String(repeating:"0",count:4097))))
        XCTAssertEqual(try send(g,f,"stringFromNumber:",0),0)
        XCTAssertEqual(try send(g,f,"stringForObjectValue:",string(g,"unrelated")),0)
        g.collection.numberFormatOperations = 4096
        XCTAssertThrowsError(try send(g,f,"stringFromNumber:",send(g,numberClass,"numberWithInt:",1)))
    }
}
