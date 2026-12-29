import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestProtocolConformanceTests: XCTestCase {
    private func runtime() throws -> UIKitGuest {
        var data = Data(count:32)
        data.append(contentsOf:"ContentProvider".utf8CString.map { UInt8(bitPattern:$0) })
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((8192,32,data.count-32))
        // Two protocol records with the same name, as in separate images.
        for record in [4096,4224] {
            g.image.relocated[record+8] = 8192
            g.image.relocated[record+16] = 0
        }
        g.image.imports[5000] = "_OBJC_CLASS_$_UIView"
        g.image.imports[5008] = "_OBJC_PROTOCOL_$_NSCoding"
        g.image.imports[5016] = "_OBJC_PROTOCOL_$_NSObject"
        g.image.imports[5024] = "_OBJC_PROTOCOL_$_NSCopying"
        g.image.imports[5032] = "_OBJC_PROTOCOL_$_ContentProvider"
        return g
    }

    func testPlainViewAndImportedClassDeclineAppSpecificProtocol() throws {
        let g = try runtime()
        let view = try g.make("UIView"), child = try g.make("UICollectionView")
        try g.attachView(child,to:view)
        for receiver in [child,view] {
            g.cpu.x[0] = receiver
            g.cpu.x[2] = 4096
            try g.dispatch("_objc_msgSend$conformsToProtocol:")
            XCTAssertEqual(g.cpu.x[0],0)
            XCTAssertTrue(try g.conforms(receiver,to:5008))
            XCTAssertTrue(try g.conforms(receiver,to:5016))
            XCTAssertFalse(try g.conforms(receiver,to:5024))
        }
        g.cpu.x[0] = 5000
        g.cpu.x[1] = 4096
        try g.dispatch("_class_conformsToProtocol")
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.conforms(5000,to:5008))
    }

    func testGuestDeclarationAndFrameworkSuperclassBothContribute() throws {
        let g = try runtime(), view = try g.make("ContentView")
        g.classes[6000] = "ContentView"
        g.classIDs["ContentView"] = 6000
        g.image.relocated[6000+8] = 5000
        g.image.relocated[6000+32] = 6200
        g.image.relocated[6200+40] = 6400
        g.image.relocated[6400] = 1
        g.image.relocated[6408] = 4096
        XCTAssertTrue(try g.conforms(view,to:4096))
        XCTAssertTrue(try g.conforms(view,to:4224))
        XCTAssertTrue(try g.conforms(view,to:5032))
        XCTAssertTrue(try g.conforms(view,to:5008))
        XCTAssertFalse(try g.conforms(view,to:5024))
        // The same selector on the external class does not gain a guest
        // subclass's conformance.
        XCTAssertFalse(try g.conforms(5000,to:4096))
        g.image.relocated[6400] = 2049
        XCTAssertThrowsError(try g.conforms(view,to:5008))
        g.image.relocated[6000+8] = 6000
        XCTAssertThrowsError(try g.conforms(view,to:5008))
    }

    func testNilInvalidHandleAndNSNullRemainDistinct() throws {
        let g = try runtime(), null = try g.make("NSNull")
        XCTAssertTrue(try g.conforms(null,to:5024))
        XCTAssertFalse(try g.conforms(null,to:4096))
        XCTAssertFalse(try g.conforms(0,to:5008))
        XCTAssertFalse(try g.conforms(null,to:0))
        XCTAssertThrowsError(try g.conforms(123456,to:5008))
        XCTAssertThrowsError(try g.conforms(5000,to:123456))
    }
}
