import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNotificationLiteralTests: XCTestCase {
    private let entry = 4096

    private func fixture(_ names:[String]) throws -> (UIKitGuest,[Int]) {
        // The block stores its note in a captured slot. The selector stores
        // its note at receiver + 8. All literals have the same imported isa.
        var data = Data(count:32)
        let code:[UInt32] = [0xf9401008,0xf9000101,0xd65f03c0,0xf9000402,0xd65f03c0]
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let base = entry+32
        data.append(Data(count:32-code.count*4+names.count*32))
        var pointers = [Int]()
        for name in names {
            pointers.append(entry+data.count-32)
            data.append(contentsOf:name.utf8)
            data.append(0)
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,data.count-32))
        g.image.sections["__cfstring"] = (base,32*names.count)
        let refs = names.indices.map { base+32*$0 }
        for i in names.indices {
            g.image.imports[refs[i]] = "___CFConstantStringClassReference"
            g.image.relocated[refs[i]+16] = pointers[i]
            g.image.relocated[refs[i]+24] = names[i].utf8.count
        }
        XCTAssertTrue(try g.foundation("defaultCenter",0,"NSNotificationCenter",0))
        return (g,refs)
    }

    private func observe(_ g:UIKitGuest,_ name:Int,sender:Int = 0) throws -> (token:Int,slot:Int) {
        let cpu = g.cpu, slot = try g.cpu.reserve(8), block = try g.cpu.reserve(56)
        try cpu.write(block+16,entry,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,slot,8)
        try cpu.write(block+48,40,8)
        cpu.x[3] = sender
        cpu.x[4] = 0
        cpu.x[5] = block
        XCTAssertTrue(try g.foundation("addObserverForName:object:queue:usingBlock:",
                                       g.collection.center,"NSNotificationCenter",name))
        return (cpu.x[0],slot)
    }

    private func post(_ g:UIKitGuest,_ name:Int,sender:Int = 0) throws {
        g.cpu.x[3] = sender
        XCTAssertTrue(try g.foundation("postNotificationName:object:",g.collection.center,"NSNotificationCenter",name))
    }

    func testBlockObserversUseLiteralValueAndFilterRemovalByNameAndSender() throws {
        let (g,refs) = try fixture(["Started","Finished","Started"])
        let sender = try g.make("NSObject"), other = try g.make("NSObject")
        let first = try observe(g,refs[0],sender:sender), second = try observe(g,refs[1])
        let any = try observe(g,0)
        try post(g,refs[2],sender:sender)
        let note = try g.cpu.read(first.slot,8)
        XCTAssertNotEqual(note,0)
        XCTAssertEqual(try g.cpu.read(any.slot,8),note)
        XCTAssertEqual(try g.cpu.read(second.slot,8),0)
        XCTAssertTrue(try g.foundation("name",note,"NSNotification",0))
        XCTAssertEqual(g.cpu.x[0],refs[2])
        XCTAssertEqual(try g.guestStringKey(g.cpu.x[0]),"Started")

        let copy = try XCTUnwrap(g.attributes[first.token]?["block"])
        func remove(_ name:Int,_ object:Int) throws {
            g.cpu.x[3] = name
            g.cpu.x[4] = object
            XCTAssertTrue(try g.foundation("removeObserver:name:object:",g.collection.center,
                                           "NSNotificationCenter",first.token))
        }
        try remove(refs[1],sender)
        try remove(refs[0],other)
        XCTAssertTrue(g.isStableBlock(copy))
        try remove(refs[2],sender)
        XCTAssertFalse(g.isStableBlock(copy))
        try post(g,refs[0],sender:sender)
        XCTAssertEqual(try g.cpu.read(first.slot,8),note)
        XCTAssertNotEqual(try g.cpu.read(any.slot,8),note)
        try post(g,refs[1])
        XCTAssertNotEqual(try g.cpu.read(second.slot,8),0)
    }

    func testSelectorDoesNotStripLeadingUnderscoreFromLiteral() throws {
        let (g,refs) = try fixture(["ChangedNotification","_ChangedNotification"])
        let receiver = try g.make("Observer")
        g.classes[8192] = "Observer"
        g.classIDs["Observer"] = 8192
        g.addedMethods["Observer"] = ["receive:":entry+12]
        g.cpu.x[3] = try g.registerSelector("receive:")
        g.cpu.x[4] = refs[0]
        g.cpu.x[5] = 0
        XCTAssertTrue(try g.foundation("addObserver:selector:name:object:",g.collection.center,
                                       "NSNotificationCenter",receiver))
        try post(g,refs[1])
        XCTAssertEqual(try g.cpu.read(receiver+8,8),0)
        try post(g,refs[0])
        XCTAssertNotEqual(try g.cpu.read(receiver+8,8),0)
    }

    func testLinkedNotificationAlsoMatchesItsNSStringValue() throws {
        let (g,refs) = try fixture(["ExampleNotification"])
        let imported = 8192
        g.image.imports[imported] = "_ExampleNotification"
        XCTAssertEqual(try g.guestStringKey(imported),"_ExampleNotification")
        let linked = try observe(g,imported), literal = try observe(g,refs[0])
        try post(g,refs[0])
        XCTAssertNotEqual(try g.cpu.read(linked.slot,8),0)
        try post(g,imported)
        let note = try g.cpu.read(literal.slot,8)
        XCTAssertEqual(try g.cpu.read(linked.slot,8),note)
        XCTAssertTrue(try g.foundation("name",note,"NSNotification",0))
        let value = g.cpu.x[0]
        XCTAssertEqual(try g.text(value),"ExampleNotification")
        XCTAssertTrue(try g.foundation("name",note,"NSNotification",0))
        XCTAssertEqual(g.cpu.x[0],value)
    }

    func testLiteralOutsideMainSectionAndLocaleKey() throws {
        let (g,refs) = try fixture(["NSLocaleLanguageCode"])
        g.image.sections["__cfstring"] = nil
        XCTAssertEqual(try g.guestStringKey(refs[0]),"NSLocaleLanguageCode")
        let locale = try g.make("NSLocale")
        g.attributes[locale] = ["localeIdentifier":try g.modelText("en_US")]
        XCTAssertTrue(try g.foundation("objectForKey:",locale,"NSLocale",refs[0]))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"en")
    }
}
