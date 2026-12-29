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
