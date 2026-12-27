import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPaintTests:XCTestCase {
    func testRendererBlockAndView() throws {
        guard let path = ProcessInfo.processInfo.environment["PAINT_IPA"] else {
            throw XCTSkip("Use the Paint workflow to build the original guest IPA")
        }
        let source = URL(fileURLWithPath:path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let item = try library.add(source)
        XCTAssertEqual(item.bundle,"example.paint")
        let copy = library.folder(item.id).appendingPathComponent("app.ipa")
        XCTAssertEqual(try Data(contentsOf:copy),try Data(contentsOf:source))
        let frame = try library.run(item,input:0)
        let label = try XCTUnwrap(frame.screen?.labels.first { $0.picture != nil })
        XCTAssertEqual(label.rect,[35,260,320,200])
        let result = try XCTUnwrap(label.picture)
        XCTAssertEqual(result.scale,1)
        let canvas = try XCTUnwrap(GuestRaster(png:result.bytes))
        XCTAssertEqual(canvas.width,160)
        XCTAssertEqual(canvas.height,100)
        var expected = [UInt8]()
        for y in 0..<100 {
            for x in 0..<160 {
                if !(16..<144).contains(x) || !(18..<82).contains(y) { expected += [0,0,0,0] }
                else if y < 50 { expected += [255,0,0,255] }
                else { expected += [0,0,255,255] }
            }
        }
        XCTAssertTrue(canvas.pixels == expected)
        try result.bytes.write(to:source.deletingLastPathComponent().appendingPathComponent("Paint-output.png"))
        print("Verified Paint renderer pixels",canvas.width*canvas.height)
    }
}
