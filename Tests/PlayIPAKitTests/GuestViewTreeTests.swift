import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestViewTreeTests: XCTestCase {
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0) throws {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + selector)
    }

    private func setFrame(_ g:UIKitGuest,_ view:Int,_ rect:[Double]) throws {
        for (i,value) in rect.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        try send(g,view,"setFrame:")
    }

    func testClearingLabelBackgroundIsTransparent() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), label = try g.make("UILabel")
        try setFrame(g,root,[0,0,320,480])
        try setFrame(g,label,[0,0,200,32])
        g.labels[label,default:GuestLabel()].text = "Title"
        try send(g,root,"addSubview:",label)
        try send(g,label,"setBackgroundColor:",g.make("blueColor"))
        XCTAssertEqual(try g.displayedLabels(in:root).first?.background,"blueColor")
        try send(g,label,"setBackgroundColor:",0)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.background,"clearColor")
    }

    func testSetAndClearScrollDelegateOnBaseAndSubclasses() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let owner = try g.make("UIViewController")
        for kind in ["UIScrollView","UITableView","UICollectionView"] {
            let view = try g.make(kind)
            try send(g,view,"setDelegate:",owner)
            try send(g,view,"delegate")
            XCTAssertEqual(g.cpu.x[0],owner)
            try send(g,view,"setDelegate:",0)
            try send(g,view,"delegate")
            XCTAssertEqual(g.cpu.x[0],0)
        }
    }

    func testTitleAndImageInsetsStayIndependent() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton")
        let bits = [-2.0,8,5,0].map { Int(truncatingIfNeeded:$0.bitPattern) }
        for i in bits.indices { g.cpu.fp[i] = bits[i] }
        try send(g,button,"setImageEdgeInsets:")
        try send(g,button,"titleEdgeInsets")
        XCTAssertEqual(Array(g.cpu.fp.prefix(4)),[0,0,0,0])
        g.cpu.fp[0] = Int(4.0.bitPattern)
        try send(g,button,"setTitleEdgeInsets:")
        try send(g,button,"imageEdgeInsets")
        XCTAssertEqual(Array(g.cpu.fp.prefix(4)),bits)
        try send(g,button,"titleEdgeInsets")
        XCTAssertEqual(Array(g.cpu.fp.prefix(4)),[Int(4.0.bitPattern),0,0,0])
    }

    func testScrollRateLoadsFromGuestConstantsAndUsesFPRegisters() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), view = try g.make("UIScrollView")
        g.image.imports[4096] = "_UIScrollViewDecelerationRateFast"
        g.image.imports[4104] = "_UIScrollViewDecelerationRateNormal"
        try g.bindLaunchConstants(role:0,bundleKeys:[:])
        let fast = try g.cpu.read(g.cpu.read(4096,8),8)
        try send(g,view,"decelerationRate")
        XCTAssertEqual(g.cpu.fp[0],try g.cpu.read(g.cpu.read(4104,8),8))
        g.cpu.fp[0] = fast
        try send(g,view,"setDecelerationRate:")
        g.cpu.fp[0] = Int(Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,view,"setDecelerationRate:"))
        try send(g,view,"decelerationRate")
        XCTAssertEqual(g.cpu.fp[0],Int(0.99.bitPattern))
        try send(g,view,"setDirectionalLockEnabled:",1)
        try send(g,view,"isDirectionalLockEnabled")
        XCTAssertEqual(g.cpu.x[0],1)
        g.cpu.fp[0] = Int(30.0.bitPattern)
        g.cpu.fp[1] = Int(8.0.bitPattern)
        try send(g,view,"setContentOffset:animated:",1)
        g.cpu.fp[0] = 0
        try send(g,view,"contentOffset")
        XCTAssertEqual(g.cpu.fp[0],Int(30.0.bitPattern))
    }

    func testMeasurementFrameIncludesBoundaryAndRejectsOverflow() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UIView")
        let frame:[Double] = [0,0,100000,48]
        try setFrame(g,view,frame)
        XCTAssertEqual(g.viewFrames[view],frame)
        for width in [Double(100000).nextUp,Double.infinity,Double.nan] {
            XCTAssertThrowsError(try setFrame(g,view,[0,0,width,48]))
            XCTAssertEqual(g.viewFrames[view],frame)
        }
    }

    func testDynamicColorInvokesGuestProvider() throws {
        var image = Data(count:32)
        // The guest closure returns a captured color.
        for var op:UInt32 in [0xf9401000,0xd65f03c0] {
            withUnsafeBytes(of:&op) { image.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(image)), cpu = g.cpu
        g.image.segments.append((4096,32,8))
        let factory = try g.make("UIColor"), base = try g.make("UIColor")
        g.collection.rgba[base] = [0,0.5,1,1]
        let block = try cpu.reserve(80)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,base,8)
        try cpu.write(block+48,40,8)
        try send(g,factory,"colorWithDynamicProvider:",block)
        let dynamic = cpu.x[0]
        try cpu.write(block+32,0,8)
        XCTAssertEqual(try g.displayColor(dynamic),"#0080FFFF")
        XCTAssertThrowsError(try g.resolvedColor(dynamic,traits:base))
        try send(g,g.make("UITraitCollection"),"traitCollectionWithUserInterfaceStyle:",2)
        let dark = cpu.x[0]
        try send(g,dark,"userInterfaceStyle")
        XCTAssertEqual(cpu.x[0],2)
        try send(g,dynamic,"resolvedColorWithTraitCollection:",dark)
        XCTAssertEqual(cpu.x[0],base)
    }

    func testGuestRGBAInSnapshot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), label = try g.make("UILabel"), factory = try g.make("UIColor")
        try send(g,root,"addSubview:",label)
        for (i,v) in [1.0,0.5,0.0,0.75].enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
        try send(g,factory,"colorWithRed:green:blue:alpha:")
        let color = g.cpu.x[0]
        try send(g,label,"setTextColor:",color)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.color,"#FF8000BF")
        g.cpu.fp[0] = 0
        try send(g,color,"colorWithAlphaComponent:")
        try send(g,label,"setBackgroundColor:",g.cpu.x[0])
        XCTAssertEqual(try g.displayedLabels(in:root).first?.background,"#FF800000")
        XCTAssertEqual(try g.displayColor(color),"#FF8000BF")
    }

    func testBackingLayerUsesVisibleViewTree() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), label = try g.make("UILabel")
        try send(g,root,"addSubview:",label)
        try send(g,label,"layer")
        let layer = g.cpu.x[0]
        XCTAssertEqual(g.type(layer),"CALayer")
        try send(g,label,"layer")
        XCTAssertEqual(g.cpu.x[0],layer)
        try send(g,layer,"allowsGroupOpacity")
        XCTAssertEqual(g.cpu.x[0],1)
        try send(g,layer,"setAllowsGroupOpacity:",0)
        try send(g,layer,"allowsGroupOpacity")
        XCTAssertEqual(g.cpu.x[0],0)
        try send(g,layer,"delegate")
        XCTAssertEqual(g.cpu.x[0],label)
        try send(g,layer,"superlayer")
        let parent = g.cpu.x[0]
        XCTAssertEqual(parent,try g.backingLayer(root))
        try send(g,parent,"sublayers")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[layer])
        try setFrame(g,layer,[7,11,160,20])
        XCTAssertEqual(try g.displayedLabels(in:root).first?.rect,[7,11,160,20])
        try send(g,layer,"setHidden:",1)
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        try send(g,label,"removeFromSuperview")
        try send(g,layer,"superlayer")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testIntrinsicSizeInvalidationPropagatesToAncestors() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), panel = try g.make("UIView")
        let text = try g.make("UILabel"), sibling = try g.make("UIView")
        try g.attachView(panel,to:root)
        try g.attachView(text,to:panel)
        try g.attachView(sibling,to:root)
        try g.performLayout(root)
        try send(g,text,"invalidateIntrinsicContentSize")
        try send(g,text,"invalidateIntrinsicContentSize")
        for item in [text,panel,root] {
            XCTAssertEqual(g.attributes[item]?["constraintsDirty"],1)
            XCTAssertEqual(g.attributes[item]?["layoutDirty"],1)
        }
        XCTAssertEqual(g.attributes[sibling]?["constraintsDirty"] ?? 0,0)
        try send(g,root,"updateConstraintsIfNeeded")
        XCTAssertEqual(g.attributes[text]?["constraintsDirty"],0)
        XCTAssertEqual(g.attributes[panel]?["layoutDirty"],1)
        try send(g,root,"layoutIfNeeded")
        XCTAssertEqual(g.attributes[text]?["layoutDirty"],0)
        g.attributes[root,default:[:]]["superview"] = text
        XCTAssertThrowsError(try send(g,text,"invalidateIntrinsicContentSize"))
    }

    func testDeferredAndExplicitLayout() throws {
        var data = Data(count:32)
        // Increment a counter in the ARM64 view on each pass.
        for var op:UInt32 in [0xb9400808,0x11000508,0xb9000808,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,16))
        let root = try g.make("UIView"), child = try g.make("DemoCard")
        g.classes[8192] = "DemoCard"
        g.classIDs["DemoCard"] = 8192
        g.addedMethods["DemoCard"] = ["layoutSubviews":4096,"updateConstraints":4096]
        try g.attachView(child,to:root)
        for _ in 0..<3 { XCTAssertTrue(try g.foundation("setNeedsLayout",child,"UIView",0)) }
        XCTAssertEqual(try g.cpu.read(child+8,4),0)
        try send(g,root,"layoutIfNeeded")
        try send(g,root,"layoutIfNeeded")
        XCTAssertEqual(try g.cpu.read(child+8,4),1)
        XCTAssertTrue(try g.foundation("setNeedsUpdateConstraints",child,"UIView",0))
        try send(g,root,"updateConstraintsIfNeeded")
        XCTAssertEqual(try g.cpu.read(child+8,4),2)
        try send(g,root,"layoutIfNeeded")
        XCTAssertEqual(try g.cpu.read(child+8,4),3)
        let other = try g.make("UIView")
        g.cpu.x[3] = child
        try send(g,root,"insertSubview:belowSubview:",other)
        try send(g,root,"subviews")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[other,child])
        try send(g,root,"bringSubviewToFront:",other)
        XCTAssertEqual(g.children[root],[child,other])
        g.cpu.x[3] = 8
        XCTAssertThrowsError(try send(g,root,"insertSubview:atIndex:",child))
        XCTAssertEqual(g.children[root],[child,other])
    }

    func testOpacityAndTouchPreferences() throws {
        let (g,_,root,outer,inner,button) = try nestedButton()
        try send(g,button,"titleLabel")
        let title = g.cpu.x[0]
        try send(g,title,"setLineBreakMode:",5)
        try send(g,title,"setNumberOfLines:",2)
        try send(g,title,"setAdjustsFontSizeToFitWidth:",1)
        g.cpu.fp[0] = Int(0.75.bitPattern)
        try send(g,title,"setMinimumScaleFactor:")
        let item = try g.displayedLabels(in:root).first
        XCTAssertEqual(item?.lines,2)
        XCTAssertEqual(item?.lineBreakMode,5)
        XCTAssertEqual(item?.minimumScale,0.75)
        XCTAssertEqual(item?.adjustsFontSize,true)
        try send(g,button,"setExclusiveTouch:",1)
        try send(g,button,"isExclusiveTouch")
        XCTAssertEqual(g.cpu.x[0],1)
        try send(g,inner,"isExclusiveTouch")
        XCTAssertEqual(g.cpu.x[0],0)
        g.cpu.fp[0] = Int(0.5.bitPattern)
        try send(g,outer,"setAlpha:")
        try send(g,outer,"layer")
        try send(g,g.cpu.x[0],"opacity")
        XCTAssertEqual(g.cpu.fp[0],Int(Float(0.5).bitPattern))
        try send(g,inner,"layer")
        let layer = g.cpu.x[0]
        g.cpu.fp[0] = Int(Float(0.25).bitPattern)
        try send(g,layer,"setOpacity:")
        try send(g,inner,"alpha")
        XCTAssertEqual(g.cpu.fp[0],Int(0.25.bitPattern))
        XCTAssertEqual(try g.displayedLabels(in:root).first?.opacity,0.125)
        g.cpu.fp[0] = Int(0.001.bitPattern)
        try send(g,inner,"setAlpha:")
        XCTAssertThrowsError(try g.tap(button))
        g.cpu.fp[0] = Int(Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,inner,"setAlpha:"))
    }

    func testControllerTitleAndAccessibleLabels() throws {
        let (g,_,root,outer,_,button) = try nestedButton()
        let controller = try g.make("UIViewController")
        let title = try g.make("NSString")
        g.stringValues[title] = "Choose"
        try send(g,controller,"edgesForExtendedLayout")
        XCTAssertEqual(g.cpu.x[0],15)
        try send(g,controller,"setEdgesForExtendedLayout:",6)
        try send(g,controller,"edgesForExtendedLayout")
        XCTAssertEqual(g.cpu.x[0],6)
        try send(g,controller,"navigationItem")
        let item = g.cpu.x[0]
        try send(g,controller,"setTitle:",title)
        try send(g,controller,"navigationItem")
        XCTAssertEqual(g.cpu.x[0],item)
        try send(g,item,"title")
        XCTAssertEqual(g.cpu.x[0],title)
        try send(g,item,"setTitleView:",outer)
        try send(g,item,"titleView")
        XCTAssertEqual(g.cpu.x[0],outer)
        try send(g,button,"setAccessibilityLabel:",title)
        try send(g,outer,"setAccessibilityElementsHidden:",1)
        let first = try g.displayedLabels(in:root).first
        XCTAssertEqual(first?.accessibilityHidden,true)
        XCTAssertEqual(first?.button,button)
        XCTAssertEqual(first?.text,"Select")
        try send(g,outer,"setAccessibilityElementsHidden:",0)
        let second = try g.displayedLabels(in:root).first
        XCTAssertEqual(second?.accessibilityHidden,false)
        XCTAssertEqual(second?.accessibilityLabel,"Choose")
        let modal = try g.make("UIView")
        try g.attachView(modal,to:root)
        try send(g,modal,"setAccessibilityViewIsModal:",1)
        try send(g,modal,"accessibilityViewIsModal")
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.accessibilityHidden,true)
        try send(g,modal,"setHidden:",1)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.accessibilityHidden,false)
    }

    func testStandaloneShapeLayerHierarchy() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "_OBJC_CLASS_$_CAShapeLayer"
        g.image.imports[4104] = "_OBJC_CLASS_$_CALayer"
        try send(g,4096,"layer")
        let shape = g.cpu.x[0]
        XCTAssertEqual(g.type(shape),"CAShapeLayer")
        try send(g,shape,"isKindOfClass:",4104)
        XCTAssertEqual(g.cpu.x[0],1)
        try send(g,4104,"layer")
        let parent = g.cpu.x[0]
        try send(g,4104,"layer")
        let middle = g.cpu.x[0]
        try send(g,parent,"shadowOffset")
        XCTAssertEqual(g.cpu.fp[1],Int(truncatingIfNeeded:Double(-3).bitPattern))
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double(-1.5).bitPattern)
        g.cpu.fp[1] = Int(Double(4).bitPattern)
        try send(g,parent,"setShadowOffset:")
        try send(g,middle,"shadowOffset")
        XCTAssertEqual(g.cpu.fp[0],0)
        try send(g,parent,"shadowOffset")
        XCTAssertEqual(g.cpu.fp[0],Int(truncatingIfNeeded:Double(-1.5).bitPattern))
        XCTAssertEqual(g.cpu.fp[1],Int(Double(4).bitPattern))
        try send(g,parent,"addSublayer:",middle)
        try send(g,middle,"addSublayer:",shape)
        XCTAssertThrowsError(try send(g,shape,"addSublayer:",parent))
        XCTAssertThrowsError(try send(g,shape,"addSublayer:",shape))
        try send(g,shape,"superlayer")
        XCTAssertEqual(g.cpu.x[0],middle)
        try send(g,parent,"addSublayer:",shape)
        try send(g,middle,"sublayers")
        XCTAssertEqual(g.cpu.x[0],0)
        try send(g,shape,"superlayer")
        XCTAssertEqual(g.cpu.x[0],parent)
        try send(g,parent,"sublayers")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[middle,shape])
        try send(g,parent,"addSublayer:",middle)
        try send(g,parent,"sublayers")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[shape,middle])
        try send(g,shape,"removeFromSuperlayer")
        try send(g,shape,"superlayer")
        XCTAssertEqual(g.cpu.x[0],0)
        try send(g,parent,"sublayers")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[middle])
        try send(g,g.make("UIView"),"layer")
        let backing = g.cpu.x[0]
        XCTAssertThrowsError(try send(g,parent,"addSublayer:",backing))
        XCTAssertThrowsError(try send(g,backing,"removeFromSuperlayer"))
    }

    func testStandaloneShapeLayerStyle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "_OBJC_CLASS_$_CAShapeLayer"
        try send(g,4096,"layer")
        let shape = g.cpu.x[0], color = try g.make("UIColor")
        try send(g,shape,"fillColor")
        XCTAssertEqual(try g.displayColor(g.cpu.x[0]),"#000000FF")
        try send(g,shape,"strokeColor")
        XCTAssertEqual(g.cpu.x[0],0)
        g.collection.rgba[color] = [0,0.5,1,0.75]
        try send(g,color,"CGColor")
        let cg = g.cpu.x[0]
        try send(g,shape,"setStrokeColor:",cg)
        try send(g,shape,"setFillColor:",0)
        try send(g,shape,"fillColor")
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertThrowsError(try send(g,shape,"setStrokeColor:",color))
        try send(g,shape,"strokeColor")
        XCTAssertEqual(g.cpu.x[0],cg)
        XCTAssertEqual(try g.displayColor(cg),"#0080FFBF")

        // Opacity uses Float while line width uses CGFloat on ARM64.
        try send(g,shape,"opacity")
        XCTAssertEqual(g.cpu.fp[0],Int(Float(1).bitPattern))
        let cases:[(Float,Float)] = [(0.375,0.375),(-1,0),(1.5,1)]
        for (input,expected) in cases {
            g.cpu.fp[0] = Int(input.bitPattern)
            try send(g,shape,"setOpacity:")
            g.cpu.fp[0] = 0
            try send(g,shape,"opacity")
            XCTAssertEqual(g.cpu.fp[0],Int(expected.bitPattern))
        }
        g.cpu.fp[0] = Int(Float.nan.bitPattern)
        XCTAssertThrowsError(try send(g,shape,"setOpacity:"))
        g.cpu.fp[0] = Int(Double(2.5).bitPattern)
        try send(g,shape,"setLineWidth:")
        g.cpu.fp[0] = Int(Double.infinity.bitPattern)
        XCTAssertThrowsError(try send(g,shape,"setLineWidth:"))
        try send(g,shape,"lineWidth")
        XCTAssertEqual(g.cpu.fp[0],Int(Double(2.5).bitPattern))
    }

    private func nestedButton() throws -> (UIKitGuest,Int,Int,Int,Int,Int) {
        // The guest action writes its sender to the controller's first field.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9000402,0xd65f03c0] { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        g.classes[8192] = "Panel"
        g.addedMethods["Panel"] = ["didTap:":4096]
        let controller = try g.make("Panel")
        let root = try g.make("UIView"), outer = try g.make("UIView"), inner = try g.make("UIView")
        let button = try g.make("UIButton")
        g.visible = try g.make("UIWindow")
        g.navigation.current = controller
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":root]
        g.actions[button] = (controller,"didTap:")
        try setFrame(g,outer,[40,90,210,120])
        try setFrame(g,inner,[-5,20,120,60])
        try setFrame(g,button,[7,13,90,32])
        let title = try g.make("NSString")
        g.stringValues[title] = "Select"
        g.cpu.x[3] = 0
        try send(g,button,"setTitle:forState:",title)
        try send(g,root,"addSubview:",outer)
        try send(g,outer,"addSubview:",inner)
        try send(g,inner,"addSubview:",button)
        return (g,controller,root,outer,inner,button)
    }

    func testNestedButtonAndHiddenAncestor() throws {
        let (g,controller,_,outer,inner,button) = try nestedButton()
        let frame = try g.snapshot()
        XCTAssertEqual(frame.screen?.labels.first?.text,"Select")
        XCTAssertEqual(frame.screen?.labels.first?.rect,[42,123,90,32])
        XCTAssertEqual(frame.screen?.labels.first?.button,button)
        try send(g,inner,"bounds")
        XCTAssertEqual(g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },[0,0,120,60])
        try send(g,outer,"setHidden:",1)
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
        XCTAssertThrowsError(try g.tap(button))
        XCTAssertEqual(try g.cpu.read(controller+8,8),0)
        try send(g,outer,"setHidden:",0)
        let tapped = try g.tap(button)
        XCTAssertEqual(try g.cpu.read(controller+8,8),button)
        XCTAssertEqual(tapped.screen?.labels.first?.rect,[42,123,90,32])
        try send(g,button,"removeFromSuperview")
        XCTAssertThrowsError(try g.tap(button))
    }

    func testNestedClippingAndButtonIdentity() throws {
        let (g,controller,root,outer,inner,button) = try nestedButton()
        let sibling = try g.make("UILabel")
        try setFrame(g,sibling,[8,8,25,12])
        try send(g,root,"addSubview:",sibling)
        try setFrame(g,outer,[40,90,100,80])
        try setFrame(g,inner,[-20,25,90,70])
        try setFrame(g,button,[10,-10,100,90])
        func check(_ frame:[Double],_ visible:[Double]?) throws {
            let labels = try g.snapshot().screen?.labels ?? []
            XCTAssertEqual(labels.count,2)
            XCTAssertEqual(labels.last?.visibleRect,[8,8,25,12])
            XCTAssertEqual(labels.first?.rect,frame)
            if let visible {
                XCTAssertEqual(labels.first?.visibleRect,visible)
                XCTAssertEqual(labels.first?.button,button)
            } else {
                let rect = labels.first?.visibleRect ?? []
                XCTAssertTrue(rect.count == 4 && (rect[2] == 0 || rect[3] == 0))
                XCTAssertTrue(labels.first?.button == nil)
            }
        }
        let original:[Double] = [30,105,100,90]
        try check(original,original)
        try send(g,outer,"setClipsToBounds:",1)
        try send(g,outer,"layer")
        let outerLayer = g.cpu.x[0]
        try send(g,outerLayer,"masksToBounds")
        XCTAssertEqual(g.cpu.x[0],1)
        try check(original,[40,105,90,65])

        try send(g,inner,"layer")
        let innerLayer = g.cpu.x[0]
        try send(g,innerLayer,"setMasksToBounds:",1)
        try send(g,inner,"clipsToBounds")
        XCTAssertEqual(g.cpu.x[0],1)
        try check(original,[40,115,70,55])

        // Moving the entire inner subtree outside the outer clip keeps its label index.
        try setFrame(g,inner,[100,25,90,70])
        try check([150,105,100,90],nil)
        XCTAssertThrowsError(try g.tap(button))
        XCTAssertEqual(try g.cpu.read(controller+8,8),0)
        try setFrame(g,innerLayer,[25,25,90,70])
        let moved:[Double] = [75,105,100,90]
        try check(moved,[75,115,65,55])
        _ = try g.tap(button)
        XCTAssertEqual(try g.cpu.read(controller+8,8),button)

        try send(g,outerLayer,"setMasksToBounds:",0)
        try send(g,outer,"clipsToBounds")
        XCTAssertEqual(g.cpu.x[0],0)
        try check(moved,[75,115,80,70])
        try send(g,inner,"setClipsToBounds:",0)
        try send(g,innerLayer,"masksToBounds")
        XCTAssertEqual(g.cpu.x[0],0)
        try check(moved,moved)
    }

    func testViewOrderReparentingAndCycles() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), box = try g.make("UIView")
        let a = try g.make("UILabel"), b = try g.make("UILabel")
        try setFrame(g,box,[30,20,100,44])
        try setFrame(g,a,[1,4,50,20])
        try setFrame(g,b,[8,2,50,20])
        try send(g,root,"addSubview:",box)
        try send(g,box,"addSubview:",a)
        try send(g,box,"addSubview:",b)
        try send(g,box,"addSubview:",a)
        XCTAssertEqual(try g.displayedLabels(in:root).map { $0.rect[0] },[38,31])
        XCTAssertThrowsError(try send(g,box,"addSubview:",root))
        XCTAssertThrowsError(try send(g,box,"addSubview:",box))
        try send(g,root,"addSubview:",a)
        try send(g,a,"superview")
        XCTAssertEqual(g.cpu.x[0],root)
        XCTAssertEqual(try g.displayedLabels(in:root).map { $0.rect[0] },[38,1])
        XCTAssertThrowsError(try setFrame(g,box,[Double.nan,0,100,100]))
        g.children[b] = [box]
        XCTAssertThrowsError(try g.displayedLabels(in:root))
    }
}
