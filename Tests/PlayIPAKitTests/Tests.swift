import XCTest
@testable import PlayIPAKit

final class Tests: XCTestCase {
    func testLifecycle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Prism", withExtension: "ipa"))
        let app = try library.add(url)
        XCTAssertEqual(app.name, "Prism")
        let saved = try XCTUnwrap(Library(root: root).list().first)
        let frame = try library.run(saved, input: 0)
        XCTAssertEqual(frame.value, 42)
        XCTAssertEqual(frame.steps, 131076)
        XCTAssertEqual(Array(frame.pixels.prefix(8)), [0,0,104,255,129,0,104,255])
        XCTAssertNotEqual(try library.run(saved, input: 255).pixels, frame.pixels)
        try library.remove(saved)
        XCTAssertTrue(try library.list().isEmpty)
        XCTAssertThrowsError(try Interpreter.run(Data()))
    }
}
