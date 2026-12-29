import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPointerKeyTests: XCTestCase {
    @discardableResult
    private func send(_ g: UIKitGuest, _ receiver: Int, _ selector: String,
                      _ first: Int = 0, _ second: Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testDistinctPointersAndReboxedLookups() throws {
        let g = try UIKitGuest(MachImage(Data(count: 32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSValue"
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        for selector in ["valueWithNonretainedObject:", "valueWithPointer:"] {
            let map = try g.make("NSMutableDictionary")
            let keyA = try send(g, 8192, selector, a)
            let keyB = try send(g, 8192, selector, b)
            try send(g, map, "setObject:forKeyedSubscript:", first, keyA)
            XCTAssertEqual(try send(g, map, "objectForKeyedSubscript:", keyB), 0)
            try send(g, map, "setObject:forKeyedSubscript:", second, keyB)
            let again = try send(g, 8192, selector, a)
            XCTAssertNotEqual(again, keyA)
            XCTAssertEqual(try send(g, map, "objectForKey:", again), first)
            XCTAssertEqual(try send(g, map, "objectForKey:", keyB), second)
            try send(g, map, "setObject:forKey:", second, again)
            XCTAssertEqual(try send(g, map, "count"), 2)
            XCTAssertEqual(try send(g, map, "objectForKey:", keyA), second)
        }
    }

    func testPointerKeyIsDistinctFromStringAndNumberKeys() throws {
        let g = try UIKitGuest(MachImage(Data(count: 32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSValue"
        g.image.imports[8200] = "_OBJC_CLASS_$_NSNumber"
        let map = try g.make("NSMutableDictionary")
        let address = try g.make("NSObject")
        let pointer = try send(g, 8192, "valueWithPointer:", address)
        let number = try send(g, 8200, "numberWithInteger:", address)
        let name = try g.make("NSString"), digits = try g.make("NSString")
        g.stringValues[name] = "NSValue"
        g.stringValues[digits] = String(address)
        let keys = [pointer, number, name, digits]
        for key in keys { try send(g, map, "setObject:forKey:", key, key) }
        XCTAssertEqual(try send(g, map, "count"), keys.count)
        for key in keys { XCTAssertEqual(try send(g, map, "objectForKey:", key), key) }
    }
}
