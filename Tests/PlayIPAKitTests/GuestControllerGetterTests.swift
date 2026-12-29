import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestControllerGetterTests: XCTestCase {
    func testLargeContentInteractionMovesBetweenViewsWithoutAddingSubviews() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("UIView"), b = try g.make("UIView")
        let viewer = try g.make("UILargeContentViewerInteraction")
        @discardableResult func send(_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send(viewer,"initWithDelegate:",a),viewer)
        XCTAssertEqual(try send(viewer,"delegate"),a)
        XCTAssertEqual(try send(viewer,"view"),0)
        try send(a,"addInteraction:",viewer)
        try send(a,"addInteraction:",viewer)
        let snapshot = try send(a,"interactions")
        try send(b,"addInteraction:",viewer)
        try send(a,"removeInteraction:",viewer)
        XCTAssertEqual(try send(viewer,"view"),b)
        XCTAssertEqual(g.collection.arrays[snapshot],[viewer])
        let aItems = try send(a,"interactions"), bItems = try send(b,"interactions")
        XCTAssertEqual(g.collection.arrays[aItems],[])
        XCTAssertEqual(g.collection.arrays[bItems],[viewer])
        XCTAssertNil(g.children[b])
        try send(b,"removeInteraction:",viewer)
        XCTAssertEqual(try send(viewer,"view"),0)
        XCTAssertThrowsError(try send(b,"addInteraction:",a))
    }

    func testGuestWindowAndViewGettersReadTheirOwnIvars() throws {
        let base = 4096
        var bytes = Data(count:32+256)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(8,8192)
        put(32,base+64)
        put(64+8,32,4)
        put(64+32,base+128)
        put(128,24,4)
        put(132,2,4)
        for (i,name) in ["window","view"].enumerated() {
            let record = 136+24*i, text = 192+8*i, imp = 216+8*i
            put(record,base+text)
            put(record+16,base+imp)
            for (j,byte) in name.utf8.enumerated() { put(text+j,Int(byte),1) }
            put(imp,0xf9400800+(i<<10),4) // ldr x0, [x0, #16 or #24]
            put(imp+4,0xd65f03c0,4)       // ret
        }
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((base,32,256))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIViewController"
        g.image.imports[8200] = "_objc_msgSend"
        g.classes[base] = "ContainerImpl"
        g.initializedClasses.insert(base)
        g.classIDs["ContainerImpl"] = base
        let owner = try g.make("ContainerImpl")
        let window = try g.make("UIWindow"), view = try g.make("UIView")
        try cpu.write(owner+16,window,8)
        try cpu.write(owner+24,view,8)
        for (name,expected) in [("window",window),("view",view)] {
            cpu.x[0] = owner
            cpu.x[1] = try g.registerSelector(name)
            try cpu.execute(8200,call:g.dispatch)
            XCTAssertEqual(cpu.x[0],expected)
        }
        XCTAssertNil(g.attributes[owner]?["view"])
        XCTAssertEqual(g.visible,0)
    }

    func testInheritedNodeBoundsAndFrameTakePrecedenceOverViewport() throws {
        let base = 4096, subclass = base+256
        var bytes = Data(count:32+384)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(8,8192)
        put(32,base+64)
        put(96,base+128)
        put(128,24,4)
        put(132,2,4)
        for (i,name) in ["bounds","frame"].enumerated() {
            let record = 136+24*i, text = 192+8*i, imp = 216+8*i
            put(record,base+text)
            put(record+16,base+imp)
            for (j,byte) in name.utf8.enumerated() { put(text+j,Int(byte),1) }
            put(imp,0xfd400802+(i<<10),4) // ldr d2, [x0, #16 or #24]
            put(imp+4,0xd65f03c0,4)
        }
        put(264,base)
        put(288,base+320)
        put(328,32,4)
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((base,32,384))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIView"
        g.image.imports[8200] = "_objc_msgSend"
        for (address,name) in [(base,"LayoutNode"),(subclass,"TextNode")] {
            g.classes[address] = name
            g.classIDs[name] = address
            g.initializedClasses.insert(address)
        }
        let node = try g.make("TextNode")
        for (i,name) in ["bounds","frame"].enumerated() {
            let bits = Int(Double(250+i).bitPattern)
            try cpu.write(node+16+i*8,bits,8)
            cpu.x[0] = node
            cpu.x[1] = try g.registerSelector(name)
            try cpu.execute(8200,call:g.dispatch)
            XCTAssertEqual(cpu.fp[2],bits)
            let pair = try cpu.reserve(16)
            try cpu.write(pair,node,8)
            try cpu.write(pair+8,base,8)
            g.viewFrames[node] = [1,2,100,40]
            cpu.x[0] = pair
            cpu.x[1] = try g.registerSelector(name)
            try g.dispatch("_objc_msgSendSuper2")
            XCTAssertEqual(cpu.fp[2],Int(100.0.bitPattern))
            XCTAssertEqual(cpu.fp[0],Int(Double(i).bitPattern))
        }
    }

    func testInheritedViewInitSendsZeroFrameOnlyToViewSubclasses() throws {
        let base = 4096
        var bytes = Data(count:32+256)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(8,8192)
        put(32,base+64)
        put(64+8,56,4)
        put(64+32,base+128)
        put(128,24,4)
        put(132,1,4)
        put(136,base+168)
        put(152,base+192)
        for (i,byte) in "initWithFrame:".utf8.enumerated() { put(168+i,Int(byte),1) }
        // Store all four incoming doubles and the selector in the receiver.
        for i in 0..<4 { put(192+4*i,0xfd000800+(i<<10)+i,4) }
        put(208,0xf9001801,4) // str x1, [x0, #48]
        put(212,0xd65f03c0,4) // ret
        for parent in ["UIView","NSObject"] {
            let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
            g.image.segments.append((base,32,256))
            g.image.imports[8192] = "_OBJC_CLASS_$_"+parent
            g.image.imports[8200] = "_objc_msgSend"
            g.classes[base] = "PanelImpl"
            g.classIDs["PanelImpl"] = base
            g.initializedClasses.insert(base)
            let panel = try g.make("PanelImpl")
            for i in 0..<4 {
                cpu.fp[i] = Int(Double(i+1).bitPattern)
                try cpu.write(panel+16+8*i,-1,8)
            }
            cpu.x[0] = panel
            cpu.x[1] = try g.registerSelector("init")
            try cpu.execute(8200,call:g.dispatch)
            XCTAssertEqual(cpu.x[0],panel)
            XCTAssertEqual(try cpu.read(panel+48,8),parent == "UIView" ? base+168 : 0)
            for i in 0..<4 {
                XCTAssertEqual(try cpu.read(panel+16+8*i,8),parent == "UIView" ? 0 : -1)
            }
        }
    }

    func testReusableViewSuperInitializerStoresFrameAndReturnsReceiver() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.classes[4096] = "CustomHeader"
        g.image.relocated[4104] = 8192
        g.image.imports[8192] = "_OBJC_CLASS_$_UICollectionReusableView"
        let header = try g.make("CustomHeader")
        let receiver = try g.cpu.reserve(16)
        try g.cpu.write(receiver,header,8)
        try g.cpu.write(receiver+8,4096,8)
        g.cpu.x[0] = receiver
        g.cpu.x[1] = try g.registerSelector("initWithFrame:")
        for (i,value) in [5.0,10,300,48].enumerated() { g.cpu.fp[i] = Int(value.bitPattern) }
        try g.dispatch("_objc_msgSendSuper2")
        XCTAssertEqual(g.cpu.x[0],header)
        XCTAssertEqual(g.viewFrames[header],[5,10,300,48])
    }

    func testLabelSuperCallsKeepRenderedColorAndPropertiesInSync() throws {
        let base = 4096
        var bytes = Data(count:32+48)
        bytes[32+9] = 32 // imported UILabel at 0x2000
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((base,32,48))
        g.image.imports[8192] = "_OBJC_CLASS_$_UILabel"
        g.classes[base] = "Caption"
        let label = try g.make("Caption"), color = try g.make("systemBlueColor")
        let receiver = try cpu.reserve(16)
        try cpu.write(receiver,label,8)
        try cpu.write(receiver+8,base,8)
        func invoke(_ selector:String,_ value:Int = 0) throws -> Int {
            cpu.x[0] = receiver
            cpu.x[1] = try g.registerSelector(selector)
            cpu.x[2] = value
            try g.dispatch("_objc_msgSendSuper2")
            return cpu.x[0]
        }
        XCTAssertEqual(try invoke("effectiveUserInterfaceLayoutDirection"),0)
        _ = try invoke("setTextColor:",color)
        XCTAssertEqual(try invoke("textColor"),color)
        XCTAssertEqual(g.labels[label]?.color,"systemBlueColor")
        let text = try g.make("NSString")
        g.stringValues[text] = "Caption"
        _ = try invoke("setText:",text)
        XCTAssertEqual(try invoke("text"),text)
        XCTAssertEqual(g.labels[label]?.text,"Caption")
        _ = try invoke("setText:",0)
        XCTAssertEqual(g.labels[label]?.text,"")
    }

    func testButtonSizeToFitExecutesGuestOverrideWithOriginalBounds() throws {
        let base = 4096
        var bytes = Data(count:32+256)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(8,8192)
        put(32,base+64)
        put(64+8,48,4)
        put(64+32,base+128)
        put(128,24,4)
        put(132,1,4)
        put(136,base+168)
        put(152,base+192)
        for (i,byte) in "sizeThatFits:".utf8.enumerated() { put(168+i,Int(byte),1) }
        put(192,0xfd000800,4) // str d0, [x0,#16]
        put(196,0xfd000c01,4) // str d1, [x0,#24]
        put(200,0xfd400c00,4) // ldr d0, [x0,#24]
        put(204,0xfd400801,4) // ldr d1, [x0,#16]
        put(208,0xd65f03c0,4)
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,256))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIButton"
        g.classes[base] = "SwapButton"
        g.classIDs["SwapButton"] = base
        g.initializedClasses.insert(base)
        let button = try g.make("SwapButton")
        g.viewFrames[button] = [3,5,46,27]
        g.cpu.x[0] = button
        try g.dispatch("_objc_msgSend$sizeToFit")
        XCTAssertEqual(g.viewFrames[button],[3,5,27,46])
        let plain = try g.make("UIButton")
        g.labels[plain] = GuestLabel()
        g.labels[plain]?.text = "猫"
        g.labels[plain]?.fontSize = 20
        g.labels[plain]?.contentInsets = [3,4,5,6]
        g.viewFrames[plain] = [1,2,3,4]
        g.cpu.x[0] = plain
        try g.dispatch("_objc_msgSend$sizeToFit")
        XCTAssertEqual(g.viewFrames[plain],[1,2,30,34])
    }

    func testImportedControllerInheritsIdentityComparison() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = try g.make("UIViewController"), second = try g.make("UIViewController")
        for other in [first,second,0] {
            g.cpu.x[0] = first
            g.cpu.x[2] = other
            try g.dispatch("_objc_msgSend$isEqual:")
            XCTAssertEqual(g.cpu.x[0],other == first ? 1 : 0)
        }
        g.cpu.x[0] = first
        try g.dispatch("_objc_msgSend$hash")
        XCTAssertEqual(g.cpu.x[0],first)
        let a = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "Title"
        g.stringValues[b] = "Title"
        g.cpu.x[0] = a
        g.cpu.x[2] = b
        try g.dispatch("_objc_msgSend$isEqual:")
        XCTAssertEqual(g.cpu.x[0],1)
    }

    func testImageViewInvertColorsFlagIsPerView() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let icon = try g.make("UIImageView"), other = try g.make("UIImageView")
        for flag in [1,0] {
            g.cpu.x[0] = icon
            g.cpu.x[2] = flag
            try g.dispatch("_objc_msgSend$setAccessibilityIgnoresInvertColors:")
            for view in [icon,other] {
                g.cpu.x[0] = view
                try g.dispatch("_objc_msgSend$accessibilityIgnoresInvertColors")
                XCTAssertEqual(g.cpu.x[0],view == icon ? flag : 0)
            }
        }
    }

    func testViewSizeThatFitsDefaultsToExistingBounds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UIView")
        g.viewFrames[view] = [8,9,30,11]
        g.cpu.x[0] = view
        g.cpu.fp[0] = Int(150.0.bitPattern)
        g.cpu.fp[1] = Int(81.0.bitPattern)
        try g.dispatch("_objc_msgSend$sizeThatFits:")
        XCTAssertEqual(g.cpu.fp[0],Int(30.0.bitPattern))
        XCTAssertEqual(g.cpu.fp[1],Int(11.0.bitPattern))
        g.cpu.x[0] = view
        try g.dispatch("_objc_msgSend$sizeToFit")
        XCTAssertEqual(g.viewFrames[view],[8,9,30,11])
    }

    func testButtonAlignmentBeforeAndAfterSettingTitle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton"), title = try g.make("NSString")
        g.stringValues[title] = "Title"
        @discardableResult func send(_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = button
            g.cpu.x[2] = arg
            g.cpu.x[3] = 0
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send("contentHorizontalAlignment"),0)
        try send("setContentHorizontalAlignment:",5)
        try send("setTitle:forState:",title)
        XCTAssertEqual(g.labels[button]?.alignment,2)
        try send("setContentHorizontalAlignment:",1)
        XCTAssertEqual(g.labels[button]?.alignment,0)
        try send("setContentVerticalAlignment:",2)
        XCTAssertEqual(try send("contentVerticalAlignment"),2)
        XCTAssertThrowsError(try send("setContentHorizontalAlignment:",6))
        XCTAssertEqual(try send("contentHorizontalAlignment"),1)
    }

    func testIntrinsicSizeUsesTextLineLimitAndGuestFontSize() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let label = try g.make("UILabel")
        func size() throws -> [Double] {
            _ = try g.foundation("intrinsicContentSize",label,"UILabel",0)
            return g.cpu.fp.prefix(2).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        XCTAssertEqual(try size(),[0,0])
        g.labels[label] = GuestLabel()
        g.labels[label]?.text = "文字\n一"
        g.labels[label]?.fontSize = 20
        XCTAssertEqual(try size(),[40,26])
        g.labels[label]?.lines = 0
        XCTAssertEqual(try size(),[40,52])
        g.cpu.fp[0] = Int(20.0.bitPattern)
        _ = try g.foundation("sizeThatFits:",label,"UILabel",0)
        XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0])),20)
        XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[1])),78)
        g.viewFrames[label] = [2,3,4,5]
        _ = try g.foundation("sizeToFit",label,"UILabel",0)
        XCTAssertEqual(g.viewFrames[label],[2,3,40,52])
        g.labels[label]?.fontSize = .infinity
        XCTAssertThrowsError(try size())
        _ = try g.foundation("intrinsicContentSize",try g.make("UIView"),"UIView",0)
        XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0])),-1)
    }

    func testRecognizerMovesBetweenViewsAndKeepsArraySnapshot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("UIView"), b = try g.make("UIView")
        let r = try g.make("UIScreenEdgePanGestureRecognizer")
        func send(_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[1] = try g.registerSelector(selector)
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend")
            return g.cpu.x[0]
        }
        let press = try g.make("UILongPressGestureRecognizer")
        _ = try send(press,"minimumPressDuration")
        XCTAssertEqual(g.cpu.fp[0],Int(0.5.bitPattern))
        g.cpu.fp[0] = Int(0.25.bitPattern)
        _ = try send(press,"setMinimumPressDuration:")
        _ = try send(press,"allowableMovement")
        XCTAssertEqual(g.cpu.fp[0],Int(10.0.bitPattern))
        _ = try send(press,"minimumPressDuration")
        XCTAssertEqual(g.cpu.fp[0],Int(0.25.bitPattern))
        g.cpu.x[3] = 0
        _ = try send(r,"initWithTarget:action:",a)
        XCTAssertEqual(g.gestureTargets[r]?.count,0)
        _ = try send(r,"setEdges:",4)
        XCTAssertEqual(try send(r,"edges"),4)
        g.cpu.x[3] = try g.registerSelector("pan:")
        XCTAssertEqual(try send(r,"initWithTarget:action:",a),r)
        XCTAssertEqual(g.gestureTargets[r]?.first?.target,a)
        _ = try send(r,"addTarget:action:",a)
        _ = try send(r,"addTarget:action:",b)
        XCTAssertEqual(g.gestureTargets[r]?.count,2)
        g.cpu.x[3] = 0
        _ = try send(r,"removeTarget:action:",b)
        XCTAssertEqual(g.gestureTargets[r]?.count,1)
        XCTAssertEqual(g.gestureTargets[r]?.first?.action,"pan:")
        XCTAssertEqual(try send(r,"isEnabled"),1)
        _ = try send(r,"setEnabled:",0)
        XCTAssertEqual(try send(r,"isEnabled"),0)
        XCTAssertEqual(try send(r,"view"),0)
        XCTAssertEqual(try send(try g.make("UILabel"),"effectiveUserInterfaceLayoutDirection"),0)
        _ = try send(a,"addGestureRecognizer:",r)
        _ = try send(a,"addGestureRecognizer:",r)
        XCTAssertEqual(try send(r,"view"),a)
        let snapshot = try send(a,"gestureRecognizers")
        _ = try send(b,"addGestureRecognizer:",r)
        _ = try send(a,"removeGestureRecognizer:",r)
        XCTAssertEqual(try send(a,"gestureRecognizers"),0)
        XCTAssertEqual(try send(r,"view"),b)
        XCTAssertEqual(g.collection.arrays[snapshot],[r])
        XCTAssertNil(g.children[b])
        _ = try send(b,"removeGestureRecognizer:",r)
        XCTAssertEqual(try send(r,"view"),0)
        XCTAssertThrowsError(try send(a,"addGestureRecognizer:",b))
    }

    func testButtonImageAndTintFollowControlState() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton")
        func send(_ id:Int,_ selector:String,_ value:Int = 0,_ state:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = value
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$" + selector)
            return g.cpu.x[0]
        }
        let view = try send(button,"imageView"), tint = try g.make("UIColor")
        XCTAssertEqual(g.type(view),"UIImageView")
        _ = try send(button,"setTintColor:",tint)
        XCTAssertEqual(try send(view,"tintColor"),tint)
        let image = try g.make("UIImage"), selected = try g.make("UIImage")
        let raster = try XCTUnwrap(GuestRaster(width:6,height:4))
        g.pictures[image] = GuestPicture(try XCTUnwrap(raster.png()),scale:2)
        g.pictures[selected] = GuestPicture(try XCTUnwrap(raster.png()),scale:1)
        _ = try send(button,"setImage:forState:",image)
        _ = try send(button,"setImage:forState:",selected,4)
        XCTAssertEqual(try send(view,"image"),image)
        XCTAssertEqual(try g.guestIntrinsicSize(view,kind:"UIImageView").width,3)
        _ = try send(button,"setSelected:",1)
        XCTAssertEqual(try send(button,"imageView"),view)
        XCTAssertEqual(try send(view,"image"),selected)
        _ = try send(button,"setImage:forState:",0,4)
        XCTAssertEqual(try send(button,"currentImage"),image)
    }

    func testButtonRectsCenterPairBeforeApplyingIndividualInsets() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let button = try g.make("UIButton"), image = try g.make("UIImage")
        let title = try g.make("NSString")
        g.stringValues[title] = "Hi"
        let raster = try XCTUnwrap(GuestRaster(width:32,height:20))
        g.pictures[image] = GuestPicture(try XCTUnwrap(raster.png()),scale:2)
        @discardableResult func send(_ selector:String,_ rect:[Double],arg:Int = 0) throws -> [Double] {
            g.cpu.x[0] = button
            g.cpu.x[2] = arg
            g.cpu.x[3] = 0
            for (i,value) in rect.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
        }
        try send("setTitle:forState:",[],arg:title)
        g.labels[button]?.fontSize = 20
        try send("setImage:forState:",[],arg:image)
        try send("setContentEdgeInsets:",[5,4,7,6])
        let content = try send("contentRectForBounds:",[10,20,130,72])
        XCTAssertEqual(content,[14,25,120,60])
        // A 16 x 10 image and 22 x 26 title share a horizontal center at x=74.
        // Each has its own vertical center at y=55.
        XCTAssertEqual(try send("imageRectForContentRect:",content),[55,50,16,10])
        XCTAssertEqual(try send("titleRectForContentRect:",content),[71,42,22,26])
        try send("setImageEdgeInsets:",[2,3,1,2])
        try send("setTitleEdgeInsets:",[1,2,3,4])
        XCTAssertEqual(try send("imageRectForContentRect:",content),[58,52,11,7])
        XCTAssertEqual(try send("titleRectForContentRect:",content),[73,43,16,22])
        XCTAssertEqual(try send("contentRectForBounds:",[10,20,130,72]),content)
        XCTAssertEqual(try send("contentRectForBounds:",[0,0,0,0]),[4,5,0,0])
        XCTAssertThrowsError(try send("contentRectForBounds:",[0,0,.nan,60]))
    }

    func testLayerShadowPathRetainsGuestPathAndRejectsOtherObjects() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CALayer"), path = try g.make("CGPath"), other = try g.make("NSObject")
        @discardableResult func send(_ selector:String,_ value:Int = 0) throws -> Int {
            g.cpu.x[0] = layer
            g.cpu.x[2] = value
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send("shadowPath"),0)
        try send("setShadowPath:",path)
        XCTAssertEqual(try send("shadowPath"),path)
        XCTAssertThrowsError(try send("setShadowPath:",other))
        XCTAssertEqual(try send("shadowPath"),path)
        let mutable = try g.make("CGMutablePath")
        try send("setShadowPath:",mutable)
        XCTAssertEqual(try send("shadowPath"),mutable)
        try send("setShadowPath:",0)
        XCTAssertEqual(try send("shadowPath"),0)
    }

    func testButtonBackgroundKeepsTitleAndSingleLayoutSlot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), button = try g.make("UIButton")
        @discardableResult func send(_ selector:String,_ value:Int = 0,_ state:Int = 0) throws -> Int {
            g.cpu.x[0] = button
            g.cpu.x[2] = value
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        let normal = try g.make("UIImage"), selected = try g.make("UIImage")
        let raster = try XCTUnwrap(GuestRaster(width:4,height:4))
        let png = try XCTUnwrap(raster.png())
        g.pictures[normal] = GuestPicture(png,scale:1)
        g.pictures[selected] = GuestPicture(png,scale:2)
        let title = try g.make("NSString")
        g.stringValues[title] = "Open"
        try send("setTitle:forState:",title)
        try g.attachView(button,to:root)
        g.layout = ConstraintLayout(root:root,children:[button],rules:[])
        try send("setBackgroundImage:forState:",normal)
        try send("setBackgroundImage:forState:",selected,4)
        XCTAssertEqual(try send("backgroundImageForState:",4),selected)
        XCTAssertEqual(try send("currentBackgroundImage"),normal)
        XCTAssertEqual(try send("currentImage"),0)
        try send("setSelected:",1)
        XCTAssertEqual(try send("currentBackgroundImage"),selected)
        let labels = try g.displayedLabels(in:root)
        XCTAssertEqual(labels.count,1)
        let label = try XCTUnwrap(labels.first)
        XCTAssertEqual(label.text,"Open")
        XCTAssertEqual(label.button,button)
        XCTAssertNil(label.picture)
        XCTAssertEqual(label.buttonBackground?.scale,2)
        try send("setBackgroundImage:forState:",0,4)
        XCTAssertEqual(try send("currentBackgroundImage"),normal)
        XCTAssertEqual(try g.displayedLabels(in:root).first?.buttonBackground?.scale,1)
        try send("setHidden:",1)
        XCTAssertNil(try g.displayedLabels(in:root).first?.buttonBackground)
        try send("setHidden:",0)
        try send("setBackgroundImage:forState:",0)
        XCTAssertNil(try g.displayedLabels(in:root).first?.buttonBackground)
        XCTAssertThrowsError(try send("setBackgroundImage:forState:",normal,16))
        XCTAssertThrowsError(try send("setBackgroundImage:forState:",title))
    }

    func testPlainWindowAndOwnerUseStoredProperties() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let owner = try g.make("NSObject"), window = try g.make("UIWindow")
        let root = try g.make("UIViewController")
        func send(_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[1] = try g.registerSelector(selector)
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend")
            XCTAssertNil(g.cpu.continuation)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send(owner,"window"),0)
        _ = try send(owner,"setWindow:",window)
        _ = try send(window,"setRootViewController:",root)
        XCTAssertEqual(try send(owner,"window"),window)
        XCTAssertEqual(try send(window,"rootViewController"),root)
        XCTAssertEqual(g.visible,0)
        _ = try send(window,"makeKeyAndVisible")
        XCTAssertEqual(g.visible,window)
    }
}
