import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class GuestNetworkSampleTests: XCTestCase {
    func testGuestReadsExamplePageOnlyAfterOptIn() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["NETWORK_IPA"] else {
            throw XCTSkip("Use the Network workflow to build the UIKit guest")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(URL(fileURLWithPath:path))
        guard item.bundle == "example.network" else {
            XCTFail("Expected the Network sample")
            return
        }

        let offline = try library.run(item,input:0)
        let control = try XCTUnwrap(offline.screen).labels.map(\.text)
        XCTAssertTrue(control.contains("HTTPS offline"), "\(control)")
        XCTAssertTrue(control.contains("HTTP offline"), "\(control)")
        print("Network guest, default settings",control)
        guard env["NETWORK_LIVE"] == "1" else { return }

        let frame = try library.run(item,input:0,allowedHosts:["example.com"])
        let screen = try XCTUnwrap(frame.screen)
        let rows = screen.labels.map(\.text)
        print("Network guest",frame.steps,"steps, allowed example.com",rows)
        func verified(_ scheme:String) -> Bool {
            let prefix = scheme + " 200 · Example Domain · "
            return rows.contains { row in
                guard row.hasPrefix(prefix), row.hasSuffix(" B"),
                      let size = Int(row.dropFirst(prefix.count).dropLast(2)) else { return false }
                return (1...65536).contains(size)
            }
        }
        XCTAssertTrue(verified("HTTPS"),"HTTPS response validation failed \(rows)")
        // ATS and redirects are reported distinctly. Neither proves a 200 body.
        let redirect = rows.contains { $0.range(of:"^HTTP 3[0-9]{2} redirect$",options:.regularExpression) != nil }
        XCTAssertTrue(verified("HTTP") || redirect || rows.contains("HTTP blocked by ATS"),
                      "Unexpected cleartext HTTP result \(rows)")
        #if os(macOS)
        if let destination = env["NETWORK_SCREEN"] {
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
