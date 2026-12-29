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

    func testRectStandardizationAndIntegralRoundingUseFloatingPointRegisters() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        func convert(_ name:String,_ rect:[Double]) throws -> [Double] {
            for (i,x) in rect.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:x.bitPattern) }
            try g.dispatch(name)
            return g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        XCTAssertEqual(try convert("_CGRectStandardize",[12.25,4.5,-17.5,-2.25]),[-5.25,2.25,17.5,2.25])
        XCTAssertEqual(try convert("_CGRectStandardize",[3.5,4.5,5.5,0]),[3.5,4.5,5.5,0])
        XCTAssertEqual(try convert("_CGRectIntegral",[12.25,4.5,-17.5,-2.25]),[-6,2,19,3])
        XCTAssertEqual(try convert("_CGRectIntegral",[.infinity,.infinity,0,0]),[.infinity,.infinity,0,0])
    }

    func testRectQueriesAndOperationsUseTwoFloatingPointArguments() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        func query(_ name:String,_ first:[Double],_ second:[Double] = []) throws -> Int {
            for (i,v) in (first + second).enumerated() {
                g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern)
            }
            try g.dispatch("_CGRect" + name)
            return g.cpu.x[0]
        }
        func result() -> [Double] {
            g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        let bounds:[Double] = [1.5,2,10,4]
        let overlap:[Double] = [4.5,0,10,3]
        XCTAssertEqual(try query("ContainsRect",bounds,[1.5,2,5,4]),1)
        XCTAssertEqual(try query("ContainsRect",bounds,overlap),0)
        XCTAssertEqual(try query("ContainsPoint",bounds,[3,3]),1)
        XCTAssertEqual(try query("ContainsPoint",bounds,[99,3]),0)
        XCTAssertEqual(try query("IntersectsRect",bounds,overlap),1)
        XCTAssertEqual(try query("IntersectsRect",bounds,[44,0,1,1]),0)
        _ = try query("Intersection",bounds,overlap)
        XCTAssertEqual(result(),[4.5,2,7,1])
        _ = try query("Union",bounds,overlap)
        XCTAssertEqual(result(),[1.5,0,13,6])
        _ = try query("Intersection",bounds,[44,0,1,1])
        XCTAssertEqual(try query("IsNull",result()),1)
        XCTAssertEqual(try query("IsEmpty",[0,1,2,0]),1)
        XCTAssertEqual(try query("IsInfinite",bounds),0)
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

    func testBatchedInsertionAndReplacementUseFinalPositions() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSMutableArray"), source = try g.make("NSArray")
        let values = try (0..<5).map { _ in try g.make("NSObject") }
        g.collection.arrays[array] = [values[1],values[3]]
        g.collection.arrays[source] = [values[0],values[2],values[4]]
        let indexes = try g.make("NSMutableIndexSet")
        g.collection.indexSets[indexes] = IndexSet([0,2,4])
        let mutation = try g.cpu.read(array+128,8)
        _ = try send(g,array,"insertObjects:atIndexes:",source,indexes)
        XCTAssertEqual(g.collection.arrays[array],values)
        XCTAssertEqual(try g.cpu.read(array+128,8),mutation+1)
        let subset = try send(g,array,"objectsAtIndexes:",indexes)
        XCTAssertEqual(g.collection.arrays[subset],g.collection.arrays[source])
        g.collection.arrays[source] = [values[4],values[2],values[0]]
        _ = try send(g,array,"replaceObjectsAtIndexes:withObjects:",indexes,source)
        XCTAssertEqual(g.collection.arrays[array],[values[4],values[1],values[2],values[3],values[0]])
        XCTAssertEqual(g.collection.arrays[subset],[values[0],values[2],values[4]])
    }

    func testBatchedInsertionCanAliasAndRejectsInvalidIndexesAtomically() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSMutableArray"), set = try g.make("NSIndexSet")
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        g.collection.arrays[array] = [a,b]
        let before = try g.cpu.read(array+128,8)
        for bad in [IndexSet([0,4]),IndexSet([1]),IndexSet()] {
            g.collection.indexSets[set] = bad
            XCTAssertThrowsError(try send(g,array,"insertObjects:atIndexes:",array,set))
            XCTAssertEqual(try g.cpu.read(array+128,8),before)
            XCTAssertEqual(g.collection.arrays[array],[a,b])
        }
        g.collection.indexSets[set] = IndexSet([1,3])
        _ = try send(g,array,"insertObjects:atIndexes:",array,set)
        XCTAssertEqual(g.collection.arrays[array],[a,a,b,b])
        g.collection.indexSets[set] = IndexSet([1,5])
        XCTAssertThrowsError(try send(g,array,"objectsAtIndexes:",set))
    }
}
