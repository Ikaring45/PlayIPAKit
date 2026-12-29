import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestProtocolListTests: XCTestCase {
    private let base = 4096
    private let methods = [
        ("ready","B16@0:8"), ("setName:","v24@0:8@16"), ("defaultName","@16@0:8"),
        ("notify","v16@0:8"), ("make:","@24@0:8@16"), ("inherited","q16@0:8")
    ]

    private func guest() throws -> UIKitGuest {
        var image = Data(count:32+768)
        func put(_ slot:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { image[32+slot+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func string(_ slot:Int,_ name:String) {
            for (i,c) in name.utf8.enumerated() { image[32+slot+i] = c }
        }
        // Child adopts Parent. Only Parent declares "inherited".
        put(8,base+656)
        put(16,base+192)
        put(96+8,base+672)
        put(192,1)
        put(200,base+96)
        string(656,"Child")
        string(672,"Parent")
        for (i,method) in methods.enumerated() {
            string(416+40*i,method.0)
            string(432+40*i,method.1)
        }
        func list(_ field:Int,_ offset:Int,_ indices:[Int]) {
            put(field,base+offset)
            put(offset,24,4)
            put(offset+4,indices.count,4)
            for (i,index) in indices.enumerated() {
                put(offset+8+24*i,base+416+40*index)
                put(offset+16+24*i,base+432+40*index)
            }
        }
        list(24,224,[0,1])
        list(32,280,[2])
        list(40,312,[3])
        list(48,344,[4])
        list(96+24,376,[5])
        // Alternate lists use signed relative offsets to a selector or a selref.
        put(688,24,4) // Valid list with zero entries.
        put(696,base+416)
        for (offset,flags,target) in [(704,0xc000000c,416),(728,0x8000000c,696)] {
            put(offset,flags,4)
            put(offset+4,1,4)
            put(offset+8,target-(offset+8),4)
            put(offset+12,432-(offset+12),4)
        }
        put(752,8,4) // Too small for a pair of absolute pointers.
        put(756,1,4)
        put(760,24,4)
        put(764,16385,4)
        let g = try UIKitGuest(MachImage(image))
        g.image.segments.append((base,32,768))
        return g
    }

    private func copy(_ g:UIKitGuest,_ required:Int,_ instance:Int,_ out:Int) throws -> Int {
        g.cpu.x[0] = base
        g.cpu.x[1] = required
        g.cpu.x[2] = instance
        g.cpu.x[3] = out
        try g.dispatch("_protocol_copyMethodDescriptionList")
        return g.cpu.x[0]
    }

    private func verify(_ g:UIKitGuest,_ buffer:Int,_ indices:[Int]) throws {
        XCTAssertNotEqual(buffer,0)
        for (i,index) in indices.enumerated() {
            let selector = try g.cpu.read(buffer+16*i,8)
            let types = try g.cpu.read(buffer+16*i+8,8)
            XCTAssertEqual(try g.selectorName(selector),methods[index].0)
            XCTAssertEqual(try g.runtimeName(types),methods[index].1)
        }
        let end = buffer+16*indices.count
        XCTAssertEqual(try g.cpu.read(end,8),0)
        XCTAssertEqual(try g.cpu.read(end+8,8),0)
        g.cpu.x[0] = buffer
        try g.dispatch("_free")
    }

    func testAllFourListsReturnOnlyDirectDeclarations() throws {
        let g = try guest(), out = try g.cpu.reserve(8)
        for (required,instance,indices) in [(1,1,[0,1]),(1,0,[2]),(0,1,[3]),(0,0,[4])] {
            try g.cpu.write(out,-1,8)
            let result = try copy(g,required,instance,out)
            XCTAssertEqual(try g.cpu.read(out,4),indices.count)
            XCTAssertEqual(try g.cpu.read(out+4,4),0xffffffff)
            try verify(g,result,indices)
        }
    }

    func testSingleMethodLookupInheritsWithoutFlatteningCopiedList() throws {
        let g = try guest(), out = try g.cpu.reserve(4)
        g.cpu.x[0] = base
        g.cpu.x[1] = try g.registerSelector("inherited")
        g.cpu.x[2] = 1
        g.cpu.x[3] = 1
        try g.dispatch("_protocol_getMethodDescription")
        XCTAssertEqual(try g.selectorName(g.cpu.x[0]),"inherited")
        XCTAssertEqual(g.cpu.x[1],base+432+40*5)
        XCTAssertEqual(try g.runtimeName(g.cpu.x[1]),"q16@0:8")
        XCTAssertTrue(try g.foundation("signatureWithObjCTypes:",0,"NSMethodSignature",g.cpu.x[1]))
        XCTAssertEqual(g.type(g.cpu.x[0]),"NSMethodSignature")
        XCTAssertEqual(g.stringValues[g.cpu.x[0]],"q16@0:8")
        let direct = try copy(g,1,1,out)
        XCTAssertEqual(try g.cpu.read(out,4),2)
        try verify(g,direct,[0,1])
    }

    func testInheritedRequiredInstanceMethodIsAbsentFromOtherCategories() throws {
        let g = try guest(), selector = try g.registerSelector("inherited")
        for (required,instance) in [(0,1),(1,0),(0,0)] {
            g.cpu.x[0] = base
            g.cpu.x[1] = selector
            g.cpu.x[2] = required
            g.cpu.x[3] = instance
            try g.dispatch("_protocol_getMethodDescription")
            XCTAssertEqual(g.cpu.x[0],0)
            XCTAssertEqual(g.cpu.x[1],0)
        }
    }

    func testCopiesWithoutOutCountHaveIndependentStorage() throws {
        let g = try guest()
        let a = try copy(g,1,1,0), b = try copy(g,1,1,0)
        XCTAssertNotEqual(a,b)
        try verify(g,a,[0,1])
        try verify(g,b,[0,1])
    }

    func testAbsentOrEmptyListDoesNotFallBackToParent() throws {
        let g = try guest(), out = try g.cpu.reserve(8)
        for address in [0,base+688] {
            g.image.relocated[base+24] = address
            try g.cpu.write(out,-1,8)
            XCTAssertEqual(try copy(g,1,1,out),0)
            XCTAssertEqual(try g.cpu.read(out,4),0)
            XCTAssertEqual(try g.cpu.read(out+4,4),0xffffffff)
            XCTAssertEqual(try copy(g,1,1,0),0)
        }
    }

    func testRelativeDirectAndIndirectSelectors() throws {
        let g = try guest(), out = try g.cpu.reserve(4)
        for offset in [704,728] {
            g.image.relocated[base+24] = base+offset
            let result = try copy(g,1,1,out)
            XCTAssertEqual(try g.cpu.read(out,4),1)
            try verify(g,result,[0])
        }
    }

    func testRejectsInvalidMethodStrideAndCount() throws {
        let g = try guest()
        for offset in [752,760] {
            g.image.relocated[base+24] = base+offset
            XCTAssertThrowsError(try copy(g,1,1,0))
        }
    }
}
