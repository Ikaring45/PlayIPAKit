import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestObservationTests: XCTestCase {
    func testSingleKeyObservationAndRemoval() throws {
        // Save x2...x5 in the receiver and increment its notification count.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9000402,0xf9000803,0xf9000c04,0xf9001005,
                               0xf9401408,0x91000508,0xf9001408,0xd65f03c0,
                               0xf9000402,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.argv = cpu.x[31]
        g.image.segments.append((4096,32,40))
        let subject = try g.make("Subject"), receiver = try g.make("Observer")
        g.classes[8192] = "Observer"
        g.classIDs["Observer"] = 8192
        g.addedMethods["Observer"] = ["observeValueForKeyPath:ofObject:change:context:":4096]
        let key = try g.make("NSString"), other = try g.make("NSString")
        g.stringValues[key] = "status"
        g.stringValues[other] = "title"

        func verify(_ count:Int,_ context:Int) throws {
            XCTAssertEqual(try cpu.read(receiver+40,8),count)
            XCTAssertEqual(try g.text(cpu.read(receiver+8,8)),"status")
            XCTAssertEqual(try cpu.read(receiver+16,8),subject)
            XCTAssertEqual(try cpu.read(receiver+32,8),context)
            let change = try cpu.read(receiver+24,8)
            let kind = g.collection.dictionaries[change]?["skind"] ?? 0
            XCTAssertEqual(g.type(kind),"NSNumber")
            XCTAssertEqual(g.collection.numbers[kind],1)
        }
        func change(_ name:Int,before count:Int) throws {
            XCTAssertTrue(try g.foundation("willChangeValueForKey:",subject,"Subject",name))
            XCTAssertEqual(try cpu.read(receiver+40,8),count)
            XCTAssertTrue(try g.foundation("didChangeValueForKey:",subject,"Subject",name))
        }

        var count = 0
        for options in [4,0] {
            let context = try cpu.reserve(8)
            cpu.x[3] = key
            cpu.x[4] = options
            cpu.x[5] = context
            XCTAssertTrue(try g.foundation("addObserver:forKeyPath:options:context:",subject,"Subject",receiver))
            if options == 4 {
                count += 1
                try verify(count,context)
            }
            try change(other,before:count)
            XCTAssertEqual(try cpu.read(receiver+40,8),count)
            try change(key,before:count)
            count += 1
            try verify(count,context)
            XCTAssertTrue(try g.observedSetter(subject,"setStatus:",4128,other))
            count += 1
            try verify(count,context)
            XCTAssertEqual(try cpu.read(subject+8,8),other)
            XCTAssertTrue(try !g.observedSetter(subject,"setTitle:",4128,key))

            cpu.x[3] = key
            cpu.x[4] = context
            let remove = options == 4 ? "removeObserver:forKeyPath:context:" : "removeObserver:forKeyPath:"
            XCTAssertTrue(try g.foundation(remove,subject,"Subject",receiver))
            try change(key,before:count)
            XCTAssertEqual(try cpu.read(receiver+40,8),count)
        }
    }
}
