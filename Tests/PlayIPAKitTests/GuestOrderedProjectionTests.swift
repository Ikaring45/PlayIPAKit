import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestOrderedProjectionTests: XCTestCase {
    func testMutableOrderedSetRemovesByIndexWithoutChangingSnapshot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let set = try g.make("NSMutableOrderedSet")
        let values = try ["first","middle","last"].map { try g.modelText($0) }
        g.collection.arrays[set] = values
        XCTAssertTrue(try g.foundation("array",set,"NSMutableOrderedSet",0))
        let copy = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("removeObjectAtIndex:",set,"NSMutableOrderedSet",1))
        XCTAssertThrowsError(try g.foundation("removeObjectAtIndex:",set,"NSMutableOrderedSet",2))
        XCTAssertEqual(g.collection.arrays[set],[values[0],values[2]])
        XCTAssertEqual(g.collection.arrays[copy],values)
    }

    func testOrderedSetAlgebraPreservesLeftOrderAndAppendsOnlyNewValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let l = try g.make("NSMutableOrderedSet"), r = try g.make("NSOrderedSet")
        let a = try g.modelText("a"), b = try g.modelText("b"), c = try g.modelText("c")
        let equalB = try g.modelText("b")
        g.collection.arrays[l] = [b,a]
        g.collection.arrays[r] = [c,equalB]
        func send(_ selector:String) throws {
            XCTAssertTrue(try g.foundation(selector,l,"NSMutableOrderedSet",r))
        }
        try send("unionOrderedSet:")
        XCTAssertEqual(g.collection.arrays[l],[b,a,c])
        try send("intersectOrderedSet:")
        XCTAssertEqual(g.collection.arrays[l],[b,c])
        try send("isEqualToOrderedSet:")
        XCTAssertEqual(g.cpu.x[0],0)
        try send("isSubsetOfOrderedSet:")
        XCTAssertEqual(g.cpu.x[0],1)
        try send("intersectsOrderedSet:")
        XCTAssertEqual(g.cpu.x[0],1)
        try send("minusOrderedSet:")
        XCTAssertEqual(g.collection.arrays[l],[])
        XCTAssertEqual(g.collection.arrays[r],[c,equalB])
    }

    func testOrderedSetProjectionOmitsMissingValuesAndPreservesFirstOccurrence() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let key = try g.modelText("name")
        let one = try g.modelText("one"), two = try g.modelText("two"), duplicate = try g.modelText("one")
        let rows = try [one,0,two,duplicate].map { value -> Int in
            let row = try g.make("NSDictionary")
            g.collection.dictionaries[row] = value == 0 ? [:] : ["sname":value]
            return row
        }
        for kind in ["NSOrderedSet","NSMutableOrderedSet","NSArray"] {
            let source = try g.make(kind)
            g.collection.arrays[source] = rows
            XCTAssertTrue(try g.foundation("valueForKey:",source,kind,key))
            let result = g.cpu.x[0]
            if kind == "NSArray" {
                XCTAssertEqual(g.type(result),"NSArray")
                XCTAssertEqual(g.type(g.ui.nullObject),"NSNull")
                XCTAssertEqual(g.collection.arrays[result],[one,g.ui.nullObject,two,duplicate])
            } else {
                XCTAssertEqual(g.type(result),"NSOrderedSet")
                XCTAssertEqual(g.collection.arrays[result],[one,two])
                XCTAssertEqual(g.ui.nullObject,0)
            }
            XCTAssertEqual(g.collection.arrays[source],rows)
        }
    }
}
