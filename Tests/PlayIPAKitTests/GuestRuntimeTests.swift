import XCTest
#if canImport(VideoToolbox)
import VideoToolbox
#endif
@testable import PlayIPAKit

final class GuestRuntimeTests: XCTestCase {
    func testPriorityOptionalUsesSeparateTagAndSingleByteWitnesses() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try g.dispatch("_$sScPMa")
        let metadata = g.cpu.x[0], table = try g.cpu.read(metadata-8,8)
        XCTAssertEqual(g.cpu.x[1],0)
        try g.dispatch("_$sScPMa")
        XCTAssertEqual(g.cpu.x[0],metadata)
        XCTAssertEqual(try g.cpu.read(table+64,8),1)
        XCTAssertEqual(try g.cpu.read(table+72,8),1)
        let area = try g.cpu.reserve(8)
        func witness(_ slot:Int,_ a:Int,_ b:Int,_ c:Int) throws -> Int {
            g.cpu.x[0] = a
            g.cpu.x[1] = b
            g.cpu.x[2] = c
            g.cpu.x[3] = metadata
            let symbol = try XCTUnwrap(g.image.imports[g.cpu.read(table+8*slot,8)])
            try g.dispatch(symbol)
            return g.cpu.x[0]
        }
        for raw in [0,9,17,21,25,255] {
            try g.cpu.write(area,0x12340100 | raw,4)
            _ = try witness(7,area,0,1)
            XCTAssertEqual(try witness(6,area,1,metadata),0)
            XCTAssertEqual(try g.cpu.read(area,4),0x12340000 | raw)
            try g.cpu.write(area+4,-1,4)
            _ = try witness(2,area+4,area,metadata)
            XCTAssertEqual(try g.cpu.read(area+4,4),0xffffff00 | raw)
            _ = try witness(7,area,1,1)
            XCTAssertEqual(try witness(6,area,1,metadata),1)
            XCTAssertEqual(try g.cpu.read(area,4),0x12340100)
        }
        XCTAssertThrowsError(try witness(7,area,2,1))
        XCTAssertThrowsError(try witness(6,area,2,metadata))
    }

    func testPropertyHelpersUseReceiverAllocationForLargeInstances() throws {
        let base = 4096
        var data = Data(count:32+256)
        func put(_ address:Int,_ value:Int) {
            for i in 0..<8 { data[32+address+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(32,base+64)
        put(64+8,640)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,256))
        g.classes[base] = "Wide"
        g.classIDs["Wide"] = base
        let receiver = try g.make("Wide"), next = try g.make("NSObject")
        let value = try g.modelText("value")
        try g.cpu.write(next,99,8)
        func set(_ address:Int,_ offset:Int,_ copy:Bool = false) throws {
            g.cpu.x[0] = address
            g.cpu.x[2] = value
            g.cpu.x[3] = offset
            try g.dispatch(copy ? "_objc_setProperty_atomic_copy" : "_objc_setProperty_nonatomic")
        }
        func get(_ offset:Int) throws -> Int {
            g.cpu.x[0] = receiver
            g.cpu.x[2] = offset
            try g.dispatch("_objc_getProperty")
            return g.cpu.x[0]
        }
        try set(receiver,632)
        XCTAssertEqual(try get(632),value)
        try set(receiver,520,true)
        XCTAssertEqual(try g.text(get(520)),"value")
        for offset in [-1,633,640,Int.max] {
            XCTAssertThrowsError(try set(receiver,offset))
            XCTAssertThrowsError(try set(receiver,offset,true))
            XCTAssertThrowsError(try get(offset))
        }
        XCTAssertThrowsError(try set(next,512))
        XCTAssertThrowsError(try set(receiver+8,0))
        XCTAssertEqual(try g.cpu.read(next,8),99)
    }

    private func guest() throws -> UIKitGuest {
        // Empty image with no load commands, used only for guest memory tests.
        try UIKitGuest(MachImage(Data(count:32)))
    }

    func testImageSizeSelectsBoundedSharedGuestStorage() throws {
        let small = try guest().cpu
        XCTAssertEqual(small.heapLimit,16<<20)
        XCTAssertEqual(small.objectLimit,8192)
        let large = try GuestCPU(MachImage(Data(count:32<<20)))
        XCTAssertEqual(large.heapLimit,64<<20)
        XCTAssertEqual(large.objectLimit,49152)
        XCTAssertThrowsError(try large.reserve(large.heapLimit+1))
    }

    func testMemberOfClassDoesNotAcceptTheSuperclassOrAnotherInstance() throws {
        let g = try guest(), view = try g.make("UILabel"), other = try g.make("UILabel")
        g.image.imports[4096] = "_OBJC_CLASS_$_UILabel"
        g.image.imports[4104] = "_OBJC_CLASS_$_UIView"
        for target in [0,4096,4104,other] {
            g.cpu.x[0] = view
            g.cpu.x[2] = target
            try g.dispatch("_objc_msgSend$isMemberOfClass:")
            XCTAssertEqual(g.cpu.x[0],target == 4096 ? 1 : 0)
        }
        g.cpu.x[0] = view
        g.cpu.x[2] = 4104
        try g.dispatch("_objc_msgSend$isKindOfClass:")
        XCTAssertEqual(g.cpu.x[0],1)
    }

    func testImportedClassUsesSwiftReferenceWitnessesInsteadOfAdjacentImport() throws {
        let g = try guest(), slot = 4104
        g.image.imports[slot-8] = "_OBJC_CLASS_$_UIAction"
        g.image.imports[slot] = "_OBJC_CLASS_$_UIFont"
        g.image.relocated[slot-8] = slot-8
        g.image.relocated[slot] = slot
        g.cpu.x[0] = slot
        try g.dispatch("_swift_getObjCClassMetadata")
        let metadata = g.cpu.x[0]
        XCTAssertNotEqual(metadata,slot)
        XCTAssertEqual(try g.cpu.read(metadata,8),0x305)
        XCTAssertEqual(try g.cpu.read(metadata+8,8),slot)
        let table = try g.cpu.read(metadata-8,8)
        let copy = try g.cpu.read(table,8)
        XCTAssertEqual(g.image.imports[copy],"PlayIPA.objectCopy")
        let font = try g.make("UIFont")
        XCTAssertEqual(try g.guestObjectType(font),metadata)
        let src = try g.cpu.reserve(8), dest = try g.cpu.reserve(16)
        try g.cpu.write(src,font,8)
        try g.cpu.write(dest+8,21,8)
        g.cpu.x[0] = dest
        g.cpu.x[1] = src
        g.cpu.x[2] = metadata
        try g.cpu.execute(copy,call:g.dispatch)
        XCTAssertEqual(try g.cpu.read(dest,8),font)
        XCTAssertEqual(try g.cpu.read(dest+8,8),21)
        g.cpu.x[0] = metadata
        try g.dispatch("_swift_getObjCClassFromMetadata")
        XCTAssertEqual(g.cpu.x[0],slot)
        XCTAssertEqual(try g.cpu.read(slot-8,8),slot-8)
    }

    func testImportedObjectAndClassShareMetadataWithinOneGuest() throws {
        let g = try guest()
        g.image.imports[8192] = "_OBJC_CLASS_$_NSArray"
        let metadata = try g.guestObjectType(g.make("NSArray"))
        for cls in [8192,8200] {
            g.image.imports[cls] = "_OBJC_CLASS_$_NSArray"
            g.cpu.x[0] = cls
            try g.dispatch("_swift_getObjCClassMetadata")
            XCTAssertEqual(g.cpu.x[0],metadata)
        }
        for cls in [0,metadata] {
            g.cpu.x[0] = cls
            try g.dispatch("_swift_getObjCClassMetadata")
            XCTAssertEqual(g.cpu.x[0],cls)
        }
        g.cpu.x[0] = 0
        try g.dispatch("_swift_getObjCClassFromMetadata")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testNilMessageClearsArm64ReturnRegisters() throws {
        let g = try guest()
        for symbol in ["_objc_msgSend","_objc_msgSend$size"] {
            g.cpu.x[0] = 0
            g.cpu.x[1] = try g.registerSelector("size")
            g.cpu.x[2] = 123
            for i in 0...4 {
                g.cpu.fp[i] = Int(0.3.bitPattern)
                g.cpu.fpHigh[i] = -1
            }
            try g.dispatch(symbol)
            XCTAssertEqual(Array(g.cpu.x.prefix(3)),[0,0,123])
            XCTAssertEqual(Array(g.cpu.fp.prefix(5)),[0,0,0,0,Int(0.3.bitPattern)])
            XCTAssertEqual(Array(g.cpu.fpHigh.prefix(5)),[0,0,0,0,-1])
        }
    }

    func testFoundationMutableCopyWithZoneKeepsIndependentArrayStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let item = try g.make("NSObject")
        for type in ["NSArray","NSMutableArray"] {
            let original = try g.make(type)
            g.collection.arrays[original] = [item]
            g.cpu.x[0] = original
            g.cpu.x[2] = 0
            try g.dispatch("_objc_msgSend$mutableCopyWithZone:")
            let copy = g.cpu.x[0]
            XCTAssertNotEqual(copy,original)
            XCTAssertEqual(g.type(copy),"NSMutableArray")
            XCTAssertEqual(g.collection.arrays[copy],[item])
            try g.dispatch("_objc_msgSend$removeAllObjects")
            XCTAssertEqual(g.collection.arrays[copy],[])
            XCTAssertEqual(g.collection.arrays[original],[item])
        }
    }

    func testSwiftObjectiveCProtocolCastChecksEveryRequirement() throws {
        var bytes = Data(count:128)
        let base = 4096
        for (offset,name) in [(32,"NSCopying"),(72,"MissingProtocol")] {
            withUnsafeBytes(of:(base+offset-16).littleEndian) { bytes.replaceSubrange((offset+8)..<(offset+16),with:$0) }
            bytes.replaceSubrange((offset+16)..<(offset+16+name.utf8.count),with:name.utf8)
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,96))
        let list = try g.cpu.reserve(16)
        try g.cpu.write(list,base,8)
        try g.cpu.write(list+8,base+40,8)
        let ref = try g.make("NSNull")
        g.cpu.x[0] = ref
        g.cpu.x[1] = 1
        g.cpu.x[2] = list
        try g.dispatch("_swift_dynamicCastObjCProtocolUnconditional")
        XCTAssertEqual(g.cpu.x[0],ref)
        g.cpu.x[1] = 2
        XCTAssertThrowsError(try g.dispatch("_swift_dynamicCastObjCProtocolUnconditional"))
        try g.dispatch("_swift_dynamicCastObjCProtocolConditional")
        XCTAssertEqual(g.cpu.x[0],0)
    }
    func testDateAdditionAndOrder() throws {
        let g = try guest(), initial = try g.make("NSDate")
        g.collection.dates[initial] = 120.5
        g.cpu.fp[0] = Int(truncatingIfNeeded:(-1.25).bitPattern)
        XCTAssertTrue(try g.foundation("dateByAddingTimeInterval:",initial,"NSDate",0))
        let earlier = g.cpu.x[0]
        XCTAssertEqual(g.collection.dates[initial],120.5)
        XCTAssertEqual(g.collection.dates[earlier],119.25)
        XCTAssertTrue(try g.foundation("earlierDate:",initial,"NSDate",earlier))
        XCTAssertEqual(g.cpu.x[0],earlier)
        XCTAssertTrue(try g.foundation("laterDate:",earlier,"NSDate",initial))
        XCTAssertEqual(g.cpu.x[0],initial)
        XCTAssertTrue(try g.foundation("compare:",earlier,"NSDate",initial))
        XCTAssertEqual(g.cpu.x[0],-1)
        g.cpu.fp[0] = Int(Double.infinity.bitPattern)
        XCTAssertThrowsError(try g.foundation("dateByAddingTimeInterval:",initial,"NSDate",0))
    }

    func testMissingKeyedArchive() throws {
        let g = try guest()
        let reader = try g.make("NSKeyedUnarchiver"), data = try g.make("NSData")
        g.collection.data[data] = Data()
        for ref in [0,data] {
            g.cpu.x[0] = reader
            XCTAssertTrue(try g.foundation("initForReadingWithData:",reader,"NSKeyedUnarchiver",ref))
            XCTAssertEqual(g.cpu.x[0],0)
        }
        g.collection.data[data] = Data([1])
        XCTAssertThrowsError(try g.foundation("initForReadingWithData:",reader,"NSKeyedUnarchiver",data))
    }

    func testAssociationCopyPolicies() throws {
        let g = try guest(), owner = try g.make("NSObject"), text = try g.make("NSMutableString")
        func change(_ policy:Int,_ ref:Int) throws {
            g.cpu.x[0] = owner; g.cpu.x[1] = 123; g.cpu.x[2] = ref; g.cpu.x[3] = policy
            try g.dispatch("_objc_setAssociatedObject")
        }
        func read() throws -> Int {
            g.cpu.x[0] = owner; g.cpu.x[1] = 123
            try g.dispatch("_objc_getAssociatedObject")
            return g.cpu.x[0]
        }
        for policy in [1,3,769,771] {
            g.stringValues[text] = "old"
            try change(policy,text)
            g.stringValues[text] = "new"
            XCTAssertEqual(try g.text(read()),policy & 2 == 0 ? "new" : "old")
            try change(policy,0)
            XCTAssertEqual(try read(),0)
        }
        XCTAssertThrowsError(try change(7,text))
    }

    func testComparatorSort() throws {
        var data = Data(count:32)
        // Load guest integer fields and return their signed difference.
        for var word:UInt32 in [0xf9400421,0xf9400442,0xcb020020,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,16))
        let block = try g.cpu.reserve(32)
        try g.cpu.write(block+16,4096,8)
        let array = try g.make("NSMutableArray")
        let items = try [2,1,2,0,1].map { value -> Int in
            let id = try g.make("Record")
            try g.cpu.write(id+8,value,8)
            return id
        }
        g.collection.arrays[array] = items
        let expected = [3,1,4,0,2].map { items[$0] }
        XCTAssertTrue(try g.foundation("sortedArrayUsingComparator:",array,"NSMutableArray",block))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],expected)
        XCTAssertEqual(g.collection.arrays[array],items)
        XCTAssertTrue(try g.foundation("sortUsingComparator:",array,"NSMutableArray",block))
        XCTAssertEqual(g.collection.arrays[array],expected)
        g.collection.arrays[array] = []
        XCTAssertTrue(try g.foundation("sortUsingComparator:",array,"NSMutableArray",block))
        XCTAssertEqual(g.collection.arrays[array],[])
    }

    func testGuestCStringEncoding() throws {
        let g = try guest(), value = try g.make("NSString")
        g.stringValues[value] = "ABC"
        XCTAssertTrue(try g.foundation("cStringUsingEncoding:",value,"NSString",1))
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0],4),0x434241)
        g.stringValues[value] = "朝"
        XCTAssertTrue(try g.foundation("cStringUsingEncoding:",value,"NSString",1))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("cStringUsingEncoding:",value,"NSString",4))
        XCTAssertEqual(try g.runtimeName(g.cpu.x[0]),"朝")
        XCTAssertTrue(try g.foundation("cStringUsingEncoding:",value,"NSString",0x94000100))
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0],4),0x671d)
    }

    func testFloatRegisterMoves() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0x1e204008,0x1e604009,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,12))
        g.cpu.fp[0] = -1
        g.cpu.fpHigh[8] = -1
        g.cpu.fpHigh[9] = -1
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.fp[8],0xffffffff)
        XCTAssertEqual(g.cpu.fp[9],-1)
        XCTAssertEqual(g.cpu.fpHigh[8],0)
        XCTAssertEqual(g.cpu.fpHigh[9],0)
    }

    func testFloatingConditionalCompare() throws {
        func run(_ op:UInt32,_ n:Double,_ m:Double,negative:Bool = false) throws -> Int {
            var data = Data(count:32)
            for var word:UInt32 in [op,0xd65f03c0] { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
            let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
            g.image.segments.append((4096,32,8))
            func bits(_ x:Double) -> Int {
                op & 0x400000 == 0 ? Int(Float(x).bitPattern) : Int(truncatingIfNeeded:x.bitPattern)
            }
            let reg = Int(op >> 5 & 31)
            cpu.fp[reg] = bits(n)
            cpu.fp[1] = bits(m)
            cpu.negative = negative
            cpu.zero = false
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[reg],bits(n))
            return (cpu.negative ? 8 : 0) | (cpu.zero ? 4 : 0) | (cpu.carry ? 2 : 0) | (cpu.overflow ? 1 : 0)
        }
        XCTAssertEqual(try run(0x1e614504,1,2),4) // FCCMP D8,D1,#4,MI
        XCTAssertEqual(try run(0x1e614504,1,2,negative:true),8)
        XCTAssertEqual(try run(0x1e614504,-0.0,0.0,negative:true),6)
        XCTAssertEqual(try run(0x1e21e41a,2,1),2) // FCCMPE S0,S1,#10,AL
        XCTAssertEqual(try run(0x1e21e41a,1,2),8)
        XCTAssertEqual(try run(0x1e21e41a,Double.nan,1),3)
        for flags in 0...15 {
            XCTAssertEqual(try run(0x1e210400 | UInt32(flags),0,0),flags)
        }
    }

    func testFloatingAbsoluteDifference() throws {
        func bits(_ v:Double) -> Int { Int(truncatingIfNeeded:v.bitPattern) }
        func pair(_ low:Float,_ high:Float) -> Int { Int(low.bitPattern) | (Int(high.bitPattern)<<32) }
        func machine(_ op:UInt32) throws -> UIKitGuest {
            var data = Data(count:32)
            for var word:UInt32 in [op,0xd65f03c0] { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
            let g = try UIKitGuest(MachImage(data))
            g.image.segments.append((4096,32,8))
            return g
        }
        // fabd d0,d0,d1
        let d = try machine(0x7ee1d400)
        d.cpu.fp[0] = bits(-4.5)
        d.cpu.fp[1] = bits(2)
        d.cpu.fpHigh[0] = -1
        try d.cpu.execute(4096,call:d.dispatch)
        XCTAssertEqual(d.cpu.fp[0],bits(6.5))
        XCTAssertEqual(d.cpu.fpHigh[0],0)
        // fabd s3,s2,s4
        let s = try machine(0x7ea4d443)
        s.cpu.fp[2] = pair(-0.0,1)
        s.cpu.fp[4] = pair(0.0,4)
        s.cpu.fpHigh[3] = -1
        try s.cpu.execute(4096,call:s.dispatch)
        XCTAssertEqual(s.cpu.fp[3],0)
        XCTAssertEqual(s.cpu.fpHigh[3],0)
        for op:UInt32 in [0x6ea2d420,0x2ea2d420,0x6ee2d420] {
            let v = try machine(op), doubles = op == 0x6ee2d420
            v.cpu.fp[1] = doubles ? bits(2.5) : pair(-2,5)
            v.cpu.fp[2] = doubles ? bits(3) : pair(3,2)
            v.cpu.fpHigh[1] = doubles ? bits(-2) : pair(2,-1)
            v.cpu.fpHigh[2] = doubles ? bits(-4) : pair(-2,-7)
            try v.cpu.execute(4096,call:v.dispatch)
            XCTAssertEqual(v.cpu.fp[0],doubles ? bits(0.5) : pair(5,3))
            XCTAssertEqual(v.cpu.fpHigh[0],doubles ? bits(2) : (op == 0x6ea2d420 ? pair(4,6) : 0))
        }
    }

    func testGuestArchInfo() throws {
        let g = try guest()
        let cpu = g.cpu
        try g.dispatch("_NXGetLocalArchInfo")
        let p = cpu.x[0]
        let name = try cpu.read(p,8)
        let description = try cpu.read(p+24,8)
        XCTAssertEqual(p % 8,0)
        XCTAssertEqual(try cpu.read(p+8,4),0x0100000c)
        XCTAssertEqual(try cpu.read(p+12,4),0)
        XCTAssertEqual(try cpu.read(p+16,4),1)
        for (address,value) in [(name,"arm64"),(description,"ARM64")] {
            for (i,byte) in value.utf8CString.enumerated() {
                XCTAssertEqual(try cpu.read(address+i,1),Int(byte))
            }
        }
        cpu.x[0] = name
        try g.dispatch("_NXGetArchInfoFromName")
        XCTAssertEqual(cpu.x[0],p)
        try g.dispatch("_NXFreeArchInfo")
        for subtype in [0,-1,0xffffffff] {
            cpu.x[0] = 0x0100000c
            cpu.x[1] = subtype
            try g.dispatch("_NXGetArchInfoFromCpuType")
            XCTAssertEqual(cpu.x[0],p)
        }
        cpu.x[0] = 0x01000007
        try g.dispatch("_NXGetArchInfoFromCpuType")
        XCTAssertEqual(cpu.x[0],0)
        try g.dispatch("_NXGetLocalArchInfo")
        XCTAssertEqual(cpu.x[0],p)
    }

    func testEmptyCollectionImportsAndScreen() throws {
        let g = try guest()
        for (i,name) in ["NSArray","NSSet","NSDictionary"].enumerated() {
            let slot = 4096 + i*8
            g.image.imports[slot] = "___" + name + "0__struct"
            g.cpu.x[0] = slot
            try g.dispatch("_objc_msgSend$copy")
            XCTAssertEqual(g.type(g.cpu.x[0]),name)
            try g.dispatch("_objc_msgSend$count")
            XCTAssertEqual(g.cpu.x[0],0)
        }
        let screen = try g.make("UIScreen")
        g.cpu.fp[0] = Int(Double(0.75).bitPattern)
        XCTAssertTrue(try g.foundation("setBrightness:",screen,"UIScreen",0))
        g.cpu.fp[0] = 0
        XCTAssertTrue(try g.foundation("brightness",screen,"UIScreen",0))
        XCTAssertEqual(g.cpu.fp[0],Int(Double(0.75).bitPattern))
    }

    func testSessionConfiguration() throws {
        let g = try guest()
        let type = "NSURLSessionConfiguration"
        XCTAssertTrue(try g.foundation("defaultSessionConfiguration",0,type,0))
        let config = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("setHTTPMaximumConnectionsPerHost:",config,type,2))
        g.cpu.fp[0] = Int(Double(21).bitPattern)
        XCTAssertTrue(try g.foundation("setTimeoutIntervalForRequest:",config,type,0))
        XCTAssertTrue(try g.foundation("copy",config,type,0))
        let clone = g.cpu.x[0]
        XCTAssertNotEqual(clone,config)
        XCTAssertTrue(try g.foundation("setHTTPMaximumConnectionsPerHost:",config,type,1))
        XCTAssertTrue(try g.foundation("HTTPMaximumConnectionsPerHost",clone,type,0))
        XCTAssertEqual(g.cpu.x[0],2)
        g.cpu.fp[0] = 0
        XCTAssertTrue(try g.foundation("timeoutIntervalForRequest",clone,type,0))
        XCTAssertEqual(g.cpu.fp[0],Int(Double(21).bitPattern))
        XCTAssertTrue(try g.foundation("ephemeralSessionConfiguration",0,type,0))
        let isolated = g.cpu.x[0]
        XCTAssertNotEqual(g.attributes[config]?["URLCache"],g.attributes[isolated]?["URLCache"])
    }

    private func guestRecordingCallback() throws -> (UIKitGuest,Int,Int) {
        var data = Data(count:32)
        // Store the callback's first argument in the result slot captured by the block.
        for var word:UInt32 in [0xf9401002,0xf9000041,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,12))
        let cpu = g.cpu
        g.argv = cpu.x[31]
        let block = try cpu.reserve(80), result = block+64
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,result,8)
        try cpu.write(block+48,40,8)
        return (g,block,result)
    }

    func testGuestPendingNotificationsAreIsolatedFromDelegateAndTaskRequests() throws {
        let (g,block,result) = try guestRecordingCallback()
        let kind = "UNUserNotificationCenter"
        XCTAssertTrue(try g.foundation("currentNotificationCenter",0,kind,0))
        let center = g.cpu.x[0]
        let owner = try g.make("NSObject")
        XCTAssertTrue(try g.foundation("setDelegate:",center,kind,owner))
        let first = try g.make("UNNotificationRequest"), second = try g.make("UNNotificationRequest")
        g.collection.pendingNotifications = ["first":first,"second":second]
        g.background.pending["first"] = .init(id:1,name:"first",kind:"BGAppRefreshTaskRequest")
        let ids = try g.make("NSArray"), name = try g.make("NSString")
        g.stringValues[name] = "first"
        g.collection.arrays[ids] = [name]
        XCTAssertTrue(try g.foundation("removePendingNotificationRequestsWithIdentifiers:",center,kind,ids))
        XCTAssertEqual(g.collection.pendingNotifications,["second":second])
        let query = "getPendingNotificationRequestsWithCompletionHandler:"
        XCTAssertTrue(try g.foundation(query,center,kind,block))
        XCTAssertEqual(try g.cpu.read(result,8),0)
        try g.drainBlocks()
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(result,8)],[second])
        let clear = "removeAllPendingNotificationRequests"
        XCTAssertThrowsError(try g.foundation(clear,owner,kind,0))
        XCTAssertEqual(g.collection.pendingNotifications.count,1)
        XCTAssertTrue(try g.foundation(clear,center,kind,0))
        XCTAssertTrue(try g.foundation(clear,center,kind,0))
        XCTAssertTrue(try g.foundation(query,center,kind,block))
        try g.drainBlocks()
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(result,8)],[])
        XCTAssertEqual(g.background.pending.count,1)
        XCTAssertTrue(try g.foundation("delegate",center,kind,0))
        XCTAssertEqual(g.cpu.x[0],owner)
    }

    func testDeliveredNotificationQueryReturnsAnIndependentSnapshot() throws {
        let (g,block,result) = try guestRecordingCallback()
        let kind = "UNUserNotificationCenter"
        XCTAssertTrue(try g.foundation("currentNotificationCenter",0,kind,0))
        let center = g.cpu.x[0]
        let first = try g.make("UNNotification"), second = try g.make("UNNotification")
        g.collection.deliveredNotifications = ["a":first,"b":second]
        let pending = try g.make("UNNotificationRequest")
        g.collection.pendingNotifications = ["a":pending]
        XCTAssertTrue(try g.foundation("getDeliveredNotificationsWithCompletionHandler:",center,kind,block))
        let ids = try g.make("NSArray"), name = try g.make("NSString")
        g.stringValues[name] = "a"
        g.collection.arrays[ids] = [name]
        XCTAssertTrue(try g.foundation("removeDeliveredNotificationsWithIdentifiers:",center,kind,ids))
        XCTAssertEqual(g.collection.deliveredNotifications,["b":second])
        XCTAssertTrue(try g.foundation("removeAllDeliveredNotifications",center,kind,0))
        XCTAssertEqual(try g.cpu.read(result,8),0)
        try g.drainBlocks()
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(result,8)],[first,second])
        XCTAssertTrue(g.collection.deliveredNotifications.isEmpty)
        XCTAssertEqual(g.collection.pendingNotifications,["a":pending])
    }

    func testCopyingWeakPointersPreservesHolesButDoesNotRetainObjects() throws {
        let g = try guest(), kind = "NSPointerArray", ref = try g.make("NSObject")
        g.ui.nativeCounts[ref] = 1
        XCTAssertTrue(try g.foundation("weakObjectsPointerArray",0,kind,0))
        let source = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("addPointer:",source,kind,0))
        XCTAssertTrue(try g.foundation("addPointer:",source,kind,ref))
        let generation = try g.cpu.read(source+128,8)
        for selector in ["copy","copyWithZone:"] {
            g.cpu.x[0] = source
            g.cpu.x[2] = 0
            try g.dispatch("_objc_msgSend$"+selector)
            let copy = g.cpu.x[0]
            XCTAssertNotEqual(copy,source)
            XCTAssertEqual(g.type(copy),kind)
            XCTAssertEqual(try g.cpu.read(source+128,8),generation)
            XCTAssertEqual(g.collection.weakPointerArrays[copy],[0,ref])
            XCTAssertTrue(try g.foundation("removePointerAtIndex:",copy,kind,0))
            XCTAssertEqual(g.collection.weakPointerArrays[source],[0,ref])
            XCTAssertTrue(try g.foundation("pointerAtIndex:",copy,kind,0))
            XCTAssertEqual(g.cpu.x[0],ref)
            XCTAssertEqual(g.ui.nativeCounts[ref],1)
            g.ui.updateNativeCount(ref,by:-1)
            XCTAssertTrue(try g.foundation("pointerAtIndex:",copy,kind,0))
            XCTAssertEqual(g.cpu.x[0],0)
            g.ui.nativeCounts[ref] = 1
        }
    }

    func testWeakPointerSlotsSurviveUntilCompaction() throws {
        let g = try guest(), cpu = g.cpu, kind = "NSPointerArray"
        XCTAssertTrue(try g.foundation("weakObjectsPointerArray",0,kind,0))
        let array = cpu.x[0], first = try g.make("NSObject"), second = try g.make("NSObject")
        func call(_ sel:String,_ arg:Int = 0,_ other:Int = 0) throws {
            cpu.x[3] = other
            XCTAssertTrue(try g.foundation(sel,array,kind,arg))
        }
        g.ui.nativeCounts[first] = 1
        try call("addPointer:",first)
        try call("addPointer:",second)
        try call("insertPointer:atIndex:",0,1)
        XCTAssertEqual(g.ui.nativeCounts[first],1)
        try call("pointerAtIndex:",0)
        XCTAssertEqual(cpu.x[0],first)
        g.ui.updateNativeCount(first,by:-1)
        try call("pointerAtIndex:",0)
        XCTAssertEqual(cpu.x[0],0)
        try call("pointerAtIndex:",2)
        XCTAssertEqual(cpu.x[0],second)
        try call("allObjects")
        XCTAssertEqual(g.collection.arrays[cpu.x[0]],[second])
        try call("count")
        XCTAssertEqual(cpu.x[0],3)
        try call("compact")
        XCTAssertEqual(g.collection.weakPointerArrays[array],[second])
        try call("setCount:",2)
        try call("replacePointerAtIndex:withPointer:",1,second)
        try call("removePointerAtIndex:",0)
        XCTAssertThrowsError(try g.foundation("pointerAtIndex:",array,kind,1))
        XCTAssertThrowsError(try g.foundation("setCount:",array,kind,4097))
        XCTAssertThrowsError(try g.foundation("addPointer:",array,kind,first))
        XCTAssertEqual(g.collection.weakPointerArrays[array],[second])
        g.objects[second] = nil
        try call("compact")
        XCTAssertEqual(g.collection.weakPointerArrays[array],[])
    }

    func testGuestRestrictedTracking() throws {
        let (g,block,result) = try guestRecordingCallback()
        let tracking = "ATTrackingManager", manager = "ASIdentifierManager"
        XCTAssertTrue(try g.foundation("trackingAuthorizationStatus",0,tracking,0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("requestTrackingAuthorizationWithCompletionHandler:",0,tracking,block))
        XCTAssertEqual(try g.cpu.read(result,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result,8),1)
        XCTAssertTrue(try g.foundation("sharedManager",0,manager,0))
        let shared = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("isAdvertisingTrackingEnabled",shared,manager,0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("advertisingIdentifier",shared,manager,0))
        let uuid = g.cpu.x[0]
        XCTAssertEqual(g.type(uuid),"NSUUID")
        XCTAssertTrue(try g.foundation("UUIDString",uuid,"NSUUID",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"00000000-0000-0000-0000-000000000000")
    }

    func testGuestPathUpdate() throws {
        let (g,block,result) = try guestRecordingCallback()
        let cpu = g.cpu
        for cancel in [true,false] {
            try g.dispatch("_nw_path_monitor_create")
            let monitor = cpu.x[0]
            try g.pathCall("_nw_path_monitor_set_queue",monitor,123)
            try g.pathCall("_nw_path_monitor_set_update_handler",monitor,block)
            try g.pathCall("_nw_path_monitor_start",monitor,0)
            XCTAssertThrowsError(try g.pathCall("_nw_path_monitor_start",monitor,0))
            XCTAssertEqual(try cpu.read(result,8),0)
            if cancel { try g.pathCall("_nw_path_monitor_cancel",monitor,0) }
            try g.drainBlocks()
            let path = try cpu.read(result,8)
            if cancel { XCTAssertEqual(path,0) }
            else {
                XCTAssertEqual(g.type(path),"OS_nw_path")
                cpu.x[0] = path
                try g.dispatch("_nw_path_get_status")
                XCTAssertEqual(cpu.x[0],2)
            }
        }
    }

    func testFloatingPointRoundingModes() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0x9e250008,0x1e640023,0x1e600024,0x1e700025,0x1e680026,0x1e390007,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,28))
        let cpu = g.cpu
        cpu.fp[0] = Int(Float(2.5).bitPattern)
        cpu.fp[1] = Int(truncatingIfNeeded:Double(-2.5).bitPattern)
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(Array(cpu.x[3...8]),[0xfffffffd,0xfffffffe,0xfffffffd,0xfffffffe,2,3])
        cpu.fp[0] = Int(Float.infinity.bitPattern)
        cpu.fp[1] = Int(Double.nan.bitPattern)
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(Array(cpu.x[3...8]),[0,0,0,0,0xffffffff,-1])
    }

    func testMutableIndexSetMutationsAndCopies() throws {
        let g = try guest(), set = try g.make("NSMutableIndexSet")
        func send(_ name:String,_ value:Int = 0,_ count:Int = 0) throws {
            g.cpu.x[3] = count
            let handled = try g.foundation(name,set,"NSMutableIndexSet",value)
            XCTAssertTrue(handled)
        }
        try send("addIndex:",1)
        try send("addIndex:",1)
        try send("addIndexesInRange:",3,3)
        try send("count")
        XCTAssertEqual(g.cpu.x[0],4)
        try send("copy")
        let copy = g.cpu.x[0]
        try send("removeIndex:",1)
        try send("removeIndexesInRange:",3,2)
        try send("firstIndex")
        XCTAssertEqual(g.cpu.x[0],5)
        XCTAssertEqual(g.collection.indexSets[copy]?.count,4)
        try send("removeAllIndexes")
        try send("lastIndex")
        XCTAssertEqual(g.cpu.x[0],NSNotFound)
        try send("addIndexes:",copy)
        try send("removeIndexes:",set)
        XCTAssertEqual(g.collection.indexSets[set]?.count,0)
        XCTAssertThrowsError(try send("addIndex:",NSNotFound))
        XCTAssertThrowsError(try send("addIndexesInRange:",Int.max-1,3))
    }

    func testBadgeChangesOnlyTheGuestApplication() throws {
        let g = try guest(), application = try g.make("UIApplication")
        func badge() throws -> Int {
            g.cpu.x[0] = application
            try g.dispatch("_objc_msgSend$applicationIconBadgeNumber")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try badge(),0)
        for number in [13,0,42,-1] {
            g.cpu.x[0] = application
            g.cpu.x[2] = number
            try g.dispatch("_objc_msgSend$setApplicationIconBadgeNumber:")
            XCTAssertEqual(try badge(),max(0,number))
        }
    }

    func testEmptyWrapperCanAttachChildLaterWithoutAPlaceholder() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let root = try g.make("UIView"), content = try g.make("UIView")
        g.cpu.x[0] = root
        g.cpu.x[2] = 0
        try g.dispatch("_objc_msgSend$addSubview:")
        XCTAssertTrue((g.children[root] ?? []).isEmpty)
        g.cpu.x[0] = root
        g.cpu.x[2] = content
        try g.dispatch("_objc_msgSend$addSubview:")
        XCTAssertEqual(g.children[root],[content])
        XCTAssertEqual(g.attributes[content]?["superview"],root)
        XCTAssertThrowsError(try g.attachView(root,to:content))
    }

    func testStringIntegerValuesUseSignedPrefixesAndRegisterWidths() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for (text,selector,value) in [("  -42.1","intValue",0xffffffd6),("  -42.1","integerValue",-42),
                                      ("+4294967297px","longLongValue",4294967297),("x123","intValue",0)] {
            g.cpu.x[0] = try g.modelText(text)
            try g.dispatch("_objc_msgSend$"+selector)
            XCTAssertEqual(g.cpu.x[0],value)
        }
    }

    func testGuestAccessibilityNotificationDoesNotTriggerHostWork() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try g.dispatch("_UIAccessibilityIsVoiceOverRunning")
        XCTAssertEqual(g.cpu.x[0],0)
        g.cpu.x[0] = 1008
        g.cpu.x[1] = try g.modelText("Guest announcement")
        try g.dispatch("_UIAccessibilityPostNotification")
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertNil(g.cpu.continuation)
    }

    func testPowUsesFloatingPointArgumentsAndClearsUpperLane() throws {
        let g = try guest()
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double(9).bitPattern)
        g.cpu.fp[1] = Int(truncatingIfNeeded:Double(0.5).bitPattern)
        g.cpu.fpHigh[0] = -1
        try g.dispatch("_pow")
        XCTAssertEqual(g.cpu.fp[0],Int(truncatingIfNeeded:Double(3).bitPattern))
        XCTAssertEqual(g.cpu.fpHigh[0],0)
        g.cpu.fp[0] = Int(Float(-2).bitPattern)
        g.cpu.fp[1] = Int(Float(3).bitPattern)
        g.cpu.fpHigh[0] = -1
        try g.dispatch("_powf")
        XCTAssertEqual(g.cpu.fp[0],Int(Float(-8).bitPattern))
        XCTAssertEqual(g.cpu.fpHigh[0],0)
    }

    func testModfWritesIntegralPartAndReturnsSignedFraction() throws {
        let g = try guest(), out = try g.cpu.reserve(16)
        for (value,whole,fraction) in [(123.75,123.0,0.75),(-3.25,-3.0,-0.25),(-4.0,-4.0,-0.0),
                                      (-0.0,-0.0,-0.0),(-Double.infinity,-Double.infinity,-0.0)] {
            g.cpu.x[0] = out
            g.cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
            try g.dispatch("_modf")
            XCTAssertEqual(try g.cpu.read(out,8),Int(truncatingIfNeeded:whole.bitPattern))
            XCTAssertEqual(g.cpu.fp[0],Int(truncatingIfNeeded:fraction.bitPattern))
        }
        try g.cpu.write(out+4,77,4)
        g.cpu.x[0] = out
        g.cpu.fp[0] = Int(Float(-7.5).bitPattern)
        try g.dispatch("_modff")
        XCTAssertEqual(try g.cpu.read(out,4),Int(Float(-7).bitPattern))
        XCTAssertEqual(try g.cpu.read(out+4,4),77)
        XCTAssertEqual(g.cpu.fp[0],Int(Float(-0.5).bitPattern))
        g.cpu.x[0] = out
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        try g.dispatch("_modf")
        XCTAssertTrue(Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0])).isNaN)
        XCTAssertTrue(Double(bitPattern:UInt64(truncatingIfNeeded:try g.cpu.read(out,8))).isNaN)
    }

    func testNegatedProductUsesCorrectPrecisionAndClearsHighLanes() throws {
        var data = Data(count:32)
        // fnmul d5,d5,d7; fnmul s0,s1,s2; ret
        for var word:UInt32 in [0x1e6788a5,0x1e228820,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,12))
        cpu.fp[5] = Int(2.5.bitPattern)
        cpu.fp[7] = Int(4.0.bitPattern)
        cpu.fp[1] = Int(Float(1.5).bitPattern)
        cpu.fp[2] = Int(Float(-2).bitPattern)
        cpu.fpHigh[0] = -1
        cpu.fpHigh[5] = -1
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[0],Int(Float(3).bitPattern))
        XCTAssertEqual(cpu.fp[5],Int(truncatingIfNeeded:(-10.0).bitPattern))
        XCTAssertEqual(cpu.fpHigh[0],0)
        XCTAssertEqual(cpu.fpHigh[5],0)
        cpu.fp[5] = 0
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[5],Int.min)
    }

    func testAdvSIMDVectorRoundingForLayout() throws {
        var data = Data(count:32)
        // frintm v0.2s, v0.2s; frintm v1.4s, v2.4s; frintp v3.2d, v4.2d
        // frintn v5.2s, v2.2s; frintz v6.2s, v2.2s; ret
        for var word:UInt32 in [0x0e219800,0x4e219841,0x4ee18883,0x0e218845,0x0ea19846,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,24))
        func pair(_ a:Float,_ b:Float) -> Int { Int(a.bitPattern) | (Int(b.bitPattern)<<32) }
        cpu.fp[0] = pair(3.99,-0.01)
        cpu.fpHigh[0] = -1
        cpu.fp[2] = pair(2.5,-3.5)
        cpu.fpHigh[2] = pair(0.5,-7.2)
        cpu.fp[4] = Int(1.3.bitPattern)
        cpu.fpHigh[4] = Int(truncatingIfNeeded:(-6.3).bitPattern)
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[0],pair(3,-1))
        XCTAssertEqual(cpu.fpHigh[0],0)
        XCTAssertEqual(cpu.fp[1],pair(2,-4))
        XCTAssertEqual(cpu.fpHigh[1],pair(0,-8))
        XCTAssertEqual(cpu.fp[3],Int(2.0.bitPattern))
        XCTAssertEqual(cpu.fpHigh[3],Int(truncatingIfNeeded:(-6.0).bitPattern))
        XCTAssertEqual(cpu.fp[5],pair(2,-4))
        XCTAssertEqual(cpu.fp[6],pair(2,-3))
    }

    func testAdvSIMDScalarIntegerToFloat() throws {
        var data = Data(count:32)
        // ucvtf d0,d11; scvtf d1,d11; ucvtf s2,s12; scvtf s3,s12; ret
        for var word:UInt32 in [0x7e61d960,0x5e61d961,0x7e21d982,0x5e21d983,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,20))
        func check(_ d:Int,_ s:Int,_ unsignedD:Double,_ signedD:Double,
                   _ unsignedS:Float,_ signedS:Float) throws {
            cpu.fp[11] = d
            cpu.fp[12] = s | (0x12345678 << 32)
            cpu.fpHigh[11] = -7
            cpu.fpHigh[12] = -8
            cpu.x[11] = 77
            cpu.x[12] = 88
            for i in 0..<4 {
                cpu.fp[i] = -1
                cpu.fpHigh[i] = -1
                cpu.x[i] = i+10
            }
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[0],Int(truncatingIfNeeded:unsignedD.bitPattern))
            XCTAssertEqual(cpu.fp[1],Int(truncatingIfNeeded:signedD.bitPattern))
            XCTAssertEqual(cpu.fp[2],Int(unsignedS.bitPattern))
            XCTAssertEqual(cpu.fp[3],Int(signedS.bitPattern))
            XCTAssertEqual(Array(cpu.fpHigh.prefix(4)),[0,0,0,0])
            XCTAssertEqual(Array(cpu.x.prefix(4)),[10,11,12,13])
            XCTAssertEqual(cpu.fp[11],d)
            XCTAssertEqual(cpu.fp[12],s | (0x12345678 << 32))
            XCTAssertEqual(Array(cpu.fpHigh[11...12]),[-7,-8])
        }
        try check(Int.min,0x80000000,0x1p63,-0x1p63,0x1p31,-0x1p31)
        try check(-1,0xffffffff,0x1p64,-1,0x1p32,-1)
        try check(0,0,0,0,0,0)
        // Halfway between representable values, round to the even significand.
        try check((1 << 53)+3,(1 << 24)+3,0x1p53+4,0x1p53+4,0x1p24+4,0x1p24+4)
    }

    func testAdvSIMDScalarFCVTZ() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0x5ee1b920,0x7ee1b921,0x5ea1b942,0x7ea1b943,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,20))
        func run(_ d:Double,_ s:Float) throws -> [Int] {
            cpu.fp[9] = Int(truncatingIfNeeded:d.bitPattern)
            cpu.fp[10] = Int(s.bitPattern) | (-1 << 32)
            cpu.x[0] = 123
            for i in 0..<4 { cpu.fpHigh[i] = -1 }
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.x[0],123)
            XCTAssertEqual(Array(cpu.fpHigh.prefix(4)),[0,0,0,0])
            return Array(cpu.fp.prefix(4))
        }
        XCTAssertEqual(try run(-42.95,-2.75),[-42,0,0xfffffffe,0])
        XCTAssertEqual(try run(3.5,99.9),[3,3,99,99])
        XCTAssertEqual(try run(.nan,.nan),[0,0,0,0])
        XCTAssertEqual(try run(.infinity,.infinity),[Int.max,-1,0x7fffffff,0xffffffff])
    }

    func testDigestBytes() throws {
        let g = try guest()
        let cpu = g.cpu
        let input = try cpu.reserve(3), output = try cpu.reserve(32)
        for (i,b) in "abc".utf8.enumerated() { try cpu.write(input+i,Int(b),1) }
        cpu.x[0] = input
        cpu.x[1] = 3
        cpu.x[2] = output
        try g.dispatch("_CC_SHA256")
        XCTAssertEqual(cpu.x[0],output)
        let hex = try (0..<32).map { String(format:"%02x",try cpu.read(output+$0,1)) }.joined()
        XCTAssertEqual(hex,"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertThrowsError(try g.guestDigest(.sha256,input:input,count:3,output:0))
        try cpu.write(output+16,0x42,1)
        cpu.x[0] = input
        cpu.x[1] = 3
        cpu.x[2] = output
        try g.dispatch("_CC_MD5")
        XCTAssertEqual(cpu.x[0],output)
        let md5 = try (0..<16).map { String(format:"%02x",try cpu.read(output+$0,1)) }.joined()
        XCTAssertEqual(md5,"900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try cpu.read(output+16,1),0x42)
        XCTAssertThrowsError(try g.guestDigest(.md5,input:input,count:3,output:0))
    }

    func testApplicationBackgroundTaskLifetime() throws {
        let g = try guest()
        let app = try g.make("UIApplication")
        let block = try g.cpu.reserve(64)
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+24,block+32,8)
        try g.cpu.write(block+40,32,8)
        g.cpu.x[3] = block
        XCTAssertTrue(try g.foundation("beginBackgroundTaskWithName:expirationHandler:",app,"UIApplication",0))
        let named = g.cpu.x[0]
        let copied = g.background.assertions[named] ?? 0
        XCTAssertTrue(copied != 0 && copied != block && named > 0)
        XCTAssertTrue(try g.foundation("beginBackgroundTaskWithExpirationHandler:",app,"UIApplication",0))
        let other = g.cpu.x[0]
        XCTAssertTrue(other != named && other > 0)
        XCTAssertEqual(g.background.assertions[other],0)
        XCTAssertTrue(try g.foundation("endBackgroundTask:",app,"UIApplication",named))
        XCTAssertThrowsError(try g.foundation("endBackgroundTask:",app,"UIApplication",named))
        XCTAssertTrue(try g.foundation("endBackgroundTask:",app,"UIApplication",other))
        XCTAssertTrue(g.background.assertions.isEmpty)
        XCTAssertTrue(g.background.pending.isEmpty)
    }

    func testTimerTargetSelector() throws {
        var data = Data(count:32)
        for var op:UInt32 in [0xf9000402,0xd65f03c0] { withUnsafeBytes(of:&op) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.argv = cpu.x[31]
        g.image.segments.append((4096,32,8))
        let owner = try g.make("Example"), arg = try g.make("NSObject")
        g.classes[8192] = "Example"
        g.classIDs["Example"] = 8192
        g.addedMethods["Example"] = ["tick:":4096]
        let selector = try g.registerSelector("tick:")
        cpu.x[2] = owner
        cpu.x[3] = selector
        cpu.x[4] = arg
        cpu.x[5] = 0
        cpu.fp[0] = Int(3.0.bitPattern)
        XCTAssertTrue(try g.timerCall("scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:",0,"NSTimer",owner))
        let timer = cpu.x[0]
        XCTAssertTrue(try g.timerCall("userInfo",timer,"NSTimer",0))
        XCTAssertEqual(cpu.x[0],arg)
        let deadline = g.timers[timer]!.deadline
        try g.runTimers(now:deadline-1)
        XCTAssertEqual(try cpu.read(owner+8,8),0)
        try g.runTimers(now:deadline)
        XCTAssertEqual(try cpu.read(owner+8,8),timer)
        XCTAssertTrue(g.timers[timer] == nil)
        try cpu.write(owner+8,0,8)
        XCTAssertTrue(try g.timerCall("fire",timer,"NSTimer",0))
        XCTAssertEqual(try cpu.read(owner+8,8),0)
    }

    func testGuestTimerAndDelayedWork() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0xf9401002,0xf9000041,0xd65f03c0,0xf9401002,0xf9000040,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,24))
        let cpu = g.cpu
        g.argv = cpu.x[31]
        let block = try cpu.reserve(80), result = block+64
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,result,8)
        try cpu.write(block+48,40,8)
        let date = try g.make("NSDate")
        g.collection.dates[date] = 100
        let timer = try g.make("NSTimer")
        cpu.fp[0] = Int(Double(5).bitPattern)
        cpu.x[3] = 1
        cpu.x[4] = block
        XCTAssertTrue(try g.foundation("initWithFireDate:interval:repeats:block:",timer,"NSTimer",date))
        XCTAssertTrue(try g.foundation("currentRunLoop",0,"NSRunLoop",0))
        XCTAssertTrue(try g.foundation("addTimer:forMode:",cpu.x[0],"NSRunLoop",timer))
        try g.runTimers(now:99)
        XCTAssertEqual(try cpu.read(result,8),0)
        try g.runTimers(now:118)
        XCTAssertEqual(try cpu.read(result,8),timer)
        XCTAssertEqual(g.timers[timer]?.deadline,120)
        XCTAssertTrue(try g.foundation("invalidate",timer,"NSTimer",0))
        XCTAssertTrue(!g.hasTimedWork)
        try cpu.write(block+16,4108,8)
        cpu.x[0] = 92
        cpu.x[1] = 8
        try g.dispatch("_dispatch_time")
        XCTAssertEqual(cpu.x[0],100)
        cpu.x[1] = 3000
        cpu.x[2] = block
        g.queues[3000] = "test"
        try g.dispatch("_dispatch_after")
        try g.dueWork(now:99)
        XCTAssertTrue(g.hasTimedWork)
        try g.dueWork(now:100)
        XCTAssertTrue(!g.hasTimedWork)
        try g.drainBlocks()
        let copy = try cpu.read(result,8)
        XCTAssertNotEqual(copy,block)
        XCTAssertEqual(try cpu.read(copy+16,8),4108)
        g.image.imports[9000] = "__dispatch_source_type_timer"
        cpu.x[0] = 9000
        cpu.x[3] = 3000
        try g.dispatch("_dispatch_source_create")
        let source = cpu.x[0]
        cpu.x[1] = block
        try g.dispatch("_dispatch_source_set_event_handler")
        cpu.x[1] = 100
        cpu.x[2] = 5
        try g.dispatch("_dispatch_source_set_timer")
        XCTAssertTrue(!g.hasTimedWork)
        try g.dispatch("_dispatch_resume")
        try g.dueWork(now:118)
        XCTAssertEqual(g.attributes[source]?["data"],4)
        XCTAssertEqual(g.attributes[source]?["deadline"],120)
        try g.dispatch("_dispatch_suspend")
        try g.drainBlocks()
        XCTAssertNotEqual(try cpu.read(result,8),copy)
        cpu.x[0] = source
        try g.dispatch("_dispatch_source_cancel")
        XCTAssertTrue(!g.hasTimedWork)
        XCTAssertEqual(g.attributes[source]?["cancelled"],1)
    }

    func testInheritedFieldOffsets() throws {
        var bytes = Data(count:32+384)
        func put(_ offset:Int,_ n:Int,_ width:Int = 8) {
            for i in 0..<width { bytes[32+offset+i] = UInt8(truncatingIfNeeded:n >> (8*i)) }
        }
        put(32,4096+128)
        put(64+8,4096)
        put(64+32,4096+208)
        put(128+4,8,4)
        put(128+8,37,4)
        put(208+4,8,4)
        put(208+8,16,4)
        put(208+48,4096+288)
        put(288,32,4)
        put(292,1,4)
        put(296,4096+336)
        put(296+24,3,4)
        put(296+28,8,4)
        put(336,8,4)
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,384))
        g.image.sections["__objc_ivar"] = (4096+336,4)
        g.classes = [4096:"Parent",4160:"Child"]
        g.classIDs["Child"] = 4160
        let child = try g.make("Child")
        let offset = try g.cpu.read(4096+336,4)
        XCTAssertEqual(offset,40)
        XCTAssertEqual(try g.instanceSize(4160),48)
        XCTAssertEqual(try g.cpu.read(4096+336,4),40)
        XCTAssertEqual(try g.image.load(4096+336,4),8)
        try g.cpu.write(child+8,123,8)
        try g.cpu.write(child+offset,456,8)
        XCTAssertEqual(try g.cpu.read(child+8,8),123)
        XCTAssertEqual(try g.cpu.read(child+40,8),456)
    }

    func testNumberLiteralSet() throws {
        let g = try guest()
        g.image.sections["__objc_arrayobj"] = (4096,24)
        g.image.sections["__objc_intobj"] = (4608,24)
        g.image.imports[4608] = "_OBJC_CLASS_$_NSNumber"
        g.image.relocated = [4104:1,4112:4400,4400:4608,4624:14]
        XCTAssertEqual(g.type(4096),"NSConstantArray")
        XCTAssertTrue(try g.foundation("setWithArray:",0,"NSSet",4096))
        let set = g.cpu.x[0]
        let n = try g.make("NSNumber")
        g.collection.numbers[n] = 14
        XCTAssertTrue(try g.foundation("containsObject:",set,"NSSet",n))
        XCTAssertEqual(g.cpu.x[0],1)
    }

    func testGuestReallocfPreservesBytesOrReleasesOnFailure() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu
        func resize(_ id:Int,_ size:Int) throws -> Int {
            cpu.x[0] = id
            cpu.x[1] = size
            try g.dispatch("_reallocf")
            return cpu.x[0]
        }
        let bytes = try resize(0,8)
        try cpu.write(bytes,777,8)
        let grown = try resize(bytes,20)
        XCTAssertEqual(try cpu.read(grown,8),777)
        XCTAssertEqual(cpu.allocationSize(bytes),0)
        XCTAssertEqual(try resize(grown,Int.max),0)
        XCTAssertEqual(cpu.allocationSize(grown),0)
        try g.dispatch("___error")
        XCTAssertEqual(try cpu.read(cpu.x[0],4),12)
        XCTAssertThrowsError(try resize(bytes,4))
    }

    func testImageDataProtectionAndRegionBoundaries() throws {
        let page = 16384, base = 0x10000
        var data = Data(count:page*5)
        func put(_ p:Int,_ value:Int) {
            for i in 0..<4 { data[p+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(16,1)
        put(32,0x19)
        put(36,152)
        for (p,s) in [(40,"__DATA"),(104,"__data"),(120,"__DATA")] {
            for (i,b) in s.utf8.enumerated() { data[p+i] = b }
        }
        put(56,base)
        put(64,data.count)
        put(80,data.count)
        put(88,3)
        put(92,3)
        put(96,1)
        put(136,base+page)
        put(144,page*4)
        put(152,page)
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let p = base+2*page
        let out = try cpu.reserve(96)
        func protect(_ address:Int,_ length:Int,_ flags:Int) throws -> Int {
            cpu.x[0] = address
            cpu.x[1] = length
            cpu.x[2] = flags
            try g.dispatch("_mprotect")
            return cpu.x[0]
        }
        func region(_ address:Int) throws -> [Int] {
            try cpu.write(out,address,8)
            try cpu.write(out+64,9,4)
            cpu.x.replaceSubrange(0...6,with:[g.guestTask.name,out,out+8,9,out+16,out+64,out+68])
            try g.dispatch("_vm_region_64")
            XCTAssertEqual(cpu.x[0],0)
            return try [cpu.read(out,8),cpu.read(out+8,8),cpu.read(out+16,4),cpu.read(out+20,4),cpu.read(out+36,8)]
        }
        try cpu.write(p,123,4)
        XCTAssertEqual(try protect(p,page+1,1),0)
        XCTAssertEqual(try cpu.read(p,4),123)
        XCTAssertThrowsError(try cpu.write(p-2,42,4))
        XCTAssertThrowsError(try cpu.write(p+2*page-1,42,1))
        XCTAssertThrowsError(try cpu.prepareGlobalWrite(p-1,size:2))
        XCTAssertEqual(try cpu.read(p,4),123)
        XCTAssertEqual(try region(base),[base,2*page,3,3,0])
        XCTAssertEqual(try region(p+page),[p,2*page,1,3,2*page])
        XCTAssertEqual(try region(p+2*page),[p+2*page,page,3,3,4*page])
        XCTAssertEqual(try protect(p+1,page,3),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),22)
        XCTAssertEqual(try protect(p,page,7),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),13)
        XCTAssertEqual(try protect(base,page,1),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),12)
        XCTAssertEqual(try protect(p,Int.max,3),-1)
        XCTAssertThrowsError(try cpu.write(p,0,1))
        XCTAssertEqual(try protect(p,2*page,3),0)
        try cpu.write(p,77,4)
        XCTAssertEqual(try cpu.read(p,4),77)
        XCTAssertEqual(try region(p),[base,5*page,3,3,0])
    }

    func testGuestRegionsStayInsideMappedGuestStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cpu = g.cpu
        g.image.segments = [(8192,0,32),(4096,16,16)]
        let out = try cpu.reserve(96)
        func query(_ address:Int,_ capacity:Int = 9,_ task:Int? = nil) throws -> Int {
            try cpu.write(out,address,8)
            try cpu.write(out+64,capacity,4)
            try cpu.write(out+68,42,4)
            try cpu.write(out+52,42,4)
            cpu.x[0] = task ?? g.guestTask.name
            cpu.x[1] = out
            cpu.x[2] = out+8
            cpu.x[3] = 9
            cpu.x[4] = out+16
            cpu.x[5] = out+64
            cpu.x[6] = out+68
            try g.dispatch("_vm_region_64")
            return cpu.x[0]
        }
        XCTAssertEqual(try query(0),0)
        XCTAssertEqual(try cpu.read(out,8),4096)
        XCTAssertEqual(try cpu.read(out+8,8),16)
        XCTAssertEqual(try cpu.read(out+16,4),1)
        XCTAssertEqual(try cpu.read(out+36,8),16)
        XCTAssertEqual(try cpu.read(out+52,4),42)
        XCTAssertEqual(try cpu.read(out+68,4),0)
        XCTAssertEqual(try query(4112),0)
        XCTAssertEqual(try cpu.read(out,8),8192)
        XCTAssertEqual(try query(out+1),0)
        XCTAssertEqual(try cpu.read(out,8),cpu.heapBase)
        XCTAssertEqual(try cpu.read(out+16,4),3)
        XCTAssertEqual(try query(cpu.low),0)
        XCTAssertEqual(try cpu.read(out+8,8),cpu.stack.count)
        XCTAssertEqual(try query(cpu.low+cpu.stack.count),1)
        XCTAssertEqual(try query(-1),1)
        XCTAssertEqual(try query(0,8),4)
        XCTAssertEqual(try query(0,9,9999),4)
        XCTAssertEqual(try cpu.read(out+68,4),42)
    }

    func testGuestTaskDataAliases() throws {
        let g = try guest()
        g.image.imports = [4096:"_mach_task_self_",4104:"_mach_task_self_",4112:"_mach_task_self_"]
        g.image.relocated = [4096:4096,4104:4104] // 4112 is a stub.
        try g.installGuestTask()
        let slot = try g.cpu.read(4096,8)
        let task = try g.cpu.read(slot,4)
        XCTAssertNotEqual(task,0)
        XCTAssertEqual(try g.cpu.read(4104,8),slot)
        XCTAssertTrue(g.image.relocated[4112] == nil)
        let size = g.cpu.heap.count
        try g.installGuestTask()
        XCTAssertEqual(g.cpu.heap.count,size)
        XCTAssertEqual(try g.cpu.read(4096,8),slot)
        XCTAssertEqual(try g.cpu.read(4104,8),slot)
        try g.dispatch("_mach_task_self")
        XCTAssertEqual(g.cpu.x[0],task)
    }

    func testGuestTaskExceptionPorts() throws {
        let g = try guest()
        try g.installGuestTask()
        try g.dispatch("_mach_task_self")
        let cpu = g.cpu, task = g.cpu.x[0]
        let base = try cpu.reserve(5*12), canary = 0x5a5aa5a5
        // Each output word has a guard on either side. Only scalar arguments are 32-bit.
        let slots = (0..<5).map { base + 12*$0 + 4 }
        func prepare(_ name:Int,_ mask:Int,_ capacity:Int) throws {
            cpu.x[0] = name | (1 << 40)
            cpu.x[1] = mask | (1 << 48)
            for (index,slot) in slots.enumerated() {
                cpu.x[index+2] = slot
                for offset in [-4,0,4] { try cpu.write(slot+offset,canary,4) }
            }
            try cpu.write(slots[1],capacity,4)
        }
        func check(_ status:Int,_ expected:[Int]) throws {
            try g.dispatch("_task_get_exception_ports")
            XCTAssertEqual(cpu.x[0],status)
            for (slot,value) in zip(slots,expected) {
                XCTAssertEqual(try cpu.read(slot-4,4),canary)
                XCTAssertEqual(try cpu.read(slot,4),value)
                XCTAssertEqual(try cpu.read(slot+4,4),canary)
            }
        }
        for mask in [0x42,0x3ffe] {
            try prepare(task,mask,4)
            try check(0,[mask,1,0,0,0])
        }
        for (mask,capacity) in [(0,4),(0x42,0)] {
            try prepare(task,mask,capacity)
            try check(0,[canary,0,canary,canary,canary])
        }
        for (name,mask) in [(task ^ 1,0x42),(task,0x43),(task,0x4000)] {
            try prepare(name,mask,4)
            try check(4,[canary,4,canary,canary,canary])
        }
        for register in 2...6 {
            try prepare(task,0x42,1)
            cpu.x[register] = 1
            XCTAssertThrowsError(try g.dispatch("_task_get_exception_ports"))
        }
    }

    func testGuestExceptionGroupsAndTruncation() throws {
        let g = try guest(), cpu = g.cpu
        g.guestTask.actions[3] = GuestTask.Action(port:0x302,behavior:1,flavor:6)
        g.guestTask.actions[6] = g.guestTask.actions[3]
        let table = try cpu.reserve(80)
        func query(_ capacity:Int) throws {
            cpu.x[0] = g.guestTask.name
            cpu.x[1] = 0x5a  // bits 1, 3, 4 and 6
            for i in 0..<5 { cpu.x[i+2] = table+i*16 }
            try cpu.write(table+16,capacity,4)
            try cpu.write(table+4,0x12345678,4)
            try g.dispatch("_task_get_exception_ports")
            XCTAssertEqual(cpu.x[0],0)
            XCTAssertEqual(try cpu.read(table,4),0x12)
            XCTAssertEqual(try cpu.read(table+16,4),capacity)
        }
        try query(1)
        XCTAssertEqual(try cpu.read(table+4,4),0x12345678)
        try query(2)
        XCTAssertEqual(try cpu.read(table+4,4),0x48)
        XCTAssertEqual(try cpu.read(table+36,4),0x302)
        XCTAssertEqual(try cpu.read(table+52,4),1)
        XCTAssertEqual(try cpu.read(table+68,4),6)
    }

    func testGuestProxySettingsAreIsolated() throws {
        let g = try guest()
        try g.dispatch("_CFNetworkCopySystemProxySettings")
        let first = g.cpu.x[0]
        XCTAssertEqual(g.type(first),"NSDictionary")
        try g.dispatch("_CFDictionaryGetCount")
        XCTAssertEqual(g.cpu.x[0],0)
        try g.dispatch("_CFNetworkCopySystemProxySettings")
        XCTAssertNotEqual(g.cpu.x[0],first)
    }

    func testGuestTimeOfDay() throws {
        let g = try guest()
        let slot = try g.cpu.reserve(32)
        g.cpu.x[0] = slot
        g.cpu.x[1] = slot+16
        try g.dispatch("_gettimeofday")
        XCTAssertEqual(g.cpu.x[0],0)
        let date = Date(timeIntervalSince1970:Double(try g.cpu.read(slot,8)))
        let daylight = TimeZone.current.isDaylightSavingTime(for:date)
        let minutes = -TimeZone.current.secondsFromGMT(for:date)/60 + (daylight ? 60 : 0)
        XCTAssertEqual(try g.cpu.read(slot+16,4),minutes & 0xffffffff)
        XCTAssertEqual(try g.cpu.read(slot+20,4),daylight ? 1 : 0)
        XCTAssertTrue(try g.cpu.read(slot+8,4) < 1_000_000)
    }

    func testHardwareDecodeQueryUsesFourCCAndDoesNotStartVideo() throws {
        let g = try guest()
        for codec:UInt32 in [0x61766331,0x68766331,0x76703039,0x61763031] {
            g.cpu.x[0] = Int(codec) | (123 << 32)
            try g.dispatch("_VTIsHardwareDecodeSupported")
            #if canImport(VideoToolbox)
            XCTAssertEqual(g.cpu.x[0],VTIsHardwareDecodeSupported(codec) ? 1 : 0)
            #else
            XCTAssertEqual(g.cpu.x[0],0)
            #endif
            XCTAssertEqual(g.pendingWorkCount,0)
        }
    }

    func testGuestImageAddress() throws {
        let g = try UIKitGuest(MachImage(Data(count:64)),info:["CFBundleExecutable":"Sample"])
        g.image.segments.append((4096,32,32))
        g.image.base = 4096
        let out = try g.cpu.reserve(32)
        g.cpu.x[0] = 4127
        g.cpu.x[1] = out
        try g.dispatch("_dladdr")
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertEqual(try g.cpu.read(out+8,8),4096)
        let path = try g.cpu.read(out,8)
        for (i,c) in "/App/Sample.app/Sample".utf8CString.enumerated() {
            XCTAssertEqual(try g.cpu.read(path+i,1),Int(c))
        }
        try g.dispatch("__dyld_image_count")
        XCTAssertEqual(g.cpu.x[0],1)
        for (symbol,result) in [("__dyld_get_image_header",4096),("__dyld_get_image_name",path),
                                ("__dyld_get_image_vmaddr_slide",0)] {
            g.cpu.x[0] = 0
            try g.dispatch(symbol)
            XCTAssertEqual(g.cpu.x[0],result)
            for invalid in [1,-1] {
                g.cpu.x[0] = invalid
                try g.dispatch(symbol)
                XCTAssertEqual(g.cpu.x[0],0)
            }
        }
        g.cpu.x[0] = 4128
        try g.dispatch("_dladdr")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testDarwinErrorStringBounds() throws {
        let g = try guest(), cpu = g.cpu
        let ptr = try cpu.reserve(64)
        func describe(_ number:Int,_ size:Int) throws -> Int {
            cpu.x[0] = number
            cpu.x[1] = ptr
            cpu.x[2] = size
            try g.dispatch("_strerror_r")
            return cpu.x[0]
        }
        XCTAssertEqual(try describe(2,64),0)
        let message = "No such file or directory"
        for (i,c) in message.utf8CString.enumerated() {
            XCTAssertEqual(try cpu.read(ptr+i,1),Int(c))
        }
        XCTAssertEqual(try describe(2,0),34)
        XCTAssertEqual(try cpu.read(ptr,1),78)
        try cpu.write(ptr+3,255,1)
        XCTAssertEqual(try describe(2,3),34)
        XCTAssertEqual(try cpu.read(ptr+2,1),0)
        XCTAssertEqual(try cpu.read(ptr+3,1),255)
        XCTAssertEqual(try describe(999,64),22)
    }

    func testSwiftObjCCastChecksLiveBlockIdentityAndClassInheritance() throws {
        let g = try guest(), cpu = g.cpu
        let global = 8200, object = 8224, string = 8232, controller = 8240
        g.image.imports[global] = "__NSConcreteGlobalBlock"
        g.image.imports[object] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[string] = "_OBJC_CLASS_$_NSString"
        g.image.imports[controller] = "_OBJC_CLASS_$_UIViewController"
        func cast(_ address:Int,_ target:Int) throws -> Int {
            cpu.x[0] = address
            cpu.x[1] = target
            try g.dispatch("_swift_dynamicCastObjCClass")
            return cpu.x[0]
        }
        let block = cpu.x[31]+64, descriptor = try cpu.reserve(16)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,descriptor,8)
        try cpu.write(descriptor+8,32,8)
        let copy = try g.copyGuestBlock(block).1
        for ref in [copy,global] {
            XCTAssertEqual(try cast(ref,object),ref)
            XCTAssertEqual(try cast(ref,string),0)
        }
        try g.releaseCopiedBlock(copy)
        XCTAssertEqual(try cast(copy,object),0)
        XCTAssertEqual(try cast(0,object),0)
        XCTAssertEqual(try cast(10000,10001),0)
        let navigation = try g.make("UINavigationController")
        XCTAssertEqual(try cast(navigation,controller),navigation)
    }

    func testSwiftClosureBlockCopyAndDispose() throws {
        var image = Data(count:32)
        // Copy retains the reference captured at source+32. Dispose releases it.
        for var op:UInt32 in [0xf9401020,0x14000003,0xf9401000,0x14000002] {
            withUnsafeBytes(of:&op) { image.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(image)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        g.image.imports[4112] = "_swift_retain"
        g.image.imports[4116] = "_swift_release"
        cpu.x[0] = 4096
        cpu.x[1] = 32
        try g.dispatch("_swift_allocObject")
        let object = cpu.x[0], block = cpu.low+128, desc = try cpu.reserve(32)
        try cpu.write(block+8,1<<25,4)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,desc,8)
        try cpu.write(block+32,object,8)
        try cpu.write(desc+8,40,8)
        try cpu.write(desc+16,4096,8)
        try cpu.write(desc+24,4104,8)
        cpu.x[0] = block
        try g.dispatch("__Block_copy")
        let copy = cpu.x[0]
        XCTAssertNotEqual(copy,block)
        XCTAssertEqual(g.ui.nativeCounts[object],2)
        try g.dispatch("__Block_copy")
        XCTAssertEqual(cpu.x[0],copy)
        try g.dispatch("__Block_release")
        XCTAssertEqual(g.ui.nativeCounts[object],2)
        try g.dispatch("__Block_release")
        XCTAssertEqual(g.ui.nativeCounts[object],1)
        cpu.x[0] = object
        cpu.x[5] = 1
        try g.dispatch("_swift_isEscapingClosureAtFileLocation")
        XCTAssertEqual(cpu.x[0],0)
    }

    func testNothrowOperatorsReturnGuestMemoryOrNull() throws {
        let g = try guest(), cpu = g.cpu
        for (suffix,alignment) in [("RKSt9nothrow_t",16),("St11align_val_tRKSt9nothrow_t",128)] {
            for (allocate,release) in [("__Znwm","__ZdlPv"),("__Znam","__ZdaPv")] {
                cpu.x[0] = 47
                cpu.x[1] = alignment
                try g.dispatch(allocate+suffix)
                let ptr = cpu.x[0]
                XCTAssertGreaterThanOrEqual(ptr,cpu.heapBase)
                XCTAssertEqual(ptr % alignment,0)
                XCTAssertEqual(cpu.allocationSize(ptr),48)
                try cpu.write(ptr+46,42,1)
                try g.dispatch(release+suffix)
                XCTAssertEqual(cpu.allocationSize(ptr),0)
                let used = cpu.heap.count
                cpu.x[0] = Int.max
                try g.dispatch(allocate+suffix)
                XCTAssertEqual(cpu.x[0],0)
                XCTAssertEqual(cpu.heap.count,used)
                try g.dispatch(release+suffix)
            }
        }
        cpu.x[0] = Int.max
        XCTAssertThrowsError(try g.dispatch("__Znam"))
    }

    func testIdentitySearchUsesReferenceAndAbsoluteIndices() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let a = try g.modelText("equal"), b = try g.modelText("equal"), c = try g.modelText("equal")
        XCTAssertNotEqual(a,b)
        let all = "indexOfObjectIdenticalTo:", range = all + "inRange:"
        for kind in ["NSArray","NSMutableArray"] {
            let array = try g.make(kind)
            g.collection.arrays[array] = [a,b,a]
            XCTAssertTrue(try g.foundation(all,array,kind,b))
            XCTAssertEqual(cpu.x[0],1)
            XCTAssertTrue(try g.foundation(all,array,kind,c))
            XCTAssertEqual(cpu.x[0],NSNotFound)
            cpu.x[3] = 1; cpu.x[4] = 2
            XCTAssertTrue(try g.foundation(range,array,kind,a))
            XCTAssertEqual(cpu.x[0],2)
            cpu.x[3] = 3; cpu.x[4] = 0
            XCTAssertTrue(try g.foundation(range,array,kind,b))
            XCTAssertEqual(cpu.x[0],NSNotFound)
            cpu.x[3] = Int.max; cpu.x[4] = 1
            XCTAssertThrowsError(try g.foundation(range,array,kind,a))
        }
    }

    func testArrayMessagesRunOnEachGuestReceiverAndRestoreRegisters() throws {
        let g = try guest(), cpu = g.cpu
        let list = try g.make("NSArray")
        let a = try g.make("NSMutableArray"), b = try g.make("NSMutableArray")
        let value = try g.make("NSObject")
        g.collection.arrays[list] = [a,b,a]
        let append = try g.registerSelector("addObject:")
        let clear = try g.registerSelector("removeAllObjects")
        let unknown = try g.registerSelector("noSuchGuestMethod")
        cpu.x[0] = list
        cpu.x[3] = value
        cpu.x[30] = 777
        let saved = cpu.x
        XCTAssertTrue(try g.foundation("makeObjectsPerformSelector:withObject:",list,"NSArray",append))
        XCTAssertEqual(g.collection.arrays[a],[value,value])
        XCTAssertEqual(g.collection.arrays[b],[value])
        XCTAssertEqual(cpu.x,saved)
        XCTAssertThrowsError(try g.foundation("makeObjectsPerformSelector:",list,"NSArray",append))
        XCTAssertThrowsError(try g.foundation("makeObjectsPerformSelector:",list,"NSArray",unknown))
        XCTAssertEqual(cpu.x,saved)
        XCTAssertTrue(try g.foundation("makeObjectsPerformSelector:",list,"NSArray",clear))
        XCTAssertEqual(g.collection.arrays[a],[])
        XCTAssertEqual(g.collection.arrays[b],[])
        XCTAssertEqual(cpu.x,saved)
    }

    func testArrayByAddingMakesAnImmutableSnapshot() throws {
        let g = try guest()
        let base = try g.make("NSMutableArray")
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        g.collection.arrays[base] = [a]
        XCTAssertTrue(try g.foundation("arrayByAddingObject:",base,"NSMutableArray",b))
        let copy = g.cpu.x[0]
        XCTAssertEqual(g.type(copy),"NSArray")
        XCTAssertEqual(g.collection.arrays[base],[a])
        g.collection.arrays[base] = [b,a]
        XCTAssertTrue(try g.foundation("arrayByAddingObjectsFromArray:",copy,"NSArray",base))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[a,b,b,a])
        XCTAssertEqual(g.collection.arrays[copy],[a,b])
        XCTAssertThrowsError(try g.foundation("arrayByAddingObject:",copy,"NSArray",0))
        XCTAssertThrowsError(try g.foundation("arrayByAddingObjectsFromArray:",copy,"NSArray",a))
        g.collection.arrays[base] = Array(repeating:a,count:4096)
        XCTAssertThrowsError(try g.foundation("arrayByAddingObject:",base,"NSMutableArray",b))
    }

    func testSwiftClosureWithNoCaptureContext() throws {
        let g = try guest(), cpu = g.cpu
        for mode in [0,1] {
            cpu.x[0] = 0
            cpu.x[5] = mode
            try g.dispatch("_swift_isEscapingClosureAtFileLocation")
            XCTAssertEqual(cpu.x[0],0)
        }
        XCTAssertNil(g.ui.nativeCounts[0])
        cpu.x[0] = 0
        cpu.x[5] = 2
        XCTAssertThrowsError(try g.dispatch("_swift_isEscapingClosureAtFileLocation"))
    }

    func testSwiftClosureReferenceChecks() throws {
        let g = try guest(), cpu = g.cpu
        cpu.x[0] = 4096
        cpu.x[1] = 32
        try g.dispatch("_swift_allocObject")
        let value = cpu.x[0]
        func escaping(_ ref:Int) throws -> Int {
            cpu.x[0] = ref
            cpu.x[5] = 1
            try g.dispatch("_swift_isEscapingClosureAtFileLocation")
            return cpu.x[0]
        }
        XCTAssertEqual(try escaping(value),0)
        cpu.x[19] = value
        try g.dispatch("_swift_retain_x19")
        XCTAssertEqual(try escaping(value),1)
        try g.dispatch("_swift_release_x19")
        XCTAssertEqual(try escaping(value),0)
        cpu.x[0] = value
        try g.dispatch("_swift_retain")
        XCTAssertEqual(try escaping(value),1)
        cpu.x[0] = value
        try g.dispatch("_swift_release")
        try g.dispatch("_swift_release")
        XCTAssertThrowsError(try escaping(value))
        XCTAssertThrowsError(try escaping(42))
    }

    func testGuestResourceBundleMetadata() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Probe","CFBundleIdentifier":"org.example.probe"])
        g.collection.bundles["Text.bundle"] = try PropertyListSerialization.data(
            fromPropertyList:["CFBundleIdentifier":"org.example.text"],format:.binary,options:0)
        for path in ["/App/Probe.app/Missing.bundle","/App/Probe.app/../Text.bundle","/App/Other.app/Text.bundle"] {
            XCTAssertTrue(try g.foundation("bundleWithPath:",0,"NSBundle",g.make(path)))
            XCTAssertEqual(g.cpu.x[0],0)
        }
        let path = "/App/Probe.app/Text.bundle"
        XCTAssertTrue(try g.foundation("bundleWithPath:",0,"NSBundle",g.make(path)))
        let bundle = g.cpu.x[0]
        XCTAssertNotEqual(bundle,0)
        XCTAssertTrue(try g.foundation("bundleURL",bundle,"NSBundle",0))
        XCTAssertTrue(try g.foundation("bundleWithURL:",0,"NSBundle",g.cpu.x[0]))
        XCTAssertEqual(g.cpu.x[0],bundle)
        XCTAssertTrue(try g.foundation("bundleIdentifier",bundle,"NSBundle",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"org.example.text")
        g.collection.bundles["Text.bundle/Localizable.strings"] = try PropertyListSerialization.data(
            fromPropertyList:["hello":"こんにちは"],format:.binary,options:0)
        let localized = "localizedStringForKey:value:table:"
        g.cpu.x[4] = 0
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation(localized,bundle,"NSBundle",g.make("hello")))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"こんにちは")
        let missing = try g.make("missing")
        XCTAssertTrue(try g.foundation(localized,bundle,"NSBundle",missing))
        XCTAssertEqual(g.cpu.x[0],missing)
        let fallback = try g.make("fallback")
        g.cpu.x[3] = fallback
        XCTAssertTrue(try g.foundation(localized,bundle,"NSBundle",missing))
        XCTAssertEqual(g.cpu.x[0],fallback)
        XCTAssertTrue(try g.foundation("mainBundle",0,"NSBundle",0))
        XCTAssertTrue(try g.foundation("bundleIdentifier",g.cpu.x[0],"NSBundle",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"org.example.probe")
    }

    func testGuestMainBundleForClass() throws {
        let g = try UIKitGuest(MachImage(Data(count:32+64)))
        g.image.segments.append((4096,32,64))
        g.classes[4096] = "Controller"
        g.classIDs["Controller"] = 4096
        XCTAssertTrue(try g.foundation("mainBundle",0,"NSBundle",0))
        let main = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("bundleForClass:",0,"NSBundle",4096))
        XCTAssertEqual(g.cpu.x[0],main)
        XCTAssertThrowsError(try g.foundation("bundleForClass:",0,"NSBundle",4112))
    }

    func testGuestMainThreadQuery() throws {
        let g = try guest()
        for background in [false,true] {
            g.inBackgroundBlock = background
            try g.dispatch("_pthread_main_np")
            XCTAssertEqual(g.cpu.x[0],background ? 0 : 1)
        }
    }

    func testPostingNotificationToGuestBlock() throws {
        var image = Data(count:32)
        // Store the notification through a captured pointer.
        for var op:UInt32 in [0xf9401008,0xf9000101,0xd65f03c0] {
            withUnsafeBytes(of:&op) { image.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(image)), cpu = g.cpu
        g.image.segments.append((4096,32,12))
        let result = try cpu.reserve(8), block = try cpu.reserve(72)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,result,8)
        try cpu.write(block+48,40,8)
        let name = try g.make("NSString"), sender = try g.make("NSObject"), info = try g.make("NSDictionary")
        g.stringValues[name] = "changed"
        let kind = "NSNotificationCenter"
        XCTAssertTrue(try g.foundation("defaultCenter",0,kind,0))
        let center = cpu.x[0]
        cpu.x[3] = sender
        cpu.x[4] = 0
        cpu.x[5] = block
        XCTAssertTrue(try g.foundation("addObserverForName:object:queue:usingBlock:",center,kind,name))
        let token = cpu.x[0]
        cpu.x[3] = 0
        let post = "postNotificationName:object:userInfo:"
        XCTAssertTrue(try g.foundation(post,center,kind,name))
        XCTAssertEqual(try cpu.read(result,8),0)
        cpu.x[3] = sender
        cpu.x[4] = info
        XCTAssertTrue(try g.foundation(post,center,kind,name))
        let note = try cpu.read(result,8)
        XCTAssertEqual(g.type(note),"NSNotification")
        for (key,value) in [("name",name),("object",sender),("userInfo",info)] {
            XCTAssertTrue(try g.foundation(key,note,"NSNotification",0))
            XCTAssertEqual(cpu.x[0],value)
        }
        XCTAssertTrue(try g.foundation("removeObserver:",center,kind,token))
        XCTAssertTrue(try g.foundation(post,center,kind,name))
        XCTAssertEqual(try cpu.read(result,8),note)
    }

    func testSynchronousNotificationsCrossOperationQueuesExactlyOnce() throws {
        // The observer captures [note, deliveries, pthread_main_np, center, name].
        // The posting worker returns the delivery count immediately after post.
        let code:[UInt32] = [
            0xa9bf7bf3,0xf9401013,0xf9000261,0xf9400668,0x91000508,
            0xf9000668,0x9400000c,0xf9000a60,0xa8c17bf3,0xd65f03c0,
            0xa9bf7bf3,0xaa0003f3,0xf9401262,0xf9400e60,0x94000005,
            0xf9400660,0xa8c17bf3,0xd65f03c0
        ]
        var image = Data(count:32)
        for op in code { withUnsafeBytes(of:op.littleEndian) { image.append(contentsOf:$0) } }
        for worker in [false,true] {
            let g = try UIKitGuest(MachImage(image)), cpu = g.cpu
            let size = code.count*4
            g.image.segments.append((4096,32,size))
            g.image.sections["__text"] = (4096,size)
            g.image.imports[4096+size] = "_pthread_main_np"
            g.image.imports[4100+size] = "_objc_msgSend$postNotificationName:object:"
            g.argv = cpu.x[31]
            XCTAssertTrue(try g.foundation("mainQueue",0,"NSOperationQueue",0))
            let queue = try worker ? g.mainOperationQueue : g.make("NSOperationQueue")
            let kind = "NSNotificationCenter", name = try g.make("NSString")
            g.stringValues[name] = "changed"
            XCTAssertTrue(try g.foundation("defaultCenter",0,kind,0))
            let center = cpu.x[0], result = try cpu.reserve(40), block = try cpu.reserve(56)
            try cpu.write(result+16,-1,8)
            try cpu.write(result+24,center,8)
            try cpu.write(result+32,name,8)
            try cpu.write(block+16,4096,8)
            try cpu.write(block+24,block+40,8)
            try cpu.write(block+32,result,8)
            try cpu.write(block+48,40,8)
            cpu.x[3] = 0
            cpu.x[4] = queue
            cpu.x[5] = block
            XCTAssertTrue(try g.foundation("addObserverForName:object:queue:usingBlock:",center,kind,name))
            cpu.x[19] = 1234
            if worker {
                let slot = try cpu.reserve(8)
                cpu.x[0] = slot
                cpu.x[1] = 0
                cpu.x[2] = 4096+40
                cpu.x[3] = result
                try g.dispatch("_pthread_create")
                XCTAssertEqual(cpu.x[0],0)
                let thread = try XCTUnwrap(g.scheduler.workers[cpu.read(slot,8)])
                XCTAssertTrue(try g.runWorker())
                XCTAssertNil(thread.result)
                XCTAssertEqual(g.operationCount(queue),1)
                XCTAssertEqual(try cpu.read(result+8,8),0)
                try g.drainBlocks()
                XCTAssertTrue(try g.runWorker())
                XCTAssertEqual(thread.result,1)
            } else {
                XCTAssertTrue(try g.foundation("postNotificationName:object:",center,kind,name))
            }
            XCTAssertEqual(g.attributes[try cpu.read(result,8)]?["name"],name)
            XCTAssertEqual(try cpu.read(result+16,8),worker ? 1 : 0)
            XCTAssertEqual(cpu.x[19],1234)
            XCTAssertEqual(g.currentQueue,0)
            XCTAssertFalse(g.inBackgroundBlock)
            XCTAssertEqual(g.operationCount(queue),0)
            XCTAssertTrue(g.groups.isEmpty)
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(result+8,8),1)
        }
    }

    func testSuperCallFromSwiftMetadata() throws {
        let g = try guest(), cpu = g.cpu
        let owner = try g.make("Controller")
        g.classes[4096] = "Controller"
        g.classIDs["Controller"] = 4096
        g.image.relocated[4104] = 4200
        g.image.imports[4200] = "_OBJC_CLASS_$_UIViewController"
        let receiver = try cpu.reserve(16)
        try cpu.write(receiver,owner,8)
        try cpu.write(receiver+8,g.guestObjectType(owner),8)
        let selector = try cpu.reserve(32)
        for (i,c) in "initWithNibName:bundle:".utf8CString.enumerated() { try cpu.write(selector+i,Int(c),1) }
        cpu.x[0] = selector
        try g.dispatch("_sel_registerName")
        cpu.x[1] = cpu.x[0]
        cpu.x[0] = receiver
        cpu.x[2] = 0
        cpu.x[3] = 0
        try g.dispatch("_objc_msgSendSuper2")
        XCTAssertEqual(cpu.x[0],owner)
        g.image.imports[4200] = "_OBJC_CLASS_$_UIButton"
        for (i,c) in "initWithFrame:".utf8CString.enumerated() { try cpu.write(selector+i,Int(c),1) }
        cpu.x[0] = selector
        try g.dispatch("_sel_registerName")
        cpu.x[1] = cpu.x[0]
        cpu.x[0] = receiver
        let rect = [9.0,20,150,32]
        for (i,v) in rect.enumerated() { cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
        try g.dispatch("_objc_msgSendSuper2")
        XCTAssertEqual(g.labels[owner]?.rect,rect)
        XCTAssertEqual(cpu.x[0],owner)
        let parent = try g.make("UIView")
        try g.attachView(owner,to:parent)
        g.labels[owner]?.button = owner
        for enabled in [0,1] {
            XCTAssertTrue(try g.foundation("setUserInteractionEnabled:",parent,"UIView",enabled))
            XCTAssertTrue(try g.foundation("isUserInteractionEnabled",parent,"UIView",0))
            XCTAssertEqual(cpu.x[0],enabled)
            XCTAssertEqual(try g.displayedLabels(in:parent).first?.button,enabled == 0 ? nil : owner)
        }
        for (key,value,expected) in [("Enabled",0,2),("Selected",1,6),("Highlighted",1,7),
                                     ("Enabled",1,5),("Highlighted",0,4),("Selected",0,0)] {
            XCTAssertTrue(try g.foundation("set"+key+":",owner,"UIButton",value))
            XCTAssertTrue(try g.foundation("is"+key,owner,"UIButton",0))
            XCTAssertEqual(cpu.x[0],value)
            XCTAssertTrue(try g.foundation("state",owner,"UIButton",0))
            XCTAssertEqual(cpu.x[0],expected)
            XCTAssertEqual(try g.displayedLabels(in:parent).first?.button,expected & 2 == 0 ? owner : nil)
        }
    }

    func testNestedAutoresizing() throws {
        let g = try guest()
        let root = try g.make("UIView"), view = try g.make("UIView"), label = try g.make("UILabel")
        func frame(_ id:Int,_ rect:[Double]) throws {
            for (i,v) in rect.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
            try g.storeViewFrame(id,kind:g.type(id))
        }
        try frame(root,[0,0,120,60])
        try frame(view,[10,10,100,40])
        try frame(label,[10,0,60,40])
        try g.attachView(view,to:root)
        try g.attachView(label,to:view)
        XCTAssertTrue(try g.foundation("setAutoresizingMask:",view,"UIView",18))
        XCTAssertTrue(try g.foundation("autoresizingMask",view,"UIView",0))
        XCTAssertEqual(g.cpu.x[0],18)
        XCTAssertTrue(try g.foundation("setAutoresizingMask:",label,"UILabel",5))
        try frame(root,[0,0,160,80])
        XCTAssertEqual(g.viewFrames[view],[10,10,140,60])
        XCTAssertEqual(g.labels[label]?.rect,[20,0,60,40])
        XCTAssertEqual(try g.displayedLabels(in:root).first?.rect,[30,10,60,40])
        XCTAssertTrue(try g.foundation("setAutoresizesSubviews:",root,"UIView",0))
        try frame(root,[0,0,200,200])
        XCTAssertEqual(g.viewFrames[view],[10,10,140,60])
    }

    func testDefaultActorLifecycleKeepsItsOwnExecutorIdentity() throws {
        let g = try guest(), cpu = g.cpu
        try g.dispatch("_$sScM6sharedScMvgZ")
        let main = cpu.x[0]
        cpu.x[0] = 4096
        cpu.x[1] = 128
        try g.dispatch("_swift_allocObject")
        let actor = cpu.x[0]
        try cpu.write(actor+112,175,8)
        try g.dispatch("_swift_defaultActor_initialize")
        XCTAssertEqual(try cpu.read(actor+112,8),175)
        XCTAssertThrowsError(try g.dispatch("_swift_defaultActor_initialize"))
        cpu.x[20] = actor
        try g.dispatch("_$sScA15unownedExecutorScevgTj")
        XCTAssertEqual(cpu.x[0],actor)
        XCTAssertNotEqual(actor,main)
        try g.dispatch("_swift_task_isCurrentExecutor")
        XCTAssertEqual(cpu.x[0],0)
        cpu.x[0] = main
        try g.dispatch("_swift_task_isCurrentExecutor")
        XCTAssertEqual(cpu.x[0],1)
        cpu.x[0] = actor
        try g.dispatch("_swift_defaultActor_destroy")
        XCTAssertThrowsError(try g.dispatch("_$sScA15unownedExecutorScevgTj"))
    }

    func testDarwinCaseHelpersAndUTF16Formatting() throws {
        let g = try guest()
        for (symbol,input,expected) in [("___toupper",122,90),("___tolower",65,97),("___toupper",0x3042,0x3042),("___tolower",-1,0xffffffff)] {
            g.cpu.x[0] = input
            try g.dispatch(symbol)
            XCTAssertEqual(g.cpu.x[0],expected)
        }
        let format = try g.modelText("%C%c")
        try g.cpu.write(g.cpu.x[31],0x3042,8)
        try g.cpu.write(g.cpu.x[31]+8,65,8)
        XCTAssertTrue(try g.foundation("stringWithFormat:",0,"NSString",format))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"あA")
    }

    func testGuestURLCharacterSetCopyCanExcludeQuerySeparators() throws {
        let g = try guest()
        XCTAssertTrue(try g.foundation("URLQueryAllowedCharacterSet",0,"NSCharacterSet",0))
        let base = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("mutableCopy",base,"NSCharacterSet",0))
        let copy = g.cpu.x[0]
        let excluded = try g.modelText("&=+")
        XCTAssertTrue(try g.foundation("removeCharactersInString:",copy,"NSMutableCharacterSet",excluded))
        let value = try g.modelText("a+b&c=1 あ")
        XCTAssertTrue(try g.foundation("stringByAddingPercentEncodingWithAllowedCharacters:",value,"NSString",copy))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"a%2Bb%26c%3D1%20%E3%81%82")
        XCTAssertTrue(try g.foundation("characterIsMember:",base,"NSCharacterSet",38))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("characterIsMember:",copy,"NSMutableCharacterSet",38))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testLayoutBoundsPreserveCenteredEqualityAndFeasibleSize() throws {
        typealias Rule = ConstraintLayout.Rule
        let center = Rule(first:2,attribute:9,second:1,other:9)
        let minWidth = Rule(first:2,attribute:7,second:nil,other:0,constant:40,relation:1)
        let maxWidth = Rule(first:2,attribute:7,second:1,other:7,constant:-32,relation:-1)
        let layout = ConstraintLayout(root:1,children:[2],rules:[minWidth,center,maxWidth])
        for (initial,expected) in [(0.0,40.0),(90,90),(390,268)] {
            let result = try layout.solve(width:300,height:120,frames:[[10,7,initial,25]])
            XCTAssertEqual(result,[[150-expected/2,7,expected,25]])
        }
        XCTAssertThrowsError(try layout.solve(width:60,height:120,frames:[[10,7,45,25]]))
    }

    func testUnboundedDimensionKeepsSentinelAndAcceptsLaterFiniteLimit() throws {
        let g = try guest(), cpu = g.cpu, parent = try g.make("UIView"), child = try g.make("UIView")
        g.viewFrames[parent] = [0,0,390,844]
        g.viewFrames[child] = [20,7,300,42]
        try g.attachView(child,to:parent)
        g.image.imports[4096] = "_OBJC_CLASS_$_NSLayoutConstraint"
        func create(_ relation:Int,_ constant:Double) throws -> Int {
            cpu.x[0] = 4096
            cpu.x[2] = child
            cpu.x[3] = 8
            cpu.x[4] = relation
            cpu.x[5] = 0
            cpu.x[6] = 0
            cpu.fp[0] = Int(truncatingIfNeeded:Double(1).bitPattern)
            cpu.fp[1] = Int(truncatingIfNeeded:constant.bitPattern)
            try g.dispatch("_objc_msgSend$constraintWithItem:attribute:relatedBy:toItem:attribute:multiplier:constant:")
            return cpu.x[0]
        }
        XCTAssertThrowsError(try create(0,.greatestFiniteMagnitude))
        XCTAssertThrowsError(try create(-1,.infinity))
        let upper = try create(-1,.greatestFiniteMagnitude)
        try g.installConstraints(upper,owner:parent,array:false,active:true)
        try g.solveGuestConstraints(parent)
        XCTAssertEqual(g.viewFrames[child],[20,7,300,42])
        XCTAssertEqual(g.constraints.rules[upper]?.constant,Double.greatestFiniteMagnitude)
        cpu.fp[0] = Int(truncatingIfNeeded:Double(24).bitPattern)
        XCTAssertTrue(try g.constraintMessage("setConstant:",upper,0))
        try g.solveGuestConstraints(parent)
        XCTAssertEqual(g.viewFrames[child],[20,7,300,24])
    }

    func testProgrammaticLayoutInequalityUsesSignedRelation() throws {
        let g = try guest(), cpu = g.cpu, child = try g.make("UIView")
        g.image.imports[4096] = "_OBJC_CLASS_$_NSLayoutConstraint"
        for relation in [-1,1,Int(UInt32.max)] {
            cpu.x[0] = 4096
            cpu.x[2] = child
            cpu.x[3] = 7
            cpu.x[4] = relation
            cpu.x[5] = 0
            cpu.x[6] = 0
            cpu.fp[0] = Int(truncatingIfNeeded:Double(1).bitPattern)
            cpu.fp[1] = Int(truncatingIfNeeded:Double(90).bitPattern)
            try g.dispatch("_objc_msgSend$constraintWithItem:attribute:relatedBy:toItem:attribute:multiplier:constant:")
            try g.dispatch("_objc_msgSend$relation")
            XCTAssertEqual(cpu.x[0],relation == 1 ? 1 : -1)
        }
    }

    func testProgrammaticEqualEdgesFollowConstraintActivationAndConstantChanges() throws {
        let g = try guest(), cpu = g.cpu
        let parent = try g.make("UIView"), child = try g.make("UIView")
        g.viewFrames[parent] = [0,0,300,180]
        g.viewFrames[child] = [0,0,1,1]
        try g.attachView(child,to:parent)
        g.image.imports[4096] = "_OBJC_CLASS_$_NSLayoutConstraint"
        @discardableResult
        func send(_ receiver:Int,_ selector:String,_ argument:Int = 0) throws -> Int {
            cpu.x[0] = receiver
            cpu.x[2] = argument
            try g.dispatch("_objc_msgSend$" + selector)
            return cpu.x[0]
        }
        try send(child,"setTranslatesAutoresizingMaskIntoConstraints:",0)
        func edge(_ attribute:Int,_ constant:Double) throws -> Int {
            cpu.x[3] = attribute
            cpu.x[4] = 0
            cpu.x[5] = parent
            cpu.x[6] = attribute
            cpu.fp[0] = Int(truncatingIfNeeded:Double(1).bitPattern)
            cpu.fp[1] = Int(truncatingIfNeeded:constant.bitPattern)
            return try send(4096,"constraintWithItem:attribute:relatedBy:toItem:attribute:multiplier:constant:",child)
        }
        let left = try edge(1,12), right = try edge(2,-20)
        let top = try edge(3,7), bottom = try edge(4,-11)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [left,right,top,bottom]
        XCTAssertEqual(try send(left,"isActive"),0)
        try send(parent,"addConstraints:",list)
        try g.performLayout(parent)
        XCTAssertEqual(try send(left,"isActive"),1)
        XCTAssertEqual(g.viewFrames[child],[12,7,268,162])
        cpu.fp[0] = Int(truncatingIfNeeded:Double(31).bitPattern)
        try send(left,"setConstant:")
        try g.performLayout(parent)
        XCTAssertEqual(g.viewFrames[child],[31,7,249,162])
        try send(parent,"removeConstraint:",left)
        XCTAssertEqual(try send(left,"isActive"),0)
        XCTAssertEqual(try send(right,"isActive"),1)
        let restore = try g.make("NSArray")
        g.collection.arrays[restore] = [left]
        try send(parent,"addConstraints:",restore)
        try g.performLayout(parent)
        XCTAssertEqual(try send(left,"isActive"),1)
        XCTAssertEqual(g.viewFrames[child],[31,7,249,162])
        g.viewFrames[parent] = nil
        try g.attachView(child,to:parent)
        try g.performLayout(parent)
        XCTAssertEqual(g.viewFrames[child],[31,7,339,826])
        XCTAssertEqual(try send(left,"isActive"),1)
        let other = try g.make("UIView")
        try g.attachView(child,to:other)
        try g.performLayout(parent)
        for rule in [left,right,top,bottom] { XCTAssertEqual(try send(rule,"isActive"),0) }
    }

    func testMapTableInitializationUsesReceiverAndBoundedStorage() throws {
        let g = try guest(), table = try g.make("NSMapTable")
        let key = try g.make("NSObject"), value = try g.make("UIView")
        let selector = "initWithKeyOptions:valueOptions:capacity:"
        g.cpu.x[3] = 0
        g.cpu.x[4] = 12
        XCTAssertTrue(try g.foundation(selector,table,"NSMapTable",5))
        XCTAssertEqual(g.cpu.x[0],table)
        XCTAssertEqual(g.attributes[table]?["keys"],5)
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("setObject:forKey:",table,"NSMapTable",value))
        XCTAssertTrue(try g.foundation("objectForKey:",table,"NSMapTable",key))
        XCTAssertEqual(g.cpu.x[0],value)
        g.cpu.x[4] = Int.max
        XCTAssertThrowsError(try g.foundation(selector,table,"NSMapTable",1))
    }

    func testControllerFirstViewAccessRunsGuestLoadBeforeDidLoadOnce() throws {
        var data = Data(count:32+512)
        let base = 4096
        func store(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        store(0,base+64)
        store(8,8192)
        store(32,base+128)
        store(64+32,base+448)
        store(128+32,base+192)
        store(192,24,4)
        store(196,2,4)
        store(200,base+256)
        store(216,base+320)
        store(224,base+272)
        store(240,base+352)
        for (i,c) in "loadView".utf8.enumerated() { store(256+i,Int(c),1) }
        for (i,c) in "viewDidLoad".utf8.enumerated() { store(272+i,Int(c),1) }
        store(320,0xaa1303e2,4) // mov x2, x19 (custom view)
        store(324,0x14000013,4) // b setView:
        store(352,0xf9400288,4) // ldr x8, [x20]
        store(356,0x91000508,4) // add x8, x8, #1
        store(360,0xf9000288,4) // str x8, [x20]
        store(364,0xd65f03c0,4)
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((base,32,512))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIViewController"
        g.image.imports[base+400] = "_objc_msgSend$setView:"
        g.classes[base] = "SampleViewController"
        g.classIDs["SampleViewController"] = base
        let controller = try g.make("SampleViewController"), view = try g.make("SampleView")
        let calls = try cpu.reserve(8)
        cpu.x[19] = view
        cpu.x[20] = calls
        let stack = cpu.x[31]
        for _ in 0..<2 {
            cpu.x[0] = controller
            try g.dispatch("_objc_msgSend$view")
            XCTAssertEqual(cpu.x[0],view)
            XCTAssertEqual(cpu.x[31],stack)
            XCTAssertEqual(try cpu.read(calls,8),1)
        }
        XCTAssertTrue(try g.navigationMessage("setView:",controller,"UIViewController",0))
        XCTAssertEqual(try g.loadControllerView(controller),view)
        XCTAssertEqual(try cpu.read(calls,8),2)
        XCTAssertTrue(g.navigation.loading.isEmpty)
    }

    func testCustomViewLayer() throws {
        var data = Data(count:32+1024)
        let base = 4096
        func store(_ offset:Int,_ value:Int,_ bytes:Int = 8) {
            for i in 0..<bytes { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        // View, metaclass, +layerClass and its returned layer subclass.
        store(0,base+64)
        store(8,8192)
        store(32,base+704)
        store(64+32,base+128)
        store(128+32,base+192)
        store(192,24,4)
        store(196,1,4)
        store(200,base+256)
        store(216,base+320)
        for (i,c) in "layerClass".utf8.enumerated() { store(256+i,Int(c),1) }
        store(320,0xd2800000 | ((base+384)<<5),4) // mov x0, #layer
        store(324,0xd65f03c0,4)
        store(384,base+448)
        store(392,8200)
        store(416,base+512)
        store(480,base+576)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,1024))
        g.image.imports[8192] = "_OBJC_CLASS_$_UIButton"
        g.image.imports[8200] = "_OBJC_CLASS_$_CALayer"
        g.classes[base] = "SampleButton"
        g.classIDs["SampleButton"] = base
        g.classes[base+384] = "SampleLayer"
        g.classIDs["SampleLayer"] = base+384
        let view = try g.make("SampleButton")
        g.cpu.x[0] = view
        g.cpu.x[1] = 42
        let layer = try g.backingLayer(view)
        XCTAssertEqual(g.cpu.x[1],42)
        XCTAssertEqual(g.cpu.x[0],view)
        XCTAssertEqual(g.type(layer),"SampleLayer")
        XCTAssertEqual(try g.backingLayer(view),layer)
        XCTAssertEqual(g.attributes[layer]?["delegate"],view)
        g.cpu.x[0] = layer
        g.cpu.x[2] = 1
        try g.dispatch("_objc_msgSend$setHidden:")
        XCTAssertEqual(g.attributes[view]?["setHidden:"],1)
        let color = try g.make("UIColor")
        g.cpu.x[0] = view
        g.cpu.x[2] = color
        try g.dispatch("_objc_msgSend$setBackgroundColor:")
        g.cpu.x[0] = view
        try g.dispatch("_objc_msgSend$backgroundColor")
        XCTAssertEqual(g.cpu.x[0],color)
        g.cpu.x[0] = view
        g.addedMethods["SampleButton",default:[:]]["initWithFrame:"] = base+324
        try g.dispatch("_objc_msgSend$initWithFrame:")
        XCTAssertEqual(g.cpu.continuation,base+324)
        g.cpu.continuation = nil
        XCTAssertTrue(try g.foundation("adjustsImageWhenHighlighted",view,"UIButton",0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("setAdjustsImageWhenHighlighted:",view,"UIButton",0))
        XCTAssertTrue(try g.foundation("adjustsImageWhenHighlighted",view,"UIButton",0))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestColorAlphaRoundTrip() throws {
        let g = try guest()
        let values = [0.1,0.2,0.4,0.75]
        for (i,c) in values.enumerated() { g.cpu.fp[i] = Int(c.bitPattern) }
        XCTAssertTrue(try g.foundation("colorWithRed:green:blue:alpha:",0,"UIColor",0))
        let color = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("CGColor",color,"UIColor",0))
        let cg = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("CGColor",color,"UIColor",0))
        XCTAssertEqual(g.cpu.x[0],cg)
        try g.dispatch("_CGColorGetAlpha")
        XCTAssertEqual(g.cpu.fp[0],Int(values[3].bitPattern))
        XCTAssertTrue(try g.foundation("colorWithCGColor:",0,"UIColor",cg))
        XCTAssertEqual(g.collection.rgba[g.cpu.x[0]],values)
        g.cpu.x[0] = 0
        try g.dispatch("_CGColorGetAlpha")
        XCTAssertEqual(g.cpu.fp[0],0)
    }

    func testSystemFontCacheAndButtonTitle() throws {
        let g = try guest()
        let button = try g.make("UIButton")
        let insets = [5.0,4.0,3.0,-2.0]
        for (i,v) in insets.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:v.bitPattern) }
        XCTAssertTrue(try g.foundation("setContentEdgeInsets:",button,"UIButton",0))
        for i in 0..<4 { g.cpu.fp[i] = 0 }
        XCTAssertTrue(try g.foundation("contentEdgeInsets",button,"UIButton",0))
        XCTAssertEqual(g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) },insets)
        let root = try g.make("UIView")
        try g.attachView(button,to:root)
        for (state,name) in [(0,"blueColor"),(2,"redColor")] {
            g.cpu.x[0] = button
            g.cpu.x[2] = try g.make(name)
            g.cpu.x[3] = state
            try g.dispatch("_objc_msgSend$setTitleColor:forState:")
        }
        XCTAssertEqual(try g.displayedLabels(in:root).first?.color,"blueColor")
        XCTAssertTrue(try g.foundation("setEnabled:",button,"UIButton",0))
        XCTAssertEqual(try g.displayedLabels(in:root).first?.color,"redColor")
        let key = try g.make("NSString"), second = try g.make("NSString")
        g.stringValues[key] = "button"
        g.stringValues[second] = "button"
        let cache = try g.make("NSCache")
        g.cpu.fp[0] = Int(15.5.bitPattern)
        XCTAssertTrue(try g.foundation("boldSystemFontOfSize:",0,"UIFont",0))
        let font = g.cpu.x[0]
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("setObject:forKey:",cache,"NSCache",font))
        XCTAssertTrue(try g.foundation("objectForKey:",cache,"NSCache",second))
        XCTAssertEqual(g.cpu.x[0],font)
        XCTAssertTrue(try g.foundation("titleLabel",button,"UIButton",0))
        let title = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("setFont:",title,"UILabel",font))
        XCTAssertEqual(g.labels[button]?.fontSize,15.5)
        XCTAssertEqual(g.labels[button]?.bold,true)
        XCTAssertTrue(try g.foundation("font",title,"UILabel",0))
        XCTAssertEqual(g.cpu.x[0],font)
        g.cpu.fp[0] = 0
        XCTAssertTrue(try g.foundation("pointSize",font,"UIFont",0))
        XCTAssertEqual(g.cpu.fp[0],Int(15.5.bitPattern))
        XCTAssertTrue(try g.foundation("removeAllObjects",cache,"NSCache",0))
        XCTAssertTrue(try g.foundation("objectForKey:",cache,"NSCache",key))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testStringClassIsNotAStringInCollections() throws {
        let g = try guest()
        let cls = 16384
        g.image.imports[cls] = "_OBJC_CLASS_$_NSString"
        let array = try g.make("NSArray")
        let a = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "name"
        g.stringValues[b] = "name"
        g.collection.arrays[array] = [cls,a,cls,b]
        XCTAssertTrue(try g.foundation("setWithArray:",0,"NSSet",array))
        let set = g.cpu.x[0]
        XCTAssertEqual(g.collection.arrays[set],[cls,a])
        XCTAssertTrue(try g.foundation("containsObject:",set,"NSSet",b))
        XCTAssertEqual(g.cpu.x[0],1)
        g.collection.arrays[array] = [a]
        XCTAssertTrue(try g.foundation("containsObject:",array,"NSArray",cls))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testModalTransitionQueriesAreClearedAfterLifecycleDelivery() throws {
        let g = try guest()
        let window = try g.make("UIWindow"), a = try g.make("UIViewController"), b = try g.make("UIViewController")
        g.visible = window
        g.attributes[window] = ["setRootViewController:":a]
        g.navigation.current = a
        for id in [a,b] {
            g.attributes[id] = ["view":try g.make("UIView")]
            g.navigation.loaded.insert(id)
        }
        XCTAssertEqual(try g.navigation.route(b,"isBeingPresented",0),0)
        _ = try g.navigation.route(a,"presentViewController:animated:completion:",b)
        XCTAssertEqual(try g.navigation.route(b,"isBeingPresented",0),1)
        try g.updateController()
        XCTAssertEqual(g.navigation.current,b)
        XCTAssertEqual(try g.navigation.route(b,"isBeingPresented",0),0)
        _ = try g.navigation.route(b,"dismissViewControllerAnimated:completion:",0)
        XCTAssertEqual(try g.navigation.route(b,"isBeingDismissed",0),1)
        try g.updateController()
        XCTAssertEqual(g.navigation.current,a)
        XCTAssertEqual(try g.navigation.route(b,"isBeingDismissed",0),0)
        let c = try g.make("UIViewController")
        _ = try g.navigation.route(a,"presentViewController:animated:completion:",b)
        _ = try g.navigation.route(b,"presentViewController:animated:completion:",c)
        try g.updateController()
        XCTAssertEqual(g.navigation.current,c)
        _ = try g.navigation.route(a,"dismissViewControllerAnimated:completion:",0)
        try g.updateController()
        XCTAssertEqual(try g.navigation.route(c,"presentingViewController",0),0)
        _ = try g.navigation.route(a,"presentViewController:animated:completion:",b)
        try g.updateController()
        XCTAssertEqual(g.navigation.current,b)
    }

    func testModalInPresentationIsPerController() throws {
        let g = try guest()
        let a = try g.make("UIViewController"), b = try g.make("UIViewController")
        func call(_ id:Int,_ action:String,_ value:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = value
            try g.dispatch("_objc_msgSend$"+action)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try call(a,"isModalInPresentation"),0)
        _ = try call(a,"setModalInPresentation:",1)
        XCTAssertEqual(try call(a,"isModalInPresentation"),1)
        XCTAssertEqual(try call(b,"isModalInPresentation"),0)
        _ = try call(a,"setModalInPresentation:",0)
        XCTAssertEqual(try call(a,"isModalInPresentation"),0)
    }

    func testLiteralGuestPredicateChecksKeysAndBooleanValues() throws {
        let g = try guest()
        let format = try g.make("NSString"), row = try g.make("NSDictionary"), enabled = try g.make("NSNumber")
        g.collection.numbers[enabled] = 1
        g.collection.dictionaries[row] = ["senabled":enabled]
        for (source,expected) in [("enabled == YES",true),("enabled=NO",false),("enabled != 0",true),("enabled < 1",false)] {
            g.stringValues[format] = source
            let comparison = try g.parseGuestPredicate(format)
            XCTAssertEqual(try g.compareGuest(row,comparison),expected)
        }
        for source in ["enabled..value == 1","enabled == YES OR SELF == nil","@count == 1","enabled === NO"] {
            g.stringValues[format] = source
            XCTAssertThrowsError(try g.parseGuestPredicate(format))
        }
    }

    func testSimpleGuestComparison() throws {
        let g = try guest()
        let format = try g.make("NSString"), key = try g.make("NSString")
        let list = try g.make("NSArray"), a = try g.make("NSDictionary"), b = try g.make("NSDictionary")
        g.stringValues[format] = "%K != %d"
        g.stringValues[key] = "level"
        let stack = try g.cpu.reserve(16)
        g.cpu.x[31] = stack
        try g.cpu.write(stack,key,8)
        try g.cpu.write(stack+8,0xffffffff,8)
        XCTAssertTrue(try g.foundation("predicateWithFormat:",0,"NSPredicate",format))
        let p = g.cpu.x[0]
        for (item,value) in [(a,-1),(b,2)] {
            let number = try g.make("NSNumber")
            g.collection.numbers[number] = value
            g.collection.dictionaries[item] = ["slevel":number]
        }
        g.collection.arrays[list] = [a,b]
        XCTAssertTrue(try g.foundation("filteredArrayUsingPredicate:",list,"NSArray",p))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[b])
        let parent = try g.make("NSDictionary")
        g.stringValues[key] = "sub-item.level"
        let nested = try g.parseGuestPredicate(format)
        g.collection.dictionaries[parent] = ["ssub-item":a]
        XCTAssertTrue(try !g.compareGuest(parent,nested))
        g.collection.dictionaries[parent] = ["ssub-item":b]
        XCTAssertTrue(try g.compareGuest(parent,nested))
        for invalid in ["item..value","@count","item.@count","item:","a.b.c.d.e.f.g.h.i",""] {
            g.stringValues[key] = invalid
            XCTAssertThrowsError(try g.parseGuestPredicate(format))
        }
        g.stringValues[format] = "SELF == %@"
        try g.cpu.write(stack,key,8)
        let check = try g.parseGuestPredicate(format)
        XCTAssertTrue(try g.compareGuest(key,check))
        XCTAssertTrue(try !g.compareGuest(format,check))
    }

    func testSetEnumerationPassesStopImmediatelyAfterObject() throws {
        var data = Data(count:32)
        // Store the object, then signal stop via x2. Unordered sets have no index.
        for var op:UInt32 in [0xf9001001,0x52800028,0x39000048,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        let block = try cpu.reserve(40)
        try cpu.write(block+16,4096,8)
        for kind in ["NSSet","NSMutableSet","NSCountedSet"] {
            let set = try g.make(kind)
            g.collection.arrays[set] = [41,42,43]
            try cpu.write(block+32,0,8)
            XCTAssertTrue(try g.foundation("enumerateObjectsUsingBlock:",set,kind,block))
            XCTAssertEqual(try cpu.read(block+32,8),41)
            try cpu.write(block+32,0,8)
            cpu.x[3] = block
            XCTAssertTrue(try g.foundation("enumerateObjectsWithOptions:usingBlock:",set,kind,2))
            XCTAssertEqual(try cpu.read(block+32,8),41)
        }
    }

    func testGuestCollectionBlockEnumeration() throws {
        var data = Data(count:32)
        // Save the first key/value pair then set the inout stop byte.
        for var op:UInt32 in [0xf9001001,0xf9001402,0x52800028,0x39000068,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,20))
        let block = try cpu.reserve(48)
        try cpu.write(block+16,4096,8)
        let d = try g.make("NSDictionary")
        g.collection.dictionaries[d] = ["sB":9,"sA":8]
        XCTAssertTrue(try g.foundation("enumerateKeysAndObjectsUsingBlock:",d,"NSDictionary",block))
        XCTAssertEqual(try g.text(cpu.read(block+32,8)),"A")
        XCTAssertEqual(try cpu.read(block+40,8),8)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [80,81,82]
        cpu.x[3] = block
        XCTAssertTrue(try g.foundation("enumerateObjectsWithOptions:usingBlock:",list,"NSArray",2))
        XCTAssertEqual(try cpu.read(block+32,8),82)
        XCTAssertEqual(try cpu.read(block+40,8),2)
    }

    func testGuestDefaultsURLAndDictionaryFiles() throws {
        let g = try guest(), defaults = try g.make("NSUserDefaults")
        let key = try g.make("NSString"), file = try g.make("NSURL")
        g.stringValues[key] = "value"
        let path = "/App/Library/example.plist"
        g.collection.filePaths[file] = path
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("setURL:forKey:",defaults,"NSUserDefaults",file))
        XCTAssertTrue(try g.foundation("URLForKey:",defaults,"NSUserDefaults",key))
        XCTAssertEqual(g.cpu.x[0],file)
        let kind = "NSMutableDictionary", load = "dictionaryWithContentsOfURL:"
        XCTAssertTrue(try g.foundation(load,0,kind,file))
        XCTAssertEqual(g.cpu.x[0],0)
        g.collection.files[path] = try PropertyListSerialization.data(fromPropertyList:["value":"stored"],format:.binary,options:0)
        XCTAssertTrue(try g.foundation(load,0,kind,file))
        let dict = g.cpu.x[0]
        XCTAssertEqual(g.type(dict),kind)
        XCTAssertTrue(try g.foundation("objectForKey:",dict,kind,key))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"stored")
        XCTAssertTrue(try g.foundation("removeObjectForKey:",dict,kind,key))
        XCTAssertTrue(try g.foundation("objectForKey:",dict,kind,key))
        XCTAssertEqual(g.cpu.x[0],0)
        g.collection.files[path] = Data([1,2,3])
        XCTAssertTrue(try g.foundation(load,0,kind,file))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestDateFormatRoundTrip() throws {
        let g = try guest(), kind = "NSDateFormatter"
        let formatter = try g.make(kind), pattern = try g.make("NSString"), locale = try g.make("NSString")
        g.stringValues[pattern] = "yyyy-MM-dd HH:mm:ss"
        g.stringValues[locale] = "en_US_POSIX"
        XCTAssertTrue(try g.foundation("setDateFormat:",formatter,kind,pattern))
        g.stringValues[pattern] = "yyyy"
        XCTAssertTrue(try g.foundation("localeWithLocaleIdentifier:",0,"NSLocale",locale))
        XCTAssertTrue(try g.foundation("setLocale:",formatter,kind,g.cpu.x[0]))
        XCTAssertTrue(try g.foundation("timeZoneForSecondsFromGMT:",0,"NSTimeZone",32400))
        XCTAssertTrue(try g.foundation("setTimeZone:",formatter,kind,g.cpu.x[0]))
        let date = try g.make("NSDate")
        g.collection.dates[date] = 0
        XCTAssertTrue(try g.foundation("stringFromDate:",formatter,kind,date))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"2001-01-01 09:00:00")
        XCTAssertTrue(try g.foundation("dateFromString:",formatter,kind,g.cpu.x[0]))
        XCTAssertEqual(g.collection.dates[g.cpu.x[0]],0)
        XCTAssertTrue(try g.foundation("dateFromString:",formatter,kind,locale))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testOrderedSetConstructionAndLookup() throws {
        let g = try guest()
        let a = try g.make("NSString"), duplicate = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "A"
        g.stringValues[duplicate] = "A"
        g.stringValues[b] = "B"
        let kind = "NSOrderedSet"
        XCTAssertTrue(try g.foundation("orderedSetWithObject:",0,kind,b))
        let singleton = g.cpu.x[0]
        XCTAssertEqual(g.collection.arrays[singleton],[b])
        let array = try g.make("NSArray")
        g.collection.arrays[array] = [a,b,duplicate]
        XCTAssertTrue(try g.foundation("orderedSetWithArray:",0,kind,array))
        let ordered = g.cpu.x[0]
        XCTAssertEqual(g.collection.arrays[ordered],[a,b])
        for (selector,value) in [("firstObject",a),("lastObject",b),("indexOfObject:",0)] {
            XCTAssertTrue(try g.foundation(selector,ordered,kind,duplicate))
            XCTAssertEqual(g.cpu.x[0],value)
        }
        let range = "orderedSetWithOrderedSet:range:copyItems:"
        g.cpu.x[3] = 1
        g.cpu.x[4] = 1
        g.cpu.x[5] = 1
        XCTAssertTrue(try g.foundation(range,0,kind,ordered))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[b])
        g.cpu.x[4] = Int.max
        XCTAssertThrowsError(try g.foundation(range,0,kind,ordered))
        g.cpu.x[3] = -1
        g.cpu.x[4] = 0
        XCTAssertThrowsError(try g.foundation(range,0,kind,ordered))
        XCTAssertTrue(try g.foundation("set",ordered,kind,0))
        XCTAssertEqual(g.type(g.cpu.x[0]),"NSSet")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[a,b])
    }

    func testProgrammaticControllerInitialization() throws {
        let g = try guest()
        let name = "UINavigationController", owner = try g.make(name)
        let bundle = try g.make("NSBundle")
        g.cpu.x[3] = bundle
        XCTAssertTrue(try g.foundation("initWithNibName:bundle:",owner,name,0))
        XCTAssertEqual(g.cpu.x[0],owner)
        XCTAssertEqual(g.attributes[owner]?["nibBundle"],bundle)
        XCTAssertEqual(g.navigation.stacks[owner],[])
        XCTAssertThrowsError(try g.foundation("initWithNibName:bundle:",owner,name,g.make("NSString")))
    }

    func testConnectedSceneAndWindows() throws {
        let g = try guest()
        let app = try g.make("UIApplication"), scene = try g.make("UIWindowScene")
        let session = try g.make("UISceneSession"), window = try g.make("UIWindow")
        XCTAssertTrue(try g.foundation("connectedScenes",app,"UIApplication",0))
        let original = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("userInterfaceLayoutDirection",app,"UIApplication",0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("statusBarOrientation",app,"UIApplication",0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("interfaceOrientation",scene,"UIWindowScene",0))
        XCTAssertEqual(g.cpu.x[0],1)
        g.connectedScene = scene
        g.attributes[scene] = ["session":session]
        g.attributes[session] = ["scene":scene]
        g.attributes[window] = ["windowScene":scene]
        g.visible = window
        XCTAssertTrue(try g.foundation("connectedScenes",app,"UIApplication",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[scene])
        XCTAssertEqual(g.collection.arrays[original],[])
        XCTAssertTrue(try g.foundation("openSessions",app,"UIApplication",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[session])
        XCTAssertTrue(try g.foundation("windows",scene,"UIWindowScene",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[window])
        XCTAssertTrue(try g.foundation("keyWindow",scene,"UIWindowScene",0))
        XCTAssertEqual(g.cpu.x[0],window)
    }

    func testGuestKeyValueDefaults() throws {
        let g = try guest(), kind = "NSUserDefaults"
        let defaults = try g.make(kind), other = try g.make(kind)
        let key = try g.make("key"), value = try g.make("NSString")
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("setValue:forKey:",defaults,kind,value))
        XCTAssertTrue(try g.foundation("valueForKey:",defaults,kind,key))
        XCTAssertEqual(g.cpu.x[0],value)
        XCTAssertTrue(try g.foundation("valueForKey:",other,kind,key))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("setValue:forKey:",defaults,kind,0))
        XCTAssertTrue(try g.foundation("objectForKey:",defaults,kind,key))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testSwiftErrorLifetime() throws {
        let g = try guest()
        for value in [0,try g.make("NSError")] {
            g.cpu.x[0] = value
            try g.dispatch("_swift_errorRetain")
            XCTAssertEqual(g.cpu.x[0],value)
            try g.dispatch("_swift_errorRelease")
            if value != 0 { XCTAssertEqual(g.type(value),"NSError") }
        }
    }

    func testGuestCoreFoundationNamespace() throws {
        let g = try guest(), cpu = g.cpu
        func cString(_ s:String) throws -> Int {
            let address = try cpu.reserve(s.utf8.count+1)
            for (i,b) in s.utf8CString.enumerated() { try cpu.write(address+i,Int(b),1) }
            return address
        }
        func findDefault(_ name:String) throws -> Int {
            cpu.x[0] = -2
            cpu.x[1] = try cString(name)
            try g.dispatch("_dlsym")
            return cpu.x[0]
        }
        let guestCreate = try findDefault("CFPropertyListCreateWithData")
        XCTAssertNotEqual(guestCreate,0)
        XCTAssertEqual(g.image.imports[guestCreate],"_CFPropertyListCreateWithData")
        XCTAssertEqual(try findDefault("notInGuest"),0)
        let setName = try findDefault("pthread_setname_np")
        let getName = try findDefault("pthread_getname_np")
        XCTAssertEqual(try findDefault("pthread_setname_np"),setName)
        XCTAssertEqual(g.image.imports[getName],"_pthread_getname_np")
        cpu.x[0] = try cString("GuestWorker")
        try cpu.execute(setName,call:g.dispatch)
        XCTAssertEqual(cpu.x[0],0)
        let destination = try cpu.reserve(64)
        cpu.x[0] = 1
        cpu.x[1] = destination
        cpu.x[2] = 64
        try cpu.execute(getName,call:g.dispatch)
        XCTAssertEqual(try g.runtimeName(destination),"GuestWorker")
        cpu.x[0] = -2
        XCTAssertThrowsError(try g.dispatch("_dlclose"))
        cpu.x[0] = try cString("/App/unknown")
        cpu.x[1] = 5
        XCTAssertThrowsError(try g.dispatch("_dlopen"))
        cpu.x[0] = try cString("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        try g.dispatch("_dlopen")
        let handle = cpu.x[0]
        func find(_ name:String) throws -> Int {
            cpu.x[0] = handle
            cpu.x[1] = try cString(name)
            try g.dispatch("_dlsym")
            return cpu.x[0]
        }
        XCTAssertThrowsError(try find("notAnExport"))
        let create = try find("CFPropertyListCreateWithData")
        XCTAssertEqual(try find("CFPropertyListCreateWithData"),create)
        XCTAssertEqual(guestCreate,create)
        let data = try g.make("NSData")
        g.collection.data[data] = try PropertyListSerialization.data(fromPropertyList:["language":"日本語"],format:.xml,options:0)
        let format = try cpu.reserve(8)
        cpu.x[0] = 0
        cpu.x[1] = data
        cpu.x[2] = 0
        cpu.x[3] = format
        cpu.x[4] = 0
        try cpu.execute(create,call:g.dispatch)
        let dictionary = cpu.x[0]
        XCTAssertEqual(try cpu.read(format,8),100)
        let lookup = try find("CFDictionaryGetValue")
        let key = try g.make("NSString")
        g.stringValues[key] = "language"
        cpu.x[0] = dictionary
        cpu.x[1] = key
        try cpu.execute(lookup,call:g.dispatch)
        XCTAssertEqual(try g.text(cpu.x[0]),"日本語")
        cpu.x[0] = handle
        try g.dispatch("_dlclose")
        XCTAssertThrowsError(try find("CFDictionaryGetValue"))
    }

    func testGuestSystemVersionFile() throws {
        let g = try guest(), cpu = g.cpu
        let name = "/System/Library/CoreServices/SystemVersion.plist"
        let path = try cpu.reserve(name.utf8.count+1)
        for (i,b) in name.utf8CString.enumerated() { try cpu.write(path+i,Int(b),1) }
        cpu.x[0] = path
        cpu.x[1] = 0x1000000
        try g.dispatch("_open")
        let fd = cpu.x[0]
        XCTAssertEqual(fd,3)
        let stat = try cpu.reserve(160)+8
        try cpu.write(stat-8,27,8)
        try cpu.write(stat+144,64,8)
        cpu.x[0] = fd
        cpu.x[1] = stat
        try g.dispatch("_fstat")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try cpu.read(stat-8,8),27)
        XCTAssertEqual(try cpu.read(stat+144,8),64)
        XCTAssertEqual(try cpu.read(stat+4,2),0o100444)
        let size = try cpu.read(stat+96,8)
        let buffer = try cpu.reserve(size)
        cpu.x[0] = fd
        cpu.x[1] = buffer
        cpu.x[2] = size
        try g.dispatch("_read")
        XCTAssertEqual(cpu.x[0],size)
        let bytes = try Data((0..<size).map { UInt8(try cpu.read(buffer+$0,1)) })
        let fields = try PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:String]
        XCTAssertEqual(fields?["ProductVersion"],g.guestSystemVersion)
        XCTAssertEqual(fields?["ProductName"],"iPhone OS")
        cpu.x[0] = fd
        try g.dispatch("_close$NOCANCEL")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(g.descriptors.count,0)
        XCTAssertThrowsError(try g.dispatch("_abort"))
    }

    func testBridgeSwiftObjectArraySnapshotsAndRejectsUnknownStorage() throws {
        let g = try guest(), cpu = g.cpu
        let empty = try cpu.reserve(32)
        g.image.imports[empty] = "__swiftEmptyArrayStorage"
        try cpu.write(empty+24,1,8)
        cpu.x[0] = empty
        try g.dispatch("_$sSa10FoundationE19_bridgeToObjectiveCSo7NSArrayCyF")
        XCTAssertEqual(g.type(cpu.x[0]),"NSArray")
        XCTAssertEqual(g.collection.arrays[cpu.x[0]],[])
        let owner = try cpu.reserve(8)
        try cpu.write(owner,empty,8)
        try g.copyObjectArray(at:owner,minimum:2)
        let storage = try cpu.read(owner,8)
        let first = try g.make("UIViewController"), second = try g.make("UIViewController")
        try cpu.write(storage+16,2,8)
        try cpu.write(storage+32,first,8)
        try cpu.write(storage+40,second,8)
        let array = try g.bridgeObjectArray(storage)
        try cpu.write(storage+32,second,8)
        XCTAssertEqual(g.collection.arrays[array],[first,second])
        try cpu.write(storage+40,0,8)
        XCTAssertThrowsError(try g.bridgeObjectArray(storage))
        try cpu.write(storage+16,3,8)
        XCTAssertThrowsError(try g.bridgeObjectArray(storage))
        XCTAssertThrowsError(try g.bridgeObjectArray(owner))
        try cpu.write(empty+16,1,8)
        XCTAssertThrowsError(try g.bridgeObjectArray(empty))
    }

    func testReadOnlyGuestDescriptors() throws {
        let g = try guest(), cpu = g.cpu
        let buffer = try cpu.reserve(32)
        let file = "/App/tmp/data"
        g.collection.files[file] = Data([1,2,3])
        func openFile(_ path:String,_ flags:Int = 0) throws -> Int {
            let slot = try cpu.reserve(path.utf8.count+1)
            for (i,b) in path.utf8CString.enumerated() { try cpu.write(slot+i,Int(b),1) }
            cpu.x[0] = slot
            cpu.x[1] = flags
            try g.dispatch("_open")
            return cpu.x[0]
        }
        func readFile(_ fd:Int,_ n:Int) throws -> Int {
            cpu.x[0] = fd
            cpu.x[1] = buffer
            cpu.x[2] = n
            try g.dispatch("_read")
            return cpu.x[0]
        }
        XCTAssertEqual(try openFile("/etc/hosts"),0xffffffff)
        XCTAssertEqual(try openFile("/App/../file"),0xffffffff)
        XCTAssertEqual(try openFile(file,1),0xffffffff)
        XCTAssertEqual(try openFile(file,0x100000),0xffffffff)
        let fd = try openFile(file,0x1000000)
        XCTAssertEqual(fd,3)
        for channel in [1,2,fd] {
            cpu.x[0] = channel
            cpu.x[1] = buffer
            cpu.x[2] = 8
            try g.dispatch("_write")
            XCTAssertEqual(cpu.x[0],channel == fd ? -1 : 8)
        }
        XCTAssertEqual(g.collection.files[file],Data([1,2,3]))
        XCTAssertEqual(try readFile(fd,2),2)
        XCTAssertEqual(try cpu.read(buffer,2),513)
        XCTAssertEqual(try readFile(fd,2),1)
        XCTAssertEqual(try cpu.read(buffer,1),3)
        XCTAssertEqual(try readFile(fd,2),0)
        cpu.x[0] = fd
        try g.dispatch("_close")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try readFile(fd,1),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),9)
        let device = try openFile("/dev/urandom")
        try cpu.write(buffer+9,37,1)
        XCTAssertEqual(try readFile(device,9),9)
        XCTAssertEqual(try cpu.read(buffer+9,1),37)
        XCTAssertEqual(try readFile(device,1048577),-1)
        XCTAssertEqual(try readFile(openFile("/App/tmp"),4),-1)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),21)
        XCTAssertEqual(try readFile(openFile("/dev/null"),8),0)
    }

    func testGuestMutexAttributes() throws {
        let g = try guest(), cpu = g.cpu
        let attr = try cpu.reserve(16), lock = try cpu.reserve(64), out = try cpu.reserve(8)
        func call(_ op:String,_ id:Int,_ arg:Int = 0) throws -> Int {
            cpu.x[0] = id
            cpu.x[1] = arg
            try g.dispatch("_pthread_mutex"+op)
            return cpu.x[0]
        }
        XCTAssertEqual(try call("attr_init",attr),0)
        XCTAssertEqual(try call("attr_settype",attr,3),22)
        XCTAssertEqual(try call("attr_gettype",attr,out),0)
        XCTAssertEqual(try cpu.read(out,4),0)
        for mode in [1,2] {
            XCTAssertEqual(try call("attr_settype",attr,mode),0)
            XCTAssertEqual(try call("attr_gettype",attr,out),0)
            XCTAssertEqual(try cpu.read(out,4),mode)
            XCTAssertEqual(try call("_init",lock,attr),0)
            XCTAssertEqual(try call("attr_settype",attr,0),0)
            XCTAssertEqual(try call("_lock",lock),0)
            XCTAssertEqual(try call("_lock",lock),mode == 1 ? 11 : 0)
            if mode == 2 { XCTAssertEqual(try call("_unlock",lock),0) }
            XCTAssertEqual(try call("_unlock",lock),0)
            XCTAssertEqual(try call("_unlock",lock),1)
            XCTAssertEqual(try call("_destroy",lock),0)
        }
        XCTAssertEqual(try call("attr_destroy",attr),0)
        XCTAssertEqual(try call("_init",lock,attr),22)
    }

    func testGuestAccessChecks() throws {
        let g = try guest()
        func access(_ path:String,_ mode:Int) throws -> Int {
            let slot = try g.cpu.reserve(path.utf8.count+1)
            for (i,b) in path.utf8CString.enumerated() { try g.cpu.write(slot+i,Int(b),1) }
            g.cpu.x[0] = slot
            g.cpu.x[1] = mode
            try g.dispatch("_access")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try access("/App/tmp",7),0)
        let file = "/App/tmp/note"
        XCTAssertEqual(try access(file,0),0xffffffff)
        XCTAssertEqual(try g.cpu.read(g.guestErrno,4),2)
        g.collection.files[file] = Data()
        XCTAssertEqual(try access(file,6),0)
        XCTAssertEqual(try access(file,1),0xffffffff)
        XCTAssertEqual(try g.cpu.read(g.guestErrno,4),13)
    }

    func testGuestCStringSplit() throws {
        let g = try guest()
        let buffer = try g.cpu.reserve(32)
        for (i,c) in ",A,,BC".utf8CString.enumerated() { try g.cpu.write(buffer+i,Int(c),1) }
        try g.cpu.write(buffer+8,44,2)
        for (input,expected) in [(buffer,buffer+1),(0,buffer+4),(0,0)] {
            g.cpu.x[0] = input
            g.cpu.x[1] = buffer+8
            g.cpu.x[2] = buffer+16
            try g.dispatch("_strtok_r")
            XCTAssertEqual(g.cpu.x[0],expected)
        }
        XCTAssertEqual(try g.cpu.read(buffer+2,1),0)
    }

    func testOfflineGuestReachability() throws {
        let g = try guest()
        let slot = try g.cpu.reserve(32)
        try g.pathCall("_SCNetworkReachabilityCreateWithAddress",0,slot)
        XCTAssertEqual(g.cpu.x[0],0)
        for (family,size) in [(2,16),(30,28)] {
            try g.cpu.write(slot,size,1)
            try g.cpu.write(slot+1,family,1)
            try g.pathCall("_SCNetworkReachabilityCreateWithAddress",0,slot)
            let ref = g.cpu.x[0]
            XCTAssertNotEqual(ref,0)
            try g.cpu.write(slot+28,0xabcdef01,4)
            try g.pathCall("_SCNetworkReachabilityGetFlags",ref,slot+28)
            XCTAssertEqual(g.cpu.x[0],1)
            XCTAssertEqual(try g.cpu.read(slot+28,4),0)
        }
    }

    func testGuestReachabilityCallbackScheduling() throws {
        var data = Data(count:32)
        // Record (target, flags, info) at x2 and increment the delivery count.
        // The retain function returns info + 8. Release records its argument.
        for var word:UInt32 in [0xf9000040,0xf9000441,0xf9000842,0xf9400c48,
                               0x91000508,0xf9000c48,0xd65f03c0,
                               0x91002000,0xd65f03c0,0xf9001000,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let entry = 4096, queue = 8192
        g.image.segments.append((entry,32,44))
        g.image.imports[queue] = "__dispatch_main_q"
        g.argv = cpu.x[31]
        let address = try cpu.reserve(16)
        try cpu.write(address,16,1)
        try cpu.write(address+1,2,1)
        cpu.x[0] = 0
        cpu.x[1] = address
        try g.dispatch("_SCNetworkReachabilityCreateWithAddress")
        let target = cpu.x[0]
        XCTAssertTrue(target != 0)
        try g.dispatch("_CFRunLoopGetMain")
        let loop = cpu.x[0], mode = try g.make("NSString"), otherMode = try g.make("NSString")
        g.stringValues[mode] = "default"
        g.stringValues[otherMode] = "other"
        let context = try cpu.reserve(40), info = try cpu.reserve(48)+8
        try cpu.write(context+8,info-8,8)
        try cpu.write(context+16,entry+28,8)
        try cpu.write(context+24,entry+36,8)
        try cpu.write(info+8,-1,8)
        func call(_ suffix:String,_ arg:Int,_ second:Int = 0) throws -> Int {
            cpu.x[0] = target
            cpu.x[1] = arg
            cpu.x[2] = second
            try g.dispatch("_SCNetworkReachability"+suffix)
            return cpu.x[0]
        }
        func drain(_ expected:Int) throws {
            try g.drainBlocks()
            XCTAssertEqual(try cpu.read(info+24,8),expected)
        }
        XCTAssertEqual(try call("SetCallback",entry,context),1)
        try drain(0)
        XCTAssertEqual(try call("SetDispatchQueue",queue),1)
        XCTAssertEqual(try call("ScheduleWithRunLoop",loop,mode),0)
        // A failed replacement leaves the already scheduled callback intact.
        try cpu.write(context,1,8)
        try cpu.write(context+8,0,8)
        XCTAssertEqual(try call("SetCallback",entry,context),0)
        XCTAssertEqual(try cpu.read(info+32,8),0)
        XCTAssertEqual(try cpu.read(info+24,8),0)
        try drain(1)
        XCTAssertEqual(try cpu.read(info,8),target)
        XCTAssertEqual(try cpu.read(info+8,8),0)
        XCTAssertEqual(try cpu.read(info+16,8),info)
        try drain(1)
        XCTAssertEqual(try call("SetDispatchQueue",0),1)
        XCTAssertEqual(try call("SetDispatchQueue",queue),1)
        XCTAssertEqual(try call("SetDispatchQueue",0),1)
        try drain(1)

        XCTAssertEqual(try call("ScheduleWithRunLoop",loop,mode),1)
        XCTAssertEqual(try call("SetDispatchQueue",queue),0)
        XCTAssertEqual(try call("UnscheduleFromRunLoop",loop,mode),1)
        try drain(1)
        XCTAssertEqual(try call("ScheduleWithRunLoop",loop,mode),1)
        XCTAssertEqual(try call("UnscheduleFromRunLoop",loop,otherMode),0)
        try drain(2)
        XCTAssertEqual(try call("UnscheduleFromRunLoop",loop,mode),1)
        XCTAssertEqual(try call("SetDispatchQueue",queue),1)
        XCTAssertEqual(try call("SetCallback",0),1)
        XCTAssertEqual(try cpu.read(info+32,8),info)
        try drain(2)
    }

    func testDarwinStaticMutex() throws {
        let g = try guest()
        let lock = try g.cpu.reserve(64)
        func call(_ op:String) throws -> Int {
            g.cpu.x[0] = lock
            try g.dispatch("_pthread_mutex_" + op)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try call("lock"),22)
        XCTAssertTrue(g.mutexDepth[lock] == nil)
        try g.cpu.write(lock,0x32aaaba7,8)
        XCTAssertEqual(try call("lock"),0)
        XCTAssertEqual(try call("trylock"),16)
        XCTAssertEqual(try call("destroy"),16)
        XCTAssertEqual(try call("unlock"),0)
        XCTAssertEqual(try call("destroy"),0)
        XCTAssertEqual(try call("lock"),22)
        XCTAssertTrue(g.mutexDepth[lock] == nil)
        try g.cpu.write(lock,0x32aaaba2,8)
        XCTAssertEqual(try call("trylock"),0)
        XCTAssertEqual(try call("lock"),0)
        XCTAssertEqual(try call("unlock"),0)
        XCTAssertEqual(try call("destroy"),16)
        XCTAssertEqual(try call("unlock"),0)
        XCTAssertEqual(try call("destroy"),0)
    }

    func testGuestSelectorLifetimeAndDispatch() throws {
        let g = try guest()
        let name = try g.make("NSString"), source = try g.cpu.reserve(8)
        g.stringValues[name] = "length"
        for (i,byte) in "length".utf8CString.enumerated() { try g.cpu.write(source+i,Int(byte),1) }
        g.cpu.x[0] = source
        try g.dispatch("_sel_registerName")
        let selector = g.cpu.x[0]
        try g.cpu.write(source,0,1)
        g.cpu.x[0] = name
        try g.dispatch("_NSSelectorFromString")
        XCTAssertEqual(g.cpu.x[0],selector)
        try g.dispatch("_NSStringFromSelector")
        XCTAssertEqual(try g.text(g.cpu.x[0]),"length")
        g.cpu.x[0] = name
        g.cpu.x[1] = selector
        try g.dispatch("_objc_msgSend")
        XCTAssertEqual(g.cpu.x[0],6)
    }

    func testGuestMutableCFString() throws {
        let g = try guest()
        let cpu = g.cpu, buffer = try cpu.reserve(32)
        func call(_ name:String,_ args:Int...) throws -> Int {
            for (i,arg) in args.enumerated() { cpu.x[i] = arg }
            try g.dispatch("_CFString" + name)
            return cpu.x[0]
        }
        let value = "東京"
        for (i,b) in value.utf8CString.enumerated() { try cpu.write(buffer+i,Int(b),1) }
        let result = try call("CreateMutable",0,0)
        _ = try call("AppendCString",result,buffer,0x08000100)
        let copy = try call("CreateCopy",0,result)
        _ = try call("Append",result,copy)
        XCTAssertEqual(try g.text(copy),value)
        XCTAssertEqual(try g.text(result),value+value)
        XCTAssertEqual(try call("GetCString",result,buffer,12,0x08000100),0)
        XCTAssertEqual(try call("GetCString",result,buffer,13,0x08000100),1)
        XCTAssertEqual(try cpu.read(buffer+12,1),0)
        let back = try call("CreateWithCString",0,buffer,0x08000100)
        XCTAssertEqual(try g.text(back),value+value)
    }

    func testLocalCFNotification() throws {
        var data = Data(count:32)
        // Store userInfo into the guest observer context, then return.
        for var op:UInt32 in [0xf9000024,0xd65f03c0] { withUnsafeBytes(of:&op) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        let cpu = g.cpu, slot = try cpu.reserve(8)
        let name = try g.make("NSString")
        g.stringValues[name] = "event"
        try g.dispatch("_CFNotificationCenterGetLocalCenter")
        let center = cpu.x[0]
        func send(_ operation:String,_ args:Int...) throws {
            cpu.x[0] = center
            for (i,arg) in args.enumerated() { cpu.x[i+1] = arg }
            try g.dispatch("_CFNotificationCenter" + operation)
        }
        try send("AddObserver",slot,4096,name,42,0)
        try send("PostNotification",name,43,81,0)
        XCTAssertEqual(try cpu.read(slot,8),0)
        try send("PostNotification",name,42,82,0)
        XCTAssertEqual(try cpu.read(slot,8),82)
        try send("RemoveObserver",slot,name,42)
        try send("PostNotification",name,42,83,0)
        XCTAssertEqual(try cpu.read(slot,8),82)
        try send("AddObserver",slot,4096,name,0,0)
        try g.dispatch("_CFNotificationCenterGetDarwinNotifyCenter")
        let darwin = cpu.x[0]
        XCTAssertTrue(darwin != center && darwin != 0)
        func notify(_ operation:String,_ args:Int...) throws {
            cpu.x[0] = darwin
            for (i,arg) in args.enumerated() { cpu.x[i+1] = arg }
            try g.dispatch("_CFNotificationCenter" + operation)
        }
        try notify("AddObserver",slot,4096,name,9,0)
        try notify("PostNotification",name,88,99,0)
        XCTAssertEqual(try cpu.read(slot,8),0)
        try send("PostNotification",name,88,99,0)
        XCTAssertEqual(try cpu.read(slot,8),99)
        try notify("RemoveEveryObserver",slot)
        try notify("PostNotification",name,88,5,0)
        XCTAssertEqual(try cpu.read(slot,8),99)
        try send("PostNotification",name,88,23,0)
        XCTAssertEqual(try cpu.read(slot,8),23)
    }

    func testGuestHexDigits() throws {
        let g = try guest()
        for c in 0...255 {
            let value = Int(String(UnicodeScalar(c)!),radix:16)
            g.cpu.x[0] = c
            try g.dispatch("_isxdigit")
            XCTAssertEqual(g.cpu.x[0],value == nil ? 0 : 1)
            g.cpu.x[0] = c
            try g.dispatch("_digittoint")
            XCTAssertEqual(g.cpu.x[0],value ?? 0)
        }
    }

    func testGuestLibcRandState() throws {
        let g = try guest()
        let pointer = try g.cpu.reserve(4)
        try g.cpu.write(pointer,1,4)
        g.cpu.x[0] = 1
        try g.dispatch("_srand")
        for value in [16807,282475249,1622650073] {
            try g.dispatch("_rand")
            XCTAssertEqual(g.cpu.x[0],value)
            g.cpu.x[0] = pointer
            try g.dispatch("_rand_r")
            XCTAssertEqual(try g.cpu.read(pointer,4),value)
        }
    }

    func testGuestEmptyFoundationCollectionsAndTime() throws {
        let g = try guest()
        for name in ["NSDictionary","NSArray","NSSet"] {
            for suffix in ["","struct"] {
                g.image.imports[4096] = "___" + name + "0__" + suffix
                XCTAssertEqual(g.type(4096),name)
                XCTAssertTrue(try g.foundation("count",4096,name,0))
                XCTAssertEqual(g.cpu.x[0],0)
            }
        }
        let slot = try g.cpu.reserve(16)
        g.cpu.x[0] = slot
        try g.dispatch("_time")
        XCTAssertEqual(try g.cpu.read(slot,8),g.cpu.x[0])
        g.cpu.x[0] = 6
        try g.dispatch("_clock_gettime_nsec_np")
        let before = g.cpu.x[0]
        g.cpu.x[0] = 6
        g.cpu.x[1] = slot
        try g.dispatch("_clock_gettime")
        let seconds = try g.cpu.read(slot,8), ns = try g.cpu.read(slot+8,8)
        XCTAssertTrue((0..<1_000_000_000).contains(ns))
        XCTAssertTrue(seconds * 1_000_000_000 + ns >= before)
    }

    func testAdjacentImportedCollections() throws {
        let g = try guest()
        g.image.imports = [4096:"__swiftEmptyArrayStorage",4104:"__swiftEmptyDictionarySingleton",
                           4112:"__swiftEmptySetSingleton",4120:"__swiftEmptyArrayStorage"]
        for site in g.image.imports.keys { g.image.relocated[site] = site }
        try g.installEmptyCollections()
        let array = try g.cpu.read(4096,8), dictionary = try g.cpu.read(4104,8), set = try g.cpu.read(4112,8)
        XCTAssertEqual(try g.cpu.read(4120,8),array)
        XCTAssertNotEqual(array,dictionary)
        XCTAssertNotEqual(set,dictionary)
        XCTAssertEqual(try g.cpu.read(array+16,8),0)
        XCTAssertEqual(try g.cpu.read(array+24,8),1)
        XCTAssertEqual(try g.cpu.read(dictionary+16,8),0)
        XCTAssertEqual(try g.cpu.read(dictionary+64,8),~1)
        XCTAssertEqual(try g.cpu.read(set+56,8),~1)
        let bridge = "_$sSD10FoundationE19_bridgeToObjectiveCSo12NSDictionaryCyF"
        g.cpu.x[0] = dictionary
        try g.dispatch(bridge)
        XCTAssertEqual(g.type(g.cpu.x[0]),"NSDictionary")
        XCTAssertEqual(g.collection.dictionaries[g.cpu.x[0]]?.count,0)
        g.cpu.x[0] = array
        XCTAssertThrowsError(try g.dispatch(bridge))
        g.cpu.x[0] = dictionary
        try g.cpu.write(dictionary+16,1,8)
        XCTAssertThrowsError(try g.dispatch(bridge))
    }

    func testOneClassBoundProtocolArgument() throws {
        let g = try guest()
        let arg = try XCTUnwrap(g.objcProtocolArgument("So20SampleViewController_So06UIViewC0CXcG"))
        XCTAssertEqual(arg.name,"SampleViewController")
        XCTAssertEqual(arg.base,"UIViewController")
        XCTAssertNil(g.objcProtocolArgument("So20SampleViewController_So06UIViewZ0CXcG"))
        XCTAssertNil(g.objcProtocolArgument("So5Probe_So1NSObjectCXcG"))
    }

    func testObjCAllocationInstallsStableSwiftClassMetadata() throws {
        let base = 4096, meta = base+128, record = base+192
        var bytes = Data(count:32+320)
        func put(_ offset:Int,_ value:Int,_ width:Int = 8) {
            for i in 0..<width { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (i*8)) }
        }
        put(0,meta)
        put(32,record | 2)
        put(96,base+304)
        put(128+32,base+256)
        put(192+4,8,4)
        put(192+8,16,4)
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,320))
        g.classes[base] = "SwiftReceiver"
        g.classIDs["SwiftReceiver"] = base
        g.cpu.x[0] = base
        try g.dispatch("_objc_alloc")
        let instance = g.cpu.x[0]
        let metadata = try g.cpu.read(instance,8)
        XCTAssertEqual(metadata,base)
        XCTAssertEqual(try g.cpu.read(metadata+96,8),base+304)
        XCTAssertEqual(try g.cpu.read(instance+8,8),0)
        XCTAssertEqual(try g.ro(metadata),record)
        try g.dispatch("_swift_getObjectType")
        let bridged = g.cpu.x[0]
        XCTAssertNotEqual(bridged,metadata)
        g.cpu.x[0] = instance
        g.cpu.x[1] = bridged
        g.cpu.x[2] = 16
        g.cpu.x[3] = 7
        try g.dispatch("_swift_deallocPartialClassInstance")
        XCTAssertNil(g.objects[instance])
        XCTAssertEqual(try g.cpu.read(instance,8),0)
    }

    func testGuestGenericObjCClassDispatch() throws {
        let base = 4096, descriptor = 64, module = 144, pattern = 224, extra = 272
        let methods = 464, selector = 496, implementation = 512
        var data = Data(count:32+864)
        func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
            for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func relative(_ offset:Int,_ target:Int) { put(offset,target-offset) }
        func string(_ offset:Int,_ value:String) {
            for (i,c) in value.utf8.enumerated() { put(offset+i,Int(c),1) }
        }
        // Symbolic reference to a generic class specialized with an ObjC protocol.
        let suffix = "ySo5Probe_pG"
        put(0,1,1)
        relative(1,descriptor)
        string(5,suffix)
        put(544,2,1)
        relative(545,568)
        string(549,suffix)
        let boundSuffix = "ySo5Probe_So8NSObjectCXcG"
        let otherSuffix = "ySo5Probe_So16UIViewControllerCXcG"
        for (pos,argument) in [(704,boundSuffix),(768,otherSuffix)] {
            put(pos,1,1)
            relative(pos+1,descriptor)
            string(pos+5,argument)
        }
        put(568,base+descriptor,8)
        put(descriptor,0x800000d0)
        relative(descriptor+4,module)
        relative(module+8,160)
        string(160,"Sample")
        relative(descriptor+8,176)
        string(176,"Box")
        relative(descriptor+20,192)
        string(192,"So8NSObjectC")
        for (i,n) in [3,13,3,0,11].enumerated() { put(descriptor+24+4*i,n) }
        relative(descriptor+48,pattern)
        for (i,n) in [1,0,1,0].enumerated() { put(descriptor+52+2*i,n,2) }
        put(descriptor+60,0x80,1)
        put(descriptor+64,11) // Empty vtable at word 11.
        // Generic class pattern with class and metaclass read-only records.
        put(pattern+8,1)
        for (i,n) in [5,0,14,0].enumerated() { put(pattern+24+2*i,n,2) }
        relative(pattern+32,extra)
        put(pattern+38,23,2)
        for (record,flags,size) in [(extra+40,0x80,8),(extra+112,0x81,40)] {
            put(record,flags)
            put(record+4,size)
            put(record+8,size)
        }
        put(extra+40+40,base+656,8)
        put(656,1,8)
        put(664,base+576,8)
        put(584,base+680,8)
        string(680,"Probe")
        put(extra+40+32,base+methods,8)
        put(methods,24)
        put(methods+4,1)
        put(methods+8,base+selector,8)
        put(methods+24,base+implementation,8)
        string(selector,"answer")
        put(implementation,0x52800540) // mov w0, #42
        put(implementation+4,0xd65f03c0) // ret

        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,864))
        g.image.imports[base+528] = "_OBJC_CLASS_$_NSObject"
        g.protocolIDs["Probe"] = base+576
        g.image.imports[base+640] = "_swift_isaMask"
        g.image.relocated[base+640] = base+640
        try g.installGuestClassMask()
        let mask = try g.cpu.read(g.cpu.read(base+640,8),8)
        func resolve(_ offset:Int = 0) throws -> Int {
            g.cpu.x[0] = base+offset
            g.cpu.x[1] = 5+suffix.utf8.count
            try g.dispatch("_swift_getTypeByMangledNameInContext2")
            return g.cpu.x[0]
        }
        let metadata = try resolve()
        XCTAssertNotEqual(metadata,0)
        XCTAssertTrue(g.classes[metadata] != nil)
        XCTAssertEqual(try resolve(),metadata)
        XCTAssertEqual(try resolve(544),metadata)
        XCTAssertEqual(metadata & mask,metadata)
        g.cpu.x[0] = 0
        g.cpu.x[1] = metadata+80
        g.cpu.x[2] = base+descriptor
        try g.dispatch("_swift_getGenericMetadata")
        XCTAssertEqual(g.cpu.x[0],metadata)
        XCTAssertEqual(g.cpu.x[1],0)
        try g.dispatch("_objc_alloc")
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0],8),metadata)
        XCTAssertNotEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.objects[g.cpu.x[0]],g.classes[metadata])
        try g.dispatch("_objc_msgSend$answer")
        let entry = g.cpu.continuation ?? 0
        XCTAssertEqual(entry,base+implementation)
        g.cpu.continuation = nil
        try g.cpu.execute(entry,call:g.dispatch)
        XCTAssertEqual(g.cpu.x[0],42)

        g.cpu.x[0] = metadata
        g.cpu.x[1] = 16
        try g.dispatch("_swift_allocObject")
        let object = g.cpu.x[0]
        XCTAssertEqual(g.objects[object],g.classes[metadata])
        let src = try g.cpu.reserve(32), dest = try g.cpu.reserve(8)
        try g.bridgeObject(object,into:src)
        g.image.imports[base+536] = "_$sypN"
        func cast(_ target:Int,flags:Int = 6) throws -> Int {
            g.cpu.x[0] = dest
            g.cpu.x[1] = src
            g.cpu.x[2] = base+536
            g.cpu.x[3] = target
            g.cpu.x[4] = flags
            try g.dispatch("_swift_dynamicCast")
            return g.cpu.x[0]
        }
        XCTAssertEqual(try cast(metadata,flags:0),1)
        XCTAssertEqual(try g.cpu.read(dest,8),object)
        // A separately resolved ObjC protocol existential has its own
        // metadata address but the same guest protocol descriptor.
        let standalone = try g.cpu.reserve(32)
        g.ui.objcExistentials[standalone] = base+576
        XCTAssertEqual(try cast(standalone,flags:0),1)
        XCTAssertEqual(try g.cpu.read(dest,8),object)
        g.cpu.x[0] = metadata
        g.cpu.x[1] = standalone
        try g.dispatch("_swift_dynamicCastMetatype")
        XCTAssertEqual(g.cpu.x[0],metadata)
        let existential = try g.cpu.read(metadata+80,8)
        XCTAssertEqual(try cast(existential),1)
        XCTAssertEqual(try g.cpu.read(dest,8),object)
        let bound = try XCTUnwrap(g.objcGenericClass(reference:base+704,length:5+boundSuffix.utf8.count))
        XCTAssertNotEqual(bound,metadata)
        let constrained = try g.cpu.read(bound+80,8)
        XCTAssertEqual(try g.cpu.read(constrained+8,4),0x40000000)
        XCTAssertEqual(try g.cpu.read(constrained+24,8),(base+576)|1)
        XCTAssertEqual(try cast(constrained),1)
        g.cpu.x[0] = metadata
        g.cpu.x[1] = constrained
        try g.dispatch("_swift_dynamicCastMetatype")
        XCTAssertEqual(g.cpu.x[0],metadata)
        g.image.imports[base+840] = "_OBJC_CLASS_$_UIViewController"
        let other = try XCTUnwrap(g.objcGenericClass(reference:base+768,length:5+otherSuffix.utf8.count))
        let wrongParent = try g.cpu.read(other+80,8)
        XCTAssertEqual(try cast(wrongParent),0)
        try g.cpu.write(dest,77,8)
        g.image.imports[base+544] = "_OBJC_CLASS_$_NSString"
        XCTAssertEqual(try cast(base+544),0)
        XCTAssertEqual(try g.cpu.read(dest,8),77)
        XCTAssertThrowsError(try cast(base+544,flags:1))
        XCTAssertThrowsError(try cast(0))

    }

    func testSwiftProtocolCastLayouts() throws {
        for classOnly in [true,false] {
            let base = 4096
            var data = Data(count:32+512)
            func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
                for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
            }
            put(32,base+128+2,8)
            put(64,base+208,8)
            put(256,32)
            put(288,64+1)
            put(292,208-292)
            put(296,416-296)
            put(352,base+384,8)
            put(384,classOnly ? 3 : 0x10003)
            put(416,base+288,8)
            put(448,2,1)
            put(449,352-449)
            put(453,0x705f,2)
            put(456,1,1)
            put(457,384-457)
            put(461,0x705f,2)
            let g = try UIKitGuest(MachImage(data))
            g.image.segments.append((base,32,512))
            g.image.sections["__swift5_proto"] = (base+256,4)
            g.classes[base] = "Feature"
            g.classIDs["Feature"] = base
            let object = try g.make("Feature")
            let metadata = try g.guestObjectType(object)
            let dest = try g.cpu.reserve(48), src = try g.cpu.reserve(8)
            let size = classOnly ? 16 : 40
            try g.cpu.write(src,object,8)
            try g.cpu.write(dest+size,42,8)
            g.image.imports[base+480] = "_$syXlN"
            g.cpu.x[0] = base+448
            g.cpu.x[1] = 7
            try g.dispatch("_swift_getTypeByMangledNameInContext2")
            let target = g.cpu.x[0]
            XCTAssertEqual(try g.swiftProtocolType(reference:base+456,length:7),target)
            XCTAssertEqual(try g.cpu.read(g.cpu.read(target-8,8)+64,8),size)
            g.cpu.x[0] = dest
            g.cpu.x[1] = src
            g.cpu.x[2] = base+480
            g.cpu.x[3] = target
            g.cpu.x[4] = 6
            try g.dispatch("_swift_dynamicCast")
            XCTAssertEqual(g.cpu.x[0],1)
            XCTAssertEqual(try g.cpu.read(dest,8),object)
            if !classOnly { XCTAssertEqual(try g.cpu.read(dest+24,8),metadata) }
            XCTAssertEqual(try g.cpu.read(dest+size-8,8),base+416)
            XCTAssertEqual(try g.cpu.read(dest+size,8),42)
            g.cpu.x[0] = dest
            g.cpu.x[4] = 14
            try g.dispatch("_swift_dynamicCast")
            XCTAssertEqual(g.cpu.x[0],1)
            XCTAssertEqual(try g.cpu.read(dest+size-8,8),base+416)
            g.cpu.x[0] = dest
            g.cpu.x[4] = 16
            XCTAssertThrowsError(try g.dispatch("_swift_dynamicCast"))
        }
    }

    func testStaticClassConformance() throws {
        var data = Data(count:32+512)
        func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
            for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        let base = 4096
        put(32,base+128+2,8)
        put(64,base+208,8)
        put(256,32)
        put(288,64+1)
        put(292,208-292)
        put(296,400-296)
        put(352,base+384,8)
        put(400,base+288,8)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,512))
        g.image.sections["__swift5_proto"] = (base+256,4)
        g.classes[base] = "Feature"
        g.classIDs["Feature"] = base
        let object = try g.make("Feature")
        let metadata = try g.guestObjectType(object)
        g.cpu.x[0] = metadata
        g.cpu.x[1] = base+384
        try g.dispatch("_swift_conformsToProtocol2")
        XCTAssertEqual(g.cpu.x[0],base+400)
        XCTAssertEqual(try g.classWitness(metadata:metadata,protocolDescriptor:base+392),0)
        put(300,1<<19)
        let isolated = try UIKitGuest(MachImage(data))
        isolated.image.segments.append((base,32,512))
        isolated.image.sections["__swift5_proto"] = (base+256,4)
        isolated.classes[base] = "Feature"
        isolated.classIDs["Feature"] = base
        XCTAssertEqual(try isolated.classWitness(metadata:base,protocolDescriptor:base+384,prohibitIsolation:true),0)
    }

    func testObjectArrayValueSemantics() throws {
        let g = try guest()
        g.image.imports[4096] = "__swiftEmptyArrayStorage"
        g.image.relocated[4096] = 4096
        try g.installEmptyCollections()
        let address = try g.cpu.reserve(8)
        let original = try g.cpu.read(4096,8)
        try g.cpu.write(address,original,8)
        var previous = original
        for i in 0..<3 {
            g.cpu.x[20] = address
            try g.dispatch("_$sSa034_makeUniqueAndReserveCapacityIfNotB0yyFyXl_Ts5")
            g.cpu.x[0] = i
            g.cpu.x[1] = 100+i
            try g.dispatch("_$sSa37_appendElementAssumeUniqueAndCapacity_03newB0ySi_xntFyXl_Ts5")
            let storage = try g.cpu.read(address,8)
            XCTAssertEqual(try g.cpu.read(previous+16,8),i)
            XCTAssertEqual(try g.cpu.read(storage+16,8),i+1)
            XCTAssertEqual(try g.cpu.read(storage+32+i*8,8),100+i)
            XCTAssertEqual(try g.cpu.read(storage+32,8),100)
            previous = storage
        }
        XCTAssertThrowsError(try g.copyObjectArray(at:address,minimum:4097))
    }

    func testGuestStringHashing() throws {
        let g = try guest()
        let slot = try g.cpu.reserve(80)
        let pair = try g.encodeString("index")
        g.cpu.x[8] = slot
        g.cpu.x[0] = 0
        try g.dispatch("_$ss6HasherV5_seedABSi_tcfC")
        g.cpu.x[0] = slot
        g.cpu.x[1] = pair.0
        g.cpu.x[2] = pair.1
        try g.dispatch("_$sSS4hash4intoys6HasherVz_tF")
        g.cpu.x[20] = slot
        g.cpu.x[0] = 0
        try g.dispatch("_$ss6HasherV8finalizeSiyF")
        var native = Hasher()
        "index".hash(into:&native)
        XCTAssertEqual(g.cpu.x[0],native.finalize())
    }

    func testGuestDictionaryLayout() throws {
        let g = try guest()
        let metadata = try g.make("test")
        XCTAssertThrowsError(try g.allocateDictionary(metadata,capacity:1))
        g.ui.dictionaryLayouts[metadata] = .stringArray
        let p = try g.allocateDictionary(metadata,capacity:1)
        XCTAssertEqual(try g.cpu.read(p+16,8),0)
        XCTAssertEqual(try g.cpu.read(p+24,8),1)
        XCTAssertEqual(try g.cpu.read(p+32,1),1)
        XCTAssertEqual(try g.cpu.read(p+48,8),p+72)
        XCTAssertEqual(try g.cpu.read(p+56,8),p+104)
        XCTAssertEqual(try g.cpu.read(p+64,8),~3)
        XCTAssertThrowsError(try g.allocateDictionary(metadata,capacity:4097))
    }

    func testNamedLockAndMapEnumeration() throws {
        let g = try guest()
        let lock = try g.make("NSRecursiveLock")
        let label = try g.make("NSString")
        g.stringValues[label] = "worker"
        XCTAssertTrue(try g.foundation("setName:",lock,"NSRecursiveLock",label))
        XCTAssertTrue(try g.foundation("name",lock,"NSRecursiveLock",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"worker")
        let map = try g.make("NSMapTable")
        g.cpu.x[3] = label
        XCTAssertTrue(try g.foundation("setObject:forKey:",map,"NSMapTable",lock))
        XCTAssertTrue(try g.foundation("keyEnumerator",map,"NSMapTable",0))
        let iterator = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("nextObject",iterator,"NSEnumerator",0))
        XCTAssertEqual(g.cpu.x[0],label)
        XCTAssertTrue(try g.foundation("nextObject",iterator,"NSEnumerator",0))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestReverseObjectEnumerator() throws {
        let g = try guest()
        let array = try g.make("NSArray")
        let a = try g.make("NSObject"), b = try g.make("NSObject"), c = try g.make("NSObject")
        g.collection.arrays[array] = [a,b,c]
        XCTAssertTrue(try g.foundation("reverseObjectEnumerator",array,"NSArray",0))
        let iterator = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("nextObject",iterator,"NSEnumerator",0))
        XCTAssertEqual(g.cpu.x[0],c)
        XCTAssertTrue(try g.foundation("allObjects",iterator,"NSEnumerator",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[b,a])
        XCTAssertTrue(try g.foundation("nextObject",iterator,"NSEnumerator",0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.collection.arrays[array],[a,b,c])
    }

    func testGuestMutableStringReplacement() throws {
        let g = try guest()
        let source = try g.make("NSString"), pattern = try g.make("NSString"), replacement = try g.make("NSString")
        g.stringValues[source] = "🚉abc/ABC/abc"
        g.stringValues[pattern] = "abc"
        g.stringValues[replacement] = "駅"
        let kind = "NSMutableString", replace = "replaceOccurrencesOfString:withString:options:range:"
        XCTAssertTrue(try g.foundation("stringWithString:",0,kind,source))
        let target = g.cpu.x[0]
        XCTAssertEqual(g.type(target),kind)
        g.cpu.x[3] = replacement
        g.cpu.x[4] = 1 // Case insensitive.
        g.cpu.x[5] = "🚉".utf16.count
        g.cpu.x[6] = "abc/ABC".utf16.count
        XCTAssertTrue(try g.foundation(replace,target,kind,pattern))
        XCTAssertEqual(g.cpu.x[0],2)
        XCTAssertEqual(try g.text(target),"🚉駅/駅/abc")
        XCTAssertEqual(try g.text(source),"🚉abc/ABC/abc")
        g.cpu.x[6] = "駅/駅/abc".utf16.count + 1
        XCTAssertThrowsError(try g.foundation(replace,target,kind,pattern))
        XCTAssertEqual(try g.text(target),"🚉駅/駅/abc")
    }

    func testGuestUTF8PercentEscapes() throws {
        let g = try guest()
        let source = try g.make("NSString"), decode = "stringByReplacingPercentEscapesUsingEncoding:"
        g.stringValues[source] = "%E6%9D%B1%E4%BA%AC%20%2B%25"
        XCTAssertTrue(try g.foundation(decode,source,"NSString",4))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"東京 +%")
        XCTAssertThrowsError(try g.foundation(decode,source,"NSString",1))
        g.stringValues[source] = "%ZZ"
        XCTAssertTrue(try g.foundation(decode,source,"NSString",4))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestURLQueryItemRoundTrip() throws {
        let g = try guest()
        let kind = "NSURLComponents", item = "NSURLQueryItem"
        func string(_ value:String) throws -> Int {
            let id = try g.make("NSString")
            g.stringValues[id] = value
            return id
        }
        XCTAssertTrue(try g.foundation("componentsWithString:",0,kind,string("https://example.invalid")))
        let parts = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("setPath:",parts,kind,string("/a b/駅")))
        let pairs:[(String,String?)] = [("q","東京 & A"),("q",""),("flag",nil)]
        let list = try g.make("NSArray")
        var refs = [Int]()
        for (name,value) in pairs {
            g.cpu.x[3] = try value.map(string) ?? 0
            XCTAssertTrue(try g.foundation("queryItemWithName:value:",0,item,string(name)))
            refs.append(g.cpu.x[0])
        }
        g.collection.arrays[list] = refs
        XCTAssertTrue(try g.foundation("setQueryItems:",parts,kind,list))
        XCTAssertTrue(try g.foundation("URL",parts,kind,0))
        let url = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("absoluteString",url,"NSURL",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"https://example.invalid/a%20b/%E9%A7%85?q=%E6%9D%B1%E4%BA%AC%20%26%20A&q=&flag")
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation("componentsWithURL:resolvingAgainstBaseURL:",0,kind,url))
        let parsed = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("path",parsed,kind,0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"/a b/駅")
        XCTAssertTrue(try g.foundation("queryItems",parsed,kind,0))
        let items = g.collection.arrays[g.cpu.x[0]] ?? []
        XCTAssertEqual(items.count,pairs.count)
        for (ref,pair) in zip(items,pairs) {
            XCTAssertTrue(try g.foundation("name",ref,item,0))
            XCTAssertEqual(try g.text(g.cpu.x[0]),pair.0)
            XCTAssertTrue(try g.foundation("value",ref,item,0))
            if let value = pair.1 {
                XCTAssertNotEqual(g.cpu.x[0],0)
                XCTAssertEqual(try g.text(g.cpu.x[0]),value)
            } else { XCTAssertEqual(g.cpu.x[0],0) }
        }
    }

    func testGuestEmptyDataAndNumberStrings() throws {
        let g = try guest()
        for kind in ["NSData","NSMutableData"] {
            g.cpu.x[0] = try g.make(kind)
            try g.dispatch("_objc_alloc_init")
            let result = g.cpu.x[0]
            XCTAssertEqual(g.collection.data[result],Data())
            XCTAssertTrue(try g.foundation("length",result,kind,0))
            XCTAssertEqual(g.cpu.x[0],0)
        }
        for (name,input,expected) in [("numberWithInt:",0xffffffff,"-1"),("numberWithUnsignedLongLong:",-1,"18446744073709551615"),("numberWithBool:",1,"1"),("numberWithDouble:",0,"1.25")] {
            g.cpu.fp[0] = Int(Double(1.25).bitPattern)
            XCTAssertTrue(try g.foundation(name,0,"NSNumber",input))
            XCTAssertTrue(try g.foundation("stringValue",g.cpu.x[0],"NSNumber",0))
            XCTAssertEqual(try g.text(g.cpu.x[0]),expected)
        }
    }

    func testGuestURLComponentsCopyAndValidation() throws {
        let g = try guest()
        let kind = "NSURLComponents", original = "https://example.invalid/start?q=1"
        XCTAssertTrue(try g.foundation("componentsWithString:",0,kind,g.make(original)))
        let parts = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("copy",parts,kind,0))
        let copy = g.cpu.x[0], port = try g.make("NSNumber")
        XCTAssertNotEqual(copy,parts)
        g.collection.numbers[port] = 8080
        XCTAssertTrue(try g.foundation("setPort:",copy,kind,port))
        XCTAssertTrue(try g.foundation("setPath:",copy,kind,g.make("/changed")))
        XCTAssertTrue(try g.foundation("setQueryItems:",copy,kind,0))
        XCTAssertTrue(try g.foundation("string",parts,kind,0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),original)
        for invalid in [-1,65536] {
            g.collection.numbers[port] = invalid
            XCTAssertThrowsError(try g.foundation("setPort:",copy,kind,port))
        }
        XCTAssertThrowsError(try g.foundation("setPercentEncodedPath:",copy,kind,g.make("/bad%4")))
        XCTAssertThrowsError(try g.foundation("setPercentEncodedQuery:",copy,kind,g.make("q=%ZZ")))
        XCTAssertTrue(try g.foundation("string",copy,kind,0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"https://example.invalid:8080/changed")
        XCTAssertThrowsError(try g.foundation("setQueryItems:",copy,kind,port))
        XCTAssertThrowsError(try g.foundation("setPercentEncodedPath:",copy,kind,g.make("/bad?x")))
        XCTAssertTrue(try g.foundation("setPercentEncodedPath:",copy,kind,g.make("/a%20b/%2F")))
        XCTAssertTrue(try g.foundation("setPercentEncodedQuery:",copy,kind,g.make("q=%26?")))
        XCTAssertTrue(try g.foundation("string",copy,kind,0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"https://example.invalid:8080/a%20b/%2F?q=%26?")
    }

    func testArrayKeyLookupAndSetOperations() throws {
        let g = try guest()
        let a = try g.make("NSDictionary"), b = try g.make("NSDictionary")
        let name = try g.make("NSString"), other = try g.make("NSString")
        g.stringValues[name] = "Match"
        g.stringValues[other] = "Match"
        g.collection.dictionaries[a] = ["stitle":name]
        let array = try g.make("NSArray")
        g.collection.arrays[array] = [a,b]
        let key = try g.make("title")
        XCTAssertTrue(try g.foundation("valueForKey:",array,"NSArray",key))
        let result = g.cpu.x[0]
        XCTAssertNotEqual(g.ui.nullObject,0)
        XCTAssertEqual(g.collection.arrays[result],[name,g.ui.nullObject])
        let set = try g.make("NSMutableSet")
        g.collection.arrays[set] = [other]
        XCTAssertTrue(try g.foundation("setWithArray:",0,"NSSet",result))
        let rhs = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("intersectsSet:",set,"NSMutableSet",rhs))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("unionSet:",set,"NSMutableSet",rhs))
        XCTAssertEqual(g.collection.arrays[set],[other,g.ui.nullObject])
        XCTAssertTrue(try g.foundation("minusSet:",set,"NSMutableSet",rhs))
        XCTAssertEqual(g.collection.arrays[set],[])
    }

    func testGuestPredicateBlockArguments() throws {
        var data = Data(count:32)
        // Return (x1 == captured object at [x0+32]) && (x2 == nil).
        for var word:UInt32 in [0xf9401008,0xca010108,0xaa020108,0x52800000,0xb5000048,0x52800020,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,28))
        let cpu = g.cpu, wanted = try g.make("NSObject"), other = try g.make("NSObject")
        let block = try cpu.reserve(56)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,wanted,8)
        try cpu.write(block+48,40,8)
        XCTAssertTrue(try g.foundation("predicateWithBlock:",0,"NSPredicate",block))
        let predicate = cpu.x[0]
        try cpu.write(block+32,0,8) // Only the copied block retains the capture.
        cpu.x[3] = try g.make("NSDictionary")
        XCTAssertTrue(try g.foundation("evaluateWithObject:substitutionVariables:",predicate,"NSPredicate",wanted))
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertTrue(try g.foundation("evaluateWithObject:",predicate,"NSPredicate",wanted))
        XCTAssertEqual(cpu.x[0],1)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [other,wanted,other]
        XCTAssertTrue(try g.foundation("filteredArrayUsingPredicate:",list,"NSArray",predicate))
        XCTAssertEqual(g.collection.arrays[cpu.x[0]],[wanted])
        XCTAssertEqual(g.collection.arrays[list],[other,wanted,other])
    }

    func testNextTransitionForFixedAndRegionalTimeZones() throws {
        let g = try guest(), kind = "NSTimeZone"
        let zone = try g.make(kind), start = try g.make("NSDate")
        let instant = Date(timeIntervalSince1970:1704067200)
        g.collection.dates[start] = instant.timeIntervalSinceReferenceDate
        let fixed = try XCTUnwrap(TimeZone(secondsFromGMT:32400))
        let regional = try XCTUnwrap(TimeZone(identifier:"America/New_York"))
        for tz in [fixed,regional] {
            g.collection.timeZones[zone] = tz
            XCTAssertTrue(try g.foundation("nextDaylightSavingTimeTransitionAfterDate:",zone,kind,start))
            let result = g.cpu.x[0]
            if let next = tz.nextDaylightSavingTimeTransition(after:instant) {
                XCTAssertEqual(g.type(result),"NSDate")
                XCTAssertEqual(g.collection.dates[result],next.timeIntervalSinceReferenceDate)
            } else { XCTAssertEqual(result,0) }
            XCTAssertTrue(try g.foundation("daylightSavingTimeOffsetForDate:",zone,kind,start))
            XCTAssertEqual(Double(bitPattern:UInt64(bitPattern:Int64(g.cpu.fp[0]))),tz.daylightSavingTimeOffset(for:instant))
        }
        g.collection.timeZones[zone] = fixed
        XCTAssertTrue(try g.foundation("secondsFromGMTForDate:",zone,kind,0))
        XCTAssertEqual(g.cpu.x[0],32400)
        XCTAssertThrowsError(try g.foundation("secondsFromGMTForDate:",zone,kind,999))
        XCTAssertThrowsError(try g.foundation("nextDaylightSavingTimeTransitionAfterDate:",zone,kind,0))
    }

    func testTimeZoneAbbreviationAndUnknownValue() throws {
        let g = try guest(), name = try g.make("NSString")
        g.stringValues[name] = "GMT"
        XCTAssertTrue(try g.foundation("timeZoneWithAbbreviation:",0,"NSTimeZone",name))
        let zone = g.cpu.x[0]
        XCTAssertEqual(g.type(zone),"NSTimeZone")
        XCTAssertTrue(try g.foundation("secondsFromGMT",zone,"NSTimeZone",0))
        XCTAssertEqual(g.cpu.x[0],0)
        g.stringValues[name] = "NOT-A-ZONE"
        XCTAssertTrue(try g.foundation("timeZoneWithAbbreviation:",0,"NSTimeZone",name))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGlobalBlockKeysKeepPointerIdentity() throws {
        let g = try guest(), cpu = g.cpu
        let keys = try cpu.reserve(16), values = try cpu.reserve(16)
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        for i in 0..<2 {
            let block = 8192+32*i
            g.image.imports[block] = "__NSConcreteGlobalBlock"
            try cpu.write(keys+8*i,block,8)
            try cpu.write(values+8*i,i == 0 ? first : second,8)
        }
        cpu.x[3] = keys
        cpu.x[4] = 2
        XCTAssertTrue(try g.foundation("dictionaryWithObjects:forKeys:count:",0,"NSDictionary",values))
        let dict = cpu.x[0]
        XCTAssertTrue(try g.foundation("objectForKey:",dict,"NSDictionary",8192))
        XCTAssertEqual(cpu.x[0],first)
        XCTAssertTrue(try g.foundation("objectForKey:",dict,"NSDictionary",8224))
        XCTAssertEqual(cpu.x[0],second)
        XCTAssertTrue(try g.foundation("allKeys",dict,"NSDictionary",0))
        XCTAssertEqual(g.collection.arrays[cpu.x[0]]?.sorted(),[8192,8224])
    }

    func testArrayRemovesAllMatchesAndPreservesOrder() throws {
        let g = try guest(), list = try g.make("NSMutableArray")
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        let x = try g.make("NSString"), y = try g.make("NSString")
        g.stringValues[x] = "hello"
        g.stringValues[y] = "hello"
        g.collection.arrays[list] = [a,y,x,x,b,y]
        XCTAssertTrue(try g.foundation("removeObjectIdenticalTo:",list,"NSMutableArray",x))
        XCTAssertEqual(g.collection.arrays[list],[a,y,b,y])
        XCTAssertTrue(try g.foundation("removeObject:",list,"NSMutableArray",x))
        XCTAssertEqual(g.collection.arrays[list],[a,b])
        XCTAssertTrue(try g.foundation("removeObject:",list,"NSMutableArray",a))
        XCTAssertEqual(g.collection.arrays[list],[b])
    }

    func testAllKeysMatchingByIdentityOrValue() throws {
        let g = try guest()
        let dict = try g.make("NSMutableDictionary"), item = try g.make("NSObject")
        let value = try g.make("NSString"), same = try g.make("NSString")
        g.stringValues[value] = "abc"
        g.stringValues[same] = "abc"
        g.collection.dictionaries[dict] = ["sone":item,"stwo":value,"sthree":same]
        func keys(_ match:Int) throws -> [String] {
            let ok = try g.foundation("allKeysForObject:",dict,g.type(dict),match)
            XCTAssertTrue(ok)
            return try XCTUnwrap(g.collection.arrays[g.cpu.x[0]]).map { try g.text($0) }.sorted()
        }
        XCTAssertEqual(try keys(item),["one"])
        XCTAssertEqual(try keys(same),["three","two"])
        XCTAssertEqual(try keys(g.make("NSObject")),[])
        XCTAssertEqual(g.collection.dictionaries[dict]?.count,3)
    }

    func testGuestVariadicDictionary() throws {
        let g = try guest()
        let first = try g.make("first"), second = try g.make("second"), extra = try g.make("extra")
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        // Darwin ARM64 passes only the first value as a fixed argument.
        g.cpu.x[3] = extra
        for (index,ref) in [first,b,second,0,extra,a,0].enumerated() {
            try g.cpu.write(g.cpu.x[31]+8*index,ref,8)
        }
        XCTAssertTrue(try g.foundation("dictionaryWithObjectsAndKeys:",0,"NSDictionary",a))
        XCTAssertEqual(g.collection.dictionaries[g.cpu.x[0]],["sfirst":a,"ssecond":b])
        XCTAssertTrue(try g.foundation("dictionaryWithObjectsAndKeys:",0,"NSDictionary",0))
        XCTAssertEqual(g.collection.dictionaries[g.cpu.x[0]],[:])
    }

    func testGuestPreferredLocalizations() throws {
        let g = try guest()
        let options = try g.make("NSArray"), preferences = try g.make("NSArray")
        g.collection.arrays[options] = [try g.make("ja"),try g.make("en")]
        for (tag,expected) in [("en-US","en"),("ja-JP","ja")] {
            g.collection.arrays[preferences] = [try g.make(tag)]
            g.cpu.x[3] = preferences
            XCTAssertTrue(try g.foundation("preferredLocalizationsFromArray:forPreferences:",0,"NSBundle",options))
            let first = g.collection.arrays[g.cpu.x[0]]?.first ?? 0
            XCTAssertEqual(try g.text(first),expected)
        }
    }

    func testGuestFixedTimeZoneOffsets() throws {
        let g = try guest()
        let date = try g.make("NSDate")
        g.collection.dates[date] = 0
        for offset in [9*3600,-19800] {
            XCTAssertTrue(try g.foundation("timeZoneForSecondsFromGMT:",0,"NSTimeZone",offset))
            let zone = g.cpu.x[0]
            XCTAssertTrue(try g.foundation("secondsFromGMT",zone,"NSTimeZone",0))
            XCTAssertEqual(g.cpu.x[0],offset)
            XCTAssertTrue(try g.foundation("secondsFromGMTForDate:",zone,"NSTimeZone",date))
            XCTAssertEqual(g.cpu.x[0],offset)
        }
    }

    func testGuestSortDescriptorPriorityAndMutation() throws {
        let g = try guest()
        func row(_ section:String,_ rank:Int) throws -> Int {
            let item = try g.make("NSDictionary")
            let title = try g.make("NSString"), number = try g.make("NSNumber")
            g.stringValues[title] = section
            g.collection.numbers[number] = rank
            g.collection.dictionaries[item] = ["ssection":title,"srank":number]
            return item
        }
        let a = try row("B",99), b = try row("A",2), c = try row("A",10), d = try row("A",10)
        let source = try g.make("NSMutableArray")
        g.collection.arrays[source] = [a,b,c,d]
        let kind = "NSSortDescriptor", section = try g.make("section"), rank = try g.make("rank")
        g.cpu.x[3] = 1
        XCTAssertTrue(try g.foundation("sortDescriptorWithKey:ascending:",0,kind,section))
        let first = g.cpu.x[0], second = try g.make(kind)
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation("initWithKey:ascending:",second,kind,rank))
        XCTAssertEqual(g.cpu.x[0],second)
        XCTAssertTrue(try g.foundation("key",second,kind,0))
        XCTAssertEqual(g.cpu.x[0],rank)
        XCTAssertTrue(try g.foundation("ascending",first,kind,0))
        XCTAssertEqual(g.cpu.x[0],1)
        let descriptors = try g.make("NSArray")
        g.collection.arrays[descriptors] = [first,second]
        XCTAssertTrue(try g.foundation("sortedArrayUsingDescriptors:",source,"NSMutableArray",descriptors))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[c,d,b,a])
        XCTAssertEqual(g.collection.arrays[source],[a,b,c,d])
        XCTAssertTrue(try g.foundation("sortUsingDescriptors:",source,"NSMutableArray",descriptors))
        XCTAssertEqual(g.collection.arrays[source],[c,d,b,a])
    }

    func testGuestComponentsJoinedByString() throws {
        let g = try guest()
        let list = try g.make("NSArray"), separator = try g.make("NSString")
        let label = try g.make("NSString"), number = try g.make("NSNumber")
        g.stringValues[separator] = "・"
        g.stringValues[label] = "新潟"
        g.collection.numbers[number] = -21
        let join = "componentsJoinedByString:"
        g.collection.arrays[list] = []
        XCTAssertTrue(try g.foundation(join,list,"NSArray",separator))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"")
        g.collection.arrays[list] = [label,number]
        let expected = "新潟・-21"
        g.cpu.remainingTransfer = expected.utf8.count
        XCTAssertTrue(try g.foundation(join,list,"NSArray",separator))
        XCTAssertEqual(try g.text(g.cpu.x[0]),expected)
        XCTAssertEqual(g.cpu.remainingTransfer,0)
        XCTAssertThrowsError(try g.foundation(join,list,"NSArray",separator))
    }

    func testGuestNestedDictionaryEquality() throws {
        let g = try guest()
        let left = try g.make("NSDictionary"), right = try g.make("NSMutableDictionary")
        let a = try g.make("NSArray"), b = try g.make("NSMutableArray")
        let title = try g.make("NSString"), copy = try g.make("NSString")
        let first = try g.make("NSNumber"), second = try g.make("NSNumber")
        g.stringValues[title] = "Station"
        g.stringValues[copy] = "Station"
        g.collection.numbers[first] = 7
        g.collection.numbers[second] = 7
        g.collection.arrays[a] = [title,first]
        g.collection.arrays[b] = [copy,second]
        g.collection.dictionaries[left] = ["sitems":a]
        g.collection.dictionaries[right] = ["sitems":b]
        func compare() throws -> Int {
            XCTAssertTrue(try g.foundation("isEqualToDictionary:",left,"NSDictionary",right))
            return g.cpu.x[0]
        }
        XCTAssertEqual(try compare(),1)
        g.collection.numbers[second] = 8
        XCTAssertEqual(try compare(),0)
        g.collection.numbers[second] = 7
        g.collection.arrays[b] = [second,copy]
        XCTAssertEqual(try compare(),0)
        g.collection.arrays[b] = [copy,second]
        g.collection.dictionaries[right] = ["sother":b]
        XCTAssertEqual(try compare(),0)
    }

    func testObjectiveCxxFieldConstruction() throws {
        var data = Data(count:32+256)
        func put(_ offset:Int,_ n:Int,_ width:Int = 8) {
            for i in 0..<width { data[32+offset+i] = UInt8(truncatingIfNeeded:n >> (8*i)) }
        }
        put(32,4096+64)
        put(64,4,4)
        put(68,8,4)
        put(72,16,4)
        put(96,4096+144)
        put(144,24,4)
        put(148,1,4)
        put(152,4096+192)
        put(168,4096+224)
        for (index,byte) in ".cxx_construct".utf8.enumerated() { put(192+index,Int(byte),1) }
        // mov x8,#1; str x8,[x0,#8]; ret
        put(224,0xd2800028,4)
        put(228,0xf9000408,4)
        put(232,0xd65f03c0,4)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,256))
        g.classes[4096] = "Model"
        g.classIDs["Model"] = 4096
        g.cpu.x[0] = 4096
        g.cpu.x[8] = 100
        try g.dispatch("_class_createInstance")
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0]+8,8),1)
        XCTAssertEqual(g.cpu.x[8],100)
    }

    func testConditionLock() throws {
        let g = try guest()
        let kind = "NSConditionLock"
        let id = try g.make(kind)
        XCTAssertTrue(try g.foundation("initWithCondition:",id,kind,0))
        XCTAssertTrue(try g.foundation("tryLockWhenCondition:",id,kind,1))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("lockWhenCondition:",id,kind,0))
        XCTAssertTrue(try g.foundation("unlockWithCondition:",id,kind,1))
        XCTAssertThrowsError(try g.foundation("lockWhenCondition:",id,kind,0))
        XCTAssertTrue(try g.foundation("tryLockWhenCondition:",id,kind,1))
        XCTAssertEqual(g.cpu.x[0],1)
    }

    func testConditionWaitExecutesBackgroundSignal() throws {
        var data = Data(count:32)
        // Load a captured lock, acquire it and unlock it with condition 1.
        for var word:UInt32 in [0xa9bf7bf3,0xf9401013,0xaa1303e0,0x94000006,0xaa1303e0,
                               0xd2800022,0xa8c17bf3,0x14000003,0xd503201f] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,36))
        g.image.imports[4132] = "_objc_msgSend$lock"
        g.image.imports[4136] = "_objc_msgSend$unlockWithCondition:"
        let cpu = g.cpu
        let lock = try g.make("NSConditionLock")
        let block = try cpu.reserve(64)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,lock,8)
        try cpu.write(block+48,40,8)
        g.queues[2000] = "worker"
        cpu.x[0] = 2000
        cpu.x[1] = block
        try g.dispatch("_dispatch_async")
        cpu.x[19] = 42
        cpu.pc = 120
        let sp = cpu.x[31]
        XCTAssertTrue(try g.foundation("lockWhenCondition:",lock,"NSConditionLock",1))
        XCTAssertEqual(cpu.x[19],42)
        XCTAssertEqual(cpu.pc,120)
        XCTAssertEqual(cpu.x[31],sp)
        XCTAssertEqual(g.currentQueue,0)
        XCTAssertEqual(g.attributes[lock]?["condition"],1)
        XCTAssertEqual(g.attributes[lock]?["held"],1)
    }

    func testGuestStringsAndDefaults() throws {
        let runtime = try guest()
        for string in ["", "日本語", "Niigata Station", "A longer string in the guest"] {
            let pair = try runtime.encodeString(string)
            XCTAssertEqual(try runtime.swiftString(pair.0,pair.1),string)
        }
        let key = try runtime.make("test-key")
        let defaults = try runtime.make("NSUserDefaults")
        runtime.cpu.x[3] = key
        XCTAssertTrue(try runtime.foundation("setInteger:forKey:",defaults,"NSUserDefaults",42))
        XCTAssertTrue(try runtime.foundation("synchronize",defaults,"NSUserDefaults",0))
        XCTAssertEqual(runtime.cpu.x[0],1)
        XCTAssertTrue(try runtime.foundation("integerForKey:",defaults,"NSUserDefaults",key))
        XCTAssertEqual(runtime.cpu.x[0],42)
        let other = try guest()
        let otherKey = try other.make("test-key")
        let otherDefaults = try other.make("NSUserDefaults")
        XCTAssertTrue(try other.foundation("integerForKey:",otherDefaults,"NSUserDefaults",otherKey))
        XCTAssertEqual(other.cpu.x[0],0)
    }

    func testAllocationAndInvalidDestination() throws {
        let runtime = try guest()
        let p = try runtime.cpu.reserve(65)
        try runtime.cpu.write(p+64,123,1)
        XCTAssertEqual(try runtime.cpu.read(p+64,1),123)
        try runtime.cpu.release(p)
        XCTAssertThrowsError(try runtime.cpu.release(p))
        XCTAssertThrowsError(try runtime.cpu.reserve(-1))
        XCTAssertThrowsError(try runtime.cpu.reserve(Int.max))
        XCTAssertThrowsError(try runtime.swiftCall("_$ss018_bridgeAnyObjectToB0yypyXlSgF"))
    }

    func testObjectWitnessTableIsNotTheNextImport() throws {
        let g = try guest()
        g.image.imports = [4096:"_$sBOWV",4104:"_OBJC_METACLASS_$_NSObject",4112:"_$sBOWV",4120:"_$sBoWV"]
        for p in g.image.imports.keys { g.image.relocated[p] = p }
        try g.installAnyMetadata()
        let table = try g.cpu.read(4096,8)
        XCTAssertNotEqual(table,4096)
        XCTAssertEqual(try g.cpu.read(4112,8),table)
        XCTAssertEqual(try g.cpu.read(4104,8),4104)
        XCTAssertEqual(try g.cpu.read(table+64,8),8)
        let native = try g.cpu.read(4120,8)
        XCTAssertNotEqual(native,table)
        for t in [native,table] {
            let storage = try g.cpu.reserve(16)
            try g.cpu.write(storage,42,8)
            g.cpu.x[0] = storage+8
            g.cpu.x[1] = storage
            try g.cpu.execute(g.cpu.read(t+16,8),call:g.dispatch)
            XCTAssertEqual(try g.cpu.read(storage+8,8),42)
            g.cpu.x[0] = storage
            try g.cpu.execute(g.cpu.read(t+8,8),call:g.dispatch)
            XCTAssertEqual(try g.cpu.read(storage+8,8),42)
        }
    }

    func testGuestAnyAddressPointsAndDynamicType() throws {
        let g = try guest(), cpu = g.cpu
        g.image.imports = [4096:"_$syXlN",4104:"_$sypN",4112:"_$sytN",4120:"_$sypN"]
        for slot in g.image.imports.keys { g.image.relocated[slot] = slot }
        try g.installAnyMetadata()
        let any = try cpu.read(4104,8)+8
        let anyObject = try cpu.read(4096,8)+8
        XCTAssertEqual(try cpu.read(4120,8)+8,any)
        XCTAssertNotEqual(any,4112)
        XCTAssertNotEqual(any,anyObject)
        XCTAssertEqual(try cpu.read(any,8),0x303)
        XCTAssertEqual(try cpu.read(any+8,4),0x80000000)
        XCTAssertEqual(try cpu.read(anyObject+8,4),0)
        let vwt = try cpu.read(any-8,8)
        XCTAssertEqual(try cpu.read(vwt+64,8),32)
        let payload = try cpu.reserve(64)
        let obj = try g.make("NSString")
        for value in [obj,0] {
            try g.bridgeObject(value,into:payload)
            cpu.x[0] = payload+32
            cpu.x[1] = payload
            try cpu.execute(cpu.read(vwt+16,8),call:g.dispatch)
            cpu.x[0] = payload+32
            cpu.x[1] = any
            try g.dispatch("_$ss38_bridgeAnythingNonVerbatimToObjectiveCyyXlxnlF")
            if value != 0 { XCTAssertEqual(cpu.x[0],value) }
            else { XCTAssertEqual(g.type(cpu.x[0]),"NSNull") }
        }
        cpu.x[0] = payload
        cpu.x[1] = 4112
        XCTAssertThrowsError(try g.dispatch("_$ss38_bridgeAnythingNonVerbatimToObjectiveCyyXlxnlF"))
    }

    func testNilBridgeAndCopy() throws {
        let guest = try guest()
        let cpu = guest.cpu
        let address = try cpu.reserve(64)
        try cpu.write(address,99,8)
        cpu.x[8] = address
        try guest.dispatch("_$ss018_bridgeAnyObjectToB0yypyXlSgF")
        let metadata = try cpu.read(address+24,8)
        XCTAssertNotEqual(metadata,0)
        XCTAssertEqual(try cpu.read(metadata,8),0x202)
        XCTAssertEqual(try cpu.read(address,8),0)
        let table = try cpu.read(metadata-8,8)
        XCTAssertEqual(try cpu.read(table+64,8),8)
        let dest = address+32
        try cpu.write(dest,123,8)
        cpu.x[0] = dest
        cpu.x[1] = address
        try cpu.execute(cpu.read(table+16,8),call:guest.dispatch)
        XCTAssertEqual(try cpu.read(dest,8),0)
        cpu.x[0] = dest
        try cpu.execute(cpu.read(table+88,8),call:guest.dispatch)
        XCTAssertEqual(cpu.x[0],1)
        cpu.x[0] = dest
        cpu.x[1] = metadata
        try guest.dispatch("_$ss27_bridgeAnythingToObjectiveCyyXlxlF")
        XCTAssertEqual(guest.type(cpu.x[0]),"NSNull")
        #if canImport(ObjectiveC)
        let native = Swift._bridgeAnyObjectToAny(nil)
        XCTAssertTrue((native as AnyObject) is NSNull)
        XCTAssertEqual(ObjectIdentifier(type(of:native)),ObjectIdentifier(Optional<AnyObject>.self))
        #endif
    }

    func testIndexedVectorStores() throws {
        var data = Data(count:32)
        // movi v0.16b,#0 ; str q0,[x3,#32]! ; stp q0,q0,[x0,#48] ; ret
        let instructions:[UInt32] = [0x4f00e400,0x3c820c60,0xad018000,0xd65f03c0]
        for var word in instructions { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let guest = try UIKitGuest(MachImage(data))
        guest.image.segments.append((4096,32,16))
        let cpu = guest.cpu
        let dst = try cpu.reserve(96)
        cpu.x[0] = dst
        cpu.x[3] = dst
        for i in stride(from:0,to:96,by:8) { try cpu.write(dst+i,208,8) }
        try cpu.execute(4096,call:guest.dispatch)
        XCTAssertEqual(cpu.x[3],dst+32)
        for i in stride(from:0,to:96,by:8) {
            XCTAssertEqual(try cpu.read(dst+i,8),(32..<80).contains(i) ? 0 : 208)
        }
    }

    func testGlobalPageBoundary() throws {
        var data = Data(count:32)
        data.append(Data(repeating:0xaa,count:16))
        let runtime = try UIKitGuest(MachImage(data))
        runtime.image.segments.append((4088,32,16))
        runtime.image.sections["__data"] = (4088,16)
        try runtime.cpu.write(4094,0xff001234,4)
        XCTAssertEqual(try runtime.cpu.read(4093,6),0xaaff001234aa)
        XCTAssertEqual(try runtime.image.load(4093,6),0xaaaaaaaaaaaa)
        XCTAssertThrowsError(try runtime.cpu.write(4103,1,2))
    }

    func testAnonymousGuardsAndPartialUnmap() throws {
        let runtime = try guest(), cpu = runtime.cpu, page = 16384
        let hint = 0x123400000
        cpu.x.replaceSubrange(0...5,with:[hint,page*3,0,0x1052,-1,0])
        XCTAssertThrowsError(try runtime.dispatch("_mmap"))
        cpu.x.replaceSubrange(0...5,with:[hint,page*3,0,0x1042,0xff000000,0])
        try runtime.dispatch("_mmap")
        let start = cpu.x[0], middle = start+page
        XCTAssertNotEqual(start,hint)
        XCTAssertGreaterThanOrEqual(start,cpu.heapBase)
        XCTAssertThrowsError(try cpu.read(start,1))
        XCTAssertThrowsError(try cpu.write(middle,42,1))
        XCTAssertThrowsError(try cpu.resize(start,1))
        XCTAssertThrowsError(try cpu.release(start))
        cpu.x.replaceSubrange(0...2,with:[middle,page,3])
        try runtime.dispatch("_mprotect")
        XCTAssertEqual(cpu.x[0],0)
        try cpu.write(middle,42,1)
        XCTAssertThrowsError(try cpu.write(middle+page-1,1,2))
        XCTAssertThrowsError(try cpu.read(middle-1,2))
        cpu.x.replaceSubrange(0...2,with:[middle,page,1])
        try runtime.dispatch("_mprotect")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try cpu.read(middle,1),42)
        XCTAssertThrowsError(try cpu.write(middle,2,1))
        cpu.x[0] = middle
        try runtime.dispatch("_munmap")
        XCTAssertThrowsError(try cpu.read(middle,1))
        cpu.x.replaceSubrange(0...2,with:[start,page*3,3])
        try runtime.dispatch("_mprotect")
        XCTAssertEqual(cpu.x[0],-1)
        XCTAssertThrowsError(try cpu.read(start,1))
        cpu.x.replaceSubrange(0...2,with:[start,page,3])
        try runtime.dispatch("_mprotect")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try cpu.read(start,4),0)
        XCTAssertThrowsError(try cpu.read(start+page*2,1))
    }

    func testAnonymousMemoryAdviceRespectsRangeAndAccess() throws {
        let runtime = try guest(), cpu = runtime.cpu, page = 16384
        let p = try cpu.mapAnonymous(page*2,3)
        func advise(_ address:Int,_ size:Int,_ advice:Int) throws -> Int {
            cpu.x.replaceSubrange(0...2,with:[address,size,advice])
            try runtime.dispatch("_madvise")
            return cpu.x[0]
        }
        try cpu.write(p,7,4)
        try cpu.write(p+page,8,4)
        XCTAssertEqual(try advise(p,page,8),0)
        XCTAssertEqual(try cpu.read(p,4),7)
        XCTAssertEqual(try advise(p+1,page,5),-1)
        XCTAssertEqual(try advise(p,page,99),-1)
        XCTAssertEqual(try advise(p,Int.max,5),-1)
        XCTAssertEqual(try advise(p,page*3,7),-1)
        XCTAssertTrue(cpu.changeAnonymousPages(p+page,page,1))
        XCTAssertEqual(try advise(p,page*2,7),-1)
        XCTAssertEqual(try cpu.read(p,4),7)
        XCTAssertEqual(try advise(p,page,7),0)
        XCTAssertEqual(try cpu.read(p,4),0)
        XCTAssertEqual(try cpu.read(p+page,4),8)
        XCTAssertTrue(cpu.changeAnonymousPages(p,page,-1))
        XCTAssertEqual(try advise(p,page,8),-1)
    }

    func testErrorEqualityUsesDomainCodeAndUserInfo() throws {
        let g = try guest()
        func error(_ domain:String,_ code:Int,_ info:Int = 0) throws -> Int {
            let name = try g.make("NSString")
            g.stringValues[name] = domain
            g.cpu.x[3] = code
            g.cpu.x[4] = info
            XCTAssertTrue(try g.foundation("errorWithDomain:code:userInfo:",0,"NSError",name))
            return g.cpu.x[0]
        }
        func equal(_ lhs:Int,_ rhs:Int) throws -> Bool {
            XCTAssertTrue(try g.foundation("isEqual:",lhs,"NSError",rhs))
            return g.cpu.x[0] == 1
        }
        let a = try error("NSURLErrorDomain",-1008)
        let dict = try g.make("NSDictionary")
        let b = try error("NSURLErrorDomain",-1008,dict)
        XCTAssertTrue(try equal(a,b))
        XCTAssertFalse(try equal(a,error("NSCocoaErrorDomain",-1008)))
        XCTAssertFalse(try equal(a,error("NSURLErrorDomain",-1009)))
        XCTAssertFalse(try equal(a,0))
        XCTAssertFalse(try equal(a,dict))
        g.collection.dictionaries[dict] = ["detail":try g.modelText("offline")]
        XCTAssertFalse(try equal(a,b))
        let other = try g.make("NSDictionary")
        g.collection.dictionaries[other] = ["detail":try g.modelText("offline")]
        XCTAssertTrue(try equal(b,error("NSURLErrorDomain",-1008,other)))
    }

    func testThreadPortRoundTripAndSendReferences() throws {
        let g = try guest(), cpu = g.cpu
        func lookup(_ handle:Int) throws -> Int {
            cpu.x[0] = handle
            try g.dispatch("_pthread_mach_thread_np")
            return cpu.x[0]
        }
        XCTAssertEqual(try lookup(0),0)
        XCTAssertEqual(try lookup(123),0)
        try g.dispatch("_pthread_self")
        let main = try lookup(cpu.x[0])
        XCTAssertNotEqual(main,0)
        XCTAssertNotEqual(main,g.guestTask.name)
        XCTAssertEqual(try lookup(1),main)
        XCTAssertEqual(g.guestTask.ports[main]?.sends,1)
        try g.dispatch("_mach_thread_self")
        XCTAssertEqual(cpu.x[0],main)
        XCTAssertEqual(g.guestTask.ports[main]?.sends,2)
        cpu.x[0] = g.guestTask.name
        cpu.x[1] = main
        try g.dispatch("_mach_port_deallocate")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(g.guestTask.ports[main]?.sends,1)
        let worker = GuestThread(44,2,16384,false)
        g.scheduler.workers[44] = worker
        let port = try lookup(44)
        XCTAssertNotEqual(port,main)
        XCTAssertNotEqual(port,0)
        try g.dispatch("_pthread_from_mach_thread_np")
        XCTAssertEqual(cpu.x[0],44)
        worker.result = 0
        g.guestTask.endThread(44)
        XCTAssertEqual(try lookup(44),0)
        cpu.x[0] = port
        try g.dispatch("_pthread_from_mach_thread_np")
        XCTAssertEqual(cpu.x[0],0)
    }

    func testSharedMutexReadAndWriteOwnership() throws {
        let g = try guest(), cpu = g.cpu, pointer = try cpu.reserve(256)
        let second = GuestThread(22,2,16384,false), third = GuestThread(33,3,16384,false)
        @discardableResult
        func call(_ suffix:String,_ thread:GuestThread? = nil) throws -> Int {
            g.scheduler.active = thread
            defer { g.scheduler.active = nil }
            cpu.x[0] = pointer
            try g.dispatch("__ZNSt3__119__shared_mutex_base"+suffix)
            return cpu.x[0]
        }
        XCTAssertThrowsError(try call("4lockEv"))
        try call("C1Ev")
        try call("11lock_sharedEv")
        XCTAssertEqual(try call("15try_lock_sharedEv",second),1)
        XCTAssertEqual(try call("8try_lockEv",third),0)
        XCTAssertThrowsError(try call("13unlock_sharedEv",third))
        try call("13unlock_sharedEv")
        XCTAssertEqual(try call("8try_lockEv",third),0)
        try call("13unlock_sharedEv",second)
        XCTAssertEqual(try call("8try_lockEv",third),1)
        XCTAssertEqual(try call("15try_lock_sharedEv",second),0)
        XCTAssertThrowsError(try call("6unlockEv"))
        XCTAssertThrowsError(try call("D1Ev"))
        try call("6unlockEv",third)
        try call("4lockEv")
        try call("6unlockEv")
        try call("D1Ev")
        XCTAssertThrowsError(try call("11lock_sharedEv"))
    }

    func testPatternFillRepeatsAndTruncatesOnByteBoundaries() throws {
        let g = try guest(), cpu = g.cpu, src = try cpu.reserve(16)
        for i in 0..<16 { try cpu.write(src+i,i+1,1) }
        for width in [4,8,16] {
            let dest = try cpu.reserve(48)
            cpu.x.replaceSubrange(0...2,with:[dest+1,src,35])
            let remaining = cpu.remainingTransfer
            try g.dispatch("_memset_pattern"+String(width))
            XCTAssertEqual(cpu.remainingTransfer,remaining-35)
            for i in 0..<35 { XCTAssertEqual(try cpu.read(dest+1+i,1),1+i%width) }
            XCTAssertEqual(try cpu.read(dest,1),0)
            XCTAssertEqual(try cpu.read(dest+36,1),0)
        }
        cpu.x.replaceSubrange(0...2,with:[0,0,0])
        try g.dispatch("_memset_pattern16")
        cpu.x[2] = cpu.remainingTransfer+1
        XCTAssertThrowsError(try g.dispatch("_memset_pattern16"))
    }

    func testPosixAlignedAllocation() throws {
        let g = try guest(), cpu = g.cpu
        let out = try cpu.reserve(8)
        func allocate(_ alignment:Int,_ bytes:Int) throws -> Int {
            cpu.x.replaceSubrange(0...2,with:[out,alignment,bytes])
            try g.dispatch("_posix_memalign")
            return cpu.x[0]
        }
        try cpu.write(out,42,8)
        XCTAssertEqual(try allocate(4,16),22)
        XCTAssertEqual(try allocate(24,16),22)
        XCTAssertEqual(try allocate(16,Int.max),12)
        XCTAssertEqual(try allocate(16,-1),12)
        XCTAssertEqual(try cpu.read(out,8),42)
        for alignment in [8,64,16384,65536] {
            XCTAssertEqual(try allocate(alignment,17),0)
            let address = try cpu.read(out,8)
            XCTAssertEqual(address % alignment,0)
            XCTAssertGreaterThanOrEqual(cpu.allocationSize(address),17)
            try cpu.write(address+16,55,1)
            XCTAssertEqual(try cpu.read(address+16,1),55)
            cpu.x[0] = address
            try g.dispatch("_free")
            XCTAssertEqual(cpu.allocationSize(address),0)
        }
    }

    func testAnonymousRegion() throws {
        let runtime = try guest()
        let cpu = runtime.cpu
        cpu.x[0] = 0
        cpu.x[1] = 16500
        cpu.x[2] = 3
        cpu.x[3] = 0x1002
        cpu.x[4] = -1
        cpu.x[5] = 0
        try runtime.dispatch("_mmap")
        let region = cpu.x[0]
        XCTAssertEqual(region % 16384,0)
        XCTAssertEqual(try cpu.read(region+32760,8),0)
        try runtime.dispatch("_munmap")
        cpu.x[0] = region
        XCTAssertThrowsError(try runtime.dispatch("_munmap"))
        cpu.x[0] = 0
        cpu.x[2] = 7
        XCTAssertThrowsError(try runtime.dispatch("_mmap"))
    }

    func testImportedErrorDomainsCanBeCopiedFromNSError() throws {
        let g = try guest()
        for domain in ["NSPOSIXErrorDomain","NSCocoaErrorDomain","NSURLErrorDomain","NSOSStatusErrorDomain","NSMachErrorDomain"] {
            g.image.imports[4096] = "_" + domain
            g.cpu.x[3] = 45
            g.cpu.x[4] = 0
            XCTAssertTrue(try g.foundation("errorWithDomain:code:userInfo:",0,"NSError",4096))
            XCTAssertTrue(try g.foundation("domain",g.cpu.x[0],"NSError",0))
            XCTAssertEqual(g.type(g.cpu.x[0]),"NSString")
            XCTAssertTrue(try g.foundation("copy",g.cpu.x[0],"NSString",0))
            XCTAssertEqual(try g.text(g.cpu.x[0]),domain)
        }
    }

    func testLocalizedErrorUsesTheImportedFoundationDescriptionKey() throws {
        let g = try guest()
        g.image.imports[4096] = "_NSLocalizedDescriptionKey"
        g.image.imports[4104] = "_NSLocalizedFailureReasonErrorKey"
        XCTAssertEqual(try g.text(4096),"NSLocalizedDescription")
        XCTAssertEqual(try g.text(4104),"NSLocalizedFailureReason")
        let value = try g.make("NSString"), domain = try g.make("NSString")
        g.stringValues[value] = "Local error"
        g.stringValues[domain] = "Tests"
        g.cpu.x[3] = 4096
        XCTAssertTrue(try g.foundation("dictionaryWithObject:forKey:",0,"NSDictionary",value))
        g.cpu.x[4] = g.cpu.x[0]
        g.cpu.x[3] = 7
        XCTAssertTrue(try g.foundation("errorWithDomain:code:userInfo:",0,"NSError",domain))
        let error = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("localizedDescription",error,"NSError",0))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"Local error")
    }

    func testGuestKeychainIsUnavailableAndClearsOnlyResultSlots() throws {
        let g = try guest()
        g.image.imports[4096] = "_kSecAttrService"
        XCTAssertEqual(g.type(4096),"NSString")
        XCTAssertEqual(try g.text(4096),"kSecAttrService")
        let out = try g.cpu.reserve(16)
        try g.cpu.write(out+8,170,8)
        for op in ["_SecItemCopyMatching","_SecItemAdd","_SecItemUpdate","_SecItemDelete"] {
            try g.cpu.write(out,99,8)
            g.cpu.x[0] = 1
            g.cpu.x[1] = out
            try g.dispatch(op)
            XCTAssertEqual(Int32(truncatingIfNeeded:g.cpu.x[0]),-25291)
            XCTAssertEqual(try g.cpu.read(out,8),op == "_SecItemCopyMatching" || op == "_SecItemAdd" ? 0 : 99)
            XCTAssertEqual(try g.cpu.read(out+8,8),170)
        }
    }

    func testGuestLogsReadTheCorrectArgumentsAndDiscardTheMessage() throws {
        let g = try guest()
        let format = try g.make("NSString")
        g.stringValues[format] = "%d"
        let arg = try g.cpu.reserve(8)
        try g.cpu.write(arg,42,8)
        let sp = g.cpu.x[31]
        try g.cpu.write(sp,17,8)
        g.cpu.x[0] = format
        g.cpu.x[1] = 0
        g.cpu.x[3] = 9000
        try g.dispatch("_NSLog")
        XCTAssertEqual(g.cpu.x[3],9000)
        g.cpu.x[0] = format
        g.cpu.x[1] = arg
        g.cpu.x[31] = 0
        try g.dispatch("_NSLogv")
        g.cpu.x[31] = sp
        XCTAssertEqual(g.cpu.frameworkCalls["_NSLog"],1)
        XCTAssertEqual(g.cpu.frameworkCalls["_NSLogv"],1)
        XCTAssertTrue(!g.stringValues.values.contains("42") && !g.stringValues.values.contains("17"))
    }

    func testGuestCFStringFormatArguments() throws {
        let g = try guest()
        let cpu = g.cpu, format = try g.make("NSString")
        g.stringValues[format] = "%s %.2f%% %.3d %.3s"
        let label = try cpu.reserve(16)
        for (i,byte) in "東京".utf8CString.enumerated() {
            try cpu.write(label+i,Int(byte),1)
        }
        // Darwin uses SP for variadics and x3 for the explicit va_list.
        let list = try cpu.reserve(32)
        for (base,number) in [(cpu.x[31],12.5),(list,3.25)] {
            try cpu.write(base,label,8)
            try cpu.write(base+8,Int(bitPattern:UInt(number.bitPattern)),8)
            try cpu.write(base+16,-7,8)
            try cpu.write(base+24,label,8)
        }
        for (symbol,expected) in [("_CFStringCreateWithFormat","東京 12.50% -007 東"),
                                  ("_CFStringCreateWithFormatAndArguments","東京 3.25% -007 東")] {
            cpu.x[0] = 0
            cpu.x[1] = 0
            cpu.x[2] = format
            cpu.x[3] = list
            try g.dispatch(symbol)
            let result = cpu.x[0]
            XCTAssertEqual(try g.text(result),expected)
            try g.dispatch("_CFStringGetLength")
            XCTAssertEqual(cpu.x[0],expected.utf16.count)
            cpu.x[0] = result
            cpu.x[1] = 0x08000100
            try g.dispatch("_CFStringGetCStringPtr")
            try g.dispatch("_strlen")
            XCTAssertEqual(cpu.x[0],expected.utf8.count)
        }
    }

    func testGuestCFStringFormatLimits() throws {
        let g = try guest()
        let format = try g.make("NSString"), options = try g.make("NSDictionary")
        for symbol in ["_CFStringCreateWithFormat","_CFStringCreateWithFormatAndArguments"] {
            g.cpu.x[0] = 0
            g.cpu.x[1] = options
            g.cpu.x[2] = format
            g.cpu.x[3] = g.cpu.x[31]
            g.stringValues[format] = "%.2f"
            XCTAssertThrowsError(try g.dispatch(symbol))
            g.cpu.x[1] = 0
            g.stringValues[format] = "%.513f"
            XCTAssertThrowsError(try g.dispatch(symbol))
        }
    }

    func testGuestFormat() throws {
        let runtime = try guest()
        let cpu = runtime.cpu
        let addr = try cpu.reserve(128)
        for (i,c) in "%s-%d%%".utf8.enumerated() { try cpu.write(addr+i,Int(c),1) }
        try cpu.write(addr+32,65,1)
        try cpu.write(addr+64,addr+32,8)
        try cpu.write(addr+72,-42,8)
        try runtime.formatGuestString(addr+96,addr,addr+64)
        XCTAssertEqual(cpu.x[0],6)
        let result = try cpu.read(addr+96,8)
        XCTAssertEqual(try (0..<7).map { try cpu.read(result+$0,1) },[65,45,45,52,50,37,0])
    }

    func testLazyClassInitialization() throws {
        // Synthetic ObjC class and metaclass with a single +initialize.
        var data = Data(count:32+512)
        func store(_ offset:Int,_ value:Int,_ bytes:Int = 8) {
            for i in 0..<bytes { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        let base = 4096
        store(0,base+64)
        store(64+32,base+128)
        store(128+32,base+192)
        store(192,24,4)
        store(196,1,4)
        store(200,base+256)
        store(216,base+320)
        for (i,c) in "initialize".utf8.enumerated() { store(256+i,Int(c),1) }
        // ldr w8,[x0,#48]; add w8,w8,#1; str w8,[x0,#48]; ret
        for (i,word) in [0xb9403008,0x11000508,0xb9003008,0xd65f03c0].enumerated() {
            store(320+i*4,word,4)
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,512))
        g.image.sections["__data"] = (base,64)
        g.classes[base] = "Example"
        g.classIDs["Example"] = base
        g.metaOwners[base+64] = base
        g.cpu.x[0] = base
        g.cpu.x[1] = 91
        g.cpu.x[8] = 123
        try g.dispatch("_objc_opt_class")
        try g.dispatch("_objc_opt_class")
        XCTAssertEqual(try g.cpu.read(base+48,4),1)
        XCTAssertEqual(g.cpu.x[1],91)
        XCTAssertEqual(g.cpu.x[8],123)
        let list = try g.copyMethods(base+64,base+56)
        XCTAssertEqual(try g.cpu.read(base+56,4),1)
        XCTAssertEqual(try g.cpu.read(list,8),base+200)
        XCTAssertEqual(try g.cpu.read(list+8,8),0)
        XCTAssertEqual(g.methodHandles[base+200]?.entry,base+320)
        for marker in [55,77] {
            g.cpu.x[1] = marker
            XCTAssertNil(try g.lookupMethod(base+192,"missing"))
            XCTAssertEqual(g.cpu.x[1],marker)
            XCTAssertEqual(try g.lookupMethod(base+192,"initialize"),base+320)
            XCTAssertEqual(g.cpu.x[1],base+256)
        }
        g.classes[base+64] = "ExampleMeta"
        g.addedMethods["ExampleMeta"] = ["initialize":base+400]
        XCTAssertEqual(try g.method(base+64,"initialize"),base+400)
    }

    func testDefaultsDomains() throws {
        let g = try guest()
        let key = try g.make("sample-key")
        func defaults(_ name:String) throws -> Int {
            let object = try g.make("NSUserDefaults")
            let suite = try g.make(name)
            XCTAssertTrue(try g.foundation("initWithSuiteName:",object,"NSUserDefaults",suite))
            return object
        }
        let a = try defaults("example.one")
        let b = try defaults("example.one")
        let c = try defaults("example.two")
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("setInteger:forKey:",a,"NSUserDefaults",7))
        XCTAssertTrue(try g.foundation("integerForKey:",b,"NSUserDefaults",key))
        XCTAssertEqual(g.cpu.x[0],7)
        XCTAssertTrue(try g.foundation("integerForKey:",c,"NSUserDefaults",key))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testImageClassBridgeRoundTrip() throws {
        let g = try guest()
        // The class record is now read when the first instance is made.
        g.image.relocated = [4104:0,4128:8192]
        g.image.segments.append((8192,0,32))
        g.classIDs["SampleProvider"] = 4096
        g.classes[4096] = "SampleProvider"
        let value = try g.make("SampleProvider")
        let dest = try g.cpu.reserve(32)
        try g.bridgeObject(value,into:dest)
        let metadata = try g.cpu.read(dest+24,8)
        XCTAssertNotEqual(metadata,4096)
        XCTAssertEqual(g.type(metadata),"SampleProvider")
        let table = try g.cpu.read(metadata-8,8)
        XCTAssertEqual(try g.cpu.read(table+64,8),8)
        g.cpu.x[0] = dest
        g.cpu.x[1] = metadata
        try g.dispatch("_$ss27_bridgeAnythingToObjectiveCyyXlxlF")
        XCTAssertEqual(g.cpu.x[0],value)
    }

    func testBlockByrefSharingAndLastDispose() throws {
        var data = Data(count:32)
        // Copy helper returns. Dispose helper stores its cell address in a marker
        // via ldr x9,[x0,#40], str x0,[x9], ret.
        for var word:UInt32 in [0xd65f03c0,0xf9401409,0xf9000120,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,16))
        let cpu = g.cpu
        let stack = cpu.low+32, slots = try cpu.reserve(16), marker = try cpu.reserve(8)
        try cpu.write(stack+8,stack,8)
        try cpu.write(stack+16,1<<25,4)
        try cpu.write(stack+20,56,4)
        try cpu.write(stack+24,4096,8)
        try cpu.write(stack+32,4100,8)
        try cpu.write(stack+40,marker,8)
        try cpu.write(stack+48,42,8)
        for destination in [slots,slots+8] {
            cpu.x[0] = destination
            cpu.x[1] = stack
            cpu.x[2] = 8
            try g.dispatch("__Block_object_assign")
        }
        let a = try cpu.read(slots,8), b = try cpu.read(slots+8,8)
        XCTAssertNotEqual(a,stack)
        XCTAssertEqual(try cpu.read(stack+8,8),a)
        XCTAssertEqual(try cpu.read(a+8,8),a)
        XCTAssertEqual(a,b)
        XCTAssertEqual(try cpu.read(a+48,8),42)
        try cpu.write(b+48,73,8)
        XCTAssertEqual(try cpu.read(a+48,8),73)
        for field in [stack,a,b] {
            XCTAssertEqual(try cpu.read(marker,8),0)
            cpu.x[0] = field
            cpu.x[1] = 8
            try g.dispatch("__Block_object_dispose")
        }
        XCTAssertEqual(try cpu.read(marker,8),a)
        XCTAssertThrowsError(try cpu.release(a))
    }

    func testMalformedBlockByrefSize() throws {
        let g = try guest()
        let cpu = g.cpu, stack = g.cpu.low+32, slot = try g.cpu.reserve(8)
        try cpu.write(stack+8,stack,8)
        try cpu.write(slot,77,8)
        for (flags,size) in [(0,23),(1<<25,39),(0,4097)] {
            try cpu.write(stack+16,flags,4)
            try cpu.write(stack+20,size,4)
            cpu.x[0] = slot
            cpu.x[1] = stack
            cpu.x[2] = 8
            XCTAssertThrowsError(try g.dispatch("__Block_object_assign"))
            XCTAssertEqual(try cpu.read(stack+8,8),stack)
            XCTAssertEqual(try cpu.read(slot,8),77)
        }
    }

    func testGuestNumberObjCType() throws {
        let g = try guest()
        let number = try g.make("NSNumber")
        let cases:[(String,Int,Int,UInt8)] = [
            ("numberWithLong:",-100,0,UInt8(ascii:"q")),
            ("numberWithUnsignedShort:",65535,0,UInt8(ascii:"S")),
            ("numberWithChar:",0xff,0,UInt8(ascii:"c")),
            ("numberWithInt:",0xfffffffe,0,UInt8(ascii:"i")),
            ("numberWithUnsignedLongLong:",1<<40,0,UInt8(ascii:"Q")),
            ("numberWithFloat:",0,Int(Float(1.5).bitPattern),UInt8(ascii:"f")),
            ("numberWithDouble:",0,Int(Double(3.25).bitPattern),UInt8(ascii:"d"))
        ]
        for (selector,integer,fp,code) in cases {
            g.cpu.x[0] = number
            g.cpu.x[2] = integer
            g.cpu.fp[0] = fp
            try g.dispatch("_objc_msgSend$" + selector)
            try g.dispatch("_objc_msgSend$objCType")
            let name = g.cpu.x[0]
            XCTAssertEqual(try g.cpu.read(name,1),Int(code))
            XCTAssertEqual(try g.cpu.read(name+1,1),0)
        }
    }

    func testDynamicBlockImplementation() throws {
        var data = Data(count:32)
        // Return the method receiver passed as the first block parameter.
        for var word:UInt32 in [0xaa0103e0,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        let cpu = g.cpu
        let block = try cpu.reserve(64)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+32,8)
        try cpu.write(block+40,32,8)
        cpu.x[0] = block
        try g.dispatch("_imp_implementationWithBlock")
        let imp = cpu.x[0]
        cpu.x[0] = 1234
        cpu.x[1] = 5678
        try cpu.execute(imp,call:g.dispatch)
        XCTAssertEqual(cpu.x[0],1234)
    }

    func testScheduledRefresh() throws {
        var data = Data(count:32)
        // Move the task into x0, set success, tail-call the guest completion API.
        for var word:UInt32 in [0xaa0103e0,0xd2800022,0x14000002,0xd503201f] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data), info:[
            "BGTaskSchedulerPermittedIdentifiers":["example.refresh"],
            "UIBackgroundModes":["fetch"]])
        g.image.segments.append((4096,32,16))
        g.image.imports[4112] = "_objc_msgSend$setTaskCompletedWithSuccess:"
        let cpu = g.cpu
        let block = try cpu.reserve(64)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+32,8)
        try cpu.write(block+40,32,8)
        let scheduler = "BGTaskScheduler"
        let key = try g.make("example.refresh")
        let unknown = try g.make("example.missing")
        XCTAssertTrue(try g.foundation("sharedScheduler",0,scheduler,0))
        let manager = cpu.x[0]
        cpu.x[3] = 0
        cpu.x[4] = block
        let register = "registerForTaskWithIdentifier:usingQueue:launchHandler:"
        XCTAssertTrue(try g.foundation(register,manager,scheduler,unknown))
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertTrue(try g.foundation(register,manager,scheduler,key))
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertThrowsError(try g.foundation(register,manager,scheduler,key))
        let kind = "BGAppRefreshTaskRequest"
        let request = try g.make(kind)
        XCTAssertTrue(try g.foundation("initWithIdentifier:",request,kind,key))
        let date = try g.make("NSDate")
        g.collection.dates[date] = 100
        XCTAssertTrue(try g.foundation("setEarliestBeginDate:",request,kind,date))
        XCTAssertTrue(try g.foundation("submitTaskRequest:error:",manager,scheduler,request))
        XCTAssertTrue(try g.foundation("cancelTaskRequestWithIdentifier:",manager,scheduler,key))
        XCTAssertEqual(g.background.pending.count,0)
        XCTAssertTrue(try g.foundation("submitTaskRequest:error:",manager,scheduler,request))
        XCTAssertThrowsError(try g.runDueTask(now:Date(timeIntervalSinceReferenceDate:99)))
        try g.runDueTask(now:Date(timeIntervalSinceReferenceDate:101))
        XCTAssertEqual(g.background.results["example.refresh"],true)
        XCTAssertEqual(g.background.active.count,0)
        XCTAssertEqual(g.background.pending.count,0)
    }

    func testFloatingMinMax() throws {
        var data = Data(count:32)
        let words:[UInt32] = [0x1e287800,0x1e626821,0xd65f03c0]
        for var word in words { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,12))
        let cpu = g.cpu
        cpu.fp[0] = Int(Float.nan.bitPattern)
        cpu.fp[8] = Int(Float(1).bitPattern)
        cpu.fp[1] = Int(Double(2).bitPattern)
        cpu.fp[2] = Int(Double(3).bitPattern)
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[0],Int(Float(1).bitPattern))
        XCTAssertEqual(cpu.fp[1],Int(Double(3).bitPattern))
    }

    func testFloatingConversions() throws {
        var data = Data(count:32)
        let words:[UInt32] = [0x9e780001,0x1e390022,0xd65f03c0]
        for var word in words { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,12))
        let cpu = g.cpu
        for (source,expected) in [(Double.nan,0),(Double.infinity,Int.max),(-Double.infinity,Int.min),(-9.9,-9),(1_700_000_000_001.75,1_700_000_000_001)] {
            cpu.fp[0] = Int(truncatingIfNeeded:source.bitPattern)
            cpu.fp[1] = Int(Float.infinity.bitPattern)
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.x[1],expected)
            XCTAssertEqual(cpu.x[2],0xffffffff)
        }
    }

    func testOperationQueue() throws {
        let g = try guest()
        let kind = "NSOperationQueue"
        let queue = try g.make(kind)
        let label = try g.make("NSString")
        g.stringValues[label] = "worker"
        XCTAssertTrue(try g.foundation("setName:",queue,kind,label))
        XCTAssertEqual(g.queues[queue],"worker")
        XCTAssertTrue(try g.foundation("setMaxConcurrentOperationCount:",queue,kind,2))
        XCTAssertTrue(try g.foundation("maxConcurrentOperationCount",queue,kind,0))
        XCTAssertEqual(g.cpu.x[0],2)
        g.inBackgroundBlock = true
        g.currentQueue = queue
        XCTAssertTrue(try g.foundation("currentQueue",queue,kind,0))
        XCTAssertEqual(g.cpu.x[0],queue)
        XCTAssertNotEqual(g.mainOperationQueue,queue)
    }

    func testVersionedQueueWithTarget() throws {
        let g = try guest()
        let cpu = g.cpu
        cpu.x[0] = 0
        try g.dispatch("_dispatch_queue_create")
        let parent = cpu.x[0]
        cpu.x[1] = 14
        cpu.x[2] = 42
        try g.dispatch("_dispatch_queue_set_specific")
        for symbol in ["_dispatch_queue_create_with_target","_dispatch_queue_create_with_target$V2"] {
            cpu.x[0] = 0
            cpu.x[1] = 0
            cpu.x[2] = parent
            try g.dispatch(symbol)
            let child = cpu.x[0]
            XCTAssertEqual(g.attributes[child]?["target"],parent)
            XCTAssertNotEqual(parent,child)
            g.currentQueue = child
            cpu.x[0] = 14
            try g.dispatch("_dispatch_get_specific")
            XCTAssertEqual(cpu.x[0],42)
        }
    }

    func testQueueContextAndGuestStorage() throws {
        let g = try guest()
        let cpu = g.cpu
        let label = try cpu.reserve(8)
        try cpu.write(label,65,1)
        cpu.x[0] = label
        try g.dispatch("_dispatch_queue_create")
        let queue = cpu.x[0]
        XCTAssertEqual(g.queues[queue],"A")
        cpu.x[1] = 99
        cpu.x[2] = 42
        try g.dispatch("_dispatch_queue_set_specific")
        cpu.x[0] = 99
        try g.dispatch("_dispatch_get_specific")
        XCTAssertEqual(cpu.x[0],0)
        g.currentQueue = queue
        cpu.x[0] = 99
        try g.dispatch("_dispatch_get_specific")
        XCTAssertEqual(cpu.x[0],42)
        let process = try g.make("NSProcessInfo")
        XCTAssertTrue(try g.foundation("physicalMemory",process,"NSProcessInfo",0))
        XCTAssertEqual(cpu.x[0],cpu.heapLimit)
        for selector in ["thermalState","isLowPowerModeEnabled"] {
            cpu.x[0] = process
            XCTAssertTrue(try g.foundation(selector,process,"NSProcessInfo",0))
            XCTAssertEqual(cpu.x[0],0)
        }
        let version = try cpu.reserve(24)
        cpu.x[8] = version
        XCTAssertTrue(try g.foundation("operatingSystemVersion",process,"NSProcessInfo",0))
        XCTAssertEqual(try cpu.read(version,8),g.guestOSVersion.majorVersion)
        XCTAssertEqual(try cpu.read(version+8,8),g.guestOSVersion.minorVersion)
        XCTAssertEqual(try cpu.read(version+16,8),g.guestOSVersion.patchVersion)
        let manager = try g.make("NSFileManager")
        XCTAssertTrue(try g.foundation("containerURLForSecurityApplicationGroupIdentifier:",manager,"NSFileManager",label))
        XCTAssertEqual(cpu.x[0],0)
    }

    func testInheritedStorage() throws {
        var data = Data(count:32+256)
        func store(_ offset:Int,_ n:Int,_ width:Int = 8) {
            for i in 0..<width { data[32+offset+i] = UInt8(truncatingIfNeeded:n >> (8*i)) }
        }
        store(32,4096+128)
        store(64+8,4096)
        store(64+32,4096+192)
        store(128+4,8,4)
        store(128+8,68,4)
        store(192+4,8,4)
        store(192+8,8,4)
        let g = UIKitGuest(try MachImage(data))
        g.image.segments.append((4096,32,256))
        g.classes = [4096:"BaseRecord",4160:"ChildRecord"]
        XCTAssertEqual(try g.instanceSize(4160),72)
        g.cpu.x[0] = 4160
        g.cpu.x[1] = 600
        try g.dispatch("_NSAllocateObject")
        let obj = g.cpu.x[0]
        try g.cpu.write(obj+72,99,8)
        XCTAssertEqual(try g.cpu.read(obj+8,8),0)
        XCTAssertEqual(try g.cpu.read(obj+72,8),99)
    }

    func testGuestInstructions() throws {
        var data = Data(count:32)
        let instructions:[UInt32] = [0x9360fd28,0x4e284800,0xd65f03c0]
        for var word in instructions { withUnsafeBytes(of:&word) { data.append(contentsOf:$0) } }
        let guest = try UIKitGuest(MachImage(data))
        guest.image.segments.append((4096,32,12))
        guest.cpu.x[9] = -1
        try guest.cpu.execute(4096,call:guest.dispatch)
        XCTAssertEqual(guest.cpu.x[8],-1)
        XCTAssertEqual(guest.cpu.fp[0],0x6363636363636363)
        XCTAssertEqual(guest.cpu.fpHigh[0],0x6363636363636363)
    }
}
