import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStringBytesTests: XCTestCase {
    func testStringComparisonReturnsSignedComparisonResult() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let left = try g.make("NSString"), right = try g.make("NSString")
        func compare(_ selector:String,_ a:String,_ b:String) throws -> Int {
            g.stringValues[left] = a
            g.stringValues[right] = b
            g.cpu.x[0] = left
            g.cpu.x[2] = right
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        for selector in ["caseInsensitiveCompare:","localizedCaseInsensitiveCompare:"] {
            XCTAssertEqual(try compare(selector,"Regular","REGULAR"),0)
            XCTAssertEqual(try compare(selector,"alpha","Beta"),-1)
            XCTAssertEqual(try compare(selector,"Z","a"),1)
        }
        for selector in ["compare:","localizedCompare:"] {
            XCTAssertEqual(try compare(selector,"abc","abc"),0)
            XCTAssertNotEqual(try compare(selector,"a","A"),0)
        }
        XCTAssertThrowsError(try g.foundation("caseInsensitiveCompare:",left,"NSString",0))
    }

    func testSectionLookupUsesMatchingHeaderSegmentAndFileBackedRange() throws {
        var data = Data(count:208)
        func put(_ offset:Int,_ value:Int) {
            for i in 0..<4 { data[offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func name(_ offset:Int,_ string:String) {
            for (i,b) in string.utf8.enumerated() { data[offset+i] = b }
        }
        put(16,1)
        put(32,0x19)
        put(36,152)
        name(40,"__TEXT")
        put(56,4096)
        put(64,208)
        put(80,208)
        put(96,1)
        name(104,"__example")
        name(120,"__TEXT")
        put(136,4096+192)
        put(144,4)
        put(152,192)
        put(192,0x11223344)
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let size = try cpu.reserve(8)
        func lookup(_ header:Int,_ segment:Int) throws -> Int {
            cpu.x[0] = header
            cpu.x[1] = segment
            cpu.x[2] = 4096+104
            cpu.x[3] = size
            try g.dispatch("_getsectiondata")
            return cpu.x[0]
        }
        XCTAssertEqual(try lookup(4096,4096+40),4096+192)
        XCTAssertEqual(try cpu.read(size,8),4)
        XCTAssertEqual(try cpu.read(cpu.x[0],4),0x11223344)
        try cpu.write(size,99,8)
        XCTAssertEqual(try lookup(4097,4096+40),0)
        XCTAssertEqual(try lookup(4096,4096+104),0)
        XCTAssertEqual(try cpu.read(size,8),99)
        put(144,32)
        let bad = try MachImage(data)
        XCTAssertNil(bad.mappedSection(header:4096,segment:"__TEXT",name:"__example"))
    }

    func testStrstrUsesFirstByteMatchAndHonorsNULAndTransferBudget() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        func bytes(_ value:[UInt8]) throws -> Int {
            let p = try cpu.reserve(value.count+1)
            for (i,b) in value.enumerated() { try cpu.write(p+i,Int(b),1) }
            try cpu.write(p+value.count,0,1)
            return p
        }
        let p = try bytes([0xff,65,65,65,66,0xff,65,65,66,0,67])
        func find(_ value:[UInt8]) throws -> Int {
            cpu.x[0] = p
            cpu.x[1] = try bytes(value)
            try g.dispatch("_strstr")
            return cpu.x[0]
        }
        XCTAssertEqual(try find([]),p)
        XCTAssertEqual(try find([65,65,66]),p+2)
        XCTAssertEqual(try find([66,0xff,65]),p+4)
        XCTAssertEqual(try find([0xff,65,0,66]),p)
        XCTAssertEqual(try find([67]),0)
        cpu.remainingTransfer = 3
        XCTAssertThrowsError(try find([66]))
    }

    func testCharacterAtIndexUsesUTF16AndBounds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let string = try g.make("NSString")
        g.stringValues[string] = "日😀a"
        func character(_ index:Int) throws -> Int {
            _ = try g.foundation("characterAtIndex:",string,"NSString",index)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try character(0),0x65e5)
        XCTAssertEqual(try character(1),0xd83d)
        XCTAssertEqual(try character(2),0xde00)
        XCTAssertEqual(try character(3),97)
        XCTAssertThrowsError(try character(-1))
        XCTAssertThrowsError(try character(4))
        XCTAssertThrowsError(try character(Int.max))
    }

    func testUTF8RangeByteAndUnitCountsAndNoTrailingNull() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buffer = try cpu.reserve(16), used = try cpu.reserve(8)
        g.stringValues[string] = "X日😀Z"
        try cpu.write(cpu.x[31],used,8)
        func convert(_ out:Int,_ max:Int) throws -> Int {
            cpu.x[0] = string
            cpu.x[1] = 1
            cpu.x[2] = 3
            cpu.x[3] = 0x08000100
            cpu.x[6] = out
            cpu.x[7] = max
            try g.dispatch("_CFStringGetBytes")
            return cpu.x[0]
        }
        XCTAssertEqual(try convert(0,0),3)
        XCTAssertEqual(try cpu.read(used,8),7)
        try cpu.write(buffer,-1,8)
        XCTAssertEqual(try convert(buffer,6),1)
        XCTAssertEqual(try cpu.read(used,8),3)
        XCTAssertEqual(try cpu.read(buffer+3,1),255)
        XCTAssertEqual(try convert(buffer,8),3)
        for (i,b) in "日😀".utf8.enumerated() { XCTAssertEqual(try cpu.read(buffer+i,1),Int(b)) }
        XCTAssertEqual(try cpu.read(buffer+7,1),255)
        XCTAssertThrowsError(try convert(buffer,-1))
    }

    func testEnumerateDataPassesLiveGuestPointerRangeAndStopFlag() throws {
        var code = Data(count:32)
        // Save bytes, range and *stop, then request early termination.
        for var word:UInt32 in [0xf9001001,0xf9001402,0xf9001803,0x39400085,0xf9001c05,
                                0x52800025,0x39000085,0xd65f03c0] {
            withUnsafeBytes(of:&word) { code.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(code)), cpu = g.cpu
        g.image.segments.append((4096,32,32))
        let block = try cpu.reserve(64)
        try cpu.write(block+16,4096,8)
        for kind in ["NSData","NSMutableData"] {
            let data = try g.make(kind)
            g.collection.data[data] = Data([1,2,3])
            XCTAssertTrue(try g.foundation("bytes",data,kind,0))
            let ptr = cpu.x[0]
            if kind == "NSMutableData" { try cpu.write(ptr,9,1) }
            for i in stride(from:32,to:64,by:8) { try cpu.write(block+i,-1,8) }
            XCTAssertTrue(try g.foundation("enumerateByteRangesUsingBlock:",data,kind,block))
            XCTAssertEqual(try cpu.read(block+32,8),ptr)
            XCTAssertEqual(try cpu.read(ptr,1),kind == "NSData" ? 1 : 9)
            XCTAssertEqual(try cpu.read(block+40,8),0)
            XCTAssertEqual(try cpu.read(block+48,8),3)
            XCTAssertEqual(try cpu.read(block+56,8),0)
            let empty = try g.make(kind)
            g.collection.data[empty] = Data()
            try cpu.write(block+32,-1,8)
            XCTAssertTrue(try g.foundation("enumerateByteRangesUsingBlock:",empty,kind,block))
            XCTAssertEqual(try cpu.read(block+32,8),-1)
            XCTAssertThrowsError(try g.foundation("enumerateByteRangesUsingBlock:",data,kind,0))
        }
    }

    func testCppComparisonUsesStoredLengthAndUnsignedBytes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let ref = try cpu.reserve(24), bytes = try cpu.reserve(64)
        let right = try cpu.reserve(64)
        let symbol = "__ZNKSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE7compareEPKc"
        func compare(_ a:[UInt8],_ b:[UInt8]) throws -> Int {
            for (i,v) in a.enumerated() { try cpu.write(bytes+i,Int(v),1) }
            for (i,v) in (b+[0]).enumerated() { try cpu.write(right+i,Int(v),1) }
            cpu.x[0] = ref
            cpu.x[1] = bytes
            cpu.x[2] = a.count
            try g.cppString("6assignEPKcm")
            cpu.x[0] = ref
            cpu.x[1] = right
            try g.dispatch(symbol)
            return Int(Int32(truncatingIfNeeded:cpu.x[0]))
        }
        XCTAssertEqual(try compare([],[]),0)
        XCTAssertEqual(try compare([97],[97,98]),-1)
        XCTAssertEqual(try compare([97,0,98],[97]),1)
        XCTAssertEqual(try compare([255],[1]),1)
        let long = [UInt8](repeating:90,count:40)
        XCTAssertEqual(try compare(long,long),0)
        XCTAssertEqual(try compare(long,long+[1]),-1)
    }

    func testPadStringUsesUTF16OffsetsAndWrapsAfterTheFirstSuffix() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let source = try g.make("NSString"), pad = try g.make("NSString")
        g.stringValues[source] = "🐦?"
        g.stringValues[pad] = ",?"
        func padded(_ size:Int,_ index:Int) throws -> String {
            cpu.x[3] = pad
            cpu.x[4] = index
            let handled = try g.foundation("stringByPaddingToLength:withString:startingAtIndex:",source,"NSString",size)
            XCTAssertTrue(handled)
            return try g.text(cpu.x[0])
        }
        XCTAssertEqual(try padded(7,1),"🐦??,?,")
        XCTAssertEqual(try padded(2,0),"🐦")
        XCTAssertEqual(try padded(0,0),"")
        XCTAssertThrowsError(try padded(8,2))
        XCTAssertThrowsError(try padded(Int.max,0))
        g.stringValues[pad] = ""
        XCTAssertThrowsError(try padded(4,0))
    }

    func testFormatClassReferencesWithoutTreatingThemAsInstances() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let format = try g.make("NSString"), output = try g.make("NSString")
        g.stringValues[format] = "%@ / %@"
        g.classes[8192] = "ExampleDelegate"
        g.image.imports[8200] = "_OBJC_CLASS_$_NSString"
        let args = try cpu.reserve(16)
        try cpu.write(args,8192,8)
        try cpu.write(args+8,8200,8)
        cpu.x[3] = args
        XCTAssertTrue(try g.foundation("initWithFormat:arguments:",output,"NSString",format))
        XCTAssertEqual(try g.text(output),"ExampleDelegate / NSString")
        try cpu.write(args,0xBAD0,8)
        XCTAssertThrowsError(try g.foundation("initWithFormat:arguments:",output,"NSString",format))
    }

    func testFormatUsesGuestDescriptionAndKeepsSubsequentArguments() throws {
        var image = Data(count:32)
        for var word:UInt32 in [0xf9400400,0xd65f03c0] { // Load the guest string from self + 8.
            withUnsafeBytes(of:&word) { image.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(image)), cpu = g.cpu
        g.image.segments = [(4096,32,8)]
        let item = try g.make("SampleItem"), title = try g.make("NSString")
        g.classes[8192] = "SampleItem"
        g.classIDs["SampleItem"] = 8192
        g.addedMethods["SampleItem"] = ["description":4096]
        g.stringValues[title] = "Described"
        try cpu.write(item+8,title,8)
        let format = try g.make("NSString"), output = try g.make("NSString")
        g.stringValues[format] = "%@ / %@ / %@ / %d"
        let plain = try g.make("UIView"), url = try g.make("NSURL")
        g.collection.urls[url] = URL(string:"https://example.org/image.png")
        let args = try cpu.reserve(32)
        for (index,ref) in [item,plain,url,37].enumerated() { try cpu.write(args+index*8,ref,8) }
        cpu.x[3] = args
        XCTAssertTrue(try g.foundation("initWithFormat:arguments:",output,"NSString",format))
        XCTAssertEqual(try g.text(output),"Described / <UIView: 0x\(String(plain,radix:16))> / https://example.org/image.png / 37")
        try cpu.write(item+8,plain,8)
        XCTAssertThrowsError(try g.foundation("initWithFormat:arguments:",output,"NSString",format))
    }

    func testFormatGuestErrorWithoutSerializingOtherUserInfo() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let domain = try g.make("NSString"), reason = try g.make("NSString")
        let error = try g.make("NSError"), info = try g.make("NSDictionary")
        let output = try g.make("NSString"), pattern = try g.make("NSString")
        g.stringValues[domain] = "Sample"
        g.stringValues[reason] = "Unavailable"
        g.stringValues[pattern] = "[%@]"
        g.attributes[error] = ["domain":domain,"code":-12,"userInfo":info]
        g.collection.dictionaries[info] = ["NSLocalizedDescription":reason,"cycle":error]
        let arguments = try cpu.reserve(8)
        try cpu.write(arguments,error,8)
        cpu.x[3] = arguments
        XCTAssertTrue(try g.foundation("initWithFormat:arguments:",output,"NSString",pattern))
        XCTAssertEqual(try g.text(output),"[Error Domain=Sample Code=-12 \"Unavailable\"]")
        XCTAssertTrue(try g.foundation("localizedDescription",error,"NSError",0))
        XCTAssertEqual(try g.text(cpu.x[0]),"Unavailable")
        g.collection.dictionaries[info] = [:]
        XCTAssertTrue(try g.foundation("description",error,"NSError",0))
        XCTAssertEqual(try g.text(cpu.x[0]),"Error Domain=Sample Code=-12")
    }

    func testGuestClassNameCStringHasStableGuestStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let first = try g.make("NSError"), second = try g.make("NSError")
        cpu.x[0] = first
        try g.dispatch("_object_getClassName")
        let name = cpu.x[0]
        XCTAssertEqual(try g.runtimeName(name),"NSError")
        cpu.x[0] = second
        try g.dispatch("_object_getClassName")
        XCTAssertEqual(cpu.x[0],name)
        cpu.x[0] = 0
        try g.dispatch("_object_getClassName")
        XCTAssertEqual(try g.runtimeName(cpu.x[0]),"nil")
        cpu.x[0] = 1
        XCTAssertThrowsError(try g.dispatch("_object_getClassName"))
    }

    func testGuestLoggerRetainAndRelease() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        cpu.x[0] = try g.registerSelector("guest")
        cpu.x[1] = try g.registerSelector("unit")
        try g.dispatch("_os_log_create")
        let logger = cpu.x[0]
        try g.dispatch("_os_retain")
        XCTAssertEqual(cpu.x[0],logger)
        XCTAssertEqual(g.attributes[logger]?["references"],2)
        try g.dispatch("_os_release")
        XCTAssertEqual(g.attributes[logger]?["references"],1)
        try g.dispatch("_os_release")
        XCTAssertNil(g.attributes[logger])
        XCTAssertThrowsError(try g.dispatch("_os_release"))
    }

    func testFputsAndFlushOnlyAcceptVirtualStandardStreams() throws {
        let image = try MachImage(Data(count:32))
        image.imports[8] = "___stderrp"
        image.imports[16] = "___stdoutp"
        let g = UIKitGuest(image), cpu = g.cpu
        let line = try g.registerSelector("a\nb")
        for stream in [8,16] {
            cpu.x[0] = stream
            try g.dispatch("_fileno")
            XCTAssertEqual(cpu.x[0],stream == 8 ? 2 : 1)
            let descriptor = cpu.x[0]
            let info = try cpu.reserve(144)
            cpu.x[1] = info
            try g.dispatch("_fstat")
            XCTAssertEqual(cpu.x[0],0)
            XCTAssertEqual(try cpu.read(info+4,2),0o020222)
            cpu.x[0] = descriptor
            try g.dispatch("_isatty")
            XCTAssertEqual(cpu.x[0],0)
            XCTAssertEqual(try cpu.read(g.guestErrno,4),25)
            cpu.x[0] = descriptor
            try g.dispatch("_fsync")
            XCTAssertEqual(cpu.x[0],0xffffffff)
            XCTAssertEqual(try cpu.read(g.guestErrno,4),22)
            cpu.x[0] = line
            cpu.x[1] = stream
            let before = cpu.remainingTransfer
            try g.dispatch("_fputs")
            XCTAssertEqual(cpu.x[0],0)
            XCTAssertEqual(cpu.remainingTransfer,before-4)
            cpu.x[0] = stream
            try g.dispatch("_fflush")
            XCTAssertEqual(cpu.x[0],0)
        }
        try g.dispatch("_fflush")
        cpu.x[0] = line
        cpu.x[1] = 42
        XCTAssertThrowsError(try g.dispatch("_fputs"))
        XCTAssertThrowsError(try g.dispatch("_fileno"))
        cpu.x[0] = 999
        try g.dispatch("_isatty")
        XCTAssertEqual(try cpu.read(g.guestErrno,4),9)
        XCTAssertTrue(g.collection.files.isEmpty)
    }

    func testIntegerStreamInsertionHandlesSignWidthAndHex() throws {
        let image = try MachImage(Data(count:32))
        image.imports[16] = "__ZTVNSt3__119basic_ostringstreamIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        let g = UIKitGuest(image), cpu = g.cpu
        try g.installOutputStreamTables()
        let owner = try cpu.reserve(272), buffer = owner+8, string = buffer+64, ios = owner+112
        try cpu.write(owner,image.load(16)+24,8)
        try g.initializeGuestStream(ios,buffer)
        try cpu.write(ios+144,48,4)
        try cpu.write(ios+8,0x1012,4)
        try cpu.write(ios+24,5,8)
        try cpu.write(string+23,22,1)
        try cpu.write(buffer+96,16,4)
        try cpu.write(buffer+40,string,8)
        try cpu.write(buffer+48,string,8)
        try cpu.write(buffer+56,string+22,8)
        try cpu.write(buffer+88,string,8)
        cpu.x[0] = owner
        cpu.x[1] = 0xfffffffd
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEi")
        XCTAssertEqual(cpu.x[0],owner)
        XCTAssertEqual(try cpu.read(ios+24,8),0)
        XCTAssertEqual(try g.runtimeName(string),"-0003")
        try cpu.write(ios+8,0x4208,4)
        try g.putGuestInteger(owner,0xabc,"j")
        XCTAssertEqual(try g.runtimeName(string),"-00030XABC")
        try cpu.write(ios+8,2,4)
        try g.putGuestInteger(owner,Int.min,"x")
        let target = try cpu.read(buffer+40,8)
        XCTAssertEqual(try g.runtimeName(target),"-00030XABC"+String(Int.min))
        cpu.x[1] = 10
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE3putEc")
        XCTAssertEqual(cpu.x[0],owner)
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE5flushEv")
        XCTAssertEqual(try g.runtimeName(target),"-00030XABC"+String(Int.min)+"\n")
        try cpu.write(ios+8,0x4002,4)
        for pointer in [0x61abcdef0,0] {
            cpu.x[0] = owner
            cpu.x[1] = pointer
            try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEPKv")
            XCTAssertEqual(cpu.x[0],owner)
        }
        XCTAssertEqual(try g.runtimeName(cpu.read(buffer+40,8)),"-00030XABC"+String(Int.min)+"\n0x61abcdef00x0")
        XCTAssertEqual(try cpu.read(ios+8,4),0x4002)
        try cpu.write(buffer+96,0,4)
        XCTAssertThrowsError(try g.guestOutput(owner,byte:nil))
    }

    func testSentryRecognizesOnlyTheLargerInlineBidirectionalBuffer() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let table = try cpu.reserve(32), owner = try cpu.reserve(384), sentry = try cpu.reserve(16)
        let ios = owner+216
        try cpu.write(table,216,8)
        try cpu.write(owner,table+24,8)
        try cpu.write(owner+104,24,4)
        try g.initializeGuestStream(ios,owner+8)
        try g.streamSentry(sentry,owner,ending:false)
        XCTAssertEqual(try cpu.read(sentry,1),1)
        XCTAssertEqual(try cpu.read(sentry+8,8),owner)
        try g.streamSentry(sentry,0,ending:true)
        try cpu.write(ios+32,1,4)
        try g.streamSentry(sentry,owner,ending:false)
        XCTAssertEqual(try cpu.read(sentry,1),0)
        try cpu.write(ios+32,0,4)
        try cpu.write(owner+104,16,4)
        XCTAssertThrowsError(try g.streamSentry(sentry,owner,ending:false))
        try cpu.write(owner+104,24,4)
        try cpu.write(ios+40,owner+16,8)
        XCTAssertThrowsError(try g.streamSentry(sentry,owner,ending:false))
    }

    private func duplexBuffer() throws -> (UIKitGuest,Int) {
        let image = try MachImage(Data(count:32))
        image.imports[16] = "__ZTVNSt3__115basic_stringbufIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        let g = UIKitGuest(image), cpu = g.cpu
        try g.installOutputStreamTables()
        let owner = try cpu.reserve(384), table = try cpu.reserve(32)
        try cpu.write(table,216,8)
        try cpu.write(owner,table+24,8)
        try cpu.write(owner+8,image.load(16)+16,8)
        try cpu.write(owner+104,24,4)
        try g.initializeGuestStream(owner+216,owner+8)
        return (g,owner+8)
    }

    func testDuplexStringbufRebasesBothSequencesOnSelfAppend() throws {
        let (g,buffer) = try duplexBuffer()
        let cpu = g.cpu, string = buffer+64
        let method = try cpu.read(cpu.read(buffer,8)+96,8)
        cpu.x[0] = buffer
        cpu.x[1] = try g.registerSelector("abcdefghijkl")
        cpu.x[2] = 12
        try cpu.execute(method,call:g.dispatch)
        XCTAssertEqual(cpu.x[0],12)
        XCTAssertEqual(try cpu.read(buffer+16,8),string)
        XCTAssertEqual(try cpu.read(buffer+24,8),string)
        XCTAssertEqual(try cpu.read(buffer+32,8),string+12)
        try cpu.write(buffer+16,string+1,8)
        try cpu.write(buffer+24,string+4,8)
        try g.streamPut(buffer,string,12)
        let target = try cpu.read(buffer+40,8)
        XCTAssertNotEqual(target,string)
        XCTAssertEqual(try g.runtimeName(target),"abcdefghijklabcdefghijkl")
        XCTAssertEqual(try cpu.read(buffer+16,8),target+1)
        XCTAssertEqual(try cpu.read(buffer+24,8),target+4)
        XCTAssertEqual(try cpu.read(buffer+32,8),target+24)
        XCTAssertEqual(try cpu.read(buffer+48,8),target+24)
        XCTAssertEqual(try cpu.read(buffer+88,8),target+24)
        try g.streamPut(buffer,target,24)
        let second = try cpu.read(buffer+40,8)
        XCTAssertNotEqual(second,target)
        XCTAssertEqual(try cpu.read(buffer+24,8),second+4)
        XCTAssertEqual(try cpu.read(buffer+32,8),second+48)
        XCTAssertEqual(try g.runtimeName(second),String(repeating:"abcdefghijkl",count:4))
    }

    func testDuplexOverwriteKeepsUnreadTailAndHighWaterMark() throws {
        let (g,buffer) = try duplexBuffer()
        let cpu = g.cpu, string = buffer+64, owner = buffer-8
        try g.streamPut(buffer,g.registerSelector("abcdef"),6)
        try cpu.write(buffer+24,string+5,8)
        try cpu.write(buffer+48,string+1,8)
        try g.putGuestInteger(owner,45,"i")
        try g.guestOutput(owner,byte:33)
        try g.guestOutput(owner,byte:nil)
        XCTAssertEqual(try g.runtimeName(string),"a45!ef")
        XCTAssertEqual(try cpu.read(buffer+24,8),string+5)
        XCTAssertEqual(try cpu.read(buffer+32,8),string+6)
        XCTAssertEqual(try cpu.read(buffer+48,8),string+4)
        XCTAssertEqual(try cpu.read(buffer+88,8),string+6)
    }

    func testDuplexRejectsUnknownBufferInvalidCursorsAndExcessTransfer() throws {
        let (g,buffer) = try duplexBuffer()
        let cpu = g.cpu, string = buffer+64, text = try g.registerSelector("abcd")
        let valid = try cpu.read(buffer,8)
        try cpu.write(buffer,cpu.reserve(112),8)
        XCTAssertThrowsError(try g.streamPut(buffer,text,4))
        XCTAssertThrowsError(try g.guestOutput(buffer-8,byte:65))
        XCTAssertEqual(try cpu.read(buffer+40,8),0)
        try cpu.write(buffer,valid,8)
        try g.streamPut(buffer,text,4)
        for (field,value) in [(16,string-1),(24,string+5),(32,string+5),(48,string+23),(88,Int.max)] {
            let old = try cpu.read(buffer+field,8)
            try cpu.write(buffer+field,value,8)
            XCTAssertThrowsError(try g.streamPut(buffer,text,4))
            try cpu.write(buffer+field,old,8)
        }
        cpu.remainingTransfer = 3
        XCTAssertThrowsError(try g.streamPut(buffer,text,4))
        XCTAssertEqual(try g.runtimeName(string),"abcd")
        XCTAssertEqual(try cpu.read(buffer+48,8),string+4)
    }

    func testDuplexGrowthPreservesInlineWritesBeyondStoredLength() throws {
        let (g,buffer) = try duplexBuffer()
        let cpu = g.cpu, string = buffer+64
        for (index,byte) in "abcd".utf8.enumerated() { try cpu.write(string+index,Int(byte),1) }
        try cpu.write(buffer+40,string,8)
        try cpu.write(buffer+48,string+4,8)
        try cpu.write(buffer+56,string+22,8)
        try cpu.write(buffer+88,string,8)
        try g.streamPut(buffer,g.registerSelector("abcdefghijklmnopqrst"),20)
        let target = try cpu.read(buffer+40,8)
        XCTAssertEqual(try g.runtimeName(target),"abcdabcdefghijklmnopqrst")
        XCTAssertEqual(try cpu.read(buffer+32,8),target+24)
    }

    func testOutputStreamBufferSelfAppendAndGrowth() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let buffer = try cpu.reserve(104), string = buffer+64
        try cpu.write(string+23,22,1)
        try cpu.write(buffer+96,16,4)
        try cpu.write(buffer+40,string,8)
        try cpu.write(buffer+48,string,8)
        try cpu.write(buffer+56,string+22,8)
        try cpu.write(buffer+88,string,8)
        let text = try g.registerSelector("abcdefghijkl")
        cpu.x[0] = buffer
        cpu.x[1] = text
        cpu.x[2] = 12
        try g.dispatch("std::basic_stringbuf<char>::xsputn")
        XCTAssertEqual(cpu.x[0],12)
        XCTAssertEqual(try cpu.read(buffer+48,8),string+12)
        try g.streamPut(buffer,string,12)
        let result = try cpu.read(buffer+40,8)
        XCTAssertTrue(result != string)
        XCTAssertEqual(try cpu.read(string,8),result)
        XCTAssertEqual(try g.runtimeName(result),"abcdefghijklabcdefghijkl")
        XCTAssertEqual(try cpu.read(buffer+48,8),result+24)
        XCTAssertEqual(try cpu.read(buffer+88,8),result+24)
        XCTAssertThrowsError(try g.streamPut(buffer,text,Int.max))
        try cpu.write(buffer+96,8,4)
        XCTAssertThrowsError(try g.streamPut(buffer,text,1))
    }

    func testClassicCharFacetAndStreamBufferMethodResolution() throws {
        let image = try MachImage(Data(count:32))
        image.imports[8] = "__ZNSt3__15ctypeIcE2idE"
        image.imports[16] = "__ZTVNSt3__115basic_stringbufIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        let g = UIKitGuest(image), cpu = g.cpu
        try g.installOutputStreamTables()
        let locale = try cpu.reserve(16)
        cpu.x[0] = locale
        try g.dispatch("__ZNSt3__16localeC1Ev")
        cpu.x[1] = 8
        try g.dispatch("__ZNKSt3__16locale9use_facetERNS0_2idE")
        let facet = cpu.x[0], table = try cpu.read(facet,8)
        XCTAssertEqual(try g.guestLocaleFacet(locale,8),facet)
        XCTAssertThrowsError(try g.guestLocaleFacet(locale,16))
        let widen = try cpu.read(table+56,8)
        for byte in [0,32,65,255] {
            cpu.x[0] = facet
            cpu.x[1] = byte
            try cpu.execute(widen,call:g.dispatch)
            XCTAssertEqual(cpu.x[0],byte)
        }
        let bufferTable = try image.load(16)
        let method = try cpu.read(bufferTable+16+12*8,8)
        XCTAssertEqual(image.imports[method],"std::basic_stringbuf<char>::xsputn")
    }

    func testCppClassicLocaleCopyAndStreamShareOneGuestHandle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let first = try cpu.reserve(16), copy = try cpu.reserve(16)
        let ios = try cpu.reserve(136), result = try cpu.reserve(16)
        cpu.x[0] = first
        try g.dispatch("__ZNSt3__16localeC1Ev")
        let value = try cpu.read(first,8)
        XCTAssertTrue(value != 0)
        cpu.x[0] = copy
        cpu.x[1] = first
        try g.dispatch("__ZNSt3__16localeC1ERKS0_")
        XCTAssertEqual(try cpu.read(copy,8),value)
        try g.dispatch("__ZNSt3__16localeD1Ev")
        XCTAssertEqual(try cpu.read(copy,8),0)
        XCTAssertEqual(try cpu.read(first,8),value)
        try g.initializeGuestStream(ios,0)
        cpu.x[0] = ios
        cpu.x[8] = result
        try g.dispatch("__ZNKSt3__18ios_base6getlocEv")
        XCTAssertEqual(try cpu.read(result,8),value)
        XCTAssertThrowsError(try g.copyClassicLocale(from:copy,to:result))
    }

    func testClearingStreamStatePreservesBadbitWithoutABuffer() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let ios = try cpu.reserve(160)
        func clear(_ flags:Int) throws {
            cpu.x[0] = ios
            cpu.x[1] = flags
            try g.dispatch("__ZNSt3__18ios_base5clearEj")
        }
        try g.initializeGuestStream(ios,0)
        try clear(2)
        XCTAssertEqual(try cpu.read(ios+32,4),3)
        try clear(0)
        XCTAssertEqual(try cpu.read(ios+32,4),1)
        try cpu.write(ios+40,cpu.reserve(64),8)
        try cpu.write(ios+36,4,4)
        try clear(0)
        XCTAssertEqual(try cpu.read(ios+32,4),0)
        XCTAssertThrowsError(try clear(4))
        XCTAssertEqual(try cpu.read(ios+32,4),4)
    }

    func testOutputStreamConstructionTablesAndIOSBase() throws {
        let image = try MachImage(Data(count:32))
        let type = "NSt3__119basic_ostringstreamIcNS_11char_traitsIcEENS_9allocatorIcEEEE"
        image.imports[8] = "__ZTT" + type
        image.imports[16] = "__ZTV" + type
        let g = UIKitGuest(image), cpu = g.cpu
        try g.installOutputStreamTables()
        let pointers = try image.load(8), table = try image.load(16)
        XCTAssertEqual(try cpu.read(pointers,8),table+24)
        XCTAssertEqual(try cpu.read(pointers+24,8),table+64)
        let primary = try cpu.read(pointers+8,8)
        let secondary = try cpu.read(pointers+16,8)
        XCTAssertEqual(try cpu.read(primary-24,8),112)
        XCTAssertEqual(try cpu.read(secondary-16,8),-112)
        let object = try cpu.reserve(272), ios = object+112
        try cpu.write(ios,secondary,8)
        try cpu.write(ios+136,42,8)
        cpu.x[0] = ios
        cpu.x[1] = object+8
        try g.dispatch("__ZNSt3__18ios_base4initEPv")
        XCTAssertEqual(try cpu.read(ios,8),secondary)
        XCTAssertEqual(try cpu.read(ios+8,4),0x1002)
        XCTAssertEqual(try cpu.read(ios+16,8),6)
        XCTAssertEqual(try cpu.read(ios+32,4),0)
        XCTAssertEqual(try cpu.read(ios+40,8),object+8)
        XCTAssertEqual(try cpu.read(ios+136,8),42)
        let sentry = try cpu.reserve(16)
        try cpu.write(object,table+24,8)
        XCTAssertThrowsError(try g.streamSentry(sentry,object,ending:false))
        try cpu.write(ios+136,0,8)
        cpu.x[0] = sentry
        cpu.x[1] = object
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryC1ERS3_")
        XCTAssertEqual(try cpu.read(sentry,1),1)
        XCTAssertEqual(try cpu.read(sentry+8,8),object)
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryD1Ev")
        try cpu.write(ios+8,0x2000,4)
        XCTAssertThrowsError(try g.streamSentry(sentry,0,ending:true))
        try g.initializeGuestStream(ios,0)
        XCTAssertEqual(try cpu.read(ios+32,4),1)
        try g.streamSentry(sentry,object,ending:false)
        XCTAssertEqual(try cpu.read(sentry,1),0)
        cpu.x[0] = object
        cpu.x[1] = pointers+8
        try g.dispatch("__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEED2Ev")
        XCTAssertEqual(try cpu.read(object,8),primary)
        XCTAssertEqual(try cpu.read(ios,8),secondary)
        cpu.x[0] = ios
        try g.dispatch("__ZNSt3__19basic_iosIcNS_11char_traitsIcEEED2Ev")
        XCTAssertEqual(try cpu.read(ios+48,8),0)
        let method = try cpu.read(primary,8)
        XCTAssertThrowsError(try cpu.execute(method,call:g.dispatch))
    }

    func testOverlappingStringInsertionAcrossShortAndLongStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try cpu.reserve(24)
        cpu.x[0] = string
        cpu.x[1] = try g.registerSelector("abcdefghijklmnopqr")
        try g.cppString("6assignEPKc")
        cpu.x[1] = 1
        cpu.x[2] = string+2
        cpu.x[3] = 3
        try g.cppString("6insertEmPKcm")
        XCTAssertEqual(try g.runtimeName(string),"acdebcdefghijklmnopqr")
        cpu.x[1] = 0
        cpu.x[2] = string
        cpu.x[3] = 4
        try g.cppString("6insertEmPKcm")
        XCTAssertEqual(try cpu.read(string+8,8),25)
        XCTAssertEqual(try g.runtimeName(cpu.read(string,8)),"acdeacdebcdefghijklmnopqr")
        cpu.x[1] = 26
        XCTAssertThrowsError(try g.cppString("6insertEmPKcm"))
    }

    func testRepeatedCharacterAppendPreservesInlinePrefixAndTerminator() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try cpu.reserve(24)
        cpu.x[0] = string
        cpu.x[1] = 2
        cpu.x[2] = 65
        try g.cppString("6assignEmc")
        XCTAssertEqual(try cpu.read(string,3),0x4141)
        cpu.x[1] = 24
        cpu.x[2] = 0x17a
        try g.cppString("6appendEmc")
        XCTAssertEqual(cpu.x[0],string)
        let p = try cpu.read(string,8)
        XCTAssertEqual(try cpu.read(string+8,8),26)
        XCTAssertEqual(try cpu.read(p,2),0x4141)
        for i in 2..<26 { XCTAssertEqual(try cpu.read(p+i,1),0x7a) }
        XCTAssertEqual(try cpu.read(p+26,1),0)
        cpu.x[1] = Int.max
        XCTAssertThrowsError(try g.cppString("6appendEmc"))
        XCTAssertEqual(try cpu.read(string+8,8),26)
    }

    func testExternalUTF8DoesNotDropRequiredPrefix() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buf = try cpu.reserve(16)
        g.stringValues[string] = "A"
        try cpu.write(buf,-1,8)
        try cpu.write(cpu.x[31],buf+4,8)
        cpu.x[2] = 1
        cpu.x[3] = 0x08000100
        cpu.x[5] = 1
        cpu.x[6] = buf
        for capacity in [2,4] {
            cpu.x[0] = string
            cpu.x[7] = capacity
            try g.dispatch("_CFStringGetBytes")
            XCTAssertEqual(try cpu.read(buf+4,8),capacity == 2 ? 0 : 4)
            XCTAssertEqual(try cpu.read(buf,4),capacity == 2 ? 0xffffffff : 0x41bfbbef)
        }
    }

    func testLossAndRangeChecks() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let string = try g.make("NSString"), buffer = try cpu.reserve(8)
        g.stringValues[string] = "A雪"
        cpu.x[1] = 0
        cpu.x[2] = 2
        cpu.x[3] = 0x0600
        cpu.x[6] = buffer
        cpu.x[7] = 2
        for loss in [0,63] {
            cpu.x[0] = string
            cpu.x[4] = loss
            try g.dispatch("_CFStringGetBytes")
            XCTAssertEqual(cpu.x[0],loss == 0 ? 1 : 2)
        }
        XCTAssertEqual(try cpu.read(buffer,2),0x3f41)
        cpu.x[0] = string
        cpu.x[1] = Int.max
        XCTAssertThrowsError(try g.dispatch("_CFStringGetBytes"))
    }
}
