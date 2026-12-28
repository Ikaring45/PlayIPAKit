import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestMatchingTests: XCTestCase {
    func testGuestRangesUseUTF16AndKeepUnmatchedGroups() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let pattern = try g.modelText("(a)(b)?"), input = try g.modelText("🐦a ab")
        cpu.x[3] = 0
        cpu.x[4] = 0
        XCTAssertTrue(try g.foundation("regularExpressionWithPattern:options:error:",0,"NSRegularExpression",pattern))
        let expr = cpu.x[0]
        func search(_ name:String,_ start:Int = 0,_ length:Int = 6) throws -> Int {
            cpu.x[3] = 0
            cpu.x[4] = start
            cpu.x[5] = length
            let handled = try g.foundation(name+"InString:options:range:",expr,"NSRegularExpression",input)
            XCTAssertTrue(handled)
            return cpu.x[0]
        }
        XCTAssertEqual(try search("numberOfMatches"),2)
        XCTAssertEqual(try search("rangeOfFirstMatch"),2)
        XCTAssertEqual(cpu.x[1],1)
        let list = try search("matches")
        let refs = try XCTUnwrap(g.collection.arrays[list])
        XCTAssertEqual(refs.count,2)
        let first = try XCTUnwrap(refs.first)
        XCTAssertTrue(try g.foundation("numberOfRanges",first,"NSTextCheckingResult",0))
        XCTAssertEqual(cpu.x[0],3)
        XCTAssertTrue(try g.foundation("rangeAtIndex:",first,"NSTextCheckingResult",2))
        XCTAssertEqual(cpu.x[0],NSNotFound)
        XCTAssertEqual(cpu.x[1],0)
        XCTAssertThrowsError(try g.foundation("rangeAtIndex:",first,"NSTextCheckingResult",3))
        let second = try search("firstMatch",3,3)
        XCTAssertTrue(try g.foundation("range",second,"NSTextCheckingResult",0))
        XCTAssertEqual(cpu.x[0],4)
        XCTAssertEqual(cpu.x[1],2)
        XCTAssertTrue(try g.foundation("rangeAtIndex:",second,"NSTextCheckingResult",2))
        XCTAssertEqual(cpu.x[0],5)
        XCTAssertEqual(cpu.x[1],1)
        XCTAssertEqual(try search("firstMatch",0,2),0)
        let empty = try search("matches",0,2)
        XCTAssertEqual(g.collection.arrays[empty],[])
        XCTAssertThrowsError(try search("matches",1,Int.max))
        g.stringValues[input] = String(repeating:"a",count:1025)
        XCTAssertThrowsError(try search("matches",0,1025))
    }
}
