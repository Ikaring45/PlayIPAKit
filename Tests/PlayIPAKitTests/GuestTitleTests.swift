import Foundation
import XCTest
@testable import PlayIPAKit
#if os(macOS)
import SwiftUI
import AppKit
#endif

final class GuestTitleTests:XCTestCase {
    func testSwiftTitleDictionary() async throws {
        guard let path = ProcessInfo.processInfo.environment["TITLE_IPA"] else {
            throw XCTSkip("Use the Title workflow to build the Swift guest")
        }
        let source = URL(fileURLWithPath:path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(source)
        XCTAssertEqual(item.bundle,"example.title")
        let copy = library.folder(item.id).appendingPathComponent("app.ipa")
        XCTAssertEqual(try Data(contentsOf:copy),try Data(contentsOf:source))
        let frame = try library.run(item,input:0)
        let screen = try XCTUnwrap(frame.screen)
        let label = try XCTUnwrap(screen.labels.first { !$0.text.isEmpty })
        XCTAssertEqual(label.text,"Title OK")
        XCTAssertEqual(label.rect,[32,180,280,56])
        XCTAssertEqual(label.fontSize,24)
        XCTAssertTrue(label.bold)
        XCTAssertEqual(label.color,"systemBlueColor")
        print("Title guest",frame.steps,label.text,label.fontSize,label.color)
        // The hosted Intel Mac has no usable Metal device for ImageRenderer.
        // Check guest output on both architectures and capture SwiftUI on ARM.
        #if os(macOS) && arch(arm64)
        try await MainActor.run {
            let display = GuestDisplay(screen:screen,tap:{_ in}).frame(width:390,height:844)
            let cg = try XCTUnwrap(ImageRenderer(content:display).cgImage)
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
            try png.write(to:source.deletingLastPathComponent().appendingPathComponent("Title-output.png"))
        }
        #endif
    }
}
