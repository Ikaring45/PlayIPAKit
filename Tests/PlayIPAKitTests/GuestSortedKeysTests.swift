import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSortedKeysTests: XCTestCase {
    func testDictionaryKeyPredicatesUseOriginalKeysAndHonorStop() throws {
        // The first block accepts the value captured in its context. The
        // second accepts one key and writes through the guest BOOL *stop.
        let words:[UInt32] = [0xf9401008,0xeb02011f,0x1a9f17e0,0xd65f03c0,
                              0x52800020,0x39000060,0xd65f03c0]
        var data = Data(count:32)
        for op in words { withUnsafeBytes(of:op.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.sections["__text"] = (4096,28)
        g.image.segments.append((4096,32,28))
        let block = try cpu.reserve(40), match = try g.make("NSObject")
        try cpu.write(block+32,match,8)
        let first = try g.modelText("first"), second = try g.modelText("second")
        let selector = "keysOfEntriesWithOptions:passingTest:"
        for kind in ["NSDictionary","NSMutableDictionary"] {
            let table = try g.make(kind)
            g.collection.dictionaries[table] = ["sfirst":match,"ssecond":try g.make("NSObject")]
            g.originalKeys[table] = ["sfirst":first,"ssecond":second]
            try cpu.write(block+16,4096,8)
            XCTAssertTrue(try g.foundation("keysOfEntriesPassingTest:",table,kind,block))
            XCTAssertEqual(g.type(cpu.x[0]),"NSSet")
            XCTAssertEqual(g.collection.arrays[cpu.x[0]],[first])
            try cpu.write(block+16,4112,8)
            cpu.x[3] = block
            XCTAssertTrue(try g.foundation(selector,table,kind,2))
            XCTAssertEqual(g.collection.arrays[cpu.x[0]],[second])
            XCTAssertThrowsError(try g.foundation(selector,table,kind,4))
            XCTAssertThrowsError(try g.foundation("keysOfEntriesPassingTest:",table,kind,0))
            g.collection.dictionaries[table] = [:]
            XCTAssertTrue(try g.foundation("keysOfEntriesPassingTest:",table,kind,block))
            XCTAssertEqual(g.collection.arrays[cpu.x[0]],[])
        }
    }

    func testDirectoryURLsListOnlyDirectChildrenAndRespectHiddenOption() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let folder = "/App/Library/Cache", sibling = folder + "Old"
        let file = folder + "/direct", hidden = folder + "/.hidden", child = folder + "/child"
        let database = folder + "/Records.sqlite"
        try g.sql.attachModel(database,hashes:["Record":Data(repeating:1,count:32)],readOnly:false)
        g.collection.directories.formUnion([folder,child,sibling])
        for path in [file,hidden,child + "/inner",sibling + "/outside"] {
            g.collection.files[path] = Data([1])
        }
        let manager = try g.make("NSFileManager"), slot = try g.cpu.reserve(8)
        func list(_ path:String,_ options:Int) throws -> Int {
            XCTAssertTrue(try g.foundation("fileURLWithPath:",0,"NSURL",g.modelText(path)))
            let url = g.cpu.x[0]
            try g.cpu.write(slot,0,8)
            g.cpu.x[3] = 0
            g.cpu.x[4] = options
            g.cpu.x[5] = slot
            let selector = "contentsOfDirectoryAtURL:includingPropertiesForKeys:options:error:"
            XCTAssertTrue(try g.foundation(selector,manager,"NSFileManager",url))
            return g.cpu.x[0]
        }
        for options in [0,4] {
            let result = try list(folder,options)
            XCTAssertEqual(try g.cpu.read(slot,8),0)
            let urls = try XCTUnwrap(g.collection.arrays[result])
            let paths = try urls.map { try XCTUnwrap(g.collection.filePaths[$0]) }
            let expected = options == 4 ? [file,child,database] : [file,child,hidden,database]
            XCTAssertEqual(paths.sorted(),expected.sorted())
        }
        XCTAssertEqual(try list(folder + "/missing",0),0)
        let error = try g.cpu.read(slot,8)
        XCTAssertEqual(g.type(error),"NSError")
        XCTAssertEqual(g.attributes[error]?["code"],260)
    }

    func testExtensionAndDataReadsRemainInGuestDirectory() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let path = try g.modelText("/App/Library/Cache/name"), ext = try g.modelText("plist")
        XCTAssertTrue(try g.foundation("fileURLWithPath:",0,"NSURL",path))
        let base = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("URLByAppendingPathExtension:",base,"NSURL",ext))
        let url = g.cpu.x[0], name = "/App/Library/Cache/name.plist"
        XCTAssertEqual(g.collection.filePaths[url],name)
        XCTAssertEqual(g.collection.filePaths[base],"/App/Library/Cache/name")
        XCTAssertTrue(try g.foundation("URLByAppendingPathExtension:",base,"NSURL",g.modelText("../invalid")))
        XCTAssertEqual(g.cpu.x[0],0)
        let slot = try g.cpu.reserve(8)
        g.cpu.x[3] = 1
        g.cpu.x[4] = slot
        let read = "dataWithContentsOfURL:options:error:"
        XCTAssertTrue(try g.foundation(read,0,"NSData",url))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.attributes[try g.cpu.read(slot,8)]?["code"],260)
        try g.cpu.write(slot,0,8)
        let exists = "checkResourceIsReachableAndReturnError:"
        XCTAssertTrue(try g.foundation(exists,url,"NSURL",slot))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.attributes[try g.cpu.read(slot,8)]?["code"],260)
        try g.cpu.write(slot,0,8)
        g.collection.files[name] = Data([0,10,255])
        XCTAssertTrue(try g.foundation(exists,url,"NSURL",slot))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertEqual(try g.cpu.read(slot,8),0)
        let folder = "/App/Library/Cache"
        g.collection.directories.insert(folder)
        XCTAssertTrue(try g.foundation("fileURLWithPath:",0,"NSURL",g.modelText(folder)))
        XCTAssertTrue(try g.foundation(exists,g.cpu.x[0],"NSURL",0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation(read,0,"NSData",url))
        XCTAssertEqual(g.collection.data[g.cpu.x[0]],Data([0,10,255]))
        XCTAssertEqual(try g.cpu.read(slot,8),0)
    }

    func testNowReturnsCurrentDateIndependentOfFloatingPointArguments() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let before = Date().timeIntervalSinceReferenceDate
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        XCTAssertTrue(try g.foundation("now",0,"NSDate",0))
        let time = try XCTUnwrap(g.collection.dates[g.cpu.x[0]])
        XCTAssertTrue(time >= before && time <= Date().timeIntervalSinceReferenceDate)
    }

    func testCacheDateOrderPreservesOriginalKeysAndValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let selector = "keysSortedByValueUsingSelector:", compare = try g.registerSelector("compare:")
        for kind in ["NSDictionary","NSMutableDictionary"] {
            let dictionary = try g.make(kind)
            let a = try g.make("NSString"), b = try g.make("NSString")
            g.stringValues[a] = "a"
            g.stringValues[b] = "b"
            let recent = try g.make("NSDate"), old = try g.make("NSDate")
            g.collection.dates[recent] = 80
            g.collection.dates[old] = 19.5
            XCTAssertTrue(try g.foundation(selector,dictionary,kind,compare))
            XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[])
            g.collection.dictionaries[dictionary] = ["sa":recent,"sb":old]
            g.originalKeys[dictionary] = ["sa":a,"sb":b]
            XCTAssertTrue(try g.foundation(selector,dictionary,kind,compare))
            XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[b,a])
            XCTAssertTrue(try g.foundation("objectForKey:",dictionary,kind,b))
            XCTAssertEqual(g.cpu.x[0],old)
            let invalid = try g.registerSelector("unknown:")
            XCTAssertThrowsError(try g.foundation(selector,dictionary,kind,invalid))
        }
    }

    func testCacheFormatUsesStackForVarargsAndX3ForExplicitList() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let format = try g.make("NSString"), name = try g.make("NSString")
        g.stringValues[format] = "%@.%02d"
        g.stringValues[name] = "cache"
        let list = try g.cpu.reserve(16)
        for (slot,index) in [(g.cpu.x[31],3),(list,12)] {
            try g.cpu.write(slot,name,8)
            try g.cpu.write(slot+8,index,8)
        }
        for kind in ["NSString","NSMutableString"] {
            let object = try g.make(kind)
            g.cpu.x[3] = list
            XCTAssertTrue(try g.foundation("initWithFormat:",object,kind,format))
            XCTAssertEqual(g.cpu.x[0],object)
            XCTAssertEqual(g.stringValues[object],"cache.03")
            XCTAssertTrue(try g.foundation("initWithFormat:arguments:",object,kind,format))
            XCTAssertEqual(g.cpu.x[0],object)
            XCTAssertEqual(g.stringValues[object],"cache.12")
        }
    }

    func testCacheURLStaysInGuestAndRetainsStringComponents() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let parts = try g.make("NSArray")
        let base = try g.make("NSString"), name = try g.make("NSString")
        g.collection.arrays[parts] = [base,name]
        g.stringValues[base] = "/App/Library/Caches/"
        g.stringValues[name] = "images.日本"
        let method = "fileURLWithPathComponents:"
        XCTAssertTrue(try g.foundation(method,0,"NSURL",parts))
        XCTAssertEqual(g.collection.filePaths[g.cpu.x[0]],"/App/Library/Caches/images.日本")
        g.stringValues[name] = "../outside"
        XCTAssertThrowsError(try g.foundation(method,0,"NSURL",parts))
        g.stringValues[base] = "/other"
        g.stringValues[name] = "file"
        XCTAssertThrowsError(try g.foundation(method,0,"NSURL",parts))
        g.stringValues[name] = "no\0way"
        XCTAssertThrowsError(try g.foundation(method,0,"NSURL",parts))
    }

    func testBoundedStringCopyPadsOnlyAfterTerminator() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let destination = try cpu.reserve(8), source = try cpu.reserve(16)+12
        try cpu.write(destination,-1,8)
        try cpu.write(source,0x00636261,4)
        cpu.x[0] = destination
        cpu.x[1] = source
        cpu.x[2] = 2
        try g.dispatch("_strncpy")
        XCTAssertEqual(cpu.x[0],destination)
        XCTAssertEqual(try cpu.read(destination,3),0xff6261)
        cpu.x[2] = 7
        cpu.x[3] = 5
        XCTAssertThrowsError(try g.dispatch("___strncpy_chk"))
        XCTAssertEqual(try cpu.read(destination,3),0xff6261)
        cpu.x[3] = 8
        try g.dispatch("___strncpy_chk")
        XCTAssertEqual(try cpu.read(destination,7),0x636261)
        XCTAssertEqual(try cpu.read(destination+7,1),255)
        cpu.x[1] = 0
        cpu.x[2] = 0
        try g.dispatch("_strncpy")
        cpu.x[2] = -1
        XCTAssertThrowsError(try g.dispatch("_strncpy"))
    }

    func testSortUnsignedValuesAboveSignedMaximum() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let dict = try g.make("NSDictionary"), a = try g.make("NSObject"), b = try g.make("NSObject")
        XCTAssertTrue(try g.foundation("numberWithUnsignedLongLong:",0,"NSNumber",-1))
        let large = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("numberWithInteger:",0,"NSNumber",0))
        g.collection.dictionaries[dict] = ["p"+String(a):large,"p"+String(b):g.cpu.x[0]]
        let method = try g.registerSelector("compare:")
        XCTAssertTrue(try g.foundation("keysSortedByValueUsingSelector:",dict,"NSDictionary",method))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[b,a])
    }

    func testSortByStringValuesProducesGuestArray() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let dictionary = try g.make("NSDictionary")
        let keyA = try g.make("NSObject"), keyB = try g.make("NSObject")
        let a = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "Zebra"
        g.stringValues[b] = "apple"
        g.collection.dictionaries[dictionary] = ["p"+String(keyA):a,"p"+String(keyB):b]
        let method = try g.registerSelector("caseInsensitiveCompare:")
        XCTAssertTrue(try g.foundation("keysSortedByValueUsingSelector:",dictionary,"NSDictionary",method))
        XCTAssertEqual(g.type(g.cpu.x[0]),"NSArray")
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[keyB,keyA])
    }
}
