import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestFontDescriptorTests: XCTestCase {
    private func guest() throws -> UIKitGuest {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIFont"
        return g
    }

    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0,
                      size:Double = 0,weight:Double = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        g.cpu.fp[0] = Int(truncatingIfNeeded:size.bitPattern)
        g.cpu.fp[1] = Int(truncatingIfNeeded:weight.bitPattern)
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testFontAttributeKeysAreImportedStringsAndSizeZeroRetainsDescriptorSize() throws {
        let g = try guest()
        g.image.imports[8200] = "_OBJC_CLASS_$_UIFontDescriptor"
        let keys = ["WeightTrait","SymbolicTrait","DescriptorTraitsAttribute",
                    "DescriptorSizeAttribute","DescriptorFamilyAttribute"]
        for (i,suffix) in keys.enumerated() {
            g.image.imports[8304+i*8] = "_UIFont"+suffix
            XCTAssertEqual(g.type(8304+i*8),"NSString")
        }
        let traits = try g.make("NSMutableDictionary"), fields = try g.make("NSMutableDictionary")
        func store(_ target:Int,_ key:Int,_ value:Int) throws {
            g.cpu.x[3] = 8304+key*8
            _ = try send(g,target,"setObject:forKey:",value)
        }
        let weight = try g.make("NSNumber"), bits = try g.make("NSNumber"), size = try g.make("NSNumber")
        g.collection.floating[weight] = 0.23
        g.collection.numbers[bits] = 1
        g.collection.floating[size] = 13.5
        try store(traits,0,weight)
        try store(traits,1,bits)
        try store(fields,2,traits)
        try store(fields,3,size)
        try store(fields,4,g.modelText("System"))
        let descriptor = try send(g,8200,"fontDescriptorWithFontAttributes:",fields)
        let font = try send(g,8192,"fontWithDescriptor:size:",descriptor)
        XCTAssertEqual(g.attributes[font]?["size"],Int(13.5.bitPattern))
        XCTAssertEqual(g.attributes[font]?["weight"],Int(0.23.bitPattern))
        XCTAssertEqual(g.attributes[font]?["italic"],1)
        XCTAssertEqual(try send(g,descriptor,"symbolicTraits"),1)
        g.collection.floating[size] = Double.infinity
        XCTAssertThrowsError(try send(g,8200,"fontDescriptorWithFontAttributes:",fields))
        XCTAssertEqual(try send(g,descriptor,"symbolicTraits"),1)
    }

    func testDescriptorObjectForKeyReturnsBoxedAttributesAndTraits() throws {
        let g = try guest()
        g.image.imports[8200] = "_OBJC_CLASS_$_UIFontDescriptor"
        let family = 8304, size = 8312, traits = 8320, weight = 8328, slant = 8336, width = 8344, symbolic = 8352
        g.image.imports[family] = "_UIFontDescriptorFamilyAttribute"
        g.image.imports[size] = "_UIFontDescriptorSizeAttribute"
        g.image.imports[traits] = "_UIFontDescriptorTraitsAttribute"
        g.image.imports[weight] = "_UIFontWeightTrait"
        g.image.imports[slant] = "_UIFontSlantTrait"
        g.image.imports[width] = "_UIFontWidthTrait"
        g.image.imports[symbolic] = "_UIFontSymbolicTrait"
        func store(_ target:Int,_ key:Int,_ value:Int) throws {
            g.cpu.x[3] = key
            _ = try send(g,target,"setObject:forKey:",value)
        }
        func checkNumber(_ target:Int,_ key:Int,_ expected:Double) throws {
            let number = try send(g,target,"objectForKey:",key)
            XCTAssertEqual(g.type(number),"NSNumber")
            _ = try send(g,number,"doubleValue")
            XCTAssertEqual(g.cpu.fp[0],Int(truncatingIfNeeded:expected.bitPattern))
        }
        let fields = try g.make("NSMutableDictionary"), values = try g.make("NSMutableDictionary")
        try store(values,weight,g.boxedScalar(0.56))
        try store(values,slant,g.boxedScalar(0.13))
        try store(values,width,g.boxedScalar(-0.25))
        try store(fields,traits,values)
        try store(fields,size,g.boxedScalar(15.5))
        try store(fields,family,g.modelText("System"))
        let descriptor = try send(g,8200,"fontDescriptorWithFontAttributes:",fields)
        let name = try send(g,descriptor,"objectForKey:",family)
        XCTAssertEqual(g.type(name),"NSString")
        XCTAssertEqual(try g.text(name),"System")
        try checkNumber(descriptor,size,15.5)
        let dict = try send(g,descriptor,"objectForKey:",traits)
        XCTAssertEqual(g.type(dict),"NSDictionary")
        XCTAssertEqual(try send(g,descriptor,"objectForKey:",traits),dict)
        try checkNumber(dict,weight,0.56)
        try checkNumber(dict,slant,0.13)
        try checkNumber(dict,width,-0.25)
        try checkNumber(dict,symbolic,3)
        XCTAssertEqual(try send(g,descriptor,"objectForKey:",g.modelText("unknown")),0)
    }

    func testDescriptorRoundTripPreservesExactWeightAndSize() throws {
        let g = try guest()
        for weight in [-0.4, 0.0, 0.3, 0.4, 0.56] {
            let font = try send(g,8192,"systemFontOfSize:weight:",size:15.5,weight:weight)
            let descriptor = try send(g,font,"fontDescriptor")
            XCTAssertEqual(g.type(descriptor),"UIFontDescriptor")
            XCTAssertEqual(try send(g,descriptor,"copy"),descriptor)
            let traits = try send(g,descriptor,"symbolicTraits")
            XCTAssertEqual(traits,weight >= 0.4 ? 2 : 0)
            let modified = try send(g,descriptor,"fontDescriptorWithSymbolicTraits:",traits | 1)
            XCTAssertEqual(try send(g,descriptor,"symbolicTraits"),traits)
            let italic = try send(g,8192,"fontWithDescriptor:size:",modified)
            XCTAssertEqual(g.attributes[italic]?["size"],Int(15.5.bitPattern))
            XCTAssertEqual(g.attributes[italic]?["weight"],g.attributes[font]?["weight"])
            XCTAssertEqual(g.attributes[italic]?["italic"],1)
            let resized = try send(g,italic,"fontWithSize:",size:22)
            let explicit = try send(g,8192,"fontWithDescriptor:size:",modified,size:22)
            XCTAssertEqual(try send(g,resized,"isEqual:",explicit),1)
            XCTAssertEqual(try send(g,send(g,resized,"fontDescriptor"),"symbolicTraits"),traits | 1)
        }
    }

    func testTraitReplacementAndUnavailableFaces() throws {
        let g = try guest()
        let font = try send(g,8192,"systemFontOfSize:",size:16)
        let base = try send(g,font,"fontDescriptor")
        let both = try send(g,base,"fontDescriptorWithSymbolicTraits:",3)
        let regular = try send(g,both,"fontDescriptorWithSymbolicTraits:",0)
        let original = try send(g,8192,"fontWithDescriptor:size:",regular)
        XCTAssertEqual(try send(g,original,"isEqual:",font),1)
        let boldItalic = try send(g,8192,"fontWithDescriptor:size:",both)
        let name = try send(g,boldItalic,"fontName")
        XCTAssertEqual(try g.text(name),".SFUI-BoldItalic")
        let named = try send(g,8192,"fontWithName:size:",name,size:16)
        XCTAssertEqual(try send(g,named,"isEqual:",boldItalic),1)
        for unavailable in ["UnavailableFont", ".SFUI-Unknown"] {
            let ref = try g.modelText(unavailable)
            XCTAssertEqual(try send(g,8192,"fontWithName:size:",ref,size:16),0)
        }
        XCTAssertEqual(try send(g,both,"fontDescriptorWithSymbolicTraits:",1 << 10),0)
        XCTAssertEqual(try send(g,both,"symbolicTraits"),3)
    }

    func testLabelFontDefaultsAndInvalidInput() throws {
        let g = try guest(), label = try g.make("UILabel")
        let descriptor = try send(g,send(g,label,"font"),"fontDescriptor")
        XCTAssertEqual(try send(g,descriptor,"symbolicTraits"),0)
        _ = try send(g,descriptor,"pointSize")
        XCTAssertEqual(g.cpu.fp[0],Int(17.0.bitPattern))
        for invalid in [Double.nan, Double.infinity, -1.0, 4097.0] {
            XCTAssertThrowsError(try send(g,8192,"fontWithDescriptor:size:",descriptor,size:invalid))
        }
        XCTAssertThrowsError(try send(g,8192,"fontWithDescriptor:size:",label))
    }
}
