import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStaticObjectTests: XCTestCase {
    private let data = 0x2000, bss = 0x3000, readOnly = 0x4000
    private let immortal = Int(bitPattern:0x80000004ffffffff)

    private func guest() throws -> UIKitGuest {
        // Two file-backed sections plus a zero-filled section without file bytes.
        var bytes = Data(count:32+128)
        bytes[32+24] = 0x59
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((data,32,64))
        g.image.segments.append((readOnly,96,64))
        g.image.sections["__data"] = (data,64)
        g.image.sections["__bss"] = (bss,64)
        g.image.sections["__const"] = (readOnly,64)
        return g
    }

    private func initialize(_ g:UIKitGuest,_ metadata:Int,_ p:Int) throws -> Int {
        g.cpu.x[0] = metadata
        g.cpu.x[1] = p
        try g.dispatch("_swift_initStaticObject")
        return g.cpu.x[0]
    }

    func testFileBackedObjectPreservesPayloadAndImmortalHeader() throws {
        let g = try guest(), p = data+8
        let metadata = try g.make("Swift.Type")+8
        XCTAssertEqual(try initialize(g,metadata,p),p)
        XCTAssertEqual(try g.cpu.read(p-8,8),-1)
        XCTAssertEqual(try g.cpu.read(p,8),metadata)
        XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
        XCTAssertEqual(try g.cpu.read(p+16,8),0x59)
        for operation in ["_swift_retain","_swift_release"] {
            g.cpu.x[0] = p
            try g.dispatch(operation)
            XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
            XCTAssertEqual(try g.cpu.read(p,8),metadata)
        }
        XCTAssertEqual(try g.image.load(p,8),0)
        XCTAssertEqual(try g.image.load(p+8,8),0)
    }

    func testZeroFilledObjectIsInitializedOnlyOnce() throws {
        let g = try guest(), p = bss+8
        let metadata = try g.make("Swift.Type")+8
        let other = try g.make("Swift.Type")+8
        XCTAssertEqual(try initialize(g,metadata,p),p)
        try g.cpu.write(p+16,12345,8)
        XCTAssertEqual(try initialize(g,metadata,p),p)
        XCTAssertThrowsError(try initialize(g,other,p))
        XCTAssertEqual(try g.cpu.read(p-8,8),-1)
        XCTAssertEqual(try g.cpu.read(p,8),metadata)
        XCTAssertEqual(try g.cpu.read(p+8,8),immortal)
        XCTAssertEqual(try g.cpu.read(p+16,8),12345)
    }

    func testInvalidMisalignedAndReadOnlyPointersAreRejected() throws {
        let g = try guest()
        let metadata = try g.make("Swift.Type")+8
        for p in [0,1,Int.min,Int.max,Int.max-7,0x5000,data+9,readOnly+8] {
            XCTAssertThrowsError(try initialize(g,metadata,p))
        }
        XCTAssertEqual(try g.cpu.read(readOnly,8),0)
        XCTAssertEqual(try g.cpu.read(readOnly+8,8),0)
        XCTAssertEqual(try g.cpu.read(data,8),0)
    }

    func testTokenAndBothHeaderWordsMustFitBeforeWriting() throws {
        let g = try guest()
        let metadata = try g.make("Swift.Type")+8
        for base in [data,bss] {
            XCTAssertThrowsError(try initialize(g,metadata,base))
            XCTAssertThrowsError(try initialize(g,metadata,base+56))
            XCTAssertThrowsError(try initialize(g,metadata,base+64))
            for offset in [0,8,48,56] {
                XCTAssertEqual(try g.cpu.read(base+offset,8),0)
            }
        }
    }
}
