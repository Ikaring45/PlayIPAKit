import XCTest
@testable import PlayIPAKit

final class UIKitTests: XCTestCase {
    func testUIKit() async throws {
        guard let path = ProcessInfo.processInfo.environment["IPA_TEST_DIRECTORY"] else {
            throw XCTSkip("Build the UIKit fixtures using the UIKit workflow")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        func run(_ name: String) throws -> Frame {
            let url = URL(fileURLWithPath:path).appendingPathComponent(name + ".ipa")
            let original = try Data(contentsOf:url)
            let item = try library.add(url)
            let saved = library.folder(item.id).appendingPathComponent("app.ipa")
            let result = try library.run(item,input:0)
            XCTAssertEqual(original,try Data(contentsOf:saved))
            return result
        }
        for name in ["Hello13","Hello16"] {
            let frame = try run(name)
            let screen = try XCTUnwrap(frame.screen)
            XCTAssertEqual(frame.value,1)
            XCTAssertEqual(screen.background,"systemBlueColor")
            XCTAssertEqual(screen.labels.first?.text,"Hello from UIKit")
            XCTAssertEqual(screen.labels.first?.alignment,1)
            XCTAssertEqual(screen.labels.first?.color,"whiteColor")
            print(name,frame.steps)
        }
        let tap = try run("Tap")
        let session = try XCTUnwrap(tap.session)
        let id = try XCTUnwrap(tap.screen?.labels.first?.button)
        XCTAssertEqual(tap.screen?.labels.first?.text,"Tap me")
        let after = try await session.tap(id)
        XCTAssertEqual(after.screen?.labels.first?.text,"Tapped!")
        XCTAssertEqual(after.screen?.labels.first?.background,"systemGreenColor")
        XCTAssertGreaterThan(after.steps,tap.steps)
        print("Tap",tap.steps,after.steps)
    }
}
