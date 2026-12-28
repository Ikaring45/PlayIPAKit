import XCTest
@testable import PlayIPAKit

final class GuestDictionaryMetadataTests: XCTestCase {
    // Minimal guest type references and field records, with relative offsets
    // in both directions. This fixture needs no UIKit or app binaries.
    private func fixture(indirect:Bool = false, field:String = "So8NSStringC", count:Int = 1) throws -> UIKitGuest {
        var bytes = Data(count:32+512)
        func put(_ i:Int,_ value:Int,_ size:Int = 4) {
            for j in 0..<size { bytes[32+i+j] = UInt8(truncatingIfNeeded:value >> (8*j)) }
        }
        func text(_ i:Int,_ value:String) {
            for (j,b) in value.utf8.enumerated() { bytes[32+i+j] = b }
        }
        put(64,0x60011)
        put(80,128-80)
        put(84,count)
        put(136,0xc0000)
        put(140,count)
        put(148,192-148)
        put(152,224-152)
        text(192,field)
        text(224,"_rawValue")
        put(240,4096+64,8)
        for pos in [256,288,320] {
            put(pos,2,1)
            put(pos+1,384-(pos+1))
            text(pos+5,"y")
        }
        put(262,indirect ? 2 : 1,1)
        put(263,(indirect ? 240 : 64)-263)
        text(267,"ypG")
        text(294,"SSypG")
        text(326,"SSSaySiGG")
        let guest = try UIKitGuest(MachImage(bytes))
        guest.image.segments.append((4096,32,512))
        guest.image.imports[4096+384] = "_$ss18_DictionaryStorageCMn"
        return guest
    }

    func testForeignCFStringRequiresACompleteRootClass() throws {
        func makeGuest(completion:Int = 0, name:String = "CFString") throws -> UIKitGuest {
            var bytes = Data(count:32+160)
            func put(_ pos:Int,_ value:Int) {
                for i in 0..<4 { bytes[32+pos+i] = UInt8(truncatingIfNeeded:value >> (i*8)) }
            }
            put(8,128-8)
            put(64,0x60010)
            put(68,-68)
            put(72,136-72)
            put(108,completion)
            for (i,b) in "__C".utf8.enumerated() { bytes[32+128+i] = b }
            for (i,b) in name.utf8.enumerated() { bytes[32+136+i] = b }
            let g = try UIKitGuest(MachImage(bytes))
            g.image.segments.append((4096,32,160))
            return g
        }
        func query(_ g:UIKitGuest,stride:Int = 8,superclass:Int = 0) throws -> (Int,Int) {
            let base = try g.cpu.reserve(256)
            try g.installReferenceTable(base)
            try g.cpu.write(base+8,0x203,8)
            try g.cpu.write(base+16,4096+64,8)
            try g.cpu.write(base+24,superclass,8)
            try g.cpu.write(base+128+72,stride,8)
            g.cpu.x[1] = base+8
            try g.dispatch("_swift_getForeignTypeMetadata")
            return (base+8,g.cpu.x[0])
        }
        let g = try makeGuest()
        let (candidate,returned) = try query(g)
        XCTAssertEqual(returned,candidate)
        XCTAssertEqual(g.cpu.x[1],0)
        XCTAssertEqual(try query(g).1,candidate)
        XCTAssertTrue(g.ui.foreignTypes.isEmpty)
        XCTAssertThrowsError(try query(g,stride:16))
        XCTAssertThrowsError(try query(g,superclass:1))
        XCTAssertThrowsError(try query(makeGuest(completion:4)))
        XCTAssertThrowsError(try query(makeGuest(name:"CFNumber")))
    }

    func testForeignNSStringKeyRequiresCompleteStaticLayout() throws {
        let g = try fixture()
        let candidate = try g.cpu.reserve(32)
        try g.cpu.write(candidate,0x200,8)
        try g.cpu.write(candidate+8,4096+64,8)
        g.cpu.x[0] = 0
        g.cpu.x[1] = candidate
        try g.dispatch("_swift_getForeignTypeMetadata")
        XCTAssertEqual(g.cpu.x[0],candidate)
        XCTAssertEqual(g.cpu.x[1],0)
        try g.cpu.write(candidate,0x201,8)
        XCTAssertThrowsError(try g.foreignReferenceType(candidate))
    }

    func testStringComparisonDuringDictionaryProbe() throws {
        let g = try fixture()
        func compare(_ a:String,_ b:String,_ predicate:Int) throws -> Int {
            let lhs = try g.encodeString(a), rhs = try g.encodeString(b)
            g.cpu.x[0] = lhs.0
            g.cpu.x[1] = lhs.1
            g.cpu.x[2] = rhs.0
            g.cpu.x[3] = rhs.1
            g.cpu.x[4] = predicate
            try g.dispatch("_$ss27_stringCompareWithSmolCheck__9expectingSbs11_StringGutsV_ADs01_G16ComparisonResultOtF")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try compare("NSFont","NSColor",0),0)
        XCTAssertEqual(try compare("NSFont","NSFont",0),1)
        XCTAssertEqual(try compare("NSFont","NSColor",1),0)
        XCTAssertEqual(try compare("NSColor","NSFont",1),1)
        XCTAssertEqual(try compare("é","e\u{301}",0),1)
        XCTAssertEqual(try compare("NSBackgroundColor","NSBackgroundColor",0),1)
    }

    func testAttributeKeyTypeWithDirectAndIndirectDescriptors() throws {
        for indirect in [true,false] {
            let g = try fixture(indirect:indirect)
            g.cpu.x[0] = 4096+256
            g.cpu.x[1] = 14
            try g.dispatch("_swift_getTypeByMangledNameInContext2")
            XCTAssertEqual(g.ui.dictionaryLayouts[g.cpu.x[0]],.nsStringKeyAny)
            XCTAssertEqual(try g.dictionaryLayout(4096+288,length:11),.stringAny)
            XCTAssertEqual(try g.dictionaryLayout(4096+320,length:15),.stringArray)
        }
    }

    func testDictionaryRejectsUnprovenKeyLayoutAndTruncatedReferences() throws {
        for g in [try fixture(count:2), try fixture(field:"SS")] {
            XCTAssertNil(try g.dictionaryLayout(4096+256,length:14))
        }
        let g = try fixture()
        for n in 0...13 { XCTAssertNil(try g.dictionaryLayout(4096+256,length:n)) }
        g.image.imports[4096+384] = "_$sSaMn"
        XCTAssertNil(try g.dictionaryLayout(4096+256,length:14))
    }
}
