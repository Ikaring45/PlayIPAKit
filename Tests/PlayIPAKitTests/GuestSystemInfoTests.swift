import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSystemInfoTests: XCTestCase {
    func testGuestRadioHasNoSubscriberAndKeepsItsOwnDelegate() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let kind = "CTTelephonyNetworkInfo"
        let first = try g.make(kind), second = try g.make(kind), delegate = try g.make("NSObject")
        XCTAssertTrue(try g.foundation("setDelegate:",first,kind,delegate))
        for (obj,result) in [(first,delegate),(second,0)] {
            XCTAssertTrue(try g.foundation("delegate",obj,kind,0))
            XCTAssertEqual(g.cpu.x[0],result)
        }
        XCTAssertTrue(try g.foundation("setDelegate:",first,kind,0))
        for name in ["delegate","currentRadioAccessTechnology","serviceCurrentRadioAccessTechnology",
                     "subscriberCellularProvider","serviceSubscriberCellularProviders","dataServiceIdentifier"] {
            g.cpu.x[0] = first
            XCTAssertTrue(try g.foundation(name,first,kind,0))
            XCTAssertEqual(g.cpu.x[0],0)
        }
    }

    func testProcessInfoReturnsTheSameVirtualIdentifierAsGetpid() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try g.dispatch("_getpid")
        let pid = g.cpu.x[0]
        XCTAssertEqual(pid,1)
        XCTAssertTrue(try g.foundation("processInfo",0,"NSProcessInfo",0))
        let info = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("processIdentifier",info,"NSProcessInfo",0))
        XCTAssertEqual(g.cpu.x[0],pid)
    }

    func testGuestDirectoryCreationAndStat() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let output = try cpu.reserve(152)
        func call(_ symbol:String,_ path:String) throws -> Int {
            cpu.x[0] = try g.registerSelector(path)
            cpu.x[1] = symbol == "_mkdir" ? 0o700 : output
            try g.dispatch(symbol)
            return cpu.x[0]
        }
        let dir = "/App/tmp/test"
        XCTAssertEqual(try call("_mkdir","/App//tmp/./test/"),0)
        XCTAssertTrue(g.collection.directories.contains(dir))
        g.collection.files[dir+"/file"] = Data([1,2,3])
        try cpu.write(output+144,77,8)
        for name in ["_stat","_lstat","_stat$INODE64","_lstat$INODE64"] {
            XCTAssertEqual(try call(name,dir),0)
            XCTAssertEqual(try cpu.read(output+4,2) & 0o170000,0o040000)
            XCTAssertEqual(try call(name,dir+"/file"),0)
            XCTAssertEqual(try cpu.read(output+4,2) & 0o170000,0o100000)
            XCTAssertEqual(try cpu.read(output+96,8),3)
            XCTAssertEqual(try cpu.read(output+144,8),77)
        }
        XCTAssertTrue(g.descriptors.isEmpty)
        for (path,code) in [(dir,17),(dir+"/file",17),(dir+"/file/sub",20),("/App/missing/sub",2),
                            ("/tmp/host",13),("/App/tmp/../test",13)] {
            XCTAssertEqual(try call("_mkdir",path),0xffffffff)
            XCTAssertEqual(try cpu.read(g.guestErrno,4),code)
        }
        XCTAssertEqual(try call("_stat","/App/missing"),0xffffffff)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),2)
        XCTAssertTrue(try UIKitGuest(MachImage(Data(count:32))).collection.directories.contains(dir) == false)
    }

    func testGuestUUIDGenerationWritesOnlySixteenBytes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let storage = try cpu.reserve(32)
        for symbol in ["_uuid_generate","_uuid_generate_random"] {
            try cpu.write(storage,73,8)
            try cpu.write(storage+24,53,8)
            cpu.x[0] = storage+8
            try g.dispatch(symbol)
            XCTAssertEqual(try cpu.read(storage,8),73)
            XCTAssertEqual(try cpu.read(storage+24,8),53)
            XCTAssertEqual(try cpu.read(storage+14,1) & 0xf0,0x40)
            XCTAssertEqual(try cpu.read(storage+16,1) & 0xc0,0x80)
        }
    }

    func testGuestVSNPrintfWidthTruncationAndSizeProbe() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let format = try g.registerSelector("%08x/%04d/%%")
        let args = try cpu.reserve(16), output = try cpu.reserve(16)
        try cpu.write(args,0xabc,8)
        try cpu.write(args+8,-2,8)
        for capacity in [0,1,6,16] {
            try cpu.write(output,-1,8)
            cpu.x[0] = capacity == 0 ? 0 : output
            cpu.x[1] = capacity
            cpu.x[2] = format
            cpu.x[3] = args
            try g.dispatch("_vsnprintf")
            let expected = "00000abc/-002/%"
            XCTAssertEqual(cpu.x[0],expected.utf8.count)
            if capacity > 0 {
                XCTAssertEqual(try g.runtimeName(output),String(expected.prefix(capacity-1)))
            }
            if capacity < 8 { XCTAssertEqual(try cpu.read(output+capacity,1),255) }
        }
    }

    func testProtectedOpenCannotCreateOrReplaceAnUnprotectedFile() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let path = "/App/tmp/restricted"
        for existing in [false,true] {
            if existing { g.collection.files[path] = Data([42]) }
            cpu.x[0] = try g.registerSelector(path)
            cpu.x[1] = 0x601
            cpu.x[2] = 1
            cpu.x[3] = 0
            try g.dispatch("_open_dprotected_np")
            XCTAssertEqual(cpu.x[0],0xffffffff)
            XCTAssertEqual(try cpu.read(g.guestErrno,4),45)
            XCTAssertEqual(g.collection.files[path],existing ? Data([42]) : nil)
            XCTAssertTrue(g.descriptors.isEmpty)
        }
    }

    func testGuestBrokenDownTimeLeapDayOffsetAndOverflow() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let source = try cpu.reserve(8), output = try cpu.reserve(64)
        try cpu.write(output+56,901,8)
        try cpu.write(source,1709164800,8)
        cpu.x[0] = source
        cpu.x[1] = output
        try g.dispatch("_gmtime_r")
        XCTAssertEqual(cpu.x[0],output)
        for (i,n) in [0,0,0,29,1,124,4,59,0].enumerated() {
            XCTAssertEqual(try cpu.read(output+4*i,4),n)
        }
        XCTAssertEqual(try cpu.read(output+40,8),0)
        XCTAssertTrue(try cpu.read(output+48,8) != 0)
        XCTAssertEqual(try cpu.read(output+56,8),901)
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT:-3600))
        try g.guestBrokenDownTime(source,output,zone:zone)
        XCTAssertEqual(try cpu.read(output+8,4),23)
        XCTAssertEqual(try cpu.read(output+12,4),28)
        XCTAssertEqual(try cpu.read(output+40,8),-3600)
        try cpu.write(source,Int.max,8)
        cpu.x[0] = source
        try g.dispatch("_localtime_r")
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try cpu.read(g.guestErrno,4),84)
        XCTAssertEqual(try cpu.read(output+56,8),901)
    }

    func testGuestBackgroundFetchIntervalIsSessionLocalAndDoesNotSchedule() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let app = try g.make("UIApplication")
        let selector = "setMinimumBackgroundFetchInterval:"
        for interval in [0.0,12.5,Double.greatestFiniteMagnitude] {
            cpu.fp[0] = Int(truncatingIfNeeded:interval.bitPattern)
            XCTAssertTrue(try g.foundation(selector,app,"UIApplication",42))
            XCTAssertEqual(g.background.minimumFetchInterval,interval)
        }
        for invalid in [-1.0,Double.nan,Double.infinity] {
            cpu.fp[0] = Int(truncatingIfNeeded:invalid.bitPattern)
            XCTAssertThrowsError(try g.foundation(selector,app,"UIApplication",0))
        }
        XCTAssertEqual(g.background.minimumFetchInterval,Double.greatestFiniteMagnitude)
        XCTAssertTrue(try g.foundation("backgroundRefreshStatus",app,"UIApplication",0))
        XCTAssertEqual(cpu.x[0],1)
        XCTAssertTrue(g.background.pending.isEmpty)
        XCTAssertTrue(g.background.assertions.isEmpty)
    }

    private enum Query {
        case named(String)
        case mib(Int,Int)
    }

    private func invoke(_ g:UIKitGuest,_ query:Query,_ output:Int,_ length:Int,
                        newValue:Int = 0,newLength:Int = 0) throws -> Int {
        let cpu = g.cpu
        let inputs:[Int]
        let symbol:String
        switch query {
        case .named(let name):
            let pointer = try cpu.reserve(name.utf8.count+1)
            for (i,byte) in name.utf8CString.enumerated() { try cpu.write(pointer+i,Int(byte),1) }
            inputs = [pointer,output,length,newValue,newLength]
            symbol = "_sysctlbyname"
        case .mib(let group,let item):
            let pointer = try cpu.reserve(8)
            try cpu.write(pointer,group,4)
            try cpu.write(pointer+4,item,4)
            inputs = [pointer,2,output,length,newValue,newLength]
            symbol = "_sysctl"
        }
        for (i,value) in inputs.enumerated() { cpu.x[i] = value }
        try g.dispatch(symbol)
        return cpu.x[0]
    }

    func testSystemInfoSizeAndNullTerminatedValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let length = try cpu.reserve(8), output = try cpu.reserve(64)
        let cases:[(Query,String)] = [
            (.named("kern.osversion"),g.guestBuildVersion), (.mib(1,65),g.guestBuildVersion),
            (.named("kern.osproductversion"),g.guestSystemVersion),
            (.named("hw.machine"),"arm64"), (.mib(6,1),"arm64")
        ]
        for (query,value) in cases {
            let count = value.utf8.count+1
            try cpu.write(length,0,8)
            XCTAssertEqual(try invoke(g,query,0,length),0)
            XCTAssertEqual(try cpu.read(length,8),count)
            try cpu.write(length,64,8)
            try cpu.write(output+count-1,0xabab,2)
            XCTAssertEqual(try invoke(g,query,output,length),0)
            XCTAssertEqual(try cpu.read(length,8),count)
            XCTAssertEqual(try g.runtimeName(output),value)
            XCTAssertEqual(try cpu.read(output+count-1,2),0xab00)
        }
    }

    func testSystemInfoShortBuffersPreserveBytesOutsideCapacity() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let length = try cpu.reserve(8), output = try cpu.reserve(8)
        for query:Query in [.named("hw.machine"),.mib(6,1)] {
            for capacity in [0,3,5] {
                try cpu.write(length,capacity,8)
                try cpu.write(output,-1,8)
                XCTAssertEqual(try invoke(g,query,output,length),0xffffffff)
                XCTAssertEqual(try cpu.read(g.guestErrno,4),12) // ENOMEM
                XCTAssertEqual(try cpu.read(length,8),capacity)
                for (i,byte) in "arm64".utf8.enumerated() {
                    XCTAssertEqual(try cpu.read(output+i,1),i < capacity ? Int(byte) : 255)
                }
                XCTAssertEqual(try cpu.read(output+5,3),0xffffff)
            }
        }
    }

    func testSystemInfoRejectsUnknownQueriesAndAnyWriteRequest() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let length = try cpu.reserve(8), output = try cpu.reserve(8)
        try cpu.write(length,8,8)
        try cpu.write(output,0x12345678,8)
        for query:Query in [.named("kern.unknown"),.mib(1,9999)] {
            XCTAssertEqual(try invoke(g,query,output,length),0xffffffff)
            try g.dispatch("___error")
            XCTAssertEqual(try cpu.read(cpu.x[0],4),45) // ENOTSUP
        }
        for query:Query in [.named("hw.machine"),.mib(6,1)] {
            for (pointer,count) in [(output,1),(output,0),(0,1)] {
                XCTAssertEqual(try invoke(g,query,output,length,newValue:pointer,newLength:count),0xffffffff)
                XCTAssertEqual(try cpu.read(g.guestErrno,4),1) // EPERM
            }
            XCTAssertEqual(try invoke(g,query,output,0),0xffffffff)
            XCTAssertEqual(try cpu.read(g.guestErrno,4),14) // EFAULT
        }
        XCTAssertEqual(try cpu.read(length,8),8)
        XCTAssertEqual(try cpu.read(output,8),0x12345678)
    }
}
