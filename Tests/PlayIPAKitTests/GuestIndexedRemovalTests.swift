import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestIndexedRemovalTests: XCTestCase {
    private func send(_ g:UIKitGuest, _ target:Int, _ selector:String, _ arg:Int = 0, _ second:Int = 0) throws -> Int {
        g.cpu.x[0] = target
        g.cpu.x[1] = try g.registerSelector(selector)
        g.cpu.x[2] = arg
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend")
        return g.cpu.x[0]
    }

    func testArraySubscriptUsesOverriddenPrimitiveWithSeparateStorage() throws {
        var data = Data(count:32)
        // Read the backing vector from the guest wrapper, then load elements[index].
        for var word:UInt32 in [0xf9400408,0xf8627900,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments = [(4096,32,12)]
        let wrapper = try g.make("WrappedArray"), backing = try g.cpu.reserve(16)
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        try g.cpu.write(wrapper+8,backing,8)
        try g.cpu.write(backing,first,8)
        try g.cpu.write(backing+8,second,8)
        g.classes[8192] = "WrappedArray"
        g.classIDs["WrappedArray"] = 8192
        g.addedMethods["WrappedArray"] = ["objectAtIndex:":4096]
        XCTAssertNil(g.collection.arrays[wrapper])
        for (i,expected) in [first,second].enumerated() {
            XCTAssertTrue(try g.foundation("objectAtIndexedSubscript:",wrapper,"NSMutableArray",i))
            XCTAssertEqual(g.cpu.x[0],expected)
        }
        let ordinary = try g.make("NSMutableArray")
        g.collection.arrays[ordinary] = [first]
        XCTAssertEqual(try send(g,ordinary,"objectAtIndexedSubscript:",0),first)
        XCTAssertThrowsError(try send(g,ordinary,"objectAtIndexedSubscript:",1))
        XCTAssertThrowsError(try send(g,ordinary,"objectAtIndexedSubscript:",-1))
    }

    func testRectangleInsetAndOffsetKeepUnrelatedLanes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for (i,v) in [10.0,20,60,40,2,3].enumerated() {
            g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern)
        }
        try g.dispatch("_CGRectInset")
        XCTAssertEqual(Array(g.cpu.fp.prefix(6)),[12.0,23,56,34,2,3].map { Int($0.bitPattern) })
        try g.dispatch("_CGRectOffset")
        XCTAssertEqual(Array(g.cpu.fp.prefix(6)),[14.0,26,56,34,2,3].map { Int($0.bitPattern) })
    }

    func testRemovesOriginalPositionsPreservingDuplicatesAndCopies() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSMutableArray")
        let a = try g.make("NSObject"), b = try g.make("NSObject"), c = try g.make("NSObject")
        let items = [a,b,c,b,a,c]
        for item in items { _ = try send(g,array,"addObject:",item) }
        let snapshot = try send(g,array,"copy")
        let set = try send(g,g.make("NSMutableIndexSet"),"indexSetWithIndexesInRange:",1,2)
        _ = try send(g,set,"addIndex:",5)
        _ = try send(g,array,"removeObjectsAtIndexes:",set)
        XCTAssertEqual(g.collection.arrays[array],[a,b,a])
        XCTAssertEqual(g.collection.arrays[snapshot],items)
        XCTAssertEqual(try send(g,set,"count"),3)
        let all = try send(g,g.make("NSIndexSet"),"indexSetWithIndexesInRange:",0,3)
        _ = try send(g,array,"removeObjectsAtIndexes:",all)
        XCTAssertEqual(try send(g,array,"count"),0)
    }

    func testFailsAtomicallyForInvalidIndexesOrArgument() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSMutableArray"), item = try g.make("NSObject")
        _ = try send(g,array,"addObject:",item)
        let set = try send(g,g.make("NSMutableIndexSet"),"indexSetWithIndex:",0)
        _ = try send(g,set,"addIndex:",1)
        let version = try g.cpu.read(array+128,8)
        for invalid in [set,0,item] {
            XCTAssertThrowsError(try send(g,array,"removeObjectsAtIndexes:",invalid))
            XCTAssertEqual(g.collection.arrays[array],[item])
            XCTAssertEqual(try g.cpu.read(array+128,8),version)
        }
    }

    func testEmptySetAndMutationTrackingAcrossRemoveAndAppend() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSMutableArray"), item = try g.make("NSObject")
        let set = try send(g,g.make("NSMutableIndexSet"),"indexSet")
        _ = try send(g,array,"removeObjectsAtIndexes:",set)
        _ = try send(g,array,"addObject:",item)
        let state = try g.cpu.reserve(64), buffer = try g.cpu.reserve(8)
        g.cpu.x[4] = 1
        XCTAssertEqual(try send(g,array,"countByEnumeratingWithState:objects:count:",state,buffer),1)
        let word = try g.cpu.read(state+16,8), before = try g.cpu.read(word,8)
        _ = try send(g,array,"removeObjectsAtIndexes:",set)
        XCTAssertEqual(try g.cpu.read(word,8),before)
        _ = try send(g,set,"addIndex:",0)
        _ = try send(g,array,"removeObjectsAtIndexes:",set)
        XCTAssertNotEqual(try g.cpu.read(word,8),before)
        _ = try send(g,array,"addObject:",item)
        XCTAssertNotEqual(try g.cpu.read(word,8),before)
    }
}
