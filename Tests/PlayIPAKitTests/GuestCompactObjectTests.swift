import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCompactObjectTests:XCTestCase {
    func testLargeMixedBatchCrossesOldCeilingWithoutGrowingHeapBudget() throws {
        let g = try UIKitGuest(MachImage(Data(count:32<<20)))
        let cpu = g.cpu
        XCTAssertEqual(cpu.handleLimit,98_304)
        XCTAssertEqual(cpu.executionLimit,112_000_000)
        XCTAssertEqual(cpu.heapLimit,64<<20)
        // A dictionary, collection and view mix. Keep references on both
        // sides of the old ceiling and use the same key in each dictionary.
        var samples = [(dictionary:Int,key:Int,label:Int)]()
        for i in 0..<8192 {
            let dictionary = try g.make("NSMutableDictionary")
            let key = try g.make("NSString")
            _ = try g.make("NSDictionary")
            _ = try g.make("NSNumber")
            _ = try g.make("NSArray")
            _ = try g.make("NSMutableArray")
            _ = try g.make("UIColor")
            let label = try g.make("UILabel")
            if i == 0 || i == 6143 || i == 6144 || i == 8191 {
                g.stringValues[key] = "title"
                cpu.x[3] = key
                XCTAssertTrue(try g.foundation("setObject:forKey:",dictionary,"NSMutableDictionary",label))
                samples.append((dictionary,key,label))
            }
        }
        XCTAssertEqual(g.objects.count,65_536)
        XCTAssertEqual(cpu.heap.count,8192*(4*160 + 3*128 + 512))
        // The malloc ledger has its own limit. Object slots must not consume it.
        let raw = try cpu.reserve(16)
        try cpu.release(raw)
        for _ in 65_536..<98_304 { _ = try g.make("NSDictionary") }
        let used = cpu.heap.count
        XCTAssertEqual(used,12*1024*1024 + 16 + 32_768*160)
        XCTAssertThrowsError(try g.make("NSNumber"))
        XCTAssertEqual(g.objects.count,98_304)
        XCTAssertEqual(cpu.heap.count,used)
        for sample in samples {
            XCTAssertTrue(try g.foundation("objectForKey:",sample.dictionary,"NSMutableDictionary",sample.key))
            XCTAssertEqual(cpu.x[0],sample.label)
            XCTAssertEqual(cpu.allocationSize(sample.label),512)
            XCTAssertEqual(g.type(sample.label),"UILabel")
        }
    }

    func testFastEnumerationMutationWordAndPropertyBoundsStayWithinEachSlot() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu, array = try g.make("NSMutableArray"), next = try g.make("NSString")
        let guardWord = 0x12345678
        try cpu.write(next,guardWord,8)
        let state = try cpu.reserve(64), buffer = try cpu.reserve(8)
        XCTAssertTrue(try g.foundation("addObject:",array,"NSMutableArray",next))
        cpu.x[3] = buffer
        cpu.x[4] = 1
        XCTAssertTrue(try g.foundation("countByEnumeratingWithState:objects:count:",array,"NSMutableArray",state))
        let mutations = try cpu.read(state+16,8)
        XCTAssertEqual(try cpu.read(buffer,8),next)
        XCTAssertEqual(mutations,array+128)
        XCTAssertLessThanOrEqual(mutations+8,next)
        XCTAssertEqual(try cpu.read(mutations,8),1)
        XCTAssertTrue(try g.foundation("addObject:",array,"NSMutableArray",next))
        XCTAssertEqual(try cpu.read(mutations,8),2)
        XCTAssertEqual(try cpu.read(next,8),guardWord)

        let collections = ["NSDictionary","NSMutableDictionary","NSArray","NSMutableArray",
                           "NSSet","NSMutableSet","NSOrderedSet","NSMutableOrderedSet"]
        for kind in collections + ["NSString","NSNumber","UIColor","NSLock","UITraitCollection","UILabel"] {
            let size = collections.contains(kind) ? 160 : (kind == "UILabel" ? 512 : 128)
            let object = try g.make(kind), neighbor = try g.make("NSNumber")
            XCTAssertEqual(cpu.allocationSize(object),size)
            XCTAssertEqual(neighbor,object+size)
            XCTAssertThrowsError(try cpu.release(object))
            try cpu.write(neighbor,guardWord,8)
            func set(_ offset:Int) throws {
                cpu.x[0] = object
                cpu.x[2] = next
                cpu.x[3] = offset
                try g.dispatch("_objc_setProperty_nonatomic")
            }
            try set(size-8)
            XCTAssertEqual(try cpu.read(object+size-8,8),next)
            XCTAssertThrowsError(try set(size-7))
            cpu.x[0] = object
            cpu.x[2] = size
            XCTAssertThrowsError(try g.dispatch("_objc_getProperty"))
            XCTAssertEqual(try cpu.read(neighbor,8),guardWord)
        }
    }

    func testSmallImageCeilingAndInvalidSlotSizes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertEqual(g.cpu.handleLimit,8192)
        XCTAssertEqual(g.cpu.objectLimit,8192)
        for size in [Int.min,0,17,528,Int.max] {
            XCTAssertThrowsError(try g.cpu.allocate(size))
        }
        for _ in 0..<8192 { _ = try g.make("NSNumber") }
        XCTAssertThrowsError(try g.make("NSNumber"))
        XCTAssertEqual(g.cpu.heap.count,8192*128)
        XCTAssertEqual(g.objects.count,8192)
    }

    func testAllocationRecordLimitIsSeparateFromByteAndPerCallLimits() throws {
        let cpu = try GuestCPU(MachImage(Data(count:32)))
        XCTAssertEqual(cpu.allocationLimit,65_536)
        let first = try cpu.reserve(1)
        for _ in 1..<cpu.allocationLimit { _ = try cpu.reserve(1) }
        let size = cpu.heap.count
        XCTAssertLessThan(size,cpu.heapLimit)
        XCTAssertThrowsError(try cpu.reserve(1)) { error in
            XCTAssertEqual(error.localizedDescription,"ゲストメモリの同時確保件数上限")
        }
        XCTAssertEqual(cpu.heap.count,size)
        try cpu.release(first)
        XCTAssertEqual(try cpu.reserve(1),cpu.heapBase+size)
        XCTAssertThrowsError(try cpu.reserve(Int.max)) { error in
            XCTAssertEqual(error.localizedDescription,"ゲストメモリの確保サイズ上限")
        }
        let large = try GuestCPU(MachImage(Data(count:32<<20)))
        XCTAssertEqual(large.allocationLimit,262_144)
    }

    func testExtendedHeapGrowsOnDemandAndLocalTransfersStayBoundedAcrossFrames() throws {
        let cpu = try GuestCPU(MachImage(Data(count:128<<20)))
        XCTAssertTrue(cpu.heap.isEmpty)
        XCTAssertEqual(cpu.heapLimit,128<<20)
        XCTAssertEqual(cpu.handleLimit,196608)
        XCTAssertEqual(cpu.executionLimit,112_000_000)
        XCTAssertEqual(cpu.allocationLimit,1_048_576)
        XCTAssertEqual(cpu.remainingTransfer,128<<20)
        cpu.remainingTransfer -= 1024
        try cpu.beginUIEvent()
        XCTAssertEqual(cpu.remainingTransfer,(128<<20)-1024)
        XCTAssertEqual(try GuestCPU(MachImage(Data(count:32<<20))).remainingTransfer,32<<20)
        let first = try cpu.allocate(256)
        XCTAssertEqual(cpu.heap.count,256)
        XCTAssertEqual(cpu.allocationSize(first),256)
        XCTAssertThrowsError(try cpu.reserve((4<<20)+1))
    }

    func testCompactRecordsKeepFullAddressChecksAndExactSize() throws {
        let cpu = try GuestCPU(MachImage(Data(count:128<<20)))
        let first = try cpu.reserve(3,alignment:64)
        try cpu.write(first,0x44332211,4)
        for alias in [first + (1<<32),first - (1<<32),Int.min,Int.max,first+1] {
            XCTAssertEqual(cpu.allocationSize(alias),0)
            XCTAssertThrowsError(try cpu.release(alias))
            XCTAssertThrowsError(try cpu.resize(alias,16))
        }
        for _ in 0..<524_288 { _ = try cpu.reserve(16) }
        let next = try cpu.resize(first,8)
        XCTAssertEqual(try cpu.read(next,4),0x332211)
        XCTAssertEqual(cpu.allocationSize(first),0)
        XCTAssertEqual(cpu.allocationSize(next),16)
        try cpu.release(next)
        XCTAssertThrowsError(try cpu.release(next))
        XCTAssertLessThan(cpu.heap.count,9<<20)
    }

    func testRealizedGuestRecordsAreAlignedAndKeptSeparate() throws {
        let cases = [(0,512),(16,256),(136,256),(264,272),(520,528)]
        var bytes = Data(count:32+128*cases.count)
        for (i,pair) in cases.enumerated() {
            let start = 32+128*i
            for j in 0..<8 {
                bytes[start+32+j] = UInt8(truncatingIfNeeded:(0x4040+128*i) >> (8*j))
                bytes[start+72+j] = UInt8(truncatingIfNeeded:pair.0 >> (8*j))
            }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((0x4000,32,128*cases.count))
        for (i,pair) in cases.enumerated() {
            let cls = 0x4000+128*i, name = "Record" + String(i)
            g.classes[cls] = name
            g.classIDs[name] = cls
            let object = try g.make(name), neighbor = try g.make("NSObject")
            XCTAssertEqual(neighbor-object,pair.1)
            XCTAssertEqual(g.cpu.allocationSize(object),pair.1)
            try g.cpu.write(neighbor,0xabcdef,8)
            g.cpu.x[0] = object
            g.cpu.x[2] = neighbor
            g.cpu.x[3] = pair.1
            XCTAssertThrowsError(try g.dispatch("_objc_setProperty_nonatomic"))
            XCTAssertEqual(try g.cpu.read(neighbor,8),0xabcdef)
        }
    }

    func testGuestClassWithBuiltinNameUsesDeclaredInstanceStorage() throws {
        let cls = 0x4000
        var data = Data(count:32+128)
        func word(_ offset:Int,_ value:Int) {
            for i in 0..<8 { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (i*8)) }
        }
        word(32,cls+64)
        word(64+8,640)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((cls,32,128))
        g.classes[cls] = "NSString"
        g.classIDs["NSString"] = cls
        let object = try g.make("NSString"), next = try g.make("UILabel")
        XCTAssertEqual(next-object,640)
        g.cpu.x[0] = object
        g.cpu.x[2] = next
        g.cpu.x[3] = 632
        try g.dispatch("_objc_setProperty_nonatomic")
        XCTAssertEqual(try g.cpu.read(object+632,8),next)
    }

    func testMoreHandlesDoNotExpandMetadataAndCollectionBudgets() throws {
        let g = try UIKitGuest(MachImage(Data(count:32<<20)))
        let cpu = g.cpu, metadata = try g.make("Swift.Type")+8
        XCTAssertEqual(cpu.objectLimit,49_152)
        let array = try g.make("NSMutableArray"), number = try g.make("NSNumber")
        g.collection.entries = 49_152*8-1
        XCTAssertTrue(try g.foundation("addObject:",array,"NSMutableArray",number))
        XCTAssertThrowsError(try g.foundation("addObject:",array,"NSMutableArray",number))
        XCTAssertEqual(g.collection.entries,49_152*8)
        XCTAssertEqual(g.collection.arrays[array],[number])
        // Pre-fill only the metadata ledger, leaving the handle budget free.
        for i in 0..<49_151 { g.ui.staticObjects[0x10000+24*i] = metadata }
        g.image.sections["__bss"] = (0x2000,64)
        func initialize(_ object:Int) throws {
            cpu.x[0] = metadata
            cpu.x[1] = object
            try g.dispatch("_swift_initStaticObject")
        }
        try initialize(0x2008)
        XCTAssertEqual(g.ui.staticObjects.count,49_152)
        XCTAssertThrowsError(try initialize(0x2020))
        XCTAssertEqual(try cpu.read(0x2018,8),0)
        XCTAssertNil(g.objects[0x2020])
    }
}
