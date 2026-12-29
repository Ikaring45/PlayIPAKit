import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTransform3DTests: XCTestCase {
    private let identity:[Double] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]

    private func bits(_ value:Double) -> Int { Int(truncatingIfNeeded:value.bitPattern) }

    private func values(_ g:UIKitGuest,_ address:Int,_ count:Int = 16) throws -> [Double] {
        try (0..<count).map { i in
            Double(bitPattern:UInt64(truncatingIfNeeded:try g.cpu.read(address+8*i,8)))
        }
    }

    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ output:Int,_ a:Int = 0,_ b:Int = 0,
                      fp:[Double] = []) throws -> Int {
        g.cpu.x[0] = a
        g.cpu.x[1] = b
        g.cpu.x[8] = output
        for (i,value) in fp.enumerated() { g.cpu.fp[i] = bits(value) }
        try g.dispatch("_CATransform3D"+name)
        return g.cpu.x[0]
    }

    private func message(_ g:UIKitGuest,_ layer:Int,_ name:String,_ input:Int = 0,_ output:Int = 0) throws {
        g.cpu.x[0] = layer
        g.cpu.x[2] = input
        g.cpu.x[8] = output
        try g.dispatch("_objc_msgSend$"+name)
    }

    func testScaleUsesIndirectReturnAndIdentityImport() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports = [4096:"_CATransform3DIdentity",4104:"_CATransform3DIdentity"]
        try g.bindLaunchConstants(role:0,bundleKeys:[:])
        let shared = try g.cpu.read(4096,8)
        XCTAssertEqual(try g.cpu.read(4104,8),shared)
        XCTAssertEqual(try values(g,shared),identity)
        let out = g.cpu.x[31]-160
        try g.cpu.write(out-8,123,8)
        try g.cpu.write(out+128,456,8)
        try call(g,"MakeScale",out,shared,fp:[-2,0.5,3])
        XCTAssertEqual(try values(g,out),[-2,0,0,0, 0,0.5,0,0, 0,0,3,0, 0,0,0,1])
        XCTAssertEqual(try g.cpu.read(out-8,8),123)
        XCTAssertEqual(try g.cpu.read(out+128,8),456)
        XCTAssertEqual(try call(g,"IsIdentity",0,shared),1)
        XCTAssertEqual(try call(g,"IsIdentity",0,out),0)
        XCTAssertEqual(try call(g,"EqualToTransform",0,out,shared),0)
        XCTAssertEqual(try call(g,"EqualToTransform",0,out,out),1)
        XCTAssertThrowsError(try call(g,"MakeScale",0,fp:[1,1,1]))
        XCTAssertThrowsError(try call(g,"MakeScale",out,fp:[.nan,1,1]))
        XCTAssertThrowsError(try call(g,"IsIdentity",0,Int.max))
    }

    func testCompositionOrderAndAliasedOutput() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.cpu.reserve(128), b = try g.cpu.reserve(128), c = try g.cpu.reserve(128)
        try call(g,"MakeTranslation",a,fp:[7,8,9])
        try call(g,"MakeScale",b,fp:[2,3,4])
        try call(g,"Concat",c,a,b)
        let combined:[Double] = [2,0,0,0, 0,3,0,0, 0,0,4,0, 14,24,36,1]
        XCTAssertEqual(try values(g,c),combined)
        try call(g,"Translate",b,b,fp:[7,8,9])
        XCTAssertEqual(try values(g,b),combined)
        try call(g,"Scale",a,a,fp:[2,3,4])
        XCTAssertEqual(try values(g,a),[2,0,0,0, 0,3,0,0, 0,0,4,0, 7,8,9,1])
        try call(g,"Invert",c,c)
        try call(g,"Concat",c,b,c)
        let product = try values(g,c)
        for i in product.indices { XCTAssertEqual(product[i],identity[i],accuracy:1e-12) }
        try call(g,"MakeScale",a,fp:[1,0,1])
        try call(g,"Invert",b,a)
        XCTAssertEqual(try values(g,b),try values(g,a))
    }

    func testAxisNormalizationAndZeroAxis() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let out = try g.cpu.reserve(128)
        try call(g,"MakeRotation",out,fp:[1,0,0,0])
        XCTAssertEqual(try values(g,out),identity)
        try call(g,"Rotate",out,out,fp:[Double.pi/2,0,0,Double.greatestFiniteMagnitude])
        let rotated = try values(g,out)
        XCTAssertEqual(rotated[0],0,accuracy:1e-12)
        XCTAssertEqual(rotated[1],1,accuracy:1e-12)
        XCTAssertEqual(rotated[4],-1,accuracy:1e-12)
        XCTAssertEqual(rotated[5],0,accuracy:1e-12)
        XCTAssertEqual(try call(g,"IsAffine",0,out),1)
    }

    func testLayerStoresIndependentMatrixCopiesAndAffineProjection() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CALayer"), child = try g.make("CAShapeLayer")
        let input = try g.cpu.reserve(128), output = try g.cpu.reserve(128)
        try message(g,layer,"transform",0,output)
        XCTAssertEqual(try values(g,output),identity)
        try call(g,"MakeScale",input,fp:[2,3,4])
        let scale = try values(g,input)
        try message(g,layer,"setSublayerTransform:",input)
        try message(g,child,"setTransform:",input)
        let affine:[Double] = [1,2,3,4,5,6]
        for i in affine.indices { try g.cpu.write(input+8*i,bits(affine[i]),8) }
        try message(g,layer,"setAffineTransform:",input)
        try message(g,layer,"transform",0,output)
        XCTAssertEqual(try values(g,output),[1,2,0,0, 3,4,0,0, 0,0,1,0, 5,6,0,1])
        try call(g,"MakeAffineTransform",input,input)
        XCTAssertEqual(try call(g,"EqualToTransform",0,input,output),1)
        XCTAssertEqual(try call(g,"IsAffine",0,input),1)
        try g.cpu.write(output+48,777,8)
        try call(g,"GetAffineTransform",output,input)
        XCTAssertEqual(try values(g,output,6),affine)
        XCTAssertEqual(try g.cpu.read(output+48,8),777)
        try message(g,layer,"sublayerTransform",0,output)
        XCTAssertEqual(try values(g,output),scale)
        XCTAssertEqual(try call(g,"IsAffine",0,output),0)
        try message(g,child,"transform",0,output)
        XCTAssertEqual(try values(g,output),scale)
        try message(g,child,"sublayerTransform",0,output)
        XCTAssertEqual(try values(g,output),identity)
        XCTAssertThrowsError(try message(g,layer,"setTransform:",0))
        try message(g,layer,"affineTransform",0,output)
        XCTAssertEqual(try values(g,output,6),affine)
    }

    func testDisplayComposesScaleTranslationAndClipWithoutRelayout() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), parent = try g.make("UIView"), button = try g.make("UIButton")
        try g.attachView(parent,to:root)
        try g.attachView(button,to:parent)
        let backing = try g.backingLayer(parent), child = try g.backingLayer(button)
        g.viewFrames[parent] = [30,40,100,80]
        g.attributes[parent,default:[:]]["clip"] = 1
        var label = GuestLabel()
        label.text = "Tap"
        label.button = button
        label.rect = [80,10,40,20]
        label.contentInsets = [1,2,3,4]
        g.labels[button] = label
        let t = try g.cpu.reserve(128)
        try call(g,"MakeScale",t,fp:[2,0.5,1])
        try message(g,backing,"setTransform:",t)
        try call(g,"MakeTranslation",t,fp:[-5,2,0])
        try message(g,child,"setTransform:",t)
        let before = g.viewFrames
        // The parent expands around (80,80) and the child's translation
        // is in parent coordinates, before the inherited scale.
        let item = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(item.rect,[130,66,80,10])
        XCTAssertEqual(item.clipRect,[-20,60,200,40])
        XCTAssertEqual(item.visibleRect,[130,66,50,10])
        XCTAssertEqual(item.button,button)
        XCTAssertEqual(item.contentInsets,[0.5,4,1.5,8])
        XCTAssertEqual(item.fontSize,8.5)
        XCTAssertEqual(g.viewFrames,before)
        XCTAssertEqual(g.labels[button]?.rect,label.rect)
        XCTAssertEqual(g.labels[button]?.contentInsets,label.contentInsets)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.rect,item.rect)
    }

    func testAnchorAndSublayerTransformDoNotMoveParentClip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), parent = try g.make("UIView"), child = try g.make("UILabel")
        try g.attachView(parent,to:root)
        try g.attachView(child,to:parent)
        let layer = try g.backingLayer(parent), t = try g.cpu.reserve(128)
        g.viewFrames[parent] = [20,30,100,40]
        g.attributes[parent,default:[:]]["clip"] = 1
        g.attributes[layer,default:[:]]["anchor0"] = bits(0)
        g.attributes[layer,default:[:]]["anchor1"] = bits(1)
        g.labels[child] = GuestLabel()
        g.labels[child]?.rect = [5,10,15,8]
        try call(g,"MakeScale",t,fp:[2,2,1])
        try message(g,layer,"setTransform:",t)
        try call(g,"MakeTranslation",t,fp:[-10,4,0])
        try message(g,layer,"setSublayerTransform:",t)
        let item = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(item.clipRect,[20,-10,200,80])
        XCTAssertEqual(item.rect,[10,18,30,16])
        XCTAssertEqual(item.visibleRect,[20,18,20,16])
        XCTAssertEqual(g.viewFrames[parent],[20,30,100,40])
    }

    func testZeroScaleAndUnsupportedTransformsPreserveStoredLayout() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), child = try g.make("UIButton")
        try g.attachView(child,to:root)
        let layer = try g.backingLayer(child), t = try g.cpu.reserve(128)
        g.labels[child] = GuestLabel()
        g.labels[child]?.rect = [10,20,20,20]
        g.labels[child]?.button = child
        try call(g,"MakeScale",t,fp:[0,1,1])
        try message(g,layer,"setTransform:",t)
        let collapsed = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(collapsed.rect,[20,20,0,20])
        XCTAssertFalse(collapsed.hasVisibleArea)
        XCTAssertNil(collapsed.button)
        for values:[Double] in [[-2,1,1],[Double.pi/2,0,0,1]] {
            try call(g,values.count == 3 ? "MakeScale" : "MakeRotation",t,fp:values)
            try message(g,layer,"setTransform:",t)
            XCTAssertEqual(try g.displayedLabels(in:root).first?.rect,[10,20,20,20])
        }
        try call(g,"MakeScale",t,fp:[Double.greatestFiniteMagnitude,2,1])
        try message(g,layer,"setTransform:",t)
        XCTAssertThrowsError(try g.displayedLabels(in:root))
        XCTAssertEqual(g.labels[child]?.rect,[10,20,20,20])
    }
}
