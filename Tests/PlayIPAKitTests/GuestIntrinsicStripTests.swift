import XCTest
import Foundation
@testable import PlayIPAKit

final class GuestIntrinsicStripTests:XCTestCase {
    func testGroupedFramesHonorEachIntrinsicSize() throws {
        let frames = try XCTUnwrap(UIKitGuest.intrinsicStripFrames([[40,20],[61,30],[50,24]],extent:[153,40],axis:0))
        XCTAssertEqual(frames,[[1,10,40,20],[41,5,61,30],[102,8,50,24]])
        let vertical = try XCTUnwrap(UIKitGuest.intrinsicStripFrames([[32,40],[30,40]],extent:[36,81],axis:1))
        XCTAssertEqual(vertical,[[2,0.5,32,40],[3,40.5,30,40]])
    }

    func testRejectsOverflowUnrelatedGeometryAndMissingMetrics() {
        for pair in [[50.0,30.0],[25,10],[-1,16],[48,0],[.nan,20],[48,.infinity],[48,21]] {
            XCTAssertNil(UIKitGuest.intrinsicStripFrames([pair,pair],extent:[98,20],axis:0))
        }
    }

    func testGuestMeasurementLaysOutOnlyVisibleUnconstrainedPeers() throws {
        // ldp d0, d1, [x0, #16] / ret. The guest objects own their sizes.
        var bytes = Data(count:32)
        for var word:UInt32 in [0x6d410400,0xd65f03c0] {
            withUnsafeBytes(of:&word) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments = [(4096,32,8)]
        let bar = try g.make("UIView"), wrapper = try g.make("UIView")
        let items = try (0..<5).map { _ in try g.make("BarItem") }
        g.classes[8192] = "BarItem"
        g.classIDs["BarItem"] = 8192
        g.addedMethods["BarItem"] = ["intrinsicContentSize":4096]
        g.viewFrames[bar] = [0,400,390,48]
        try g.attachView(wrapper,to:bar)
        for item in items {
            try g.attachView(item,to:wrapper)
            g.viewFrames[item] = [0,0,0,0]
            try g.cpu.write(item+16,Int(97.0.bitPattern),8)
            try g.cpu.write(item+24,Int(45.0.bitPattern),8)
        }
        g.attributes[items[2],default:[:]]["setHidden:"] = 1
        g.cpu.x[1] = 37
        g.constraints.groups[wrapper] = [123]
        try g.layoutIntrinsicStrip(bar)
        XCTAssertNil(g.viewFrames[wrapper])
        g.constraints.groups[wrapper] = nil
        g.viewFrames[items[0]] = [2,3,4,5]
        try g.layoutIntrinsicStrip(bar)
        XCTAssertNil(g.viewFrames[wrapper])
        g.viewFrames[items[0]] = [0,0,0,0]
        try g.layoutIntrinsicStrip(bar)
        XCTAssertEqual(g.cpu.x[1],37)
        XCTAssertEqual(g.viewFrames[wrapper],[0,0,390,48])
        XCTAssertEqual(g.viewFrames[items[0]],[1,1.5,97,45])
        XCTAssertEqual(g.viewFrames[items[2]],[0,0,0,0])
        XCTAssertEqual(g.viewFrames[items[4]],[292,1.5,97,45])
    }
}
