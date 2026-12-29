import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSuperInitializeTests:XCTestCase {
    private let leaf = 4096, parent = 4160, leafMeta = 4224, parentMeta = 4288
    private let root = 8192, rootMeta = 8256, imp = 4480

    private func fixture() throws -> UIKitGuest {
        var data = Data(count:32+512)
        func store(_ address:Int,_ value:Int,_ count:Int = 8) {
            for i in 0..<count {
                data[32+address-leaf+i] = UInt8(truncatingIfNeeded:value >> (8*i))
            }
        }
        for (cls,meta,base,baseMeta) in [(leaf,leafMeta,parent,parentMeta),(parent,parentMeta,root,rootMeta)] {
            store(cls,meta)
            store(cls+8,base)
            store(cls+32,4352)
            store(meta+8,baseMeta)
            store(meta+32,4352)
        }
        // A class method that saves _cmd and increments a per-receiver counter.
        for (i,op) in [0xf9001401,0xb9403008,0x11000508,0xb9003008,0xd65f03c0].enumerated() {
            store(imp+i*4,op,4)
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((leaf,32,512))
        g.image.sections["__data"] = (leaf,128)
        g.image.sections["__text"] = (imp,20)
        g.image.imports[root] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[rootMeta] = "_OBJC_METACLASS_$_NSObject"
        for (cls,meta,name) in [(leaf,leafMeta,"Leaf"),(parent,parentMeta,"Parent")] {
            g.classes[cls] = name
            g.classIDs[name] = cls
            g.metaOwners[meta] = cls
        }
        return g
    }

    private func send(_ g:UIKitGuest, from current:Int, receiver:Int, name:String = "initialize") throws {
        let pair = try g.cpu.reserve(16)
        try g.cpu.write(pair,receiver,8)
        try g.cpu.write(pair+8,current,8)
        g.cpu.x[0] = pair
        g.cpu.x[1] = try g.registerSelector(name)
        try g.dispatch("_objc_msgSendSuper2")
    }

    func testRootClassInitializerDoesNotRestartLazyInitialization() throws {
        let g = try fixture()
        try send(g,from:leafMeta,receiver:leaf)
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertNil(g.cpu.continuation)
        XCTAssertTrue(g.initializedClasses.isEmpty)
        try send(g,from:parentMeta,receiver:leaf)
        XCTAssertNil(g.cpu.continuation)
    }

    func testRejectsInstanceAndUnrelatedExternalMethods() throws {
        let g = try fixture()
        XCTAssertThrowsError(try send(g,from:leaf,receiver:g.make("Other")))
        XCTAssertThrowsError(try send(g,from:leafMeta,receiver:g.make("Other")))
        XCTAssertThrowsError(try send(g,from:leafMeta,receiver:leaf,name:"unknownInitializer"))
        g.image.imports[rootMeta] = "_OBJC_METACLASS_$_Other"
        XCTAssertThrowsError(try send(g,from:leafMeta,receiver:leaf))
    }

    func testGuestParentIsCalledWithOriginalReceiverAndCommand() throws {
        let g = try fixture()
        g.classes[parentMeta] = "ParentMeta"
        g.addedMethods["ParentMeta"] = ["initialize":imp]
        try send(g,from:leafMeta,receiver:leaf)
        XCTAssertEqual(g.cpu.x[0],leaf)
        XCTAssertEqual(try g.selectorName(g.cpu.x[1]),"initialize")
        XCTAssertEqual(g.cpu.continuation,imp)
        g.cpu.continuation = nil
        g.cpu.x[1] = 123
        try g.initializeClass(leaf)
        try g.initializeClass(leaf)
        XCTAssertEqual(g.cpu.x[1],123)
        for cls in [leaf,parent] {
            XCTAssertEqual(try g.cpu.read(cls+48,4),1)
            XCTAssertEqual(try g.selectorName(g.cpu.read(cls+40,8)),"initialize")
        }
    }
}
