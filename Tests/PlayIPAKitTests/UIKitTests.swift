import XCTest
#if os(macOS)
import SwiftUI
import AppKit
#endif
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
        #if os(macOS)
        let screens = try [run("Hello16"),tap,after].map { try XCTUnwrap($0.screen) }
        try await MainActor.run {
            for (index,screen) in screens.enumerated() {
                let display = GuestDisplay(screen:screen,tap:{ _ in }).frame(width:390,height:844)
                let image = try XCTUnwrap(ImageRenderer(content:display).cgImage)
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:path).appendingPathComponent("screen-\(index).png"))
            }
        }
        #endif
    }
}

