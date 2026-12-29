import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStaticObjectTests: XCTestCase {
    private let data = 0x2000, bss = 0x3000, readOnly = 0x4000
    private let immortal = Int(bitPattern:0x80000004ffffffff)

    private func guest() throws -> UIKitGuest {
        // Two file-backed sections plus a zero-filled section without file bytes.
        var bytes = Data(count:32+128)
        bytes[32+24] = 0x59
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((data,32,64))
        g.image.segments.append((readOnly,96,64))
        g.image.sections["__data"] = (data,64)
        g.image.sections["__bss"] = (bss,64)
        g.image.sections["__const"] = (readOnly,64)
        return g
    }

    func testFailedInitializerRetiresOnlyTheMatchingAllocation() throws {
        let g = try guest(), cpu = g.cpu
        let cls = 0x4800
        g.classes[cls] = "Example"
        cpu.x[0] = cls
        cpu.x[1] = 21
        cpu.x[2] = 7
        try g.dispatch("_swift_allocObject")
        let object = cpu.x[0]
        try cpu.write(object+16,-1,8)
        g.attributes[object] = ["flag":1]
        func retire(_ type:Int,_ size:Int,_ mask:Int) throws {
            cpu.x[0] = object
            cpu.x[1] = type
            cpu.x[2] = size
            cpu.x[3] = mask
            try g.dispatch("_swift_deallocPartialClassInstance")
        }
        XCTAssertThrowsError(try retire(cls+8,21,7))
        XCTAssertThrowsError(try retire(cls,22,7))
        XCTAssertThrowsError(try retire(cls,21,15))
        g.ui.updateNativeCount(object,by:1)
        XCTAssertThrowsError(try retire(cls,21,7))
        g.ui.updateNativeCount(object,by:-1)
        XCTAssertEqual(try cpu.read(object,8),cls)
        XCTAssertEqual(try cpu.read(object+16,8),-1)
        g.ui.bridgedClasses["Example"] = cls+16
        try retire(cls+16,21,7)
        XCTAssertNil(g.ui.nativeCounts[object])
        XCTAssertNil(g.ui.classAllocations[object])
        XCTAssertNil(g.objects[object])
        XCTAssertNil(g.attributes[object])
        XCTAssertEqual(try cpu.read(object,8),0)
        XCTAssertEqual(try cpu.read(object+16,5),0)
        XCTAssertEqual(try cpu.read(object+21,3),0xffffff)
        XCTAssertThrowsError(try retire(cls,21,7))
        cpu.x[0] = 0
        try g.dispatch("_swift_deallocPartialClassInstance")
    }

    private func initialize(_ g:UIKitGuest,_ metadata:Int,_ p:Int) throws -> Int {
        g.cpu.x[0] = metadata
        g.cpu.x[1] = p
        try g.dispatch("_swift_initStaticObject")
        return g.cpu.x[0]
    }

    // A file-backed StaticString array. Keep the literal bytes separate from
    // the 24-byte records so the guest has to follow each pointer and length.
    private func caseTable(_ names:[String]) throws -> (UIKitGuest,Int) {
        let p = data+8
        var bytes = Data(count:32+1024)
        func word(_ address:Int,_ value:Int) {
            for i in 0..<8 { bytes[32+address-data+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        word(p+16,names.count)
        word(p+24,(names.count << 1) | 1)
        var literal = data+512
        for (i,name) in names.enumerated() {
            let entry = p+32+24*i
            word(entry,literal)
            word(entry+8,name.utf8.count)
            word(entry+16,name.utf8.allSatisfy { $0 < 128 } ? 2 : 0)
            for byte in name.utf8 {
                bytes[32+literal-data] = byte
                literal += 1
            }
            literal += 1
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((data,32,1024))
        g.image.sections["__data"] = (data,1024)
        let metadata = try g.make("Swift.Type")+8
        XCTAssertEqual(try initialize(g,metadata,p),p)
        return (g,p)
    }

    private func find(_ g:UIKitGuest,_ p:Int,_ query:String) throws -> Int {
        let pair = try g.encodeString(query)
        g.cpu.x[0] = p
        g.cpu.x[1] = pair.0
        g.cpu.x[2] = pair.1
        try g.dispatch("_$ss21_findStringSwitchCase5cases6stringSiSays06StaticB0VG_SStF")
        return g.cpu.x[0]
    }

    func testBridgedStorageRequiresCopyWhenOwnershipIsUnknown() throws {
        let g = try guest(), shared = 0x5000, object = try g.make("NSArray")
        g.image.imports[shared] = "__swiftEmptyArrayStorage"
        for ref in [shared,object] {
            g.cpu.x[0] = ref
            try g.dispatch("_swift_isUniquelyReferenced_nonNull_bridgeObject")
            XCTAssertEqual(g.cpu.x[0],0)
        }
        g.cpu.x[0] = 0
        try g.dispatch("_swift_isUniquelyReferenced_bridgeObject")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testStaticStringDescriptionAcceptsBytesAndScalars() throws {
        let names = ["hello","三文字","a longer string in UTF-8",""]
        let (g,p) = try caseTable(names)
        func description(_ location:Int,_ length:Int,_ flags:Int) throws -> String {
            g.cpu.x[0] = location
            g.cpu.x[1] = length
            g.cpu.x[2] = flags
            try g.dispatch("_$ss12StaticStringV11descriptionSSvg")
            return try g.swiftString(g.cpu.x[0],g.cpu.x[1])
        }
        for (i,expected) in names.enumerated() {
            let item = p+32+i*24
            XCTAssertEqual(try description(g.cpu.read(item,8),g.cpu.read(item+8,8),g.cpu.read(item+16,1)),expected)
        }
        XCTAssertEqual(try description(0x41,0,3),"A")
        XCTAssertEqual(try description(0x96ea,0,1),"雪")
        XCTAssertThrowsError(try description(0xd800,0,1))
        XCTAssertThrowsError(try description(0x96ea,0,3))
        XCTAssertThrowsError(try description(p,65537,0))
        XCTAssertThrowsError(try description(p,1,7))
    }

    func testStaticStringSwitchFindsFirstMatchAndNormalizesUnicode() throws {
        let (g,p) = try caseTable(["first","café","first","","文字列の長い選択肢"])
        XCTAssertEqual(try find(g,p,"first"),0)
        XCTAssertEqual(try find(g,p,"cafe\u{301}"),1)
        XCTAssertEqual(try find(g,p,""),3)
        XCTAssertEqual(try find(g,p,"文字列の長い選択肢"),4)
        XCTAssertEqual(try find(g,p,"FIRST"),-1)
        XCTAssertEqual(try find(g,p,"fir"),-1)
    }

    func testStaticStringSwitchEmptyTableAndInvalidCapacity() throws {
        let (empty,table) = try caseTable([])
        XCTAssertEqual(try find(empty,table,""),-1)
        let (g,p) = try caseTable(["a","b"])
        try g.cpu.write(p+24,3,8) // Capacity one, count two.
        XCTAssertThrowsError(try find(g,p,"b"))
    }

    func testStaticStringSwitchRejectsInvalidFlagsAndLengths() throws {
        let (g,p) = try caseTable(["abc"])
        try g.cpu.write(p+48,1,1)
        XCTAssertThrowsError(try find(g,p,"abc"))
        try g.cpu.write(p+48,2,1)
        for length in [-1,Int.max] {
            try g.cpu.write(p+40,length,8)
            XCTAssertThrowsError(try find(g,p,"abc"))
        }
    }

    func testStaticStringSwitchRejectsInvalidEncodingAndTruncatedStorage() throws {
        let (g,p) = try caseTable(["é"])
        try g.cpu.write(p+48,2,1) // Non-ASCII bytes marked ASCII.
        XCTAssertThrowsError(try find(g,p,"é"))
        try g.cpu.write(p+48,0,1)
        try g.cpu.write(p+40,1,8) // Truncate a two-byte UTF-8 scalar.
        XCTAssertThrowsError(try find(g,p,"é"))
        try g.cpu.write(p+40,2,8)
        try g.cpu.write(p+16,42,8)
        try g.cpu.write(p+24,85,8) // The declared records extend past __data.
        XCTAssertThrowsError(try find(g,p,"é"))
        try g.cpu.write(p+16,1,8)
        try g.cpu.write(p+24,3,8)
        try g.cpu.write(p,0,8)
        XCTAssertThrowsError(try find(g,p,"é"))
    }

    func testAnyHashableCarriesBlockIdentityAndRejectsUnknownConformances() throws {
        let g = try guest(), cpu = g.cpu
        let cls = 0x8000, witness = 0x8010, block = 0x8020
        g.image.imports[cls] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[witness] = "_$sSo8NSObjectCSH10ObjectiveCMc"
        g.image.imports[block] = "__NSConcreteGlobalBlock"
        let metadata = try g.importedClassMetadata(cls)
        let source = try cpu.reserve(8), dest = cpu.x[31]+32
        try cpu.write(source,block,8)
        try cpu.write(dest+40,55,8)
        cpu.x[8] = dest
        cpu.x[0] = source
        cpu.x[1] = metadata
        cpu.x[2] = witness
        try g.dispatch("_$ss11AnyHashableVyABxcSHRzlufC")
        XCTAssertEqual(try cpu.read(dest,8),block)
        XCTAssertEqual(try cpu.read(dest+24,8),g.ui.identityBox?.metadata)
        XCTAssertEqual(try cpu.read(dest+32,8),g.ui.identityBox?.witness)
        XCTAssertEqual(try g.hashableIdentity(at:dest),block)
        XCTAssertEqual(try cpu.read(dest+40,8),55)
        XCTAssertThrowsError(try g.boxHashableObject(at:source,metadata:metadata,conformance:1,into:dest))
        XCTAssertThrowsError(try g.boxHashableObject(at:source,metadata:metadata,conformance:witness,into:cpu.low+cpu.stack.count-32))
        try cpu.write(source,0,8)
        XCTAssertThrowsError(try g.boxHashableObject(at:source,metadata:metadata,conformance:witness,into:dest))
    }

    func testStackObjectUsesCallerStorageAndCanReuseTheSlot() throws {
        let g = try guest(), cpu = g.cpu
        let p = cpu.x[31]+32, metadata = try g.make("Swift.Type")+8
        try cpu.write(p-8,42,8)
        try cpu.write(p+16,99,8)
        for _ in 0..<2 {
            cpu.x[0] = metadata
            cpu.x[1] = p
            try g.dispatch("_swift_initStackObject")
            XCTAssertEqual(cpu.x[0],p)
            XCTAssertEqual(try cpu.read(p-8,8),42)
            XCTAssertEqual(try cpu.read(p,8),metadata)
            XCTAssertEqual(try cpu.read(p+8,8),5)
            XCTAssertEqual(try cpu.read(p+16,8),99)
            XCTAssertThrowsError(try g.dispatch("_swift_verifyEndOfLifetime"))
            try g.dispatch("_swift_release")
            try g.dispatch("_swift_verifyEndOfLifetime")
            XCTAssertNil(g.ui.nativeCounts[p])
        }
    }

    func testSetDeallocatingRequiresLastStackReference() throws {
        let g = try guest(), cpu = g.cpu
        let p = cpu.x[31]+32
        cpu.x[0] = try g.make("Swift.Type")+8
        cpu.x[1] = p
        try g.dispatch("_swift_initStackObject")
        try g.dispatch("_swift_retain")
        XCTAssertThrowsError(try g.dispatch("_swift_setDeallocating"))
        XCTAssertEqual(try cpu.read(p+8,8),5)
        try g.dispatch("_swift_release")
        try g.dispatch("_swift_setDeallocating")
        XCTAssertEqual(try cpu.read(p+8,8),0x100000005)
        XCTAssertEqual(g.ui.nativeCounts[p],0)
        XCTAssertThrowsError(try g.dispatch("_swift_setDeallocating"))
        try g.dispatch("_swift_verifyEndOfLifetime")
        XCTAssertNil(g.ui.nativeCounts[p])
    }

    func testInvalidStackStorageDoesNotSpillIntoOtherFramesOrHeap() throws {
        let g = try guest(), cpu = g.cpu
        let metadata = try g.make("Swift.Type")+8
        for address in [cpu.heapBase,cpu.x[31]-8,cpu.x[31]+1,cpu.low+cpu.stack.count-8,
                        data+8,Int.min,Int.max] {
            cpu.x[0] = metadata
            cpu.x[1] = address
            XCTAssertThrowsError(try g.dispatch("_swift_initStackObject"))
        }
        XCTAssertEqual(try cpu.read(cpu.low+cpu.stack.count-8,8),0)
    }

    func testFileBackedObjectPreservesPayloadAndImmortalHeader() throws {
        let g = try guest(), p = data+8
        let metadata = try g.make("Swift.Type")+8
        XCTAssertEqual(try initialize(g,metadata,p),p)
        XCTAssertEqual(try g.cpu.read(p-8,8),-1)
        XCTAssertEqual(try g.cpu.read(p,8),metadata)
        XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
        XCTAssertEqual(try g.cpu.read(p+16,8),0x59)
        for operation in ["_swift_retain","_swift_release"] {
            g.cpu.x[0] = p
            try g.dispatch(operation)
            XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
            XCTAssertEqual(try g.cpu.read(p,8),metadata)
        }
        XCTAssertEqual(try g.image.load(p,8),0)
        XCTAssertEqual(try g.image.load(p+8,8),0)
    }

    func testZeroFilledObjectIsInitializedOnlyOnce() throws {
        let g = try guest(), p = bss+8
        let metadata = try g.make("Swift.Type")+8
        let other = try g.make("Swift.Type")+8
        XCTAssertEqual(try initialize(g,metadata,p),p)
        try g.cpu.write(p+16,12345,8)
        XCTAssertEqual(try initialize(g,metadata,p),p)
        XCTAssertThrowsError(try initialize(g,other,p))
        XCTAssertEqual(try g.cpu.read(p-8,8),-1)
        XCTAssertEqual(try g.cpu.read(p,8),metadata)
        XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
        XCTAssertEqual(try g.cpu.read(p+16,8),12345)
    }

    func testInvalidMisalignedAndReadOnlyPointersAreRejected() throws {
        let g = try guest()
        let metadata = try g.make("Swift.Type")+8
        for p in [0,1,Int.min,Int.max,Int.max-7,0x5000,data+9,readOnly+8] {
            XCTAssertThrowsError(try initialize(g,metadata,p))
        }
        XCTAssertEqual(try g.cpu.read(readOnly,8),0)
        XCTAssertEqual(try g.cpu.read(readOnly+8,8),0)
        XCTAssertEqual(try g.cpu.read(data,8),0)
    }

    func testTokenAndBothHeaderWordsMustFitBeforeWriting() throws {
        let g = try guest()
        let metadata = try g.make("Swift.Type")+8
        for base in [data,bss] {
            XCTAssertThrowsError(try initialize(g,metadata,base))
            XCTAssertThrowsError(try initialize(g,metadata,base+56))
            XCTAssertThrowsError(try initialize(g,metadata,base+64))
            for offset in [0,8,48,56] {
                XCTAssertEqual(try g.cpu.read(base+offset,8),0)
            }
        }
    }
}
