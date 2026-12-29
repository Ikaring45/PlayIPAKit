import Foundation
import XCTest
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif
@testable import PlayIPAKit

final class GuestPictureTests: XCTestCase {
    // Four by two RGBA pixels, with one red row and one blue row.
    private let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAYAAAB/qH1jAAAALUlEQVR4AQEiAN3/AP8AAP//AAD//wAA//8AAP8AAAD//wAA//8AAP//AAD//wcpD/EB2HmZAAAAAElFTkSuQmCC")!

    private func image(_ g:UIKitGuest,_ name:String) throws -> Int {
        let key = try g.make("NSString")
        g.stringValues[key] = name
        g.cpu.x[3] = 0
        g.cpu.x[4] = 0
        XCTAssertTrue(try g.foundation("imageNamed:inBundle:compatibleWithTraitCollection:",0,"UIImage",key))
        return g.cpu.x[0]
    }

    func testImageEqualityDistinguishesScaleFlagsAndLayout() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("UIImage"), b = try g.make("UIImage")
        func send(_ receiver:Int,_ name:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = receiver
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend$"+name)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send(a,"isEqual:",a),1)
        XCTAssertEqual(try send(a,"isEqual:",0),0)
        XCTAssertEqual(try send(a,"isEqual:",b),0)
        g.pictures[a] = try XCTUnwrap(GuestPicture(png,scale:1))
        g.pictures[b] = try XCTUnwrap(GuestPicture(png,scale:2))
        XCTAssertEqual(try send(a,"isEqual:",b),0)
        g.pictures[b] = try XCTUnwrap(GuestPicture(png,scale:1))
        XCTAssertEqual(try send(a,"isEqual:",b),1)
        XCTAssertEqual(try send(a,"hash"),try send(b,"hash"))
        g.attributes[b,default:[:]]["renderingMode"] = 2
        XCTAssertEqual(try send(a,"isEqual:",b),0)
        g.attributes[b]?["renderingMode"] = nil
        g.pictureLayouts[b] = UIKitGuest.PictureLayout(resizingMode:1)
        XCTAssertEqual(try send(a,"isEqual:",b),0)
    }

    func testNamedImageUsesBundleScaleAndPointSize() throws {
        #if canImport(ImageIO)
        let source = CGImageSourceCreateWithData(png as CFData,nil)
        let decoded = source.flatMap { CGImageSourceCreateImageAtIndex($0,0,nil) }
        XCTAssertEqual(decoded?.width,4)
        XCTAssertEqual(decoded?.height,2)
        #endif
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.collection.bundles["/Color@2x.png"] = png
        let ref = try image(g,"Color")
        XCTAssertEqual(g.type(ref),"UIImage")
        XCTAssertTrue(try g.foundation("scale",ref,"UIImage",0))
        XCTAssertEqual(g.cpu.fp[0],Int(Double(2).bitPattern))
        g.cpu.fp[0] = 0
        XCTAssertTrue(try g.foundation("size",ref,"UIImage",0))
        XCTAssertEqual(g.cpu.fp[0],Int(Double(2).bitPattern))
        XCTAssertEqual(g.cpu.fp[1],Int(Double(1).bitPattern))
    }

    func testNamedImageRejectsMissingAndInvalidPaths() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.collection.bundles["/Color@2x.png"] = png
        g.collection.bundles["/../Color@2x.png"] = png
        for name in ["Missing","../Color","Folder/../Color"] {
            XCTAssertEqual(try image(g,name),0)
        }
    }

    func testImageViewPublishesAndClearsPicture() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.collection.bundles["/Color@2x.png"] = png
        let root = try g.make("UIView"), view = try g.make("UIImageView")
        let ref = try image(g,"Color")
        XCTAssertTrue(try g.foundation("setImage:",view,"UIImageView",ref))
        XCTAssertTrue(try g.foundation("image",view,"UIImageView",0))
        XCTAssertEqual(g.cpu.x[0],ref)
        try g.attachView(view,to:root)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.picture?.bytes,png)
        XCTAssertTrue(try g.foundation("setImage:",view,"UIImageView",0))
        XCTAssertTrue(try g.foundation("image",view,"UIImageView",0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.displayedLabels(in:root).first?.picture == nil)
    }
}
