import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCollectionBatchTests:XCTestCase {
    private struct Fixture {
        let g:UIKitGuest, view:Int, source:Int, updates:Int, completion:Int

        func perform(layoutOnly:Bool = false,notify:Bool = true) throws {
            g.cpu.x[0] = view
            g.cpu.x[2] = layoutOnly ? 0 : updates
            g.cpu.x[3] = notify ? completion : 0
            try g.dispatch("_objc_msgSend$performBatchUpdates:completion:")
        }
    }

    private func fixture(_ changes:[String] = ["insertSections:"]) throws -> Fixture {
        let start = 4096
        var code:[UInt32] = [], imports = [Int:String]()
        func send(_ selector:String) {
            let target = 12288 + imports.count*4
            imports[target] = "_objc_msgSend$" + selector
            code.append(0x94000000 | UInt32((target-start)/4-code.count))
        }
        code += [0xd2800020,0xd65f03c0] // one section
        // Count calls at source+16 and read the current model size at +24.
        code += [0xf9400808,0x91000508,0xf9000808,0xf9400c00,0xd65f03c0]
        let create = start + 4*code.count
        code += [0xaa1e03f4,0xaa0203f3,0xf9400402,0xaa1303e0]
        send("dequeueReusableCellWithReuseIdentifier:forIndexPath:")
        code += [0xaa1403fe,0xd65f03c0]
        let update = start + 4*code.count
        code += [0xaa1e03f4,0xaa0003f3]
        for (i,name) in changes.enumerated() {
            code += [0xf9401260,0xf9401662 + UInt32(i*1024)]
            send(name)
        }
        // Publish the model *after* the inserts, before returning from the block.
        code += [0xf9400e69,0xd2800048,0xf9000d28,0xaa1403fe,0xd65f03c0]
        let complete = start + 4*code.count
        // Count completion invocations separately from the finished flag.
        code += [0xf9401c08,0x91000508,0xf9001c08] // completion+56
        code += [0xf9001001,0xaa1e03f4,0xaa0003f3,0xf9401660]
        send("visibleCells")
        send("count")
        code += [0xf9001a60,0xaa1403fe,0xd65f03c0]
        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((start,32,code.count*4))
        g.image.sections["__text"] = (start,code.count*4)
        for (address,symbol) in imports { g.image.imports[address] = symbol }
        g.image.imports[8200] = "_OBJC_CLASS_$_UICollectionViewCell"
        g.argv = cpu.x[31]
        let source = try g.make("Source"), cls = 9000
        g.classes[cls] = "Source"
        g.classIDs["Source"] = cls
        g.initializedClasses.insert(cls)
        g.image.relocated[cls+8] = 0
        g.image.relocated[cls+32] = cls+96
        g.image.relocated[cls+128] = 0
        g.addedMethods["Source"] = ["numberOfSectionsInCollectionView:":start,
            "collectionView:numberOfItemsInSection:":start+8,"collectionView:cellForItemAtIndexPath:":create]
        let view = try g.make("UICollectionView"), layout = try g.make("UICollectionViewFlowLayout")
        try cpu.write(source+8,g.modelText("row"),8)
        g.viewFrames[view] = [0,0,120,75]
        g.attributes[view] = ["dataSource":source,"collectionViewLayout":layout,"reuse:0:row":8200,"sections":0]
        let controller = try g.make("UIViewController")
        g.visible = try g.make("UIWindow")
        g.attributes[g.visible] = ["setRootViewController:":controller]
        g.attributes[controller] = ["view":view]
        try g.updateController()
        let updates = try cpu.reserve(64), completion = try cpu.reserve(64)
        try cpu.write(updates+16,update,8)
        try cpu.write(updates+24,source,8)
        try cpu.write(updates+32,view,8)
        let set = try g.make("NSIndexSet")
        g.collection.indexSets[set] = IndexSet(integer:0)
        try cpu.write(updates+40,set,8)
        try cpu.write(completion+16,complete,8)
        try cpu.write(completion+40,view,8)
        return Fixture(g:g,view:view,source:source,updates:updates,completion:completion)
    }

    func testBlockCommitsFinalGuestModelOnceBeforeCompletion() throws {
        let f = try fixture(), g = f.g
        g.attributes[f.view]?["pendingInitialReload"] = f.source
        try f.perform()
        try g.performLayout(f.view)
        XCTAssertEqual(try g.cpu.read(f.source+16,8),1)
        XCTAssertEqual(try g.cpu.read(f.completion+32,8),1)
        XCTAssertEqual(try g.cpu.read(f.completion+48,8),2)
        let cells = try XCTUnwrap(g.children[f.view])
        XCTAssertEqual(cells.compactMap { g.viewFrames[$0] },[[0,0,50,50],[60,0,50,50]])
        XCTAssertThrowsError(try f.perform()) // Nonempty edits aren't implemented.
    }

    func testNilUpdatesRequestLayoutWithoutRebuildingPopulatedCells() throws {
        let f = try fixture(), g = f.g
        try f.perform(notify:false)
        try g.performLayout(f.view)
        let cells = try XCTUnwrap(g.children[f.view])
        XCTAssertEqual(cells.count,2)
        let paths = cells.compactMap { g.attributes[$0]?["cellPath"] }
        XCTAssertEqual(paths.count,2)
        let queries = try g.cpu.read(f.source+16,8)
        try f.perform(layoutOnly:true)
        XCTAssertEqual(g.attributes[f.view]?["layoutDirty"],1)
        XCTAssertNil(g.attributes[f.view]?["reloading"])
        XCTAssertNil(g.attributes[f.view]?["batch:phase"])
        XCTAssertEqual(try g.cpu.read(f.completion+32,8),1)
        XCTAssertEqual(try g.cpu.read(f.completion+48,8),2)
        try g.performLayout(f.view)
        XCTAssertEqual(g.children[f.view],cells)
        XCTAssertEqual(cells.compactMap { g.attributes[$0]?["cellPath"] },paths)
        XCTAssertEqual(g.attributes[f.view]?["sections"],1)
        XCTAssertEqual(g.attributes[f.view]?["items0"],2)
        XCTAssertEqual(try g.cpu.read(f.source+16,8),queries)
        XCTAssertThrowsError(try f.perform())
        try f.perform(layoutOnly:true,notify:false)
        XCTAssertEqual(try g.cpu.read(f.completion+56,8),1)
    }

    func testNilUpdatesRejectBatchAndReloadReentryWithoutCompletion() throws {
        let f = try fixture(), g = f.g
        try f.perform(notify:false)
        for (key,value) in [("batch:phase",1),("batch:phase",2),("reloading",1)] {
            g.attributes[f.view]?[key] = value
            XCTAssertThrowsError(try f.perform(layoutOnly:true))
            XCTAssertEqual(g.attributes[f.view]?[key],value)
            g.attributes[f.view]?[key] = nil
        }
        XCTAssertEqual(try g.cpu.read(f.completion+56,8),0)
        XCTAssertEqual(g.children[f.view]?.count,2)
    }

    func testDetachedBatchDefersCellsAndKeepsCommittedCounts() throws {
        let f = try fixture(), g = f.g, window = g.visible
        g.visible = 0
        try f.perform()
        try g.performLayout(f.view)
        XCTAssertEqual(g.attributes[f.view]?["items0"],2)
        XCTAssertEqual(try g.cpu.read(f.completion+48,8),0)
        XCTAssertTrue((g.children[f.view] ?? []).isEmpty)
        g.visible = window
        try g.performLayout(f.view)
        XCTAssertEqual(g.children[f.view]?.count,2)
        XCTAssertEqual(try g.cpu.read(f.source+16,8),1)
    }

    func testSeparateItemInsertsRequireCompleteUniquePaths() throws {
        let insert = "insertItemsAtIndexPaths:"
        let f = try fixture([insert,insert]), g = f.g
        g.attributes[f.view]?["sections"] = 1
        let first = try g.make("NSArray"), second = try g.make("NSMutableArray")
        let a = try g.make("NSIndexPath"), b = try g.make("NSIndexPath")
        g.attributes[a] = ["section":0,"item":0]
        g.attributes[b] = ["section":0,"item":0]
        g.collection.arrays[first] = [a]
        g.collection.arrays[second] = [b]
        try g.cpu.write(f.updates+40,first,8)
        try g.cpu.write(f.updates+48,second,8)
        XCTAssertThrowsError(try f.perform())
        g.attributes[b]?["item"] = 2
        XCTAssertThrowsError(try f.perform())
        XCTAssertTrue((g.children[f.view] ?? []).isEmpty)
        XCTAssertEqual(try g.cpu.read(f.completion+32,8),0)
        g.attributes[b]?["item"] = 1
        try f.perform()
        XCTAssertEqual(try g.cpu.read(f.completion+48,8),2)
    }

    func testInvalidInputsAndReentryPropagateWithoutCompletion() throws {
        for operation in ["performBatchUpdates:completion:","reloadData","insertItemsAtIndexPaths:"] {
            let f = try fixture([operation]), g = f.g
            XCTAssertThrowsError(try f.perform())
            XCTAssertNil(g.attributes[f.view]?["reloading"])
            XCTAssertNil(g.attributes[f.view]?["batch:phase"])
            XCTAssertEqual(try g.cpu.read(f.completion+32,8),0)
            XCTAssertEqual(g.attributes[f.view]?["sections"],0)
        }
    }

    func testCellFailureRestoresEmptyCollectionAndSkipsCompletion() throws {
        let f = try fixture(), g = f.g
        g.attributes[f.view]?["reuse:0:row"] = nil
        XCTAssertThrowsError(try f.perform())
        XCTAssertEqual(g.attributes[f.view]?["sections"],0)
        XCTAssertNil(g.attributes[f.view]?["items0"])
        XCTAssertEqual(try g.cpu.read(f.completion+32,8),0)
        XCTAssertTrue((g.children[f.view] ?? []).isEmpty)
    }
}
