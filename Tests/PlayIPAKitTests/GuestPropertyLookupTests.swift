import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPropertyLookupTests: XCTestCase {
    private let cls = 9000
    private let objectGetter = 4096
    private let flagGetter = 4108

    private func fixture() throws -> (UIKitGuest,Int) {
        var data = Data(count:32+512)
        func put(_ address:Int,_ word:UInt32) {
            for i in 0..<4 {
                data[32+address-4096+i] = UInt8(truncatingIfNeeded:word >> (8*i))
            }
        }
        func string(_ address:Int,_ text:String) {
            for (i,unit) in text.utf8.enumerated() { data[32+address-4096+i] = unit }
        }
        // Each getter records _cmd, then loads its result from the receiver.
        for (entry,load) in [(objectGetter,UInt32(0xf9400400)),(flagGetter,UInt32(0xf9400800))] {
            put(entry,0xf9000c01) // str x1,[x0,#24]
            put(entry+4,load)
            put(entry+8,0xd65f03c0)
        }
        // +resolveInstanceMethod: tail-calls class_addMethod(self,sel,IMP,types).
        // Only getCaption is present in the image's selector-name section.
        put(4120,0xaa0203e1) // mov x1,x2
        put(4124,0xd2820002) // mov x2,#4096
        put(4128,0xd2822003) // mov x3,#4352
        put(4132,0x14000000 | UInt32((8192-4132)/4))
        put(4200,24)
        put(4204,1)
        string(4256,"resolveInstanceMethod:")
        string(4304,"getCaption")
        string(4352,"@16@0:8")
        let g = try UIKitGuest(MachImage(data))
        let row = try g.make("Row")
        g.image.segments = [(4096,32,512)]
        g.image.sections["__text"] = (4096,40)
        g.image.sections["__objc_methname"] = (4304,11)
        g.image.imports[8192] = "_class_addMethod"
        g.image.imports[8200] = "_OBJC_CLASS_$_NSObject"
        let meta = 9100, instanceRO = 9200, metaRO = 9304
        g.image.relocated = [cls:meta,cls+8:8200,cls+32:instanceRO,instanceRO+32:0,
                             meta+32:metaRO,metaRO+32:4200,4208:4256,4224:4120]
        g.classes[cls] = "Row"
        g.classIDs["Row"] = cls
        g.initializedClasses.insert(cls)
        return (g,row)
    }

    private func value(_ g:UIKitGuest,_ row:Int,_ key:String) throws -> Int {
        g.cpu.x[0] = row
        g.cpu.x[1] = try g.registerSelector("valueForKey:")
        g.cpu.x[2] = try g.modelText(key)
        try g.dispatch("_objc_msgSend")
        return g.cpu.x[0]
    }

    func testKVCResolvesMissingObjectGetterAndPreservesCaller() throws {
        let (g,row) = try fixture()
        let caption = try g.modelText("Guest title")
        try g.cpu.write(row+8,caption,8)
        g.cpu.continuation = 0x1234
        g.cpu.fp[0] = 567
        XCTAssertNil(g.addedMethods["Row"]?["getCaption"])
        XCTAssertEqual(try value(g,row,"caption"),caption)
        XCTAssertEqual(g.addedMethods["Row"]?["getCaption"],objectGetter)
        XCTAssertEqual(g.addedReturnTypes["Row"]?["getCaption"],"@")
        XCTAssertEqual(try g.cpu.read(row+24,8),try g.registerSelector("getCaption"))
        XCTAssertEqual(g.cpu.x[1],try g.registerSelector("valueForKey:"))
        XCTAssertEqual(g.cpu.continuation,0x1234)
        XCTAssertEqual(g.cpu.fp[0],567)
        try g.cpu.write(row+8,0,8)
        XCTAssertEqual(try value(g,row,"caption"),0)
    }

    func testKVCBoxesBooleanFromAddedMethodAndCopiesTypeEncoding() throws {
        let (g,row) = try fixture()
        let encoding = try g.cpu.reserve(8)
        for (i,b) in "B@:".utf8CString.enumerated() { try g.cpu.write(encoding+i,Int(b),1) }
        g.cpu.x[0] = cls
        g.cpu.x[1] = try g.registerSelector("isReady")
        g.cpu.x[2] = flagGetter
        g.cpu.x[3] = encoding
        try g.dispatch("_class_addMethod")
        XCTAssertEqual(g.cpu.x[0],1)
        try g.cpu.write(encoding,0,8)
        for bit in [1,0] {
            try g.cpu.write(row+16,bit,8)
            let boxed = try value(g,row,"ready")
            XCTAssertEqual(g.type(boxed),"NSNumber")
            XCTAssertEqual(g.collection.numbers[boxed],bit)
            XCTAssertEqual(g.collection.numberTypes[boxed],Character("B").asciiValue)
            XCTAssertEqual(try g.cpu.read(row+24,8),try g.registerSelector("isReady"))
        }
    }

    func testKVCRejectsUnsupportedOrMissingGetterBeforeExecutingIt() throws {
        let (g,row) = try fixture()
        g.addedMethods["Row"] = ["getUnknown":objectGetter,"getInvalid":objectGetter]
        g.addedReturnTypes["Row"] = ["getInvalid":"{"]
        for key in ["unknown","invalid","absent","caption:",""] {
            XCTAssertThrowsError(try value(g,row,key))
            XCTAssertEqual(try g.cpu.read(row+24,8),0)
            XCTAssertEqual(g.initializationDepth,0)
        }
    }

    func testGeometryEqualityReadsBothFloatingPointArguments() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        func equal(_ symbol:String,_ lhs:[Double],_ rhs:[Double]) throws -> Int {
            for (i,n) in (lhs+rhs).enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:n.bitPattern) }
            try g.dispatch(symbol)
            return g.cpu.x[0]
        }
        let rect = "_CGRectEqualToRect", size = "_CGSizeEqualToSize"
        XCTAssertEqual(try equal(rect,[1.5,2,8,4],[1.5,2,8,4]),1)
        XCTAssertEqual(try equal(rect,[9.5,6,-8,-4],[1.5,2,8,4]),1)
        XCTAssertEqual(try equal(rect,[1.5,2,8,4],[1.5,3,8,4]),0)
        XCTAssertEqual(try equal(rect,[1.5,2,8,4],[1.5,2,8,5]),0)
        XCTAssertEqual(try equal(size,[0,3.25],[-0.0,3.25]),1)
        XCTAssertEqual(try equal(size,[-8,4],[8,4]),0)
        XCTAssertEqual(try equal(size,[8,4],[8,5]),0)
        XCTAssertEqual(try equal(size,[.nan,4],[.nan,4]),0)
    }
}
