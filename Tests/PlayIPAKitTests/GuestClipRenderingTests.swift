#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import PlayIPAKit

// Sample explicitly converted RGBA bytes. NSBitmapImageRep.colorAt can apply
// a device color profile again when the test runner has a virtual display.
struct GuestTestRaster {
    let width:Int
    let pixels:[UInt8]
    init(_ image:CGImage) throws {
        width = image.width
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,
                                              bytesPerRow:image.width*4,space:space,bitmapInfo:flags))
        context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        let raw = try XCTUnwrap(context.data)
        pixels = Array(UnsafeBufferPointer(start:raw.assumingMemoryBound(to:UInt8.self),count:image.width*image.height*4))
    }

    func color(_ x:Int,_ y:Int) -> (redComponent:CGFloat,greenComponent:CGFloat,blueComponent:CGFloat,alphaComponent:CGFloat) {
        let start = 4*(width*y+x)
        func component(_ offset:Int) -> CGFloat { CGFloat(pixels[start+offset])/255 }
        return (component(0),component(1),component(2),component(3))
    }
}

final class GuestClipRenderingTests: XCTestCase {
    @MainActor
    private static func render(_ screen:GuestScreen) throws -> GuestTestRaster {
        let view = GuestDisplay(screen:screen,tap:{ _ in })
            .frame(width:390,height:844)
            .environment(\.layoutDirection,.leftToRight)
            .environment(\.colorScheme,.light)
        let renderer = ImageRenderer(content:view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width,390)
        XCTAssertEqual(image.height,844)
        return try GuestTestRaster(image)
    }

    func testButtonClipsToAncestorAndRestoresFullBackground() async throws {
        #if arch(x86_64)
        // The hosted Intel image aborts inside MTLLoader before a bitmap is
        // returned. The macOS arm64 Check job still runs the pixel assertions.
        if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" {
            throw XCTSkip("Hosted Intel runner has no Metal target for ImageRenderer")
        }
        #endif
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
            func check(_ bitmap:GuestTestRaster,_ x:Int,_ y:Int,red:Bool) throws {
                let color = bitmap.color(x,y)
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
