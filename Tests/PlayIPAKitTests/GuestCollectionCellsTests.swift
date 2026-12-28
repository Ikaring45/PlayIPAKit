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

    private func fixture() throws -> (UIKitGuest,Int,Int) {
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
        var data = Data(count:32)
        for word in words { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((entry,32,words.count*4))
        g.image.sections["__text"] = (entry,words.count*4)
        for (target,name) in imports { g.image.imports[target] = name }
        g.image.imports[8192] = "_OBJC_CLASS_$_UILabel"
        g.image.imports[8200] = "_OBJC_CLASS_$_UICollectionViewCell"
        g.image.imports[8208] = "_OBJC_CLASS_$_NSIndexPath"
        let source = try g.make("Rows")
        g.classes[sourceClass] = "Rows"
        g.classIDs["Rows"] = sourceClass
        g.initializedClasses.insert(sourceClass)
        g.addedMethods["Rows"] = ["numberOfSectionsInCollectionView:":entry,
                                  "collectionView:numberOfItemsInSection:":entry+8,
                                  "collectionView:cellForItemAtIndexPath:":entry+16]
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
        return (g,view,source)
    }

    func testGuestDataSourceCreatesActualVisibleSubviewsAndReplacesRows() throws {
        let (g,view,source) = try fixture()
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

    func testRejectsUnboundedItemsAndOutOfContextDequeues() throws {
        let (g,view,source) = try fixture()
        let path = try send(g,8208,"indexPathForItem:inSection:",0,0)
        XCTAssertThrowsError(try send(g,view,"dequeueReusableCellWithReuseIdentifier:forIndexPath:",g.modelText("row"),path))
        try g.cpu.write(source+8,Int.max,8)
        XCTAssertThrowsError(try send(g,view,"reloadData"))
        XCTAssertNil(g.attributes[view]?["reloading"])
        XCTAssertTrue(g.children[view,default:[]].isEmpty)
    }
}
