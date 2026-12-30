import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCollectionCellsTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ a:Int = 0,_ b:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = a
        g.cpu.x[3] = b
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func fixture(stagedReload:Bool = false) throws -> (UIKitGuest,Int,Int,Int) {
        let entry = 4096, sourceClass = 9000
        var words:[UInt32] = [
            0xd2800020,0xd65f03c0, // numberOfSections... returns 1
            0xf9400400,0xd65f03c0  // numberOfItems... returns self.count at +8
        ]
        var imports = [Int:String]()
        func sendMessage(_ name:String) {
            let target = 12288+4*imports.count
            imports[target] = "_objc_msgSend$"+name
            let relative = (target-entry)/4 - words.count
            words.append(0x94000000 | UInt32(relative))
        }
        // The ARM64 data source receives self, _cmd, collection, index path.
        // Preserve the link in x20 and self in x19 across the dispatch calls.
        words += [0xaa1e03f4,0xaa0003f3,0xaa0203e0,0xf9400a62] // x0=collection; x2=self.identifier
        sendMessage("dequeueReusableCellWithReuseIdentifier:forIndexPath:")
        words += [0xaa0003f5] // x21=cell
        sendMessage("contentView")
        words += [0xaa0003f6,0xd2840000] // x22=content; x0=UILabel class at 8192
        sendMessage("alloc")
        words += [0xfd401260,0xfd401661,0xfd401a62,0xfd401e63] // d0...d3=self.labelFrame
        sendMessage("initWithFrame:")
        words += [0xaa0003f7,0xf9400e62] // x23=label; x2=self.title
        sendMessage("setText:")
        words += [0xaa1603e0,0xaa1703e2] // x0=content; x2=label
        sendMessage("addSubview:")
        words += [0xaa1503e0,0xaa1403fe,0xd65f03c0] // return cell
        // Completion receives a copied block, NSData, response, and error.
        // Decode UTF-8 and extract the title in ARM64 before reloading the view.
        let completion = entry + 4*words.count
        let noData = words.count
        words += [0xb4000001,0xaa1e03f4,0xf9401013,0xf9401415] // cbz x1,ret; save link, source and view
        words += [0xaa0103f6,0xd2840500] // x22=data; x0=NSString class at 8232
        sendMessage("alloc")
        words += [0xaa1603e2,0xd2800083] // x2=data; x3=NSUTF8StringEncoding
        sendMessage("initWithData:encoding:")
        words += [0xf9402262] // x2=opening tag
        sendMessage("componentsSeparatedByString:")
        sendMessage("lastObject")
        words += [0xf9402662] // x2=closing tag
        sendMessage("componentsSeparatedByString:")
        sendMessage("firstObject")
        words += [0xf9000e60,0xd2800028,0xf9000668,0xaa1503e0] // source.title=x0; source.count=1; x0=view
        sendMessage("reloadData")
        words += [0xaa1403fe,0xd65f03c0]
        words[noData] |= UInt32(words.count-1-noData) << 5
        let forward = entry + 4*words.count
        words += [0xf9000802,0xf9400400,0xd65f03c0] // proxy.lastSelector=x2; return proxy.target
        let reload = entry + 4*words.count
        if stagedReload {
            // Count override calls and tail-call [super reloadData] with objc_super at +24.
            words += [0xf9400808,0x91000508,0xf9000808,0x91006000]
            imports[16384] = "_objc_msgSendSuper2"
            words.append(0x14000000 | UInt32((16384-entry)/4 - words.count))
            // Count section queries at +104 and return the source's current value at +96.
            words += [0xf9403408,0x91000508,0xf9003408,0xf9403000,0xd65f03c0]
        }
        var data = Data(count:32)
        for word in words { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((entry,32,words.count*4))
        g.image.sections["__text"] = (entry,words.count*4)
        for (target,name) in imports { g.image.imports[target] = name }
        g.image.imports[8192] = "_OBJC_CLASS_$_UILabel"
        g.image.imports[8200] = "_OBJC_CLASS_$_UICollectionViewCell"
        g.image.imports[8208] = "_OBJC_CLASS_$_NSIndexPath"
        g.image.imports[8216] = "_OBJC_CLASS_$_NSURLSession"
        g.image.imports[8224] = "_OBJC_CLASS_$_NSURL"
        g.image.imports[8232] = "_OBJC_CLASS_$_NSString"
        g.image.imports[8240] = "_OBJC_CLASS_$_NSOperationQueue"
        g.argv = cpu.x[31]
        let source = try g.make("Rows")
        g.classes[sourceClass] = "Rows"
        g.classIDs["Rows"] = sourceClass
        g.initializedClasses.insert(sourceClass)
        g.addedMethods["Rows"] = ["numberOfSectionsInCollectionView:":entry,
                                  "collectionView:numberOfItemsInSection:":entry+8,
                                  "collectionView:cellForItemAtIndexPath:":entry+16]
        g.addedMethods["RowsProxy"] = ["forwardingTargetForSelector:":forward]
        let identifier = try g.modelText("row")
        try cpu.write(source+8,3,8)
        try cpu.write(source+16,identifier,8)
        try cpu.write(source+24,g.modelText("Guest row"),8)
        for (i,n) in [4.0,6,112,24].enumerated() {
            try cpu.write(source+32+i*8,Int(truncatingIfNeeded:n.bitPattern),8)
        }
        let layout = try g.make("UICollectionViewFlowLayout"), view = try g.make("UICollectionView")
        cpu.fp[0] = Int(120.0.bitPattern); cpu.fp[1] = Int(40.0.bitPattern)
        try send(g,layout,"setItemSize:")
        for (i,n) in [0.0,0,120,95].enumerated() { cpu.fp[i] = Int(n.bitPattern) }
        try send(g,view,"initWithFrame:collectionViewLayout:",layout)
        try send(g,view,"registerClass:forCellWithReuseIdentifier:",8200,identifier)
        try send(g,view,"setDataSource:",source)
        let controller = try g.make("UIViewController")
        g.visible = try g.make("UIWindow")
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":view]
        try g.updateController()
        if stagedReload {
            g.objects[view] = "StagedCollection"
            g.classes[9600] = "StagedCollection"
            g.classIDs["StagedCollection"] = 9600
            g.initializedClasses.insert(9600)
            g.image.imports[8248] = "_OBJC_CLASS_$_UICollectionView"
            g.image.relocated[9600+8] = 8248
            g.image.relocated[9600+32] = 9800
            g.image.relocated[9800+32] = 0
            g.addedMethods["StagedCollection"] = ["reloadData":reload]
            g.addedMethods["Rows"]?["numberOfSectionsInCollectionView:"] = reload+20
            try cpu.write(view+24,view,8)
            try cpu.write(view+32,9600,8)
        }
        return (g,view,source,completion)
    }

    private func proxies(_ g:UIKitGuest,_ source:Int) throws -> (Int,Int) {
        let a = try g.make("RowsProxy"), b = try g.make("RowsProxy")
        g.classes[9600] = "RowsProxy"
        g.classIDs["RowsProxy"] = 9600
        g.image.relocated[9600+8] = 0
        g.image.relocated[9600+32] = 9800
        g.image.relocated[9800+32] = 0
        try g.cpu.write(a+8,b,8)
        try g.cpu.write(b+8,source,8)
        return (a,b)
    }

    func testWindowCallbacksPrecedeCollectionLoadingAndRunOnce() throws {
        var data = Data(count:32)
        // Save the incoming window, then increment the did-move count.
        for var word:UInt32 in [0xf9000402,0xd65f03c0,0xf9400808,0x91000508,0xf9000808,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,24))
        let view = try g.make("HostedCollection"), window = try g.make("UIWindow")
        g.classes[8192] = "HostedCollection"
        g.classIDs["HostedCollection"] = 8192
        g.addedMethods["HostedCollection"] = ["willMoveToWindow:":4096,"didMoveToWindow":4104]
        g.attributes[view] = ["collectionViewLayout":try g.make("UICollectionViewFlowLayout"),"setWindow:":window]
        try g.updateCollectionWindow(view)
        try g.updateCollectionWindow(view)
        XCTAssertEqual(try g.cpu.read(view+8,8),window)
        XCTAssertEqual(try g.cpu.read(view+16,8),1)
        g.attributes[view]?["setWindow:"] = 0
        try g.updateCollectionWindow(view)
        XCTAssertEqual(try g.cpu.read(view+8,8),0)
        XCTAssertEqual(try g.cpu.read(view+16,8),2)
    }

    func testAttachedCellSubviewReceivesOneWindowTransitionAndMarksItsLayer() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0xf9000402,0xd65f03c0,0xf9400808,0x91000508,0xf9000808,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,24))
        let cell = try g.make("UICollectionViewCell"), child = try g.make("CellSubview")
        let window = try g.make("UIWindow")
        g.classes[8192] = "CellSubview"
        g.classIDs["CellSubview"] = 8192
        g.image.relocated[8192+8] = 0
        g.image.relocated[8192+32] = 9216
        g.image.relocated[9216+32] = 0
        g.addedMethods["CellSubview"] = ["willMoveToWindow:":4096,"didMoveToWindow":4104]
        g.attributes[cell] = ["cellPath":try g.make("NSIndexPath")]
        try g.attachView(cell,to:window)
        try g.attachView(child,to:cell)
        try g.performLayout(cell)
        try g.performLayout(cell)
        XCTAssertEqual(try g.cpu.read(child+8,8),window)
        XCTAssertEqual(try g.cpu.read(child+16,8),1)
        g.detachView(child)
        try g.performLayout(child)
        XCTAssertEqual(try g.cpu.read(child+8,8),0)
        XCTAssertEqual(try g.cpu.read(child+16,8),2)
        let ordinary = try g.make("UIView")
        try send(g,ordinary,"setNeedsDisplay")
        XCTAssertEqual(try send(g,g.backingLayer(ordinary),"needsDisplay"),1)
    }

    func testForwardedSourceUsesGuestReceiverAndStaticSelector() throws {
        let (g,view,source,_) = try fixture()
        let (a,b) = try proxies(g,source)
        g.selectors[11200] = "numberOfSectionsInCollectionView:"
        try send(g,view,"setDataSource:",a)
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.text),["Guest row","Guest row"])
        XCTAssertEqual(try g.cpu.read(a+16,8),11200)
        XCTAssertEqual(try g.cpu.read(b+16,8),11200)
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        XCTAssertEqual(try send(g,view,"dataSource"),a)
        // A proxy can implement one method itself and forward the others.
        g.addedMethods["RowsProxy"]?["collectionView:numberOfItemsInSection:"] = 4096
        try send(g,view,"reloadData")
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),1)
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.text),["Guest row"])
    }

    func testForwardingNilSelfAndCycleDoNotCreateCells() throws {
        let (g,view,source,_) = try fixture()
        let (a,b) = try proxies(g,source)
        try send(g,view,"setDataSource:",a)
        for target in [0,b] {
            try g.cpu.write(b+8,target,8)
            XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
            XCTAssertNil(g.attributes[view]?["reloading"])
        }
        try g.cpu.write(b+8,a,8)
        XCTAssertThrowsError(try g.snapshot())
        XCTAssertNil(g.attributes[view]?["reloading"])
        XCTAssertNil(g.attributes[view]?["sections"])
        try g.cpu.write(b+8,source,8)
        XCTAssertEqual(try g.snapshot().screen?.labels.count,2)
    }

    func testBackgroundViewIsBehindCellsAndCanBeReplaced() throws {
        let (g,view,_,_) = try fixture()
        try send(g,view,"reloadData")
        let a = try g.make("UIView"), b = try g.make("UIView")
        XCTAssertEqual(try send(g,view,"backgroundView"),0)
        try send(g,view,"setBackgroundView:",a)
        XCTAssertEqual(try send(g,view,"backgroundView"),a)
        XCTAssertEqual(g.children[view]?.first,a)
        XCTAssertEqual(g.viewFrames[a],[0,0,120,95])
        try send(g,view,"setBackgroundView:",b)
        XCTAssertNil(g.attributes[a]?["superview"])
        XCTAssertEqual(g.children[view]?.first,b)
        try send(g,view,"setBackgroundView:",0)
        XCTAssertNil(g.attributes[b]?["superview"])
        XCTAssertEqual(try send(g,view,"backgroundView"),0)
    }

    func testInitialReloadGoesThroughCollectionOverrideOnce() throws {
        let (g,view,_,_) = try fixture()
        g.objects[view] = "HostedCollection"
        g.classes[9600] = "HostedCollection"
        g.classIDs["HostedCollection"] = 9600
        // The forwarding fixture records x2 into the receiver and returns.
        let recorder = try XCTUnwrap(g.addedMethods["RowsProxy"]?["forwardingTargetForSelector:"])
        g.addedMethods["HostedCollection"] = ["reloadData":recorder]
        try g.cpu.write(view+16,99,8)
        try g.loadInitialGuestCells(view)
        XCTAssertEqual(try g.cpu.read(view+16,8),0)
        XCTAssertNil(g.attributes[view]?["pendingInitialReload"])
        XCTAssertNil(g.attributes[view]?["sections"])
        try g.cpu.write(view+16,123,8)
        try g.loadInitialGuestCells(view)
        XCTAssertEqual(try g.cpu.read(view+16,8),123)
    }

    func testAttributedAccessibilityFieldsAreMetadataOnly() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UIView"), name = try g.make("NSAttributedString")
        g.stringValues[name] = "Assistive description"
        for key in ["Label","Hint","Value"] {
            try send(g,view,"setAccessibilityAttributed" + key + ":",name)
            XCTAssertEqual(try send(g,view,"accessibilityAttributed" + key),name)
            let plain = try send(g,view,"accessibility" + key)
            XCTAssertEqual(try g.text(plain),"Assistive description")
            try send(g,view,"setAccessibility" + key + ":",0)
            XCTAssertEqual(try send(g,view,"accessibilityAttributed" + key),0)
        }
        for (key,values) in [("Frame",[4.5,8.0,320.0,60.0]),("ActivationPoint",[1.0,-2.0])] {
            let bits = values.map { Int(truncatingIfNeeded:$0.bitPattern) }
            for (i,v) in bits.enumerated() { g.cpu.fp[i] = v }
            try send(g,view,"setAccessibility" + key + ":")
            for i in bits.indices { g.cpu.fp[i] = 0 }
            try send(g,view,"accessibility" + key)
            XCTAssertEqual(Array(g.cpu.fp.prefix(bits.count)),bits)
        }
        try send(g,view,"setAccessibilityAttributedLabel:",name)
        XCTAssertNil(g.labels[view])
        XCTAssertTrue(try g.displayedLabels(in:view).isEmpty)
    }

    func testEmptyInitialOverrideRetriesOnlyOnceOnLayoutInvalidation() throws {
        for ready in [true,false] {
            let (g,view,source,_) = try fixture(stagedReload:true)
            XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
            XCTAssertEqual(try g.cpu.read(source+104,8),1)
            if ready { try g.cpu.write(source+96,1,8) }
            try send(g,view,"setNeedsLayout")
            XCTAssertEqual(try g.snapshot().screen?.labels.count,ready ? 2 : 0)
            XCTAssertEqual(try g.cpu.read(source+104,8),2)
            let cells = g.children[view]
            try g.cpu.write(source+96,1,8)
            try g.cpu.write(source+8,1,8)
            try send(g,view,"setNeedsLayout")
            XCTAssertEqual(try g.snapshot().screen?.labels.count,ready ? 2 : 0)
            XCTAssertEqual(g.children[view],cells)
            XCTAssertEqual(try g.cpu.read(source+104,8),2)
            XCTAssertEqual(try g.cpu.read(view+16,8),1)
        }
    }

    func testExplicitReloadSupersedesPendingEmptySourceRetry() throws {
        let (g,view,source,_) = try fixture(stagedReload:true)
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
        try g.cpu.write(source+96,1,8)
        let reload = try XCTUnwrap(g.addedMethods["StagedCollection"]?["reloadData"])
        try g.runBlockHelper(reload,view,g.registerSelector("reloadData"))
        try g.cpu.write(source+8,1,8)
        try send(g,view,"setNeedsLayout")
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.text),["Guest row","Guest row"])
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        XCTAssertEqual(try g.cpu.read(source+104,8),2)
    }

    func testCellSelectionBackgroundStaysBehindGuestContent() throws {
        let (g,view,_,_) = try fixture()
        try send(g,view,"reloadData")
        let visible = try send(g,view,"visibleCells")
        let cell = try XCTUnwrap(g.collection.arrays[visible]?.first)
        let content = try send(g,cell,"contentView")
        let normal = try g.make("UIView"), selected = try g.make("UIView")
        try send(g,cell,"setSelectedBackgroundView:",selected)
        XCTAssertEqual(try send(g,cell,"selectedBackgroundView"),selected)
        XCTAssertNil(g.attributes[selected]?["superview"])
        try send(g,cell,"setHighlighted:",1)
        try send(g,cell,"setBackgroundView:",normal)
        XCTAssertEqual(g.children[cell],[normal,selected,content])
        XCTAssertEqual(g.viewFrames[selected],g.viewFrames[content])
        try send(g,cell,"setSelected:",1)
        try send(g,cell,"setHighlighted:",0)
        XCTAssertEqual(g.children[cell],[normal,selected,content])
        try send(g,cell,"setSelected:",0)
        XCTAssertEqual(g.children[cell],[normal,content])
        try send(g,cell,"setBackgroundView:",0)
        XCTAssertEqual(g.children[cell],[content])
        try send(g,cell,"setSelectedBackgroundView:",0)
        XCTAssertEqual(try send(g,cell,"selectedBackgroundView"),0)
        XCTAssertThrowsError(try send(g,cell,"setBackgroundView:",content))
    }

    func testGuestCellSelectionAndHighlightAreIndependent() throws {
        let (g,view,_,_) = try fixture()
        try send(g,view,"reloadData")
        let list = try send(g,view,"visibleCells")
        let cells = try XCTUnwrap(g.collection.arrays[list])
        let first = try XCTUnwrap(cells.first), last = try XCTUnwrap(cells.last)
        XCTAssertNotEqual(first,last)
        XCTAssertEqual(try send(g,first,"isSelected"),0)
        XCTAssertEqual(try send(g,first,"isHighlighted"),0)
        try send(g,first,"setSelected:",1)
        XCTAssertEqual(try send(g,first,"isSelected"),1)
        XCTAssertEqual(try send(g,first,"isHighlighted"),0)
        try send(g,first,"setHighlighted:",1)
        try send(g,first,"setSelected:",0)
        XCTAssertEqual(try send(g,first,"isSelected"),0)
        XCTAssertEqual(try send(g,first,"isHighlighted"),1)
        XCTAssertEqual(try send(g,last,"isHighlighted"),0)
        try send(g,first,"setHighlighted:",0)
        XCTAssertEqual(try send(g,first,"isHighlighted"),0)
    }

    func testFirstVisibleLayoutLoadsCellsOnceWithoutReloadData() throws {
        let (g,view,source,_) = try fixture()
        try g.performLayout(view,constraintsOnly:true)
        XCTAssertNil(g.attributes[view]?["sections"])
        let first = try XCTUnwrap(g.snapshot().screen)
        XCTAssertEqual(first.labels.map(\.text),["Guest row","Guest row"])
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        let cells = try XCTUnwrap(g.children[view])
        try g.cpu.write(source+8,1,8)
        try send(g,view,"setDataSource:",source)
        try send(g,view,"setNeedsLayout")
        XCTAssertEqual(try g.snapshot().screen?.labels.count,2)
        XCTAssertEqual(g.children[view],cells)
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        try send(g,view,"reloadData")
        XCTAssertEqual(try g.snapshot().screen?.labels.count,1)
    }

    func testFirstLoadWaitsForAttachmentSizeAndVisibleAncestors() throws {
        let (g,view,_,_) = try fixture()
        let container = try g.make("UIView"), parent = try g.make("UIView")
        g.attributes[g.navigation.current]?["view"] = container
        g.viewFrames[container] = [0,0,390,844]
        g.viewFrames[parent] = [0,0,120,95]
        try g.attachView(view,to:parent)
        try g.performLayout(parent)
        XCTAssertNil(g.attributes[view]?["sections"])
        try g.attachView(parent,to:container)
        try send(g,parent,"setHidden:",1)
        try g.performLayout(container)
        XCTAssertNil(g.attributes[view]?["sections"])
        try send(g,parent,"setHidden:",0)
        g.viewFrames[parent] = [390,0,120,95]
        try g.performLayout(container)
        XCTAssertNil(g.attributes[view]?["sections"])
        g.viewFrames[parent] = [0,0,120,95]
        g.viewFrames[view] = [0,0,0,0]
        try g.performLayout(container)
        XCTAssertNil(g.attributes[view]?["sections"])
        g.viewFrames[view] = [0,0,120,95]
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.text),["Guest row","Guest row"])
    }

    func testFirstLoadRequiresCurrentSourceAndVisibleWindow() throws {
        let (g,view,source,_) = try fixture()
        let overlay = try g.make("UIWindow"), owner = try g.make("UIViewController")
        try send(g,overlay,"setRootViewController:",owner)
        try send(g,overlay,"setHidden:",0)
        try g.performLayout(view)
        XCTAssertNil(g.attributes[view]?["sections"])
        try send(g,overlay,"setHidden:",1)
        try send(g,view,"setDataSource:",0)
        try g.performLayout(view)
        XCTAssertNil(g.attributes[view]?["sections"])
        try send(g,view,"setDataSource:",source)
        try g.cpu.write(source+8,0,8)
        try g.performLayout(view)
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),0)
        try g.cpu.write(source+8,1,8)
        try g.performLayout(view)
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),0)
    }

    func testItemLayoutAttributesUseContentCoordinatesAndInvalidateOnReload() throws {
        let (g,view,source,_) = try fixture()
        g.attributes[view]?["contentOffset1"] = Int(2.5.bitPattern)
        try send(g,view,"reloadData")
        let path = try send(g,8208,"indexPathForItem:inSection:",2,0)
        let attrs = try send(g,view,"layoutAttributesForItemAtIndexPath:",path)
        XCTAssertEqual(g.type(attrs),"UICollectionViewLayoutAttributes")
        XCTAssertEqual(try send(g,attrs,"indexPath"),path)
        XCTAssertEqual(try send(g,view,"cellForItemAtIndexPath:",path),0)
        for (name,expected) in [("frame",[0.0,100,120,40]),("center",[60,120]),("size",[120,40]),("bounds",[0,0,120,40])] {
            try send(g,attrs,name)
            XCTAssertEqual(g.cpu.fp.prefix(expected.count).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },expected)
        }
        XCTAssertEqual(try send(g,attrs,"isHidden"),0)
        XCTAssertEqual(try send(g,attrs,"representedElementCategory"),0)
        try g.cpu.write(source+8,1,8)
        try send(g,view,"reloadData")
        XCTAssertEqual(try send(g,view,"layoutAttributesForItemAtIndexPath:",path),0)
        XCTAssertEqual(try send(g,attrs,"indexPath"),path)
    }

    func testHorizontalFlowWrapsDownTheColumnAndScrollsToGuestCells() throws {
        let (g,view,_,_) = try fixture()
        let layout = try send(g,view,"collectionViewLayout")
        try send(g,layout,"setScrollDirection:",1)
        for (i,n) in [1.0,3,4,6].enumerated() { g.cpu.fp[i] = Int(n.bitPattern) }
        try send(g,layout,"setSectionInset:")
        g.cpu.fp[0] = Int(7.0.bitPattern)
        try send(g,layout,"setMinimumInteritemSpacing:")
        g.cpu.fp[0] = Int(13.0.bitPattern)
        try send(g,layout,"setMinimumLineSpacing:")
        try send(g,view,"reloadData")
        // Two 120×40 cells fit vertically in 95 points. The third starts
        // another column after a 13-point gap and is initially offscreen.
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        let screen = try XCTUnwrap(g.snapshot().screen)
        XCTAssertEqual(screen.labels.map(\.text),["Guest row","Guest row"])
        XCTAssertEqual(screen.labels.map(\.rect),[[7,7,112,24],[7,54,112,24]])
        let path = try send(g,8208,"indexPathForItem:inSection:",2,0)
        XCTAssertEqual(try send(g,view,"cellForItemAtIndexPath:",path),0)
        try send(g,view,"contentSize")
        XCTAssertEqual(g.cpu.fp.prefix(2).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },[262,95])
        g.cpu.fp[0] = Int(136.0.bitPattern)
        g.cpu.fp[1] = 0
        try send(g,view,"setContentOffset:")
        try send(g,view,"reloadData")
        let cell = try send(g,view,"cellForItemAtIndexPath:",path)
        XCTAssertNotEqual(cell,0)
        XCTAssertEqual(g.viewFrames[cell],[0,1,120,40])
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.rect),[[4,7,112,24]])
        let attrs = try send(g,view,"layoutAttributesForItemAtIndexPath:",path)
        try send(g,attrs,"frame")
        XCTAssertEqual(g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },[136,1,120,40])
    }

    func testGuestDataSourceCreatesActualVisibleSubviewsAndReplacesRows() throws {
        let (g,view,source,_) = try fixture()
        try send(g,view,"reloadData")
        XCTAssertEqual(try send(g,view,"numberOfSections"),1)
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        let list = try send(g,view,"visibleCells")
        let cells = try XCTUnwrap(g.collection.arrays[list])
        XCTAssertEqual(cells.count,2)
        let screen = try XCTUnwrap(g.snapshot().screen)
        XCTAssertEqual(screen.labels.map(\.text),["Guest row","Guest row"])
        XCTAssertEqual(screen.labels.map(\.rect),[[4,6,112,24],[4,56,112,24]])
        let path = try send(g,8208,"indexPathForItem:inSection:",1,0)
        let cell = try send(g,view,"cellForItemAtIndexPath:",path)
        XCTAssertEqual(cell,cells.last)
        let actual = try send(g,view,"indexPathForCell:",cell)
        XCTAssertEqual(try send(g,actual,"item"),1)
        XCTAssertEqual(try send(g,actual,"section"),0)
        let offscreen = try send(g,8208,"indexPathForItem:inSection:",2,0)
        XCTAssertEqual(try send(g,view,"cellForItemAtIndexPath:",offscreen),0)
        try g.cpu.write(source+8,1,8)
        try g.cpu.write(source+24,g.modelText("Updated"),8)
        try send(g,view,"reloadData")
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.text),["Updated"])
        XCTAssertNil(g.attributes[cell]?["superview"])
        try send(g,view,"setDataSource:",0)
        try send(g,view,"reloadData")
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
    }

    func testReloadBeforeLayoutCreatesCellsOnceUsingReportedCounts() throws {
        let (g,view,source,_) = try fixture()
        for i in 0..<4 { g.cpu.fp[i] = 0 }
        try send(g,view,"setFrame:")
        try send(g,view,"reloadData")
        XCTAssertEqual(try send(g,view,"numberOfItemsInSection:",0),3)
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
        // Changing the backing count should only affect the next explicit reload.
        try g.cpu.write(source+8,1,8)
        g.cpu.fp[2] = Int(120.0.bitPattern)
        g.cpu.fp[3] = Int(95.0.bitPattern)
        try send(g,view,"setFrame:")
        try g.performLayout(view,constraintsOnly:true)
        XCTAssertTrue(g.children[view,default:[]].isEmpty)
        XCTAssertEqual(try g.snapshot().screen?.labels.map(\.rect),[[4,6,112,24],[4,56,112,24]])
        let first = try XCTUnwrap(g.children[view])
        XCTAssertEqual(try g.snapshot().screen?.labels.count,2)
        XCTAssertEqual(g.children[view],first)
        try send(g,view,"reloadData")
        XCTAssertEqual(try g.snapshot().screen?.labels.count,1)
    }

    func testRejectsUnboundedItemsAndOutOfContextDequeues() throws {
        let (g,view,source,_) = try fixture()
        let path = try send(g,8208,"indexPathForItem:inSection:",0,0)
        XCTAssertThrowsError(try send(g,view,"dequeueReusableCellWithReuseIdentifier:forIndexPath:",g.modelText("row"),path))
        try g.cpu.write(source+8,Int.max,8)
        XCTAssertThrowsError(try send(g,view,"reloadData"))
        XCTAssertNil(g.attributes[view]?["reloading"])
        XCTAssertTrue(g.children[view,default:[]].isEmpty)
    }

    private func loadTitle(_ fixture:(UIKitGuest,Int,Int,Int),url:Int) throws -> (String,Int) {
        let (g,view,source,completion) = fixture, cpu = g.cpu
        try cpu.write(source+8,0,8)
        try cpu.write(source+24,0,8)
        try cpu.write(source+64,g.modelText("<title>"),8)
        try cpu.write(source+72,g.modelText("</title>"),8)
        let block = try cpu.reserve(64)
        try cpu.write(block+16,completion,8)
        try cpu.write(block+24,block+48,8)
        try cpu.write(block+32,source,8)
        try cpu.write(block+40,view,8)
        try cpu.write(block+56,48,8)
        _ = try g.foundation("ephemeralSessionConfiguration",0,"NSURLSessionConfiguration",0)
        let config = cpu.x[0]
        let queue = try send(g,8240,"mainQueue")
        cpu.x[4] = queue
        let session = try send(g,8216,"sessionWithConfiguration:delegate:delegateQueue:",config)
        let task = try send(g,session,"dataTaskWithURL:completionHandler:",url,block)
        try cpu.write(block+32,0,8) // The queued copy must retain its captures.
        try send(g,task,"resume")
        XCTAssertEqual(try g.snapshot().screen?.labels.count,0)
        try g.drainBlocks()
        XCTAssertEqual(try send(g,task,"state"),3)
        XCTAssertEqual(try send(g,task,"error"),0)
        let screen = try XCTUnwrap(g.snapshot().screen)
        XCTAssertEqual(screen.labels.count,1)
        let label = try XCTUnwrap(screen.labels.first)
        XCTAssertEqual(label.visibleRect,[4,6,112,24])
        XCTAssertTrue(label.opacity > 0)
        return (label.text,task)
    }

    func testMappedHTTPBodyThroughLocalTaskCreatesGuestCell() throws {
        // No host transport is used. Stage the bytes mapped by httpResponse
        // in the guest store, then use the real queued file data task.
        for title in ["受信 42","Row B"] {
            let sample = try fixture(), g = sample.0
            let bytes = Data("<html><title>\(title)</title></html>".utf8)
            let result = GuestHTTPTransport.Response(data:bytes,statusCode:200,
                headers:["Content-Type":"text/html"],mimeType:"text/html",textEncodingName:"utf-8",
                expectedContentLength:Int64(bytes.count))
            let url = try send(g,8224,"URLWithString:",g.modelText("https://example.com/"))
            let mapped = try g.httpResponse(result,request:GuestRequest(url:url))
            XCTAssertEqual(try send(g,mapped.response,"statusCode"),200)
            let path = "/App/tmp/title.html"
            g.collection.files[path] = try XCTUnwrap(g.collection.data[mapped.data])
            let local = try send(g,8224,"fileURLWithPath:",g.modelText(path))
            let (text,task) = try loadTitle(sample,url:local)
            XCTAssertEqual(text,title)
            XCTAssertEqual(try send(g,task,"countOfBytesReceived"),bytes.count)
            XCTAssertEqual(g.network.requests,0)
        }
    }

    func testLiveHTTPSCompletionCreatesGuestCell() throws {
        guard ProcessInfo.processInfo.environment["CELL_LIVE"] == "1" else {
            throw XCTSkip("Set CELL_LIVE=1 to load example.com")
        }
        let sample = try fixture(), g = sample.0
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        let url = try send(g,8224,"URLWithString:",g.modelText("https://example.com/"))
        let (text,task) = try loadTitle(sample,url:url)
        let response = try send(g,task,"response")
        XCTAssertEqual(try send(g,response,"statusCode"),200)
        XCTAssertEqual(g.network.requests,1)
        XCTAssertGreaterThan(g.network.received,0)
        XCTAssertEqual(g.network.submitted,0)
        XCTAssertEqual(text,"Example Domain")
        print("Guest collection live title verified",text == "Example Domain","bytes",g.network.received)
    }
}
