import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestWeakDictionaryTests: XCTestCase {
    private let base = 4096, key = 64, wrapper = 128, fields = 208
    private let accessor = 256, metadata = 288, nameOffset = 320
    private let suffix = "y_So5DemoP_pGG"

    // Synthetic image with an indirect enum descriptor and a direct generic
    // struct descriptor. The accessor returns the enum's static metadata.
    private func fixture(ending:String? = nil, field:String = "xSgXw",
                         changes:[Int:Int] = [:],arraySuffix:String? = nil) throws -> UIKitGuest {
        var bytes = Data(count:32+512)
        func put(_ offset:Int,_ value:Int,_ width:Int = 4) {
            for i in 0..<width { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func relative(_ offset:Int,_ target:Int) { put(offset,target-offset) }
        func text(_ offset:Int,_ value:String) {
            for (i,byte) in value.utf8.enumerated() { bytes[32+offset+i] = byte }
        }
        put(nameOffset,2,1)
        relative(nameOffset+1,16)
        text(nameOffset+5,"y")
        put(nameOffset+6,2,1)
        relative(nameOffset+7,24)
        put(nameOffset+11,1,1)
        relative(nameOffset+12,wrapper)
        text(nameOffset+16,ending ?? suffix)
        if let arraySuffix { text(nameOffset+11,arraySuffix) }

        put(key,0x52)
        relative(key+8,448)
        text(448,"ExampleError")
        put(480,2,1)
        relative(481,40)
        text(485,"_p")
        relative(key+12,accessor)
        put(key+24,5)
        put(accessor,0x90000000)
        put(accessor+4,0x91000000 | (metadata << 10))
        put(accessor+8,0xd2800001)
        put(accessor+12,0xd65f03c0)
        put(metadata,0x201,8)
        put(metadata+8,base+key,8)

        put(wrapper,0xd1)
        relative(wrapper+16,fields)
        put(wrapper+20,1)
        put(wrapper+24,3)
        put(wrapper+36,0x10001)
        put(wrapper+40,1)
        put(wrapper+44,0x80)
        put(wrapper+48,0x1f)
        relative(wrapper+52,384)
        text(384,"x")
        put(fields+8,0xc0000)
        put(fields+12,1)
        put(fields+16,2)
        relative(fields+20,400)
        relative(fields+24,416)
        text(400,field)
        text(416,"value")

        for (offset,value) in changes { put(offset,value) }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,512))
        g.image.imports[base+16] = "_$ss18_DictionaryStorageCMn"
        g.image.imports[base+40] = "_$ss5ErrorMp"
        g.image.relocated[base+24] = base+key
        g.image.imports[base+metadata-8] = "_$sBi64_WV"
        return g
    }

    func testWordEnumWeakDictionaryResolvesBothDescriptorsAndProtocol() throws {
        let g = try fixture()
        let layout = try XCTUnwrap(g.dictionaryLayout(base+nameOffset,length:16+suffix.utf8.count))
        XCTAssertEqual(layout,.wordEnumWeak(key:base+key,wrapper:base+wrapper,protocolName:"DemoP"))
        XCTAssertEqual(layout.keyStride,8)
        XCTAssertEqual(layout.valueStride,8)
    }

    func testClassKeyAndArrayOfImportedProtocolRequireCompleteTypes() throws {
        func make(_ suffix:String,flags:Int = 0x50) throws -> UIKitGuest {
            try fixture(changes:[key:flags],arraySuffix:suffix)
        }
        let suffix = "SaySo5DemoP_pGG", length = 11+suffix.utf8.count
        let g = try make(suffix)
        let layout = try XCTUnwrap(g.dictionaryLayout(base+nameOffset,length:length))
        XCTAssertEqual(layout,.classProtocolArray(key:base+key,protocolName:"DemoP"))
        XCTAssertEqual(layout.keyStride,8)
        XCTAssertEqual(layout.valueStride,8)
        let metadata = try g.make("Swift.Type")
        g.ui.dictionaryLayouts[metadata] = layout
        let storage = try g.allocateDictionary(metadata,capacity:4)
        XCTAssertThrowsError(try g.bridgeDictionary(storage))
        XCTAssertNil(try g.dictionaryLayout(base+nameOffset,length:length-1))
        XCTAssertNil(try make("SaySo6DemoP_pGG").dictionaryLayout(base+nameOffset,length:length))
        XCTAssertNil(try make(suffix,flags:0x51).dictionaryLayout(base+nameOffset,length:length))
        XCTAssertNil(try make(suffix,flags:0xd0).dictionaryLayout(base+nameOffset,length:length))
    }

    func testRejectsTruncatedAndMalformedProtocolNames() throws {
        let g = try fixture()
        let length = 16+suffix.utf8.count
        for n in 0..<length { XCTAssertNil(try g.dictionaryLayout(base+nameOffset,length:n)) }
        XCTAssertNil(try g.dictionaryLayout(base+nameOffset,length:length+1))
        for ending in ["y_So4DemoP_pGG","y_So5Dem.P_pGG","y_So5DemoP_pG","y_So5DemoPCGG"] {
            let malformed = try fixture(ending:ending)
            XCTAssertNil(try malformed.dictionaryLayout(base+nameOffset,length:16+ending.utf8.count))
        }
    }

    func testRejectsUnprovenEnumAndWeakWrapperLayouts() throws {
        let length = 16+suffix.utf8.count
        for (offset,value) in [(key+20,1),(accessor+12,0),(metadata,0x200),(metadata+8,base+wrapper),
                               (wrapper+20,2),(fields+12,2)] {
            let g = try fixture(changes:[offset:value])
            XCTAssertNil(try g.dictionaryLayout(base+nameOffset,length:length))
        }
        let narrow = try fixture()
        narrow.image.imports[base+metadata-8] = "_$sBi32_WV"
        XCTAssertNil(try narrow.dictionaryLayout(base+nameOffset,length:length))
        let strong = try fixture(field:"xSg")
        XCTAssertNil(try strong.dictionaryLayout(base+nameOffset,length:length))
    }

    func testWeakStorageResizesWithWordStridesAndRejectsObjectiveCBridge() throws {
        let g = try fixture()
        g.cpu.x[0] = base+nameOffset
        g.cpu.x[1] = 16+suffix.utf8.count
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let type = g.cpu.x[0]
        let p = try g.allocateDictionary(type,capacity:1)
        let (first,_) = try g.checkedDictionary(p)
        XCTAssertEqual(first.buckets,2)
        XCTAssertEqual(first.values,first.keys+2*8)
        XCTAssertThrowsError(try g.bridgeDictionary(p))

        let grown = try g.resizeDictionary(type,original:p,capacity:4)
        let (info,count) = try g.checkedDictionary(grown)
        XCTAssertEqual(info.layout,first.layout)
        XCTAssertEqual(info.buckets,8)
        XCTAssertEqual(info.values,info.keys+8*8)
        XCTAssertEqual(count,0)
        let object = try g.make("NSObject")
        try g.cpu.write(info.keys+7*8,4,8)
        try g.cpu.write(info.values+7*8,object,8)
        try g.cpu.write(grown+64,g.cpu.read(grown+64,8) | (1 << 7),8)
        try g.cpu.write(grown+16,1,8)
        XCTAssertEqual(try g.cpu.read(info.keys+7*8,8),4)
        XCTAssertEqual(try g.cpu.read(info.values+7*8,8),object)
        XCTAssertThrowsError(try g.bridgeDictionary(grown))

        let other = try g.make("Swift.Type")+8
        g.ui.dictionaryLayouts[other] = .wordEnumWeak(key:base+key,wrapper:base+wrapper,protocolName:"Other")
        XCTAssertThrowsError(try g.resizeDictionary(other,original:grown,capacity:8))
    }

    func testWeakAndOptionalWeakCopyTakeAndDestroyRespectValueSize() throws {
        let g = try fixture(ending:"y_So5DemoP_pGSg"), cpu = g.cpu
        let object = try g.make("NSObject")
        for optional in [false,true] {
            let ending = optional ? "y_So5DemoP_pGSg" : "y_So5DemoP_pG"
            cpu.x[0] = base+nameOffset+11
            cpu.x[1] = 5+ending.utf8.count
            try g.dispatch("_swift_getTypeByMangledNameInContext2")
            let type = cpu.x[0], table = try cpu.read(type-8,8)
            let size = optional ? 9 : 8
            XCTAssertEqual(try cpu.read(table+64,8),size)
            XCTAssertEqual(try cpu.read(table+72,8),optional ? 16 : 8)

            let src = try cpu.reserve(24), dest = try cpu.reserve(24)
            try cpu.write(src,object,8)
            if optional {
                try cpu.write(src+8,0,1)
                try cpu.write(dest+8,1,1)
            }
            try cpu.write(src+size,0x1234,2)
            try cpu.write(dest+size,0xabcd,2)
            func invoke(_ slot:Int,_ address:Int,_ argument:Int? = nil) throws {
                cpu.x[0] = address
                cpu.x[1] = argument ?? type
                cpu.x[2] = type
                try cpu.execute(cpu.read(table+slot,8),call:g.dispatch)
                XCTAssertEqual(try cpu.read(src+size,2),0x1234)
                XCTAssertEqual(try cpu.read(dest+size,2),0xabcd)
            }
            try invoke(16,dest,src)
            try invoke(40,src,src)
            XCTAssertEqual(try cpu.read(src,8),object)
            XCTAssertEqual(try cpu.read(dest,8),object)
            if optional {
                try invoke(88,dest)
                XCTAssertEqual(cpu.x[0],0)
                try invoke(96,dest)
                XCTAssertEqual(try cpu.read(dest,8),object)
                try invoke(104,dest,1)
                try invoke(88,dest)
                XCTAssertEqual(cpu.x[0],1)
                XCTAssertThrowsError(try invoke(96,dest))
                XCTAssertThrowsError(try invoke(104,dest,2))
                // A present wrapper can itself hold a nil weak reference.
                try cpu.write(dest,0,8)
                try invoke(104,dest,0)
                try invoke(88,dest)
                XCTAssertEqual(cpu.x[0],0)
            }
            try invoke(40,dest,src)
            XCTAssertEqual(try cpu.read(src,8),0)
            XCTAssertEqual(try cpu.read(dest,8),object)
            if optional {
                XCTAssertEqual(try cpu.read(src+8,1),1)
                XCTAssertEqual(try cpu.read(dest+8,1),0)
            }
            try invoke(8,dest)
            XCTAssertEqual(try cpu.read(dest,8),0)
            if optional { XCTAssertEqual(try cpu.read(dest+8,1),1) }
        }
    }

    func testOptionalWeakArrayCopyOverlappingMovesAndDestroy() throws {
        let ending = "y_So5DemoP_pGSg"
        let g = try fixture(ending:ending), cpu = g.cpu
        cpu.x[0] = base+nameOffset+11
        cpu.x[1] = 5+ending.utf8.count
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let type = cpu.x[0]
        // nil is an absent wrapper, while 0 is a present wrapper with a nil reference.
        let values:[Int?] = [try g.make("NSObject"),nil,0,try g.make("NSObject")]
        let empty = [Int?](repeating:nil,count:values.count+1)
        let src = try cpu.reserve((values.count+empty.count)*16)
        let dest = src+values.count*16
        for (i,value) in (values+empty).enumerated() {
            try cpu.write(src+i*16,value ?? 0,8)
            try cpu.write(src+i*16+8,value == nil ? 1 : 0,1)
            try cpu.write(src+i*16+9,0xa0+i,1)
        }
        func check(_ moved:[Int?]) throws {
            for (i,value) in (values+moved).enumerated() {
                XCTAssertEqual(try cpu.read(src+i*16,8),value ?? 0)
                XCTAssertEqual(try cpu.read(src+i*16+8,1),value == nil ? 1 : 0)
                XCTAssertEqual(try cpu.read(src+i*16+9,1),0xa0+i)
            }
        }
        func initialize(_ symbol:String,_ to:Int,_ from:Int) throws {
            cpu.x[0] = to
            cpu.x[1] = from
            cpu.x[2] = values.count
            cpu.x[3] = type
            try g.dispatch(symbol)
        }
        try initialize("_swift_arrayInitWithCopy",dest,src)
        try check(values+[nil])
        XCTAssertThrowsError(try initialize("_swift_arrayInitWithTakeFrontToBack",dest+16,dest))
        try check(values+[nil])
        try initialize("_swift_arrayInitWithTakeBackToFront",dest+16,dest)
        try check([nil]+values)
        try initialize("_swift_arrayInitWithTakeFrontToBack",dest,dest+16)
        try check(values+[nil])
        cpu.x[0] = dest
        cpu.x[1] = values.count
        cpu.x[2] = type
        try g.dispatch("_swift_arrayDestroy")
        try check(empty)
    }

    func testSeededObjectHashUsesGuestEqualityAndTableSeed() throws {
        let g = try fixture()
        let string = try g.make("NSString"), another = try g.make("NSString")
        g.stringValues[string] = "key"
        g.stringValues[another] = "key"
        func hash(_ object:Int,_ seed:Int) throws -> Int {
            g.cpu.x[20] = object
            g.cpu.x[0] = seed
            try g.dispatch("_$sSo8NSObjectC10ObjectiveCE13_rawHashValue4seedS2i_tF")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try hash(string,100),try hash(another,100))
        func equals(_ lhs:Int,_ rhs:Int) throws -> Int {
            g.cpu.x[0] = lhs
            g.cpu.x[1] = rhs
            try g.dispatch("_$sSo8NSObjectC10ObjectiveCE2eeoiySbAB_ABtFZ")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try equals(string,another),1)
        let id = try g.make("NSObject")
        XCTAssertEqual(try equals(id,id),1)
        XCTAssertEqual(try equals(id,string),0)
        XCTAssertThrowsError(try equals(id,0))
        var h = Hasher()
        h.combine(57)
        h.combine(id)
        XCTAssertEqual(try hash(id,57),h.finalize())
        XCTAssertThrowsError(try hash(0,0))
    }

    func testWordEnumErrorKeepsPayloadAcrossThrowAndProjection() throws {
        let g = try fixture(), cpu = g.cpu
        let meta = base+metadata, witness = base+accessor
        cpu.x[0] = meta
        cpu.x[1] = witness
        cpu.x[2] = 0
        cpu.x[3] = 0
        try g.dispatch("_swift_allocError")
        let ref = cpu.x[0], payload = cpu.x[1]
        try cpu.write(payload,4,8)
        cpu.x[21] = ref
        try g.dispatch("_swift_willThrow")
        XCTAssertEqual(cpu.x[21],ref)
        let result = try cpu.reserve(24)
        cpu.x[0] = ref
        cpu.x[2] = result
        try g.dispatch("_swift_getErrorValue")
        XCTAssertEqual(try cpu.read(cpu.read(result,8),8),4)
        XCTAssertEqual(try cpu.read(result+8,8),meta)
        XCTAssertEqual(try cpu.read(result+16,8),witness)
        cpu.x[0] = ref
        try g.dispatch("_$s10Foundation22_convertErrorToNSErrorySo0E0Cs0C0_pF")
        XCTAssertEqual(cpu.x[0],ref)
        XCTAssertEqual(g.type(ref),"NSError")
        XCTAssertEqual(g.attributes[ref]?["code"],4)
        let domain = try XCTUnwrap(g.attributes[ref]?["domain"])
        XCTAssertEqual(g.stringValues[domain],"ExampleError")
        try g.dispatch("_$s10Foundation22_convertNSErrorToErrorys0E0_pSo0C0CSgF")
        XCTAssertEqual(cpu.x[0],ref)
        cpu.x[0] = base+480
        cpu.x[1] = 7
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let errorType = cpu.x[0]
        XCTAssertEqual(errorType,g.ui.errorExistential)
        let table = try cpu.read(errorType-8,8)
        XCTAssertNotEqual(try cpu.read(table+48,8),0)
        XCTAssertNotEqual(try cpu.read(table+56,8),0)
        let source = try cpu.reserve(8)
        try cpu.write(source,ref,8)
        cpu.x[0] = result
        cpu.x[1] = source
        cpu.x[2] = errorType
        cpu.x[3] = meta
        cpu.x[4] = 0
        try g.dispatch("_swift_dynamicCast")
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertEqual(try cpu.read(result,8),4)
        XCTAssertEqual(try cpu.read(result+8,8),meta)
        cpu.x[0] = ref
        cpu.x[1] = meta
        try g.dispatch("_swift_deallocError")
        XCTAssertThrowsError(try g.dispatch("_swift_getErrorValue"))
        XCTAssertThrowsError(try g.dispatch("_swift_willThrow"))
        XCTAssertThrowsError(try g.dispatch("_$s10Foundation22_convertErrorToNSErrorySo0E0Cs0C0_pF"))
        XCTAssertNil(g.attributes[ref])
        cpu.x[0] = meta
        cpu.x[1] = witness
        cpu.x[2] = 0
        cpu.x[3] = 1
        XCTAssertThrowsError(try g.dispatch("_swift_allocError"))
    }

    func testAllocationSizeDistinguishesObjectSlotBaseAndFreedStorage() throws {
        let g = try fixture(), cpu = g.cpu
        func size(_ p:Int) throws -> Int {
            cpu.x[0] = p
            try g.dispatch("_malloc_size")
            return cpu.x[0]
        }
        cpu.x[0] = 0
        cpu.x[1] = 40
        cpu.x[2] = 7
        try g.dispatch("_swift_allocObject")
        let object = cpu.x[0]
        XCTAssertEqual(try size(object),512)
        XCTAssertEqual(try size(object+8),0)
        let address = try cpu.reserve(33)
        XCTAssertEqual(try size(address),48)
        XCTAssertEqual(try size(0),0)
        XCTAssertEqual(try size(cpu.low),0)
        try cpu.release(address)
        XCTAssertEqual(try size(address),0)
        XCTAssertThrowsError(try cpu.release(object))
    }

    func testUnknownObjectWeakCopyAssignTakeAssignAndTakeStrong() throws {
        let g = try fixture(), cpu = g.cpu
        let src = try cpu.reserve(16), dest = try cpu.reserve(16)
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        try cpu.write(src,first,8)
        try cpu.write(dest,second,8)
        try cpu.write(src+8,0xaa,1)
        try cpu.write(dest+8,0xbb,1)
        func invoke(_ symbol:String) throws {
            cpu.x[0] = dest
            cpu.x[1] = src
            try g.dispatch(symbol)
            XCTAssertEqual(try cpu.read(src+8,1),0xaa)
            XCTAssertEqual(try cpu.read(dest+8,1),0xbb)
        }
        try invoke("_swift_unknownObjectWeakCopyAssign")
        XCTAssertEqual(try cpu.read(src,8),first)
        XCTAssertEqual(try cpu.read(dest,8),first)
        try cpu.write(src,second,8)
        try invoke("_swift_unknownObjectWeakTakeAssign")
        XCTAssertEqual(try cpu.read(src,8),0)
        XCTAssertEqual(try cpu.read(dest,8),second)
        try invoke("_swift_unknownObjectWeakTakeStrong")
        XCTAssertEqual(cpu.x[0],second)
        XCTAssertEqual(try cpu.read(dest,8),0)
        try invoke("_swift_unknownObjectWeakTakeStrong")
        XCTAssertEqual(cpu.x[0],0)
    }
}
