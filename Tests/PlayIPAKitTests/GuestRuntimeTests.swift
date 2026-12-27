import XCTest
@testable import PlayIPAKit

final class GuestRuntimeTests: XCTestCase {
    private func guest() throws -> UIKitGuest {
        // Empty image with no load commands, used only for guest memory tests.
        try UIKitGuest(MachImage(Data(count:32)))
    }

    func testGuestStringsAndDefaults() throws {
        let runtime = try guest()
        for string in ["", "日本語", "Niigata Station", "A longer string in the guest"] {
            let pair = try runtime.encodeString(string)
            XCTAssertEqual(try runtime.swiftString(pair.0,pair.1),string)
        }
        let key = try runtime.make("test-key")
        let defaults = try runtime.make("NSUserDefaults")
        runtime.cpu.x[3] = key
        XCTAssertTrue(try runtime.foundation("setInteger:forKey:",defaults,"NSUserDefaults",42))
        XCTAssertTrue(try runtime.foundation("integerForKey:",defaults,"NSUserDefaults",key))
        XCTAssertEqual(runtime.cpu.x[0],42)
        let other = try guest()
        let otherKey = try other.make("test-key")
        let otherDefaults = try other.make("NSUserDefaults")
        XCTAssertTrue(try other.foundation("integerForKey:",otherDefaults,"NSUserDefaults",otherKey))
        XCTAssertEqual(other.cpu.x[0],0)
    }

    func testAllocationAndUnsupportedType() throws {
        let runtime = try guest()
        let p = try runtime.cpu.reserve(65)
        try runtime.cpu.write(p+64,123,1)
        XCTAssertEqual(try runtime.cpu.read(p+64,1),123)
        try runtime.cpu.release(p)
        XCTAssertThrowsError(try runtime.cpu.release(p))
        XCTAssertThrowsError(try runtime.cpu.reserve(-1))
        XCTAssertThrowsError(try runtime.cpu.reserve(Int.max))
        XCTAssertThrowsError(try runtime.swiftCall("_$ss018_bridgeAnyObjectToB0yypyXlSgF"))
    }
}
