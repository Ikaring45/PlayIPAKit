import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class GuestRecordsSampleTests: XCTestCase {
    func testGuestRecordsAcrossFourContexts() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDS_IPA"] else {
            throw XCTSkip("Use the Records workflow to build the Core Data guest")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(URL(fileURLWithPath:path))
        XCTAssertEqual(item.bundle,"example.records")
        let frame = try library.run(item,input:0)
        let label = try XCTUnwrap(frame.screen?.labels.first { !$0.text.isEmpty })
        XCTAssertEqual(label.text,"Records OK")
        XCTAssertEqual(label.rect,[32,180,280,56])
        #if os(macOS)
        if let path = ProcessInfo.processInfo.environment["RECORDS_SCREEN"] {
            let screen = try XCTUnwrap(frame.screen)
            try await MainActor.run {
                let view = GuestDisplay(screen:screen,tap:{ _ in }).frame(width:390,height:844)
                let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:path))
            }
        }
        #endif
        print("Records guest",frame.steps,"steps, four contexts,",label.text)
    }
}
