import XCTest
@testable import PlayIPAKit

final class GuestGenericStorageTests: XCTestCase {
    private func specialization(secondPayload:Bool = false) throws -> (UIKitGuest,Int?) {
        let base = 4096, descriptor = 64, module = 144, pattern = 224, extra = 272
        let fields = 464, state = 608, cases = 672
        var data = Data(count:32+864)
        func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
            for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func relative(_ offset:Int,_ target:Int) { put(offset,target-offset) }
        func string(_ offset:Int,_ value:String) {
            for (i,c) in value.utf8.enumerated() { put(offset+i,Int(c),1) }
        }

        // Native root class Cache<Sample> with one generic argument and no superclass.
        let suffix = "ySo6Sample_pG"
        put(0,1,1)
        relative(1,descriptor)
        string(5,suffix)
        put(descriptor,0x800000d0)
        relative(descriptor+4,module)
        relative(module+8,160)
        string(160,"Fixture")
        relative(descriptor+8,176)
        string(176,"Cache")
        relative(descriptor+16,fields)
        for (i,n) in [3,15,5,3,11].enumerated() { put(descriptor+24+4*i,n) }
        relative(descriptor+48,pattern)
        for (i,n) in [1,0,1,0].enumerated() { put(descriptor+52+2*i,n,2) }
        put(descriptor+60,0x80,1)
        put(descriptor+64,14)
        put(pattern+8,1)
        put(pattern+20,2)
        for (i,n) in [5,0,14,0].enumerated() { put(pattern+24+2*i,n,2) }
        relative(pattern+32,extra)
        put(pattern+38,23,2)
        for (record,flags,start) in [(extra+40,0x80,16),(extra+112,0x81,40)] {
            put(record,flags)
            put(record+4,start)
            put(record+8,40)
        }

        // Stored properties are a closure, an NSLock and a generic two-case enum.
        put(fields+8,1,2)
        put(fields+10,12,2)
        put(fields+12,3)
        relative(fields+20,528)
        string(528,"xyc")
        relative(fields+32,544)
        string(544,"So6NSLockC")
        relative(fields+44,560)
        put(560,1,1)
        relative(561,state)
        string(565,"yx_G")
        put(state,210)
        relative(state+4,module)
        relative(state+8,192)
        string(192,"State")
        relative(state+16,cases)
        put(state+20,1)
        put(state+24,1)
        put(cases+8,2,2)
        put(cases+10,12,2)
        put(cases+12,2)
        relative(cases+20,720)
        if secondPayload { relative(cases+32,720) }
        string(720,"x5value_t")

        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,864))
        g.protocolIDs["Sample"] = base+768
        return (g,try g.objcGenericClass(reference:base,length:5+suffix.utf8.count))
    }

    func testRejectsInconsistentEnumFieldList() throws {
        let (_,metadata) = try specialization(secondPayload:true)
        XCTAssertTrue(metadata == nil)
    }

    func testNativeGenericClassLayoutAndSinglePayloadTag() throws {
        let (g,metadata) = try specialization()
        let cls = metadata ?? 0
        XCTAssertNotEqual(cls,0)
        let cpu = g.cpu
        XCTAssertEqual(try cpu.read(cls+48,4),48)
        XCTAssertEqual(try [88,96,104].map { try cpu.read(cls+$0,8) },[16,32,40])

        let type = try cpu.read(cls+80,8), table = try cpu.read(type-8,8)
        let getTag = try cpu.read(table+48,8), storeTag = try cpu.read(table+56,8)
        XCTAssertNotEqual(getTag,0)
        XCTAssertNotEqual(storeTag,0)
        let slot = try cpu.reserve(24)+8
        try cpu.write(slot-8,0x1122334455667788,8)
        try cpu.write(slot,g.make("NSObject"),8)
        try cpu.write(slot+8,0x7654321076543210,8)
        func readTag() throws -> Int {
            cpu.x[0] = slot
            cpu.x[1] = 1
            cpu.x[2] = type
            try cpu.execute(getTag,call:g.dispatch)
            return cpu.x[0]
        }
        XCTAssertEqual(try readTag(),0)
        cpu.x[0] = slot
        cpu.x[1] = 1
        cpu.x[2] = 1
        cpu.x[3] = type
        try cpu.execute(storeTag,call:g.dispatch)
        XCTAssertEqual(try cpu.read(slot,8),0)
        XCTAssertEqual(try readTag(),1)
        XCTAssertEqual(try cpu.read(slot-8,8),0x1122334455667788)
        XCTAssertEqual(try cpu.read(slot+8,8),0x7654321076543210)
    }
}
