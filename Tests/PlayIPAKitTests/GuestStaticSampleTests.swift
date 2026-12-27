import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStaticSampleTests: XCTestCase {
    func testOptimizedIntegerArrayInSwiftGuest() throws {
        guard let path = ProcessInfo.processInfo.environment["STATIC_IPA"] else {
            throw XCTSkip("Use the Static workflow to build the Swift guest")
        }
        let source = URL(fileURLWithPath:path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(source)
        XCTAssertEqual(item.bundle,"example.static")
        let frame = try library.run(item,input:0)
        let calls = frame.frameworkCalls["_swift_initStaticObject"] ?? 0
        XCTAssertGreaterThan(calls,0)
        let label = try XCTUnwrap(frame.screen?.labels.first { !$0.text.isEmpty })
        XCTAssertEqual(label.text,"Static OK")
        XCTAssertEqual(label.rect,[32,180,280,56])
        print("Static guest",frame.steps,"steps,",calls,"static initializations,",label.text)
    }
}
