import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCacheTests:XCTestCase {
    func testNameIsCopiedAndLimitsAreIndependentOfTheName() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cache = try g.make("NSCache"), original = try g.make("NSString")
        g.stringValues[original] = "images"
        func send(_ selector:String,_ value:Int = 0) throws -> Int {
            g.cpu.x[0] = cache
            g.cpu.x[2] = value
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try g.text(send("name")),"")
        _ = try send("setName:",original)
        g.stringValues[original] = "later"
        _ = try send("setCountLimit:",2)
        _ = try send("setTotalCostLimit:",4)
        XCTAssertEqual(try send("countLimit"),2)
        XCTAssertEqual(try send("totalCostLimit"),4)
        XCTAssertEqual(try g.text(send("name")),"images")
        XCTAssertThrowsError(try send("setCountLimit:",-1))
    }

    func testCostReplacementEvictionAndRemoval() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cache = try g.make("NSCache"), value = try g.make("NSObject")
        let keys = try (0..<4).map { _ in try g.make("NSObject") }
        func send(_ name:String,_ arg:Int) throws {
            XCTAssertTrue(try g.foundation(name,cache,"NSCache",arg))
        }
        func store(_ i:Int,_ cost:Int) throws {
            g.cpu.x[3] = keys[i]
            g.cpu.x[4] = cost
            try send("setObject:forKey:cost:",value)
        }
        try send("setTotalCostLimit:",6)
        try store(0,5)
        try store(0,2)
        try store(1,4)
        try store(2,9)
        XCTAssertEqual(g.collection.dictionaries[cache]?.count,2)
        XCTAssertEqual(g.attributes[cache]?["cacheCost"],6)
        try send("removeObjectForKey:",keys[1])
        XCTAssertEqual(g.attributes[cache]?["cacheCost"],2)
        try store(3,6)
        XCTAssertEqual(g.collection.dictionaries[cache]?.count,1)
        try send("objectForKey:",keys[3])
        XCTAssertEqual(g.cpu.x[0],value)
        try send("setTotalCostLimit:",0)
        try store(1,Int.max)
        XCTAssertEqual(g.attributes[cache]?["cacheCost"],Int.max)
        try store(2,0)
        try send("setCountLimit:",1)
        XCTAssertEqual(g.collection.dictionaries[cache]?.count,1)
        try send("removeAllObjects",0)
        XCTAssertNil(g.attributes[cache]?["cacheCost"])
        XCTAssertNil(g.collection.cacheCosts[cache])
        XCTAssertEqual(g.collection.dictionaries[cache]?.count,0)
    }
}
