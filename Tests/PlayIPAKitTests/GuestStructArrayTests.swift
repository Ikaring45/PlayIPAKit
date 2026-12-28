import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStructArrayTests: XCTestCase {
    private let base = 4096, metadata = 32, descriptor = 80, table = 128, program = 256

    private func guest(stride:Int = 16) throws -> UIKitGuest {
        var bytes = Data(count:32+320)
        func put(_ offset:Int,_ value:Int,_ width:Int = 8) {
            for i in 0..<width { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(metadata-8,base+table)
        put(metadata,0x200)
        put(metadata+8,base+descriptor)
        put(descriptor,0x51,4)
        put(descriptor+20,2,4)
        put(descriptor+24,2,4)
        put(metadata+16,0,4)
        put(metadata+20,8,4)
        put(table+16,base+program)
        put(table+64,16)
        put(table+72,stride)
        put(table+80,0x10007,4)
        // Load two words from x1, store both at x0, then return the destination.
        let witness = [0xf9400028,0xf9400429,0xf9000008,0xf9000409,0xd65f03c0]
        for (i,op) in witness.enumerated() { put(program+i*4,op,4) }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,320))
        g.image.sections["__text"] = (base+program,witness.count*4)
        return g
    }

    private func copy(_ g:UIKitGuest,_ dest:Int,_ source:Int) throws {
        g.cpu.x[0] = dest
        g.cpu.x[1] = source
        g.cpu.x[2] = 2
        g.cpu.x[3] = base+metadata
        try g.dispatch("_swift_arrayInitWithCopy")
    }

    func testStructArrayCopyPreservesSourceAndAdjacentWords() throws {
        let g = try guest(), cpu = g.cpu
        let source = try cpu.reserve(48)+8, dest = try cpu.reserve(48)+8
        let words = [101,102,201,202]
        for (i,value) in words.enumerated() { try cpu.write(source+i*8,value,8) }
        try cpu.write(dest-8,0x1234,8)
        try cpu.write(dest+32,0xabcd,8)
        let steps = cpu.steps
        try copy(g,dest,source)
        XCTAssertTrue(cpu.steps > steps)
        for (i,value) in words.enumerated() {
            XCTAssertEqual(try cpu.read(source+i*8,8),value)
            XCTAssertEqual(try cpu.read(dest+i*8,8),value)
        }
        XCTAssertEqual(try cpu.read(dest-8,8),0x1234)
        XCTAssertEqual(try cpu.read(dest+32,8),0xabcd)
    }

    func testStructArrayCopyRejectsOverlapInvalidStrideAndNonTextWitness() throws {
        let g = try guest(), source = try g.cpu.reserve(48), dest = try g.cpu.reserve(32)
        try g.cpu.write(source,1,8)
        try g.cpu.write(source+16,2,8)
        XCTAssertThrowsError(try copy(g,source+16,source))
        XCTAssertEqual(try g.cpu.read(source+16,8),2)
        g.image.sections["__text"] = (base+program+4,16)
        XCTAssertThrowsError(try copy(g,dest,source))
        XCTAssertEqual(try g.cpu.read(dest,8),0)
        let invalid = try guest(stride:0)
        let a = try invalid.cpu.reserve(32), b = try invalid.cpu.reserve(32)
        XCTAssertThrowsError(try copy(invalid,b,a))
    }
}
