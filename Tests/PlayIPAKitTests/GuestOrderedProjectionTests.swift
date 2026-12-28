import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestOrderedProjectionTests: XCTestCase {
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
