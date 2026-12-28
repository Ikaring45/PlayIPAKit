import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestInfoRecordTests: XCTestCase {
    private func record(segment:String = "__DATA",write:Bool = true,offset:Int = 192) throws -> GuestCPU {
        var bytes = Data(count:256)
        func put(_ whereAt:Int,_ value:Int,_ count:Int = 4) {
            for i in 0..<count { bytes[whereAt+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(16,1)
        put(32,0x19)
        put(36,152)
        for (i,c) in segment.utf8.enumerated() { bytes[40+i] = c }
        put(56,4096,8)
        put(64,64,8)
        put(72,192,8)
        put(80,64,8)
        put(92,write ? 3 : 1)
        put(96,1)
        for (i,c) in "crashpad_info".utf8.enumerated() { bytes[104+i] = c }
        put(136,4096,8)
        put(144,64,8)
        put(152,offset)
        put(192+48,0x11223344)
        return GuestCPU(try MachImage(bytes))
    }

    func testCrashRecordIsGuestLocalAndFileBacked() throws {
        let cpu = try record()
        let p = 4096+48
        XCTAssertEqual(try cpu.read(p,4),0x11223344)
        try cpu.write(p+1,0x78,1)
        XCTAssertEqual(try cpu.read(p,4),0x11227844)
        XCTAssertEqual(try cpu.image.load(p,4),0x11223344)
        XCTAssertThrowsError(try cpu.write(4096+60,1,8))
        XCTAssertThrowsError(try cpu.prepareGlobalWrite(p,size:8))
        for other in [try record(segment:"__TEXT"),try record(write:false),try record(offset:193)] {
            XCTAssertThrowsError(try other.write(p,0,4))
        }
    }

    func testImportedBooleanConstantsKeepTheirTypeInPlist() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[0x2000] = "___kCFBooleanTrue"
        g.image.imports[0x2010] = "___kCFBooleanFalse"
        XCTAssertEqual(try g.numberValue(0x2000),1)
        XCTAssertEqual(try g.numberValue(0x2010),0)
        let dict = try g.make("NSDictionary")
        g.collection.dictionaries[dict] = ["son":0x2000,"soff":0x2010]
        let path = "/App/tmp/options.plist"
        XCTAssertTrue(g.writeGuestPlist(dict,to:path))
        let bytes = try XCTUnwrap(g.collection.files[path])
        let fields = try XCTUnwrap(PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:Bool])
        XCTAssertEqual(fields,["on":true,"off":false])
    }
}
