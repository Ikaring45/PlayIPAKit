import XCTest
@testable import PlayIPAKit
#if os(macOS)
import SwiftUI
import AppKit
#endif

final class SwiftGuestTests: XCTestCase {
    func testGuest() async throws {
        guard let path = ProcessInfo.processInfo.environment["SWIFT_GUEST_PATH"] else {
            throw XCTSkip("Use SwiftGuest workflow to compile the guest IPAs")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = Library(root:root)
        for name in ["SwiftTap","Story","Outlet"] {
            let input = URL(fileURLWithPath:path).appendingPathComponent(name+".ipa")
            let app = try store.add(input)
            let initial = try store.run(app,input:0)
            let before = try XCTUnwrap(initial.screen)
            let button = try XCTUnwrap(before.labels.last?.button)
            XCTAssertEqual(before.labels.last?.text,name != "SwiftTap" ? "Press here" : "Swift button")
            if name != "SwiftTap" {
                XCTAssertEqual(before.labels.first?.text,name == "Story" ? "Swift + Storyboard" : "Ready")
                XCTAssertEqual(before.labels.first?.fontSize,25)
                XCTAssertEqual(before.background,"#0F213BFF")
            }
            let session = try XCTUnwrap(initial.session)
            let next = try await session.tap(button)
            let after = try XCTUnwrap(next.screen)
            XCTAssertEqual(after.labels.last?.text,name != "SwiftTap" ? "Storyboard tapped" : "Swift tapped")
            if name == "Outlet" { XCTAssertEqual(after.labels.first?.text,"Action received") }
            XCTAssertGreaterThan(next.steps,initial.steps)
            let copy = store.folder(app.id).appendingPathComponent("app.ipa")
            XCTAssertEqual(try Data(contentsOf:input),try Data(contentsOf:copy))
            print(name,initial.steps,next.steps)
            #if os(macOS)
            try await MainActor.run {
                for (i,screen) in [before,after].enumerated() {
                    let display = GuestDisplay(screen:screen,tap:{_ in}).frame(width:390,height:844)
                    let cg = try XCTUnwrap(ImageRenderer(content:display).cgImage)
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
                    try png.write(to:URL(fileURLWithPath:path).appendingPathComponent("\(name)-\(i).png"))
                }
            }
            #endif
        }
    }

    func testTruncatedNib() {
        for n in 0..<80 {
            XCTAssertThrowsError(try NibArchive(Data("NIBArchive".utf8) + Data(repeating:255,count:n)))
        }
    }
}
