import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAppearanceTests:XCTestCase {
    private let base = 4352, subclass = 4608

    private func fixture(initializer:Bool = false) throws -> (UIKitGuest,Int) {
        // A small Objective-C image. The subclass inherits the object setter
        // and can register a default on its own proxy from +initialize.
        let words:[UInt32] = [
            // -setCycleColors: stores x2 at +8 and increments a count at +16.
            0xf9000402,0xf9400808,0x91000508,0xf9000808,0xd65f03c0,
            // [[self appearance] setCycleColors:<palette at class+40>]
            0xa9bf7bf3,0xaa0003f3,0x94000005,0xf9401662,0x94000004,0xa8c17bf3,0xd65f03c0
        ]
        var bytes = Data(count:32)
        for word in words { withUnsafeBytes(of:word.littleEndian) { bytes.append(contentsOf:$0) } }
        bytes.append(Data(count:32+1024-bytes.count))
        func method(_ address:Int,_ name:String,_ encoding:String) {
            let offset = address-4096+32
            bytes[offset] = 24
            bytes[offset+4] = 1
            for (i,c) in name.utf8.enumerated() { bytes[offset+32+i] = c }
            for (i,c) in encoding.utf8.enumerated() { bytes[offset+56+i] = c }
        }
        method(4864,"setCycleColors:","v@:@")
        method(4928,"initialize","v@:")
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,1024))
        g.image.sections["__text"] = (4096,words.count*4)
        g.image.imports[4144] = "_objc_msgSend$appearance"
        g.image.imports[4148] = "_objc_msgSend$setCycleColors:"
        g.image.imports[8192] = "_OBJC_CLASS_$_UIView"
        for (cls,name,parent) in [(base,"BaseSpinner",8192),(subclass,"CustomSpinner",base)] {
            g.classes[cls] = name
            g.classIDs[name] = cls
            g.image.relocated[cls] = cls+64
            g.image.relocated[cls+8] = parent
            g.image.relocated[cls+32] = cls+128
            g.image.relocated[cls+64+32] = cls+192
        }
        for (list,entry) in [(4864,4096),(4928,4116)] {
            g.image.relocated[list+8] = list+32
            g.image.relocated[list+16] = list+56
            g.image.relocated[list+24] = entry
        }
        g.image.relocated[base+128+32] = 4864
        if initializer { g.image.relocated[subclass+192+32] = 4928 }
        let colors = try g.make("NSArray")
        g.collection.arrays[colors] = [try g.make("redColor"),try g.make("blueColor")]
        g.image.relocated[subclass+40] = colors
        return (g,colors)
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ value:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = value
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testGuestClassInitializerRecordsDefaultAndAttachmentAppliesOnce() throws {
        let (g,colors) = try fixture(initializer:true)
        let proxy = try send(g,subclass,"appearance")
        XCTAssertEqual(try send(g,subclass,"appearance"),proxy)
        XCTAssertEqual(g.appearance.settings[subclass]?.first?.value,colors)
        let view = try g.make("CustomSpinner"), parent = try g.make("UIView")
        XCTAssertEqual(try g.cpu.read(view+16,8),0)
        try send(g,parent,"addSubview:",view)
        XCTAssertEqual(try g.cpu.read(view+8,8),colors)
        XCTAssertEqual(try g.cpu.read(view+16,8),1)
        // Reordering and reparenting must not overwrite an instance setting.
        try g.invoke(view,"setCycleColors:",0)
        try send(g,parent,"addSubview:",view)
        try send(g,g.make("UIView"),"addSubview:",view)
        XCTAssertEqual(try g.cpu.read(view+8,8),0)
        XCTAssertEqual(try g.cpu.read(view+16,8),2)
    }

    func testLastSetterWinsPerClassAndSubclassOverridesSuperclass() throws {
        let (g,colors) = try fixture()
        let a = try send(g,base,"appearance"), b = try send(g,subclass,"appearance")
        XCTAssertNotEqual(a,b)
        try send(g,a,"setCycleColors:",colors)
        try send(g,b,"setCycleColors:",colors)
        try send(g,b,"setCycleColors:",0)
        let parent = try g.make("UIView")
        let first = try g.make("BaseSpinner"), second = try g.make("CustomSpinner")
        try send(g,parent,"addSubview:",first)
        try send(g,parent,"addSubview:",second)
        XCTAssertEqual(try g.cpu.read(first+8,8),colors)
        XCTAssertEqual(try g.cpu.read(first+16,8),1)
        XCTAssertEqual(try g.cpu.read(second+8,8),0)
        XCTAssertEqual(try g.cpu.read(second+16,8),2)
    }

    func testProxyDeclinesUnimplementedOrMalformedSettings() throws {
        let (g,colors) = try fixture()
        let proxy = try send(g,subclass,"appearance")
        for selector in ["cycleColors","setCycleColors:forState:","setUnknown:"] {
            XCTAssertFalse(try g.appearanceCall(selector,proxy,colors))
        }
        XCTAssertFalse(try g.appearanceCall("setCycleColors:",proxy,42))
        XCTAssertNil(g.appearance.settings[subclass])
    }
}
