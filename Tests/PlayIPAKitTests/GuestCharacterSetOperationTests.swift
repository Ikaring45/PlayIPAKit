import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCharacterSetOperationTests:XCTestCase {
    private func send(_ g:UIKitGuest,_ object:Int,_ selector:String,_ arg:Int) throws {
        g.cpu.x[0] = object
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
    }

    func testUnionAndIntersectionPreserveArgument() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let lhs = try g.make("NSMutableCharacterSet")
        g.collection.characterSets[lhs] = .whitespaces
        try send(g,g.make("NSCharacterSet"),"characterSetWithCharactersInString:",g.modelText("雪🚃"))
        let rhs = g.cpu.x[0]
        XCTAssertTrue(g.collection.characterSets[rhs]?.contains("🚃") == true)
        try send(g,lhs,"formUnionWithCharacterSet:",rhs)
        XCTAssertTrue(g.collection.characterSets[lhs]?.contains(" ") == true)
        XCTAssertTrue(g.collection.characterSets[lhs]?.contains("🚃") == true)
        XCTAssertFalse(g.collection.characterSets[rhs]?.contains(" ") == true)
        try send(g,lhs,"formIntersectionWithCharacterSet:",rhs)
        XCTAssertEqual(g.collection.characterSets[lhs],g.collection.characterSets[rhs])
        try send(g,lhs,"copyWithZone:",0)
        let copy = g.cpu.x[0]
        XCTAssertEqual(g.type(copy),"NSCharacterSet")
        try send(g,lhs,"invert",0)
        XCTAssertFalse(g.collection.characterSets[lhs]?.contains("雪") == true)
        XCTAssertTrue(g.collection.characterSets[lhs]?.contains(" ") == true)
        XCTAssertTrue(g.collection.characterSets[copy]?.contains("雪") == true)
        XCTAssertThrowsError(try send(g,lhs,"formUnionWithCharacterSet:",0))
        XCTAssertThrowsError(try send(g,rhs,"formUnionWithCharacterSet:",lhs))
    }

    func testUnicodeRangesUseScalarValuesAndCheckBounds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let set = try g.make("NSMutableCharacterSet")
        g.cpu.x[3] = 2
        try send(g,set,"addCharactersInRange:",0x1f682)
        XCTAssertTrue(g.collection.characterSets[set]?.contains("🚃") == true)
        try send(g,set,"removeCharactersInString:",g.modelText("🚃"))
        XCTAssertFalse(g.collection.characterSets[set]?.contains("🚃") == true)
        try send(g,set,"addCharactersInString:",g.modelText("🚃"))
        g.cpu.x[3] = 1
        try send(g,set,"removeCharactersInRange:",0x1f682)
        XCTAssertTrue(g.collection.characterSets[set]?.contains("🚃") == true)
        XCTAssertFalse(g.collection.characterSets[set]?.contains("🚂") == true)
        g.cpu.x[3] = 0x802
        try send(g,set,"characterSetWithRange:",0xd7ff)
        let split = try XCTUnwrap(g.collection.characterSets[g.cpu.x[0]])
        XCTAssertTrue(split.contains(try XCTUnwrap(Unicode.Scalar(0xd7ff))))
        XCTAssertTrue(split.contains(try XCTUnwrap(Unicode.Scalar(0xe000))))
        g.cpu.x[3] = Int.max
        XCTAssertThrowsError(try send(g,set,"addCharactersInRange:",1))
    }

    func testScopedCharacterSearchReturnsUTF16Offsets() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let s = try g.modelText("雪🚃 雪 雪")
        let set = try g.make("NSCharacterSet")
        g.collection.characterSets[set] = CharacterSet(charactersIn:"雪")
        let selector = "rangeOfCharacterFromSet:options:range:"
        g.cpu.x[3] = Int(NSString.CompareOptions.backwards.rawValue)
        g.cpu.x[4] = 0
        g.cpu.x[5] = 6
        try send(g,s,selector,set)
        XCTAssertEqual(g.cpu.x[0],4)
        XCTAssertEqual(g.cpu.x[1],1)
        g.cpu.x[4] = 1
        g.cpu.x[5] = 3
        try send(g,s,selector,set)
        XCTAssertEqual(g.cpu.x[0],NSNotFound)
        XCTAssertEqual(g.cpu.x[1],0)
        g.cpu.x[5] = Int.max
        XCTAssertThrowsError(try send(g,s,selector,set))
    }
}
