import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class GuestPostSampleTests: XCTestCase {
    func testGuestPostsOnlyWithExplicitPermission() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["POST_IPA"] else {
            throw XCTSkip("Use the Post workflow to build the UIKit guest")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(URL(fileURLWithPath:path))
        guard item.bundle == "example.post" else {
            XCTFail("Expected the Post sample")
            return
        }

        let offline = try library.run(item,input:0)
        let control = try XCTUnwrap(offline.screen).labels.map(\.text)
        XCTAssertTrue(control.contains("POST offline"), "\(control)")
        let readOnly = try library.run(item,input:0,allowedHosts:["httpbin.org"])
        let blocked = try XCTUnwrap(readOnly.screen).labels.map(\.text)
        XCTAssertTrue(blocked.contains("POST not permitted"), "\(blocked)")
        print("Post guest, offline and read-only",control,blocked)
        guard env["POST_LIVE"] == "1" else { return }

        let frame = try library.run(item,input:0,allowedHosts:["httpbin.org"],allowPOST:true)
        let screen = try XCTUnwrap(frame.screen)
        let rows = screen.labels.map(\.text)
        print("Post guest",frame.steps,"steps, allowed httpbin.org",rows)
        let prefix = "POST 200 · Echo verified · "
        let verified = rows.contains { row in
            guard row.hasPrefix(prefix), row.hasSuffix(" B"),
                  let size = Int(row.dropFirst(prefix.count).dropLast(2)) else { return false }
            return (1...65536).contains(size)
        }
        XCTAssertTrue(verified,"HTTPS POST echo failed \(rows)")
        #if os(macOS)
        if let destination = env["POST_SCREEN"] {
            try await MainActor.run {
                let view = GuestDisplay(screen:screen,tap:{ _ in }).frame(width:390,height:844)
                let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
                try png.write(to:URL(fileURLWithPath:destination))
            }
        }
        #endif
    }
}
