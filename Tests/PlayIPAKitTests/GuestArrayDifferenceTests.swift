import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestArrayDifferenceTests: XCTestCase {
    private func send(_ g:UIKitGuest,_ target:Int,_ selector:String,_ arg:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = target
        g.cpu.x[2] = arg
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    private func array(_ g:UIKitGuest,_ values:[Int]) throws -> Int {
        let ref = try g.make("NSMutableArray")
        g.collection.arrays[ref] = values
        return ref
    }

    func testSetArrayPreservesTheReceiverAndSnapshotsTheSource() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("NSNumber"), b = try g.make("NSNumber")
        let target = try array(g,[a]), source = try array(g,[b,a,b])
        let entries = g.collection.entries
        let before = try g.cpu.read(target+128,8)
        _ = try send(g,target,"setArray:",source)
        XCTAssertEqual(g.collection.arrays[target],[b,a,b])
        XCTAssertEqual(g.collection.entries,entries+2)
        XCTAssertEqual(try g.cpu.read(target+128,8),before+1)
        _ = try send(g,source,"removeAllObjects")
        _ = try send(g,target,"setArray:",target)
        XCTAssertEqual(g.collection.arrays[target],[b,a,b])
        XCTAssertEqual(try g.cpu.read(target+128,8),before+1)
        _ = try send(g,target,"setArray:",source)
        XCTAssertEqual(g.collection.arrays[target],[])
    }

    func testSetArrayRejectsInvalidAndOverBudgetInputsBeforeMutation() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("NSString"), b = try g.make("NSNumber")
        let target = try array(g,[a]), source = try array(g,[b,b])
        let before = try g.cpu.read(target+128,8)
        g.collection.entries = g.cpu.objectLimit*8
        for invalid in [0,a,source] {
            XCTAssertThrowsError(try send(g,target,"setArray:",invalid))
            XCTAssertEqual(g.collection.arrays[target],[a])
            XCTAssertEqual(try g.cpu.read(target+128,8),before)
        }
        let sameCount = try g.make("NSArray")
        g.collection.arrays[sameCount] = [b]
        _ = try send(g,target,"setArray:",sameCount)
        XCTAssertEqual(g.collection.arrays[target],[b])
        XCTAssertEqual(g.collection.entries,g.cpu.objectLimit*8)
    }

    private func changes(_ g:UIKitGuest,_ diff:Int) throws -> [Int] {
        let state = try g.cpu.reserve(64), buffer = try g.cpu.reserve(8)
        var refs = [Int]()
        for _ in 0..<32 {
            g.cpu.x[4] = 1
            let count = try send(g,diff,"countByEnumeratingWithState:objects:count:",state,buffer)
            if count == 0 { return refs }
            XCTAssertEqual(count,1)
            refs.append(try g.cpu.read(g.cpu.read(state+8,8),8))
        }
        throw Stop("差分列挙が終了しません")
    }

    func testEmptyAndInitialInsertionsAndRemovals() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let values = try (0..<3).map { _ in try g.make("NSObject") }
        let empty = try array(g,[]), full = try send(g,array(g,values),"copy")
        for ref in [empty,full] {
            let same = try send(g,ref,"differenceFromArray:",ref)
            XCTAssertEqual(try send(g,same,"hasChanges"),0)
            XCTAssertEqual(try changes(g,same),[])
        }
        let add = try send(g,full,"differenceFromArray:",empty)
        let remove = try send(g,empty,"differenceFromArray:",full)
        for (diff,key,type) in [(add,"insertions",0),(remove,"removals",1)] {
            XCTAssertEqual(try send(g,diff,"hasChanges"),1)
            let list = try send(g,diff,key)
            XCTAssertEqual(try send(g,list,"count"),3)
            let refs = try changes(g,diff)
            XCTAssertEqual(try refs.map { try send(g,$0,"index") },type == 0 ? [0,1,2] : [2,1,0])
            for index in values.indices {
                let change = try send(g,list,"objectAtIndex:",index)
                XCTAssertEqual(try send(g,change,"object"),values[index])
                XCTAssertEqual(try send(g,change,"changeType"),type)
                XCTAssertEqual(try send(g,change,"associatedIndex"),NSNotFound)
            }
        }
    }

    func testMoveInferenceWithDuplicateElementsAndReapplication() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("NSObject"), b = try g.make("NSObject"), c = try g.make("NSObject")
        for moving in [[a],[a,a]] {
            let kept = [b,c,b,c]
            let source = try array(g,moving+kept), target = try array(g,kept+moving)
            let diff = try send(g,target,"differenceFromArray:withOptions:",source,4)
            let edits = try changes(g,diff)
            XCTAssertEqual(edits.count,moving.count*2)
            for edit in edits {
                let index = try send(g,edit,"index"), value = try send(g,edit,"object")
                let removing = try send(g,edit,"changeType") == 1
                let partner = moving.count == 1 ? (removing ? 4 : 0) : NSNotFound
                XCTAssertEqual(try send(g,edit,"associatedIndex"),partner)
                if removing { _ = try send(g,source,"removeObjectAtIndex:",index) }
                else { _ = try send(g,source,"insertObject:atIndex:",value,index) }
            }
            XCTAssertEqual(g.collection.arrays[source],kept+moving)
        }
    }

    func testOmittingInsertedAndRemovedPayloadsIndependently() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        let source = try array(g,[a]), target = try array(g,[b])
        for flags in 0...3 {
            let diff = try send(g,target,"differenceFromArray:withOptions:",source,flags)
            let refs = try changes(g,diff)
            XCTAssertEqual(try refs.map { try send(g,$0,"object") },[flags & 2 == 0 ? a : 0,flags & 1 == 0 ? b : 0])
        }
        XCTAssertThrowsError(try send(g,target,"differenceFromArray:withOptions:",source,8))
        XCTAssertThrowsError(try send(g,target,"differenceFromArray:",a))
    }
}
