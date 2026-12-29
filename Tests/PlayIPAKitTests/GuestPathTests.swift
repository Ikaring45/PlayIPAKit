import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPathTests: XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ id:Int = 0,_ arg:Int = 0,_ values:[Double] = []) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[1] = arg
        g.cpu.x[2] = arg
        for (i,value) in values.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        try g.dispatch(name.hasPrefix("_") ? name : "_objc_msgSend$"+name)
        return g.cpu.x[0]
    }

    private func output(_ g:UIKitGuest,_ count:Int) -> [Double] {
        g.cpu.fp.prefix(count).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
    }

    func testRoundedCornerMaskUsesGeneralAndFloatingRegisters() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cls = try g.make("UIBezierPath")
        let name = "bezierPathWithRoundedRect:byRoundingCorners:cornerRadii:"
        for mask in Array(0...15) + [-1] {
            let path = try call(g,name,cls,mask,[10,20,80,60,8,4])
            let items = try XCTUnwrap(g.paths.elements[path])
            let ends = items.compactMap { element -> CGPoint? in
                if case let .cubic(_,_,p) = element { return p }
                return nil
            }
            var expected:[CGPoint] = []
            if mask & 8 != 0 { expected.append(CGPoint(x:82,y:80)) }
            if mask & 4 != 0 { expected.append(CGPoint(x:10,y:76)) }
            if mask & 1 != 0 { expected.append(CGPoint(x:18,y:20)) }
            if mask & 2 != 0 { expected.append(CGPoint(x:90,y:24)) }
            XCTAssertEqual(ends,expected)
            try call(g,"bounds",path)
            XCTAssertEqual(output(g,4),[10,20,80,60])
        }
        XCTAssertThrowsError(try call(g,name,cls,1,[0,0,16,16,-1,5]))
    }

    func testCurveArgumentOrderBoundsAndStableCGPath() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let b = try call(g,"bezierPath",g.make("UIBezierPath"))
        try call(g,"moveToPoint:",b,0,[0,0])
        try call(g,"addCurveToPoint:controlPoint1:controlPoint2:",b,0,[10,0,0,8,10,8])
        let path = try call(g,"CGPath",b)
        XCTAssertEqual(try call(g,"CGPath",b),path)
        XCTAssertEqual(try call(g,"_CGPathRetain",path),path)
        try call(g,"_CGPathGetBoundingBox",path)
        XCTAssertEqual(output(g,4),[0,0,10,8])
        try call(g,"_CGPathGetPathBoundingBox",path)
        XCTAssertEqual(output(g,4),[0,0,10,6])
        try call(g,"closePath",b)
        try call(g,"currentPoint",b)
        XCTAssertEqual(output(g,2),[0,0])
        try call(g,"_CGPathGetCurrentPoint",path)
        XCTAssertEqual(output(g,2),[10,0])
        XCTAssertThrowsError(try call(g,"_CGPathAddLineToPoint",path,0,[3,4]))
        try call(g,"_CGPathRelease",path)
        try call(g,"removeAllPoints",b)
        XCTAssertEqual(try call(g,"isEmpty",b),1)
        XCTAssertEqual(try call(g,"_CGPathIsEmpty",path),0)
    }

    func testMutableCopyTransformAndInvalidInput() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let m = try call(g,"_CGPathCreateMutable")
        let t = try g.cpu.reserve(48)
        for (i,value) in [2.0,0,0,1,3,-2].enumerated() {
            try g.cpu.write(t+i*8,Int(truncatingIfNeeded:value.bitPattern),8)
        }
        try call(g,"_CGPathMoveToPoint",m,t,[2,3])
        try call(g,"_CGPathAddQuadCurveToPoint",m,t,[3,4,5,6])
        let path = try call(g,"_CGPathCreateCopy",m)
        XCTAssertEqual(g.paths.elements[path],[.move(CGPoint(x:7,y:1)),.quad(CGPoint(x:9,y:2),CGPoint(x:13,y:4))])
        XCTAssertThrowsError(try call(g,"_CGPathAddLineToPoint",m,0,[.nan,1]))
        XCTAssertThrowsError(try call(g,"_CGPathMoveToPoint",m,Int.max,[1,1]))
        XCTAssertEqual(try call(g,"_CGPathEqualToPath",path,m),1)
        try call(g,"_CGPathCloseSubpath",m)
        XCTAssertEqual(try call(g,"_CGPathEqualToPath",path,m),0)
        let rect = try call(g,"_CGPathCreateWithRect",t,0,[1,1,2,4])
        try call(g,"_CGPathGetBoundingBox",rect)
        XCTAssertEqual(output(g,4),[5,-1,4,4])
    }

    func testApplyVisitsElementsInOrderForBothCAndBlockCallbacks() throws {
        // From context+32 load the next record, store the element type and
        // first point (if any), and advance the cursor by 24 bytes.
        let words:[UInt32] = [0xf9401008,0xf9400029,0xf9000109,0xf9400429,0xb40000a9,
                              0xf940012a,0xf900050a,0xf940052a,0xf900090a,
                              0x91006108,0xf9001008,0xd65f03c0]
        var data = Data(count:32)
        for var word in words { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,words.count*4))
        g.image.sections["__text"] = (4096,words.count*4)
        let path = try call(g,"_CGPathCreateMutable")
        try call(g,"_CGPathMoveToPoint",path,0,[-1,2])
        try call(g,"_CGPathAddLineToPoint",path,0,[3,4])
        try call(g,"_CGPathAddQuadCurveToPoint",path,0,[5,6,7,8])
        try call(g,"_CGPathAddCurveToPoint",path,0,[9,10,11,12,13,14])
        try call(g,"_CGPathCloseSubpath",path)
        let context = try g.cpu.reserve(40)
        for block in [false,true] {
            let records = try g.cpu.reserve(5*24)
            try g.cpu.write(context+32,records,8)
            try g.cpu.write(context+16,block ? 4096 : 0,8)
            g.cpu.x[0] = path
            g.cpu.x[1] = context
            g.cpu.x[2] = block ? 0 : 4096
            let saved = g.cpu.x
            try g.dispatch(block ? "_CGPathApplyWithBlock" : "_CGPathApply")
            XCTAssertEqual(g.cpu.x,saved)
            XCTAssertEqual(try g.cpu.read(context+32,8),records+5*24)
            let expected:[[Double]] = [[-1,2],[3,4],[5,6],[9,10],[0,0]]
            for index in expected.indices {
                let row = records+index*24
                XCTAssertEqual(try g.cpu.read(row,8),index)
                for axis in 0..<2 {
                    let value = try g.cpu.read(row+8+axis*8,8)
                    XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:value)),expected[index][axis])
                }
            }
        }
        g.cpu.x[2] = 33
        XCTAssertThrowsError(try g.dispatch("_CGPathApply"))
        XCTAssertThrowsError(try call(g,"_CGPathApplyWithBlock",path,Int.max))
    }

    func testShapeLayerStoresAnIndependentPath() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let m = try call(g,"_CGPathCreateMutable"), layer = try g.make("CAShapeLayer")
        try call(g,"_CGPathAddRect",m,0,[0,0,50,10])
        try call(g,"setPath:",layer,m)
        let path = try call(g,"path",layer)
        XCTAssertEqual(g.type(path),"CGPath")
        try call(g,"_CGPathAddLineToPoint",m,0,[30,40])
        XCTAssertEqual(g.paths.elements[path]?.count,5)
        try call(g,"setPath:",layer,0)
        XCTAssertEqual(try call(g,"path",layer),0)
        XCTAssertThrowsError(try call(g,"setPath:",layer,layer))
        XCTAssertThrowsError(try g.paths.write(m,Array(repeating:.close,count:16385)))
    }

    func testNestedVectorPlacementAndClipping() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let group = try g.make("CALayer"), shape = try g.make("CAShapeLayer")
        let path = try call(g,"_CGPathCreateWithRect",0,0,[0,0,50,30])
        try call(g,"setPath:",shape,path)
        try call(g,"addSublayer:",group,shape)
        try call(g,"addSublayer:",backing,group)
        g.viewFrames[group] = [20,10,14,15]
        g.attributes[group,default:[:]]["bounds0"] = Int(4.0.bitPattern)
        g.attributes[group,default:[:]]["alpha"] = Int(0.5.bitPattern)
        g.attributes[shape,default:[:]]["alpha"] = Int(0.5.bitPattern)
        try call(g,"setMasksToBounds:",group,1)
        let rows = try g.displayedLabels(in:root)
        XCTAssertEqual(rows.count,1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertTrue(row.accessibilityHidden)
        XCTAssertNil(row.button)
        XCTAssertEqual(row.opacity,0.25)
        XCTAssertEqual(row.rect,[16,10,50,30])
        XCTAssertEqual(row.visibleRect,[20,10,14,15])
        let vector = try XCTUnwrap(row.vector)
        XCTAssertEqual(vector.fill,[0,0,0,1])
        XCTAssertEqual(vector.elements.count,5)
        XCTAssertNil(vector.stroke)
        g.visible = try g.make("UIWindow")
        let controller = try g.make("UIViewController")
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":root]
        g.launchUI.active = true
        try g.presentLaunchTurn()
        XCTAssertNotNil(g.launchUI.last?.frame.screen?.labels.first?.vector)
        try call(g,"setHidden:",group,1)
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
    }

    func testStrokeOnlyVectorStylesAndVisibility() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), layer = try g.make("CAShapeLayer")
        let path = try call(g,"_CGPathCreateMutable")
        try call(g,"_CGPathMoveToPoint",path,0,[5,5])
        try call(g,"_CGPathAddLineToPoint",path,0,[35,5])
        try call(g,"setPath:",layer,path)
        try call(g,"addSublayer:",g.backingLayer(root),layer)
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        let color = try g.make("CGColor"), name = try g.make("NSString")
        g.stringValues[name] = "round"
        g.collection.rgba[color] = [0.2,0.3,0.4,1]
        try call(g,"setLineCap:",layer,name)
        try call(g,"setLineWidth:",layer,0,[3.5])
        try call(g,"setStrokeColor:",layer,color)
        try call(g,"setStrokeStart:",layer,0,[0.25])
        let row = try XCTUnwrap(g.displayedLabels(in:root).first)
        let vector = try XCTUnwrap(row.vector)
        XCTAssertEqual(vector.stroke,[0.2,0.3,0.4,1])
        XCTAssertEqual(vector.lineCap,"round")
        XCTAssertEqual(vector.start,0.25)
        XCTAssertEqual(vector.lineWidth,3.5)
        XCTAssertNil(vector.fill)
        try call(g,"setStrokeEnd:",layer,0,[0.25])
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        try call(g,"setStrokeEnd:",layer,0,[1])
        g.viewFrames[layer] = [500,500,10,10]
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
    }

    func testVectorUsesSampledStrokeAndAncestorOpacityWithoutChangingModel() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), backing = try g.backingLayer(root)
        let group = try g.make("CALayer"), shape = try g.make("CAShapeLayer")
        let path = try call(g,"_CGPathCreateWithRect",0,0,[10,20,50,30])
        try call(g,"setPath:",shape,path)
        let color = try g.make("CGColor")
        g.collection.rgba[color] = [0,0,1,1]
        try call(g,"setStrokeColor:",shape,color)
        try call(g,"addSublayer:",group,shape)
        try call(g,"addSublayer:",backing,group)
        func animate(_ id:Int,_ key:String,_ from:Int,_ to:Int) throws {
            let name = try g.make("NSString"), a = try g.make("NSNumber"), b = try g.make("NSNumber")
            g.stringValues[name] = key
            g.collection.numbers[a] = from
            g.collection.numbers[b] = to
            let animation = try call(g,"animationWithKeyPath:",g.make("CABasicAnimation"),name)
            try call(g,"setFromValue:",animation,a)
            try call(g,"setToValue:",animation,b)
            try call(g,"setDuration:",animation,0,[2000])
            g.cpu.x[3] = name
            try call(g,"addAnimation:forKey:",id,animation)
        }
        try animate(backing,"opacity",0,1)
        try animate(group,"opacity",1,0)
        try animate(shape,"strokeEnd",0,1)
        try animate(shape,"lineWidth",1,5)
        let now = try XCTUnwrap(g.layerAnimations.values.map { $0.start }.max())
        try g.runLayerAnimations(now:now+1000)
        let row = try XCTUnwrap(g.displayedLabels(in:root).first)
        let sample = try XCTUnwrap(row.vector)
        XCTAssertEqual(row.opacity,0.25,accuracy:0.01)
        XCTAssertEqual(sample.end,0.5,accuracy:0.01)
        XCTAssertEqual(sample.lineWidth,3,accuracy:0.01)
        try call(g,"lineWidth",shape)
        XCTAssertEqual(output(g,1),[1])
        try g.runLayerAnimations(now:now+2001)
        let final = try XCTUnwrap(g.displayedLabels(in:root).first)
        XCTAssertEqual(final.vector?.end,1)
        XCTAssertEqual(final.opacity,1)
    }
}
