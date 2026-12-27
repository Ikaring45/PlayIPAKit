import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestHashableDictionaryTests: XCTestCase {
    private func layout(_ suffix:String,lengthAdjustment:Int = 0,
                        keyDescriptor:String = "_$ss11AnyHashableVMn") throws -> GuestDictionaryLayout? {
        let base = 0x1000
        var bytes = Data(count:32+128)
        // Two indirect references, relative to the first byte of each offset.
        bytes[32] = 2
        bytes[33] = 96-1
        bytes[37] = 121 // y
        bytes[38] = 2
        bytes[39] = 104-7
        for (i,c) in suffix.utf8.enumerated() { bytes[43+i] = c }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,128))
        g.image.imports[base+96] = "_$ss18_DictionaryStorageCMn"
        g.image.imports[base+104] = keyDescriptor
        return try g.dictionaryLayout(base,length:11+suffix.utf8.count+lengthAdjustment)
    }

    func testAnyHashableToObjectiveCBlockLayout() throws {
        let result = try layout("SbSo6WidgetCXBG")
        XCTAssertEqual(result,.hashableBlock)
        XCTAssertEqual(result?.keyStride,40)
        XCTAssertEqual(result?.valueStride,8)
    }

    func testRejectsMalformedClassNamesLengthsAndOtherTypes() throws {
        let valid = "SbSo6WidgetCXBG"
        XCTAssertNil(try layout(valid,lengthAdjustment:-1))
        XCTAssertNil(try layout(valid,lengthAdjustment:1))
        XCTAssertNil(try layout(valid,keyDescriptor:"_$ss11AnyHashableVN"))
        for suffix in ["SbSo5WidgetCXBG","SbSo7WidgetCXBG","SbSoWidgetCXBG","SbSo0CXBG",
                       "SbSo6Wid.etCXBG","SbSo7WidgétCXBG",
                       "SiSo6WidgetCXBG","SbSo6WidgetCXFG","So6WidgetCG","ypG"] {
            XCTAssertNil(try layout(suffix))
        }
    }

    func testArrayRetainsBlockThroughReleaseAndAnyRoundTrip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let literal = cpu.x[31]+32, descriptor = try cpu.reserve(16)
        try cpu.write(literal+16,4096,8)
        try cpu.write(literal+24,descriptor,8)
        try cpu.write(descriptor+8,32,8)
        let copy = try g.copyGuestBlock(literal).1
        XCTAssertTrue(try g.foundation("arrayWithObject:",0,"NSArray",copy))
        let array = cpu.x[0]
        try g.releaseCopiedBlock(copy)
        XCTAssertTrue(try g.foundation("firstObject",array,"NSArray",0))
        XCTAssertEqual(cpu.x[0],copy)
        let any = try cpu.reserve(32)
        cpu.x[8] = any
        try g.dispatch("_$ss018_bridgeAnyObjectToB0yypyXlSgF")
        XCTAssertEqual(try cpu.read(any,8),copy)
        let metadata = try cpu.read(any+24,8)
        XCTAssertEqual(g.type(metadata),"NSBlock")
        XCTAssertEqual(try g.objectiveCValue(at:any,metadata:metadata),copy)
        g.image.imports[0x8100] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[0x8200] = "_$sypN"
        let destination = try cpu.reserve(8)
        cpu.x[0] = destination
        cpu.x[1] = any
        cpu.x[2] = 0x8200
        cpu.x[3] = 0x8100
        cpu.x[4] = 0
        try g.dispatch("_swift_dynamicCast")
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertEqual(try cpu.read(destination,8),copy)
    }

    func testHashableValueWitnessesUseSeparateMetadataAndCopyFortyBytes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu
        for (slot,name) in [(8192,"_$ss11AnyHashableVSHsWP"),(8200,"_$ss11AnyHashableVN"),
                            (8208,"_$ss11AnyHashableVWV"),(8216,"_$ss11AnyHashableVN")] {
            g.image.imports[slot] = name
            g.image.relocated[slot] = slot
        }
        try g.installAnyMetadata()
        let metadata = try XCTUnwrap(g.image.relocated[8200])
        XCTAssertEqual(g.image.relocated[8192],8192)
        XCTAssertEqual(g.image.relocated[8216],metadata)
        let table = try cpu.read(metadata-8,8)
        XCTAssertEqual(g.image.relocated[8208],table)
        XCTAssertEqual(try cpu.read(table+64,8),40)
        XCTAssertEqual(try cpu.read(table+72,8),40)
        let dest = try cpu.reserve(48), source = try cpu.reserve(40), value = try cpu.reserve(8)
        let cls = 8300, witness = 8312, block = 8320
        g.image.imports[cls] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[witness] = "_$sSo8NSObjectCSH10ObjectiveCMc"
        g.image.imports[block] = "__NSConcreteGlobalBlock"
        try cpu.write(dest+40,72,8)
        try cpu.write(value,block,8)
        try g.boxHashableObject(at:value,metadata:g.importedClassMetadata(cls),conformance:witness,into:source)
        cpu.x[0] = dest
        cpu.x[1] = source
        try cpu.execute(cpu.read(table+16,8),call:g.dispatch)
        XCTAssertEqual(try g.hashableIdentity(at:dest),block)
        XCTAssertEqual(try cpu.read(dest+40,8),72)
        try cpu.execute(cpu.read(table+8,8),call:g.dispatch)
    }

    func testCanonicalIdentityEqualityAndSeededHashWitnesses() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), source = try g.cpu.reserve(8)
        let first = try g.cpu.reserve(40), second = try g.cpu.reserve(40), copy = try g.cpu.reserve(40)
        let cls = 0x8000, witness = 0x8010
        g.image.imports[cls] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[witness] = "_$sSo8NSObjectCSH10ObjectiveCMc"
        let metadata = try g.importedClassMetadata(cls)
        for (key,dest) in [(0x8020,first),(0x8030,second)] {
            g.image.imports[key] = "__NSConcreteGlobalBlock"
            try g.cpu.write(source,key,8)
            try g.boxHashableObject(at:source,metadata:metadata,conformance:witness,into:dest)
        }
        func invoke(_ slot:Int,_ box:Int,_ input:Int) throws -> Int {
            let table = try g.cpu.read(box+32,8)
            let method = try g.cpu.read(table+8*slot,8)
            g.cpu.x[0] = input
            g.cpu.x[8] = copy
            g.cpu.x[20] = box
            try g.cpu.execute(method,call:g.dispatch)
            return g.cpu.x[0]
        }
        _ = try invoke(1,first,0)
        XCTAssertEqual(try g.hashableIdentity(at:copy),0x8020)
        XCTAssertEqual(try invoke(2,first,copy),1)
        XCTAssertEqual(try invoke(2,first,second),0)
        let hash = try invoke(5,first,47)
        XCTAssertEqual(try invoke(5,copy,47),hash)
        g.cpu.x[20] = first
        g.cpu.x[0] = 47
        try g.dispatch("_$ss11AnyHashableV13_rawHashValue4seedS2i_tF")
        XCTAssertEqual(g.cpu.x[0],hash)
        for (key,expected) in [(copy,1),(second,0)] {
            g.cpu.x[0] = first
            g.cpu.x[1] = key
            try g.dispatch("_$ss11AnyHashableV2eeoiySbAB_ABtFZ")
            XCTAssertEqual(g.cpu.x[0],expected)
        }
        _ = try invoke(6,second,0)
        XCTAssertEqual(try g.cpu.read(copy,8),0x8030)
        XCTAssertEqual(try g.cpu.read(copy+24,8),metadata)
    }

    func testBridgedDictionaryPreservesBlockIdentityAndBucketStrides() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let metadata = try g.make("Swift.Type")+8
        let nsobject = 0x8000, witness = 0x8010
        g.image.imports[nsobject] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[witness] = "_$sSo8NSObjectCSH10ObjectiveCMc"
        let cls = try g.importedClassMetadata(nsobject)
        g.ui.dictionaryLayouts[metadata] = .hashableBlock
        let p = try g.allocateDictionary(metadata,capacity:2)
        let (info,_) = try g.checkedDictionary(p)
        XCTAssertEqual(info.buckets,4)
        XCTAssertEqual(info.values,info.keys+40*4)
        let source = try g.cpu.reserve(8)
        let object = try g.make("NSObject")
        let entries = [(0,0x8020,0x8030),(1,object,0x8060),(3,0x8040,0x8050)]
        for (bucket,key,value) in entries {
            if key != object { g.image.imports[key] = "__NSConcreteGlobalBlock" }
            g.image.imports[value] = "__NSConcreteGlobalBlock"
            try g.cpu.write(source,key,8)
            try g.boxHashableObject(at:source,metadata:cls,conformance:witness,into:info.keys+40*bucket)
            try g.cpu.write(info.values+8*bucket,value,8)
        }
        try g.cpu.write(p+64,g.cpu.read(p+64,8) | 11,8)
        try g.cpu.write(p+16,entries.count,8)
        let dictionary = try g.bridgeDictionary(p)
        XCTAssertEqual(g.type(dictionary),"NSDictionary")
        XCTAssertTrue(try g.foundation("count",dictionary,"NSDictionary",0))
        XCTAssertEqual(g.cpu.x[0],entries.count)
        for (_,key,value) in entries {
            XCTAssertTrue(try g.foundation("objectForKey:",dictionary,"NSDictionary",key))
            XCTAssertEqual(g.cpu.x[0],value)
        }
        XCTAssertTrue(try g.foundation("objectForKey:",dictionary,"NSDictionary",g.make("NSObject")))
        XCTAssertEqual(g.cpu.x[0],0)
        // A value block is also a global block, but it isn't one of the keys.
        XCTAssertTrue(try g.foundation("objectForKey:",dictionary,"NSDictionary",0x8030))
        XCTAssertEqual(g.cpu.x[0],0)
    }
}
