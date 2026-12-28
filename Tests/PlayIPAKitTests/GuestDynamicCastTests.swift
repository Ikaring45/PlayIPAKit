import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDynamicCastTests:XCTestCase {
    private let left = 0x1100, right = 0x1140, derived = 0x1180
    private func fixture() throws -> (UIKitGuest,Int) {
        var bytes = Data(count:2048)
        bytes[derived-0x1000+20] = 2
        let image = try MachImage(bytes)
        image.segments = [(0x1000,0,2048)]
        let g = UIKitGuest(image)
        let object = try g.cpu.reserve(64)
        try g.cpu.write(object,0x1300,8)
        try g.cpu.write(object+16,0x1340,8)
        image.relocated = [0x12f0:0,0x12f8:derived,0x1330:-16,0x1338:derived]
        for key in [left,right] { image.imports[key] = "__ZTVN10__cxxabiv117__class_type_infoE" }
        return (g,object)
    }

    func testSingleBaseAndPointerCastFailure() throws {
        let (g,object) = try fixture()
        g.image.imports[derived] = "__ZTVN10__cxxabiv120__si_class_type_infoE"
        g.image.relocated[derived+16] = left
        g.cpu.x.replaceSubrange(0...3,with:[object,left,derived,0])
        try g.dispatch("___dynamic_cast")
        XCTAssertEqual(g.cpu.x[0],object)
        XCTAssertEqual(try g.dynamicGuestCast(object,left,right),0)
        XCTAssertEqual(try g.dynamicGuestCast(0,left,derived),0)
        g.image.relocated[derived+16] = derived
        XCTAssertThrowsError(try g.dynamicGuestCast(object,left,derived))
    }

    func testAdjustSecondaryBaseAndRejectInaccessibleOrAmbiguousTargets() throws {
        let (g,object) = try fixture()
        let image = g.image
        image.relocated[derived+24] = left
        image.relocated[derived+32] = 2
        image.relocated[derived+40] = right
        image.relocated[derived+48] = 0x1002
        image.imports[derived] = "__ZTVN10__cxxabiv121__vmi_class_type_infoE"
        XCTAssertEqual(try g.dynamicGuestCast(object+16,right,derived),object)
        XCTAssertEqual(try g.dynamicGuestCast(object,left,right),object+16)
        image.relocated[derived+48] = 0x1000
        XCTAssertEqual(try g.dynamicGuestCast(object,left,right),0)
        XCTAssertEqual(try g.dynamicGuestCast(object+16,right,derived),0)
        image.relocated[derived+48] = (-24 << 8) | 3
        image.relocated[0x1300-24] = 16
        XCTAssertEqual(try g.dynamicGuestCast(object,left,right),object+16)
        image.relocated[derived+40] = left
        XCTAssertEqual(try g.dynamicGuestCast(object,derived,left),0)
    }
}
