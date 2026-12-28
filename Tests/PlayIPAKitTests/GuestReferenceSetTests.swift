import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestReferenceSetTests: XCTestCase {
    private let base = 4096

    private func fixture() throws -> UIKitGuest {
        var bytes = Data(count:32+256)
        func put(_ offset:Int,_ value:Int,_ width:Int) {
            for i in 0..<width { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(64,base+128,8)
        put(128,0x50,4)
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,256))
        g.classes[base] = "DemoKey"
        g.classIDs["DemoKey"] = base
        return g
    }

    private func allocate(_ g:UIKitGuest,capacity:Int,element:Int) throws -> Int {
        g.cpu.x[0] = capacity
        g.cpu.x[1] = element
        g.cpu.x[2] = base+192 // synthetic Hashable witness handle
        try g.dispatch("_$sSh15minimumCapacityShyxGSi_tcfC")
        return g.cpu.x[0]
    }

    private func copy(_ g:UIKitGuest,_ source:Int,metadata:Int) throws -> Int {
        g.cpu.x[0] = source
        g.cpu.x[20] = metadata
        try g.dispatch("_$ss11_SetStorageC4copy8originalAByxGs05__RawaB0C_tFZ")
        return g.cpu.x[0]
    }

    func testReferenceSetCopyKeepsSeedAndAgeWithIndependentEmptyBuckets() throws {
        let g = try fixture(), cpu = g.cpu
        let p = try allocate(g,capacity:3,element:base)
        let metadata = try cpu.read(p,8)
        XCTAssertNotEqual(metadata,0)
        try cpu.write(p+36,97,4)
        try cpu.write(p+40,12345,8)
        let q = try copy(g,p,metadata:metadata)
        XCTAssertNotEqual(p,q)
        for storage in [p,q] {
            XCTAssertEqual(try cpu.read(storage,8),metadata)
            XCTAssertEqual(try cpu.read(storage+16,8),0)
            XCTAssertEqual(try cpu.read(storage+24,8),3)
            XCTAssertEqual(try cpu.read(storage+32,1),2)
            XCTAssertEqual(try cpu.read(storage+36,4),97)
            XCTAssertEqual(try cpu.read(storage+40,8),12345)
            XCTAssertEqual(try cpu.read(storage+48,8),storage+64)
            XCTAssertEqual(try cpu.read(storage+56,8),~15)
        }
    }

    func testReferenceSetRejectsMismatchedMetadataAndTamperedScale() throws {
        let g = try fixture()
        let p = try allocate(g,capacity:3,element:base)
        let metadata = try g.cpu.read(p,8)
        XCTAssertThrowsError(try copy(g,p,metadata:metadata+8))
        try g.cpu.write(p+32,3,1)
        XCTAssertThrowsError(try copy(g,p,metadata:metadata))
    }

    func testReferenceSetRejectsOversizedCapacityAndUnknownElementClass() throws {
        let g = try fixture()
        XCTAssertThrowsError(try allocate(g,capacity:4097,element:base))
        XCTAssertThrowsError(try allocate(g,capacity:3,element:base+8))
    }
}
