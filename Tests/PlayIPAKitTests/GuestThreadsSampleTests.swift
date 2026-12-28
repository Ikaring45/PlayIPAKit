import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class GuestThreadsSampleTests: XCTestCase {
    func testTwoJoinedGuestThreadsProduceTheLabel() async throws {
        guard let path = ProcessInfo.processInfo.environment["THREADS_IPA"] else {
            throw XCTSkip("Use the Threads workflow to build the UIKit guest")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(URL(fileURLWithPath:path))
        XCTAssertEqual(item.bundle,"example.threads")
        let frame = try library.run(item,input:0)
        XCTAssertGreaterThan(frame.frameworkCalls["_pthread_attr_init"] ?? 0,0)
        XCTAssertEqual(frame.frameworkCalls["_pthread_create"],2)
        XCTAssertEqual(frame.frameworkCalls["_pthread_join"],2)
        let label = try XCTUnwrap(frame.screen?.labels.first { !$0.text.isEmpty })
        XCTAssertEqual(label.text,"Threads OK")
        XCTAssertEqual(label.rect,[32,180,280,56])
        #if os(macOS)
        if let destination = ProcessInfo.processInfo.environment["THREADS_SCREEN"] {
            let screen = try XCTUnwrap(frame.screen)
            try await MainActor.run {
                let view = GuestDisplay(screen:screen,tap:{ _ in }).frame(width:390,height:844)
                let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:destination))
            }
        }
        #endif
        print("Threads guest",frame.steps,"steps, two joined workers,",label.text)
    }
}
