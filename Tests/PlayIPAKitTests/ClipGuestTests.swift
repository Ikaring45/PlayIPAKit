import Foundation
import XCTest
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import PlayIPAKit

final class ClipGuestTests: XCTestCase {
    func testClipIPA() async throws {
        guard let path = ProcessInfo.processInfo.environment["CLIP_IPA"], !path.isEmpty else {
            throw XCTSkip("Set CLIP_IPA to the original Clip.ipa built by the Clip workflow")
        }
        let source = URL(fileURLWithPath:path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(source)
        XCTAssertEqual(item.bundle,"example.clip")
        let saved = library.folder(item.id).appendingPathComponent("app.ipa")
        XCTAssertEqual(try Data(contentsOf:saved),try Data(contentsOf:source))

        let first = try library.run(item,input:0)
        let session = try XCTUnwrap(first.session)
        let initial = try XCTUnwrap(first.screen)
        let id = try XCTUnwrap(initial.labels.compactMap { $0.button }.first)
        let second = try await session.tap(id)
        let expanded = try XCTUnwrap(second.screen)
        let third = try await session.tap(id)
        let restored = try XCTUnwrap(third.screen)
        XCTAssertGreaterThan(second.steps,first.steps)
        XCTAssertGreaterThan(third.steps,second.steps)
        let full = [32.0,386,326,72], masked = [96.0,386,198,72]
        for (screen,clipped) in [(initial,true),(expanded,false),(restored,true)] {
            let button = try XCTUnwrap(screen.labels.first { $0.button == id })
            XCTAssertEqual(button.rect,full)
            XCTAssertEqual(button.visibleRect,clipped ? masked : full)
            XCTAssertEqual(button.text,clipped ? "Show full width" : "Clip to parent")
        }
        #if os(macOS)
        let directory = source.deletingLastPathComponent()
        try await MainActor.run {
            for (screen,name,clipped) in [(initial,"Clip-masked",true),(expanded,"Clip-full",false)] {
                let view = GuestDisplay(screen:screen,tap:{ _ in })
                    .frame(width:390,height:844)
                    .environment(\.layoutDirection,.leftToRight)
                    .environment(\.colorScheme,.light)
                let renderer = ImageRenderer(content:view)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(image.width,390)
                XCTAssertEqual(image.height,844)
                let bitmap = NSBitmapImageRep(cgImage:image)
                let png = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
                try png.write(to:directory.appendingPathComponent(name+".png"))
                // Sample both edges and the inner band, away from the title.
                let raster = try GuestTestRaster(image)
                for x in [31,32,64,95,96,106,284,293,294,326,357,358] {
                    let pixel = raster.color(x,422)
                    let white = clipped ? (x < 96 || x >= 294) : (x < 32 || x >= 358)
                    XCTAssertEqual(pixel.redComponent,white ? 1 : 0.0625,accuracy:0.06,"\(name) x=\(x)")
                    XCTAssertEqual(pixel.greenComponent,white ? 1 : 0.3125,accuracy:0.06,"\(name) x=\(x)")
                    XCTAssertEqual(pixel.blueComponent,white ? 1 : 0.75,accuracy:0.06,"\(name) x=\(x)")
                }
            }
        }
        #endif
    }
}
