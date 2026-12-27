#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import PlayIPAKit

final class GuestClipRenderingTests: XCTestCase {
    @MainActor
    private static func render(_ screen:GuestScreen) throws -> NSBitmapImageRep {
        let view = GuestDisplay(screen:screen,tap:{ _ in })
            .frame(width:390,height:844)
            .environment(\.layoutDirection,.leftToRight)
            .environment(\.colorScheme,.light)
        let renderer = ImageRenderer(content:view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width,390)
        XCTAssertEqual(image.height,844)
        return NSBitmapImageRep(cgImage:image)
    }

    func testButtonClipsToAncestorAndRestoresFullBackground() async throws {
        try await MainActor.run {
            var button = GuestLabel()
            button.button = 1
            button.background = "#FF0000FF"
            button.rect = [64,342,260,160]
            button.clipRect = [136,382,100,80]
            var screen = GuestScreen()
            screen.background = "#FFFFFFFF"
            screen.labels = [button]
            let clipped = try Self.render(screen)
            screen.labels[0].clipRect = nil
            let restored = try Self.render(screen)

            // Both rectangles are centered vertically. Sample well inside each
            // region so bitmap row order and edge antialiasing do not matter.
            func check(_ bitmap:NSBitmapImageRep,_ x:Int,_ y:Int,red:Bool) throws {
                let color = try XCTUnwrap(bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB))
                let other:CGFloat = red ? 0 : 1
                let location = "pixel (\(x), \(y))"
                XCTAssertEqual(color.alphaComponent,1,accuracy:0.05,location)
                XCTAssertEqual(color.redComponent,1,accuracy:0.05,location)
                XCTAssertEqual(color.greenComponent,other,accuracy:0.05,location)
                XCTAssertEqual(color.blueComponent,other,accuracy:0.05,location)
            }
            for bitmap in [clipped,restored] {
                try check(bitmap,180,422,red:true)
                try check(bitmap,36,422,red:false)
                try check(bitmap,180,320,red:false)
            }
            for (x,y) in [(96,422),(280,422),(180,362),(180,482)] {
                try check(clipped,x,y,red:false)
                try check(restored,x,y,red:true)
            }
        }
    }
}
#endif
