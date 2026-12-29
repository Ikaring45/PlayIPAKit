import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestIndexEnumerationTests:XCTestCase {
    func testEnumerateSparseIndexesWithDirectionAndStop() throws {
        var data = Data(count:32)
        // Record x1 and request termination through the BOOL pointer x2.
        for var op:UInt32 in [0xf9001001,0x52800028,0x39000048,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        let block = try cpu.reserve(40)
        try cpu.write(block+16,4096,8)
        for kind in ["NSIndexSet","NSMutableIndexSet"] {
            let set = try g.make(kind)
            g.collection.indexSets[set] = IndexSet([4,19,37])
            XCTAssertTrue(try g.foundation("enumerateIndexesUsingBlock:",set,kind,block))
            XCTAssertEqual(try cpu.read(block+32,8),4)
            cpu.x[3] = block
            XCTAssertTrue(try g.foundation("enumerateIndexesWithOptions:usingBlock:",set,kind,2))
            XCTAssertEqual(try cpu.read(block+32,8),37)
            g.collection.indexSets[set] = IndexSet()
            XCTAssertTrue(try g.foundation("enumerateIndexesUsingBlock:",set,kind,block))
            XCTAssertEqual(try cpu.read(block+32,8),37)
            g.collection.indexSets[set] = IndexSet(integersIn:0..<16385)
            XCTAssertThrowsError(try g.foundation("enumerateIndexesUsingBlock:",set,kind,block))
        }
    }

    func testEnumerateRangesPassesLocationAndLengthBeforeStop() throws {
        var data = Data(count:32)
        for var op:UInt32 in [0xf9001001,0xf9001402,0x52800028,0x39000068,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,20))
        let block = try cpu.reserve(48), set = try g.make("NSIndexSet")
        try cpu.write(block+16,4096,8)
        g.collection.indexSets[set] = IndexSet([5,6,40,41,42])
        XCTAssertTrue(try g.foundation("enumerateRangesUsingBlock:",set,"NSIndexSet",block))
        XCTAssertEqual(try cpu.read(block+32,8),5)
        XCTAssertEqual(try cpu.read(block+40,8),2)
        cpu.x[3] = block
        XCTAssertTrue(try g.foundation("enumerateRangesWithOptions:usingBlock:",set,"NSIndexSet",2))
        XCTAssertEqual(try cpu.read(block+32,8),40)
        XCTAssertEqual(try cpu.read(block+40,8),3)
        XCTAssertThrowsError(try g.foundation("enumerateRangesWithOptions:usingBlock:",set,"NSIndexSet",4))
    }
}
