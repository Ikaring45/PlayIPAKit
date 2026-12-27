import XCTest
@testable import PlayIPAKit
#if os(macOS)
import SwiftUI
import AppKit
#endif

final class ModernTests: XCTestCase {
    func testInterpretedApps() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MODERN_IPAS"] else {
            throw XCTSkip("Run Modern to build iOS apps and render their guest screens")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = Library(root:root)
        let expected: [String:[[String]]] = [
            "Panel":[["Hello, world!","Continue"],["Welcome back","Reset"],["Hello, world!","Continue"]],
            "Welcome":[["Hello, world!"]],
            "Greeting":[["Hello from SwiftUI"]],
            "Switcher":[["Off"],["On"],["Off"]],
            "SceneDemo":[["Scene connected"],["Scene tapped"]],
            "Layout":[["Ready","Press here"],["Action received","Storyboard tapped"]]
        ]
        for name in expected.keys.sorted() {
            let url = URL(fileURLWithPath:folder).appendingPathComponent(name + ".ipa")
            let item = try store.add(url)
            let saved = try XCTUnwrap(Library(root:root).list().first { $0.id == item.id })
            var frame = try store.run(saved,input:0)
            for (index,text) in try XCTUnwrap(expected[name]).enumerated() {
                if index > 0 {
                    let id = try XCTUnwrap(frame.screen?.labels.last?.button)
                    let session = try XCTUnwrap(frame.session)
                    let previous = frame.steps
                    frame = try await session.tap(id)
                    XCTAssertGreaterThan(frame.steps,previous)
                }
                let screen = try XCTUnwrap(frame.screen)
                XCTAssertEqual(screen.labels.map(\.text),text,name)
                if name == "Layout" {
                    XCTAssertEqual(try screen.rectangles(width:390,height:844),[[20,334,350,48],[32,406,326,58]])
                    XCTAssertEqual(try screen.rectangles(width:768,height:1024),[[20,424,728,48],[32,496,704,58]])
                }
                print(name,frame.steps,screen.labels.map(\.text))
                #if os(macOS)
                for size in name == "Layout" ? [CGSize(width:390,height:844),CGSize(width:768,height:1024)] : [CGSize(width:390,height:844)] {
                    try await MainActor.run {
                        let view = GuestDisplay(screen:screen,tap:{_ in}).frame(width:size.width,height:size.height)
                        let cg = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                        let png = try XCTUnwrap(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
                        let filename = "\(name)-\(Int(size.width))-\(index).png"
                        try png.write(to:URL(fileURLWithPath:folder).appendingPathComponent(filename))
                    }
                }
                #endif
            }
            let copy = store.folder(item.id).appendingPathComponent("app.ipa")
            XCTAssertEqual(try Data(contentsOf:url),try Data(contentsOf:copy))
        }
    }
}
