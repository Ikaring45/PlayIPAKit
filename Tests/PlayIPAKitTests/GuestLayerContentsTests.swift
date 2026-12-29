import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLayerContentsTests:XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ name:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    private func bitmap(_ g:UIKitGuest) throws -> Int {
        var raster = try XCTUnwrap(GuestRaster(width:2,height:1))
        raster.pixels = [255,0,0,255,0,0,255,128]
        return try g.registerPicture(raster,scale:1)
    }

    func testContentsGravityStringConstantsCompareByValue() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CALayer")
        g.image.imports[8192] = "_kCAGravityResize"
        g.image.imports[8200] = "_kCAGravityResizeAspectFill"
        let first = try send(g,layer,"contentsGravity")
        XCTAssertEqual(try send(g,8192,"isEqual:",first),1)
        XCTAssertEqual(try send(g,first,"isEqual:",8200),0)
        try send(g,layer,"setContentsGravity:",8200)
        let value = try send(g,layer,"contentsGravity")
        XCTAssertEqual(try g.text(value),"resizeAspectFill")
        XCTAssertEqual(try send(g,value,"isEqual:",g.modelText("resizeAspectFill")),1)
    }

    func testGuestImageReportsStraightRGBAAndRetainsColorSpace() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let image = try send(g,bitmap(g),"CGImage")
        g.cpu.x[0] = image
        try g.dispatch("_CGImageGetAlphaInfo")
        XCTAssertEqual(g.cpu.x[0],3)
        g.cpu.x[0] = image
        try g.dispatch("_CGImageGetColorSpace")
        let space = g.cpu.x[0]
        try g.dispatch("_CGColorSpaceGetModel")
        XCTAssertEqual(g.cpu.x[0],1)
        g.cpu.x[0] = image
        try g.dispatch("_CGImageGetColorSpace")
        XCTAssertEqual(g.cpu.x[0],space)
    }

    func testBackingContentsRequiresPixelsAndCanBeCleared() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        g.viewFrames[root] = [0,0,60,80]
        try send(g,backing,"setContents:",g.make("CGImage"))
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        let ref = try bitmap(g), image = try send(g,ref,"CGImage")
        try send(g,backing,"setContents:",image)
        let result = try g.displayedLabels(in:root)
        XCTAssertEqual(result.count,1)
        let row = try XCTUnwrap(result.first)
        XCTAssertEqual(row.rect,[0,0,60,80])
        XCTAssertEqual(row.picture?.bytes,g.pictures[ref]?.bytes)
        XCTAssertTrue(row.accessibilityHidden)
        try send(g,backing,"setContents:",0)
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
    }

    func testOnlySameBackingIsDeduplicated() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), view = try g.make("UIImageView"), ref = try bitmap(g)
        g.viewFrames[view] = [15,10,90,40]
        try send(g,view,"setImage:",ref)
        try g.attachView(view,to:root)
        let backing = try g.backingLayer(view)
        try send(g,backing,"setContents:",ref)
        let layer = try g.make("CALayer")
        g.viewFrames[layer] = [0,5,20,10]
        try send(g,layer,"setContents:",ref)
        try send(g,backing,"addSublayer:",layer)
        let rows = try g.displayedLabels(in:root).filter { $0.picture != nil }
        XCTAssertEqual(rows.map { $0.rect },[[15,10,90,40],[15,15,20,10]])
    }

    func testNestedLayerClippingOpacityAndVisibility() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let parent = try g.make("CALayer"), child = try g.make("CALayer")
        g.viewFrames[parent] = [10,20,50,40]
        g.viewFrames[child] = [-10,5,100,50]
        try send(g,backing,"addSublayer:",parent)
        try send(g,parent,"addSublayer:",child)
        try send(g,parent,"setMasksToBounds:",1)
        for layer in [parent,child] {
            g.cpu.fp[0] = Int(Float(0.5).bitPattern)
            try send(g,layer,"setOpacity:")
        }
        try send(g,child,"setContents:",bitmap(g))
        let row = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(row.rect,[0,25,100,50])
        XCTAssertEqual(row.visibleRect,[10,25,50,35])
        XCTAssertEqual(row.opacity,0.25)
        try send(g,parent,"setHidden:",1)
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        try send(g,parent,"setHidden:",0)
        g.viewFrames[child] = [110,0,10,10]
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
    }

    func testAspectGravityAndNormalizedSourceCrop() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        g.viewFrames[root] = [0,0,80,80]
        try send(g,backing,"setContents:",bitmap(g))
        g.image.imports[9600] = "_kCAGravityResizeAspect"
        try send(g,backing,"setContentsGravity:",9600)
        let fit = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(fit.rect,[0,20,80,40])
        let fill = try g.make("NSString")
        g.stringValues[fill] = "resizeAspectFill"
        try send(g,backing,"setContentsGravity:",fill)
        let filled = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(filled.rect,[-40,0,160,80])
        XCTAssertEqual(filled.visibleRect,[0,0,80,80])
        for (i,x) in [0.5,0.0,0.5,1.0].enumerated() { g.cpu.fp[i] = Int(x.bitPattern) }
        try send(g,backing,"setContentsRect:")
        let right = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(right.rect,[-80,0,160,80])
        XCTAssertEqual(right.visibleRect,[0,0,80,80])
    }

    func testContentsCenterKeepsCornersAndClipsEverySlice() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        g.viewFrames[root] = [0,0,80,60]
        let raster = try XCTUnwrap(GuestRaster(width:8,height:8))
        let ref = try g.registerPicture(raster,scale:1)
        try send(g,backing,"setContents:",ref)
        for (i,x) in [0.25,0.25,0.5,0.5].enumerated() { g.cpu.fp[i] = Int(x.bitPattern) }
        try send(g,backing,"setContentsCenter:")
        let rows = try g.displayedLabels(in:root)
        XCTAssertEqual(rows.count,9)
        guard rows.count == 9 else { return }
        XCTAssertEqual(rows[0].visibleRect,[0,0,2,2])
        XCTAssertEqual(rows[4].visibleRect,[2,2,76,56])
        XCTAssertEqual(rows[8].visibleRect,[78,58,2,2])
        XCTAssertTrue(rows.allSatisfy { $0.picture == g.pictures[ref] })
        let area = rows.reduce(0.0) { $0 + $1.visibleRect[2]*$1.visibleRect[3] }
        XCTAssertEqual(area,4800,accuracy:1e-8)
    }

    func testSharedLayerAndPixelBudgets() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        try send(g,backing,"setContents:",bitmap(g))
        let p:UIKitGuest.LayerPlacement = (0,0,1,1)
        var rows = [GuestLabel]()
        for var budget in [GuestLayerBudget(surfaces:0),GuestLayerBudget(pixels:1)] {
            XCTAssertThrowsError(try g.appendGuestLayers(backing,own:p,size:(10,10),descendants:p,
                clip:nil,opacity:1,ownerDrewContents:false,to:&rows,budget:&budget))
        }
        XCTAssertTrue(rows.isEmpty)
    }
}
