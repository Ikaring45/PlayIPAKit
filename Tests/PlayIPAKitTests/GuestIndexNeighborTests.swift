import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestIndexNeighborTests: XCTestCase {
    private func check(_ g:UIKitGuest,_ set:Int,_ index:Int,
                       greater:Int,atLeast:Int,less:Int,atMost:Int,
                       file:StaticString = #filePath,line:UInt = #line) throws {
        for (selector,expected) in [
            ("indexGreaterThanIndex:",greater), ("indexGreaterThanOrEqualToIndex:",atLeast),
            ("indexLessThanIndex:",less), ("indexLessThanOrEqualToIndex:",atMost)
        ] {
            g.cpu.x[0] = set
            g.cpu.x[2] = index
            try g.dispatch("_objc_msgSend$" + selector)
            XCTAssertEqual(g.cpu.x[0],expected,"\(g.type(set)) \(selector) \(index)",file:file,line:line)
        }
    }

    func testInclusiveAndStrictNeighborsAcrossDisconnectedRanges() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for kind in ["NSIndexSet","NSMutableIndexSet"] {
            let set = try g.make(kind)
            let original = IndexSet([0,1,2,8,9,13])
            g.collection.indexSets[set] = original
            try check(g,set,0,greater:1,atLeast:0,less:NSNotFound,atMost:0)
            try check(g,set,1,greater:2,atLeast:1,less:0,atMost:1)
            try check(g,set,2,greater:8,atLeast:2,less:1,atMost:2)
            try check(g,set,5,greater:8,atLeast:8,less:2,atMost:2)
            try check(g,set,8,greater:9,atLeast:8,less:2,atMost:8)
            try check(g,set,9,greater:13,atLeast:9,less:8,atMost:9)
            try check(g,set,13,greater:NSNotFound,atLeast:13,less:9,atMost:13)
            XCTAssertEqual(g.collection.indexSets[set],original)
        }
    }

    func testEmptySetAndSearchBoundaries() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for kind in ["NSIndexSet","NSMutableIndexSet"] {
            let set = try g.make(kind)
            g.collection.indexSets[set] = IndexSet()
            for index in [0,NSNotFound] {
                try check(g,set,index,greater:NSNotFound,atLeast:NSNotFound,less:NSNotFound,atMost:NSNotFound)
            }
            g.collection.indexSets[set] = IndexSet(integer:7)
            try check(g,set,0,greater:7,atLeast:7,less:NSNotFound,atMost:NSNotFound)
            try check(g,set,7,greater:NSNotFound,atLeast:7,less:NSNotFound,atMost:7)
            for index in [8,NSNotFound-1,NSNotFound] {
                try check(g,set,index,greater:NSNotFound,atLeast:NSNotFound,less:7,atMost:7)
            }
            try check(g,set,-1,greater:NSNotFound,atLeast:NSNotFound,less:NSNotFound,atMost:NSNotFound)
        }
    }
}
