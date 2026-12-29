import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestImplementationTests:XCTestCase {
    func testInstanceLookupReturnsExecutableGuestMethodOnly() throws {
        let g = try UIKitGuest(MachImage(Data(count:64)))
        g.image.sections["__text"] = (4096,16)
        let instance = try g.make("Item")
        g.classes[9000] = "Item"
        g.classIDs["Item"] = 9000
        g.image.relocated[9008] = 0
        g.image.relocated[9032] = 9120
        g.image.relocated[9152] = 0
        g.image.relocated[9000] = 9200
        g.image.relocated[9232] = 9280
        g.image.relocated[9312] = 0
        g.initializedClasses.insert(9000)
        g.addedMethods["Item"] = ["read":4096,"bad":8192]
        for (ref,selector) in [(instance,"methodForSelector:"),(9000,"instanceMethodForSelector:")] {
            g.cpu.x[0] = ref
            g.cpu.x[2] = try g.registerSelector("read")
            try g.dispatch("_objc_msgSend$"+selector)
            XCTAssertEqual(g.cpu.x[0],4096)
            g.cpu.x[0] = ref
            g.cpu.x[2] = try g.registerSelector("bad")
            XCTAssertThrowsError(try g.dispatch("_objc_msgSend$"+selector))
        }
    }
}
