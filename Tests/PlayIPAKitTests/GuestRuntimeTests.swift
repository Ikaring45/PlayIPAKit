import XCTest
@testable import PlayIPAKit

final class GuestRuntimeTests: XCTestCase {
    private func guest() throws -> UIKitGuest {
        // Empty image with no load commands, used only for guest memory tests.
        try UIKitGuest(MachImage(Data(count:32)))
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

    func testGuestPathUpdate() throws {
        var data = Data(count:32)
        // Store the received path into the result slot captured by the block.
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
