import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCollectionDelegateTests:XCTestCase {
    private let size = "collectionView:layout:sizeForItemAtIndexPath:"
    private let display = "collectionView:willDisplayCell:forItemAtIndexPath:"

    private func fixture(proxy:Bool = false) throws -> (UIKitGuest,Int,Int,Int) {
        let start = 4096
        var code:[UInt32] = [], imports = [Int:String]()
        func send(_ selector:String) {
            let target = 12288 + imports.count*4
            imports[target] = "_objc_msgSend$" + selector
            code.append(0x94000000 | UInt32((target-start)/4-code.count))
        }
        code += [0xd2800020,0xd65f03c0,0xd2800080,0xd65f03c0] // 1 section, 4 items
        let create = start + 4*code.count
        code += [0xaa1e03f4,0xaa0203f3,0xf9400402,0xaa1303e0] // x2 = self.identifier, x0 = view
        send("dequeueReusableCellWithReuseIdentifier:forIndexPath:")
        code += [0xaa1403fe,0xd65f03c0]
        let measure = start + 4*code.count
        // Record the index path, view and layout, then consume a pair of
        // Doubles from the guest's own table, returned via d0 and d1.
        code += [0xf9000804,0xf9000c02,0xf9001003,0xf9400408,
                 0xfd400100,0xfd400501,0x91004108,0xf9000408,0xd65f03c0]
        let show = start + 4*code.count
        // During willDisplay, the cell must already resolve to this path.
        code += [0xaa1e03f4,0xaa0003f3,0xf9401408,0x91000508,0xf9001408,
                 0xf9001803,0xf9001c04,0xaa0203e0,0xaa0303e2]
        send("indexPathForCell:")
        code += [0xf9002260,0xaa1403fe,0xd65f03c0]
        let forward = start + 4*code.count
        code += [0xf9400400,0xd65f03c0] // return self.target
        let recursive = start + 4*code.count
        code += [0xaa1e03f4,0xaa0203e0]
        send("reloadData")
        code += [0xaa1403fe,0xd65f03c0]
        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((start,32,code.count*4))
        g.image.sections["__text"] = (start,code.count*4)
        for (address,symbol) in imports { g.image.imports[address] = symbol }
        g.image.imports[8200] = "_OBJC_CLASS_$_UICollectionViewCell"
        g.argv = cpu.x[31]
        let source = try g.make("Source"), delegate = try g.make("Delegate")
        let interceptor = try g.make("DelegateProxy")
        for (cls,name) in [(9000,"Source"),(9304,"Delegate"),(9600,"DelegateProxy")] {
            g.classes[cls] = name
            g.classIDs[name] = cls
            g.initializedClasses.insert(cls)
            g.image.relocated[cls+8] = 0
            g.image.relocated[cls+32] = cls+96
            g.image.relocated[cls+128] = 0
        }
        g.addedMethods["Source"] = ["numberOfSectionsInCollectionView:":start,
            "collectionView:numberOfItemsInSection:":start+8,"collectionView:cellForItemAtIndexPath:":create]
        g.addedMethods["Delegate"] = [size:measure,display:show,"reenter":recursive]
        g.addedMethods["DelegateProxy"] = ["forwardingTargetForSelector:":forward]
        let view = try g.make("UICollectionView"), layout = try g.make("UICollectionViewFlowLayout")
        try cpu.write(source+8,g.modelText("row"),8)
        try cpu.write(interceptor+8,delegate,8)
        try cpu.write(delegate+8,delegate+128,8)
        for (i,n) in [50.0,45,60,20,120,35,120,30].enumerated() {
            try cpu.write(delegate+128+i*8,Int(n.bitPattern),8)
        }
        g.viewFrames[view] = [0,0,120,75]
        g.attributes[view] = ["dataSource":source,"delegate":proxy ? interceptor : delegate,
                              "collectionViewLayout":layout,"reuse:0:row":8200]
        let controller = try g.make("UIViewController")
        g.visible = try g.make("UIWindow")
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":view]
        try g.updateController()
        return (g,view,delegate,layout)
    }

    func testForwardedSizeAndDisplayOnActualAttachedCells() throws {
        let (g,view,delegate,layout) = try fixture(proxy:true)
        g.cpu.fp[0] = 123
        try g.reloadGuestCells(view)
        XCTAssertEqual(g.cpu.fp[0],123)
        let cells = try XCTUnwrap(g.children[view])
        XCTAssertEqual(cells.compactMap { g.viewFrames[$0] },[[0,0,50,45],[60,0,60,20],[0,55,120,35]])
        XCTAssertEqual(g.attributes[view]?["contentSize1"],Int(130.0.bitPattern))
        XCTAssertEqual(try g.cpu.read(delegate+24,8),view)
        XCTAssertEqual(try g.cpu.read(delegate+32,8),layout)
        // Item 3 contributes to content size but is offscreen.
        let lastMeasured = try g.cpu.read(delegate+16,8)
        XCTAssertEqual(g.attributes[lastMeasured]?["item"],3)
        XCTAssertEqual(try g.cpu.read(delegate+40,8),3)
        let last = try XCTUnwrap(cells.last)
        XCTAssertEqual(try g.cpu.read(delegate+48,8),last)
        let path = try XCTUnwrap(g.attributes[last]?["cellPath"])
        XCTAssertEqual(try g.cpu.read(delegate+56,8),path)
        XCTAssertEqual(try g.cpu.read(delegate+64,8),path)
        XCTAssertEqual(g.attributes[path]?["item"],2)
    }

    func testMissingSizeUsesDefaultAndClipsToWindow() throws {
        let (g,view,delegate,_) = try fixture()
        g.addedMethods["Delegate"]?[size] = nil
        g.viewFrames[g.visible] = [0,0,120,50]
        try g.reloadGuestCells(view)
        XCTAssertEqual(g.children[view]?.compactMap { g.viewFrames[$0] },[[0,0,50,50],[60,0,50,50]])
        XCTAssertEqual(try g.cpu.read(delegate+40,8),2)
        XCTAssertEqual(g.attributes[view]?["contentSize1"],Int(110.0.bitPattern))
    }

    func testHiddenCollectionDefersAndDisplayIsOptional() throws {
        let (g,view,delegate,_) = try fixture()
        g.addedMethods["Delegate"]?[display] = nil
        g.attributes[view]?["setHidden:"] = 1
        try g.reloadGuestCells(view)
        XCTAssertEqual(g.attributes[view]?["items0"],4)
        XCTAssertEqual(try g.cpu.read(delegate+8,8),delegate+128)
        XCTAssertTrue(g.children[view,default:[]].isEmpty)
        g.attributes[view]?["setHidden:"] = nil
        try g.performLayout(view)
        XCTAssertEqual(g.children[view]?.count,3)
        XCTAssertEqual(try g.cpu.read(delegate+40,8),0)
    }

    func testInvalidSizesAndRecursiveReloadUnwind() throws {
        let (g,view,delegate,_) = try fixture()
        for width in [Double.nan,Double.infinity,0,-1,100000] {
            try g.cpu.write(delegate+8,delegate+128,8)
            try g.cpu.write(delegate+128,Int(truncatingIfNeeded:width.bitPattern),8)
            XCTAssertThrowsError(try g.reloadGuestCells(view))
            XCTAssertNil(g.attributes[view]?["reloading"])
            XCTAssertTrue(g.children[view,default:[]].isEmpty)
        }
        let recursive = try XCTUnwrap(g.addedMethods["Delegate"]?["reenter"])
        g.addedMethods["Delegate"]?[size] = recursive
        XCTAssertThrowsError(try g.reloadGuestCells(view))
        XCTAssertNil(g.attributes[view]?["reloading"])
        XCTAssertNil(g.attributes[view]?["pendingPath"])
        XCTAssertNil(g.attributes[view]?["cellWidth"])
    }
}
