import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class GuestTasksSampleTests: XCTestCase {
    func testMainActorTaskResumesAfterYieldAndUpdatesLabel() async throws {
        guard let path = ProcessInfo.processInfo.environment["TASKS_IPA"] else {
            throw XCTSkip("Use the Tasks workflow to build the Swift concurrency guest")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(URL(fileURLWithPath:path))
        XCTAssertEqual(item.bundle,"example.tasks")
        let frame = try library.run(item,input:0)
        let starts = frame.frameworkCalls["_swift_task_create"] ?? 0
        let switches = frame.frameworkCalls["_swift_task_switch"] ?? 0
        let yields = frame.frameworkCalls.filter { $0.key.hasSuffix("5yieldyyYaFZ") }.values.reduce(0,+)
        XCTAssertEqual(starts,1)
        XCTAssertGreaterThanOrEqual(switches,1)
        XCTAssertEqual(yields,1)
        let label = try XCTUnwrap(frame.screen?.labels.first { !$0.text.isEmpty })
        XCTAssertEqual(label.text,"Tasks OK")
        XCTAssertEqual(label.rect,[32,180,280,56])
        #if os(macOS)
        if let destination = ProcessInfo.processInfo.environment["TASKS_SCREEN"] {
            let screen = try XCTUnwrap(frame.screen)
            try await MainActor.run {
                let view = GuestDisplay(screen:screen,tap:{ _ in }).frame(width:390,height:844)
                let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:destination))
            }
        }
        #endif
        print("Tasks guest",frame.steps,"steps, creates",starts,"switches",switches,"yields",yields,label.text)
    }
}
