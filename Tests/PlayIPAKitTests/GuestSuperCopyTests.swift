import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSuperCopyTests: XCTestCase {
    private let leaf = 8192, parent = 8256
    private let copyIMP = 4096, mutableIMP = 4116, parentIMP = 4136

    private func fixture() throws -> (UIKitGuest, Int) {
        // Each ARM64 IMP records self, _cmd and the zone in the receiver,
        // then returns its own preallocated guest result from a distinct slot.
        var data = Data(count:32)
        for load:UInt32 in [0xf9401000,0xf9401400,0xf9401800] {
            for var op:UInt32 in [0xf9000400,0xf9000801,0xf9000c02,load,0xd65f03c0] {
                withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
            }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,60))
        g.image.sections["__text"] = (4096,60)
        g.image.imports[6000] = "_objc_msgSend"
        g.image.imports[6008] = "_objc_msgSendSuper2"
        let object = try g.make("Leaf")
        for offset in [32,40,48] {
            try g.cpu.write(object+offset,g.make("Leaf"),8)
        }

        // Leaf -> Parent -> imported NSObject. Empty static method lists
        // allow real lookup to fall through when no added method matches.
        let root = 8320, emptyRO = 8384, meta = 8448
        g.image.imports[root] = "_OBJC_CLASS_$_NSObject"
        g.image.relocated[emptyRO+32] = 0
        g.image.relocated[meta+32] = emptyRO
        for (cls,name,base) in [(leaf,"Leaf",parent),(parent,"Parent",root)] {
            g.classes[cls] = name
            g.classIDs[name] = cls
            g.image.relocated[cls] = meta
            g.image.relocated[cls+8] = base
            g.image.relocated[cls+32] = emptyRO
        }
        g.addedMethods["Leaf"] = ["copyWithZone:":copyIMP,"mutableCopyWithZone:":mutableIMP]
        return (g,object)
    }

    private func send(_ g:UIKitGuest,_ object:Int,_ name:String,from cls:Int? = nil,
                      zone:Int = 0x1234) throws -> Int {
        let cpu = g.cpu
        if let cls {
            let pair = try cpu.reserve(16)
            try cpu.write(pair,object,8)
            try cpu.write(pair+8,cls,8)
            cpu.x[0] = pair
        } else { cpu.x[0] = object }
        cpu.x[1] = try g.registerSelector(name)
        cpu.x[2] = zone
        try cpu.execute(cls == nil ? 6000 : 6008,call:g.dispatch)
        return cpu.x[0]
    }

    func testSuperCopyRedispatchesZonedSelectorToOriginalLeaf() throws {
        let (g,object) = try fixture()
        // A [super copy] issued by Parent must skip Parent's copy and
        // restart copyWithZone: at Leaf, even when Parent implements both.
        g.addedMethods["Parent"] = ["copy":parentIMP,"copyWithZone:":parentIMP]
        let result = try send(g,object,"copy",from:parent)
        XCTAssertEqual(result,try g.cpu.read(object+32,8))
        XCTAssertNotEqual(result,object)
        XCTAssertEqual(try g.cpu.read(object+8,8),object)
        XCTAssertEqual(try g.cpu.read(object+16,8),try g.registerSelector("copyWithZone:"))
        XCTAssertEqual(try g.cpu.read(object+24,8),0)
    }

    func testDirectAndSuperMutableCopyUseDistinctZonedSelectors() throws {
        let (g,object) = try fixture()
        for (name,offset) in [("copy",32),("mutableCopy",40)] {
            for cls:Int? in [nil,leaf] {
                let result = try send(g,object,name,from:cls)
                XCTAssertEqual(result,try g.cpu.read(object+offset,8))
                XCTAssertEqual(try g.cpu.read(object+8,8),object)
                XCTAssertEqual(try g.cpu.read(object+16,8),try g.registerSelector(name+"WithZone:"))
                XCTAssertEqual(try g.cpu.read(object+24,8),0)
            }
        }
    }

    func testInheritedCopyTakesPrecedenceAndExplicitZoneSurvivesSuper() throws {
        let (g,object) = try fixture()
        g.addedMethods["Parent"] = ["copy":parentIMP,"copyWithZone:":parentIMP]
        for cls:Int? in [nil,leaf] {
            let result = try send(g,object,"copy",from:cls)
            XCTAssertEqual(result,try g.cpu.read(object+48,8))
            XCTAssertEqual(try g.cpu.read(object+16,8),try g.registerSelector("copy"))
        }
        let zone = try g.cpu.reserve(16)
        let result = try send(g,object,"copyWithZone:",from:leaf,zone:zone)
        XCTAssertEqual(result,try g.cpu.read(object+48,8))
        XCTAssertEqual(try g.cpu.read(object+16,8),try g.registerSelector("copyWithZone:"))
        XCTAssertEqual(try g.cpu.read(object+24,8),zone)
    }

    func testSuperCopyDoesNotInventAnImplementation() throws {
        let (g,object) = try fixture()
        g.addedMethods["Leaf"] = nil
        for name in ["copy","mutableCopy"] {
            XCTAssertThrowsError(try send(g,object,name,from:leaf)) { error in
                XCTAssertTrue(error.localizedDescription.contains(name+"WithZone:"),error.localizedDescription)
            }
        }
    }
}
