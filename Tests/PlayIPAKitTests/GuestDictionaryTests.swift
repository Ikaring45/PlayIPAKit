import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDictionaryTests: XCTestCase {
    private let strings = 8192, nsKeys = 8200, arrays = 8208
    private let stringType = 8216, objectType = 8224

    private func guest() throws -> UIKitGuest {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "__swiftEmptyDictionarySingleton"
        g.image.relocated[4096] = 4096
        try g.installEmptyCollections()
        g.ui.dictionaryLayouts[strings] = .stringAny
        g.ui.dictionaryLayouts[nsKeys] = .nsStringKeyAny
        g.ui.dictionaryLayouts[arrays] = .stringArray
        g.image.imports[stringType] = "_$sSSN"
        g.image.imports[objectType] = "_$syXlN"
        return g
    }

    private func resize(_ g:UIKitGuest,_ metadata:Int,_ capacity:Int,from source:Int? = nil) throws -> Int {
        g.cpu.x[0] = try source ?? g.cpu.read(4096,8)
        g.cpu.x[1] = capacity
        g.cpu.x[2] = 0
        g.cpu.x[20] = metadata
        try g.dispatch("_$ss18_DictionaryStorageC6resize8original8capacity4moveAByxq_Gs05__RawaB0C_SiSbtFZ")
        return g.cpu.x[0]
    }

    func testEmptyDictionaryFactoriesBridgeBackToSwift() throws {
        let g = try guest()
        for (type,selector) in [("NSDictionary","dictionary"),("NSMutableDictionary","dictionary"),
                                ("NSMutableDictionary","dictionaryWithCapacity:")] {
            XCTAssertTrue(try g.foundation(selector,0,type,4))
            let dict = g.cpu.x[0]
            XCTAssertEqual(g.collection.dictionaries[dict]?.count,0)
            try g.dispatch("_$sSD10FoundationE36_unconditionallyBridgeFromObjectiveCySDyxq_GSo12NSDictionaryCSgFZ")
            XCTAssertEqual(g.image.imports[g.cpu.x[0]],"__swiftEmptyDictionarySingleton")
        }
    }

    private func imported(_ g:UIKitGuest,_ id:Int) throws -> Int {
        g.image.imports[9000] = "_$sypN"
        g.cpu.x[0] = id
        g.cpu.x[1] = stringType
        g.cpu.x[2] = 9000
        try g.dispatch("_$sSD10FoundationE36_unconditionallyBridgeFromObjectiveCySDyxq_GSo12NSDictionaryCSgFZ")
        return g.cpu.x[0]
    }

    func testFoundationDictionarySupportsSeededSwiftLookupAndCopiesValues() throws {
        let g = try guest(), d = try g.make("NSMutableDictionary")
        g.ui.dictionaryLayouts[strings] = nil
        let kinds = ["NSNumber","NSString","NSArray","NSDictionary"]
        var pairs = [String:Int]()
        for i in 0..<95 {
            let key = i == 0 ? "" : (i % 2 == 0 ? "設定の長いキー\(i)" : "key\(i)")
            pairs["s"+key] = try g.make(kinds[i % kinds.count])
        }
        g.collection.dictionaries[d] = pairs
        let p = try imported(g,d), (info,count) = try g.checkedDictionary(p)
        g.collection.dictionaries[d] = [:]
        XCTAssertEqual(info.layout,.stringAny)
        XCTAssertEqual(count,pairs.count)
        let storage = try g.cpu.reserve(96)
        for (name,ref) in pairs {
            let key = String(name.dropFirst()), pair = try g.encodeString(key)
            g.cpu.x[0] = try g.cpu.read(p+40,8)
            g.cpu.x[8] = storage
            try g.dispatch("_$ss6HasherV5_seedABSi_tcfC")
            g.cpu.x[0] = storage
            g.cpu.x[1] = pair.0
            g.cpu.x[2] = pair.1
            try g.dispatch("_$sSS4hash4intoys6HasherVz_tF")
            g.cpu.x[20] = storage
            try g.dispatch("_$ss6HasherV8finalizeSiyF")
            var found = 0
            for delta in 0..<info.buckets {
                let i = (g.cpu.x[0] &+ delta) & (info.buckets-1)
                if try g.cpu.read(p+64+(i>>3),1) & (1 << (i&7)) == 0 { break }
                let k = info.keys+16*i
                if try g.swiftString(g.cpu.read(k,8),g.cpu.read(k+8,8)) == key {
                    let v = info.values+32*i
                    found = try g.objectiveCValue(at:v,metadata:g.cpu.read(v+24,8))
                    break
                }
            }
            XCTAssertEqual(found,ref)
        }
        let roundTrip = try bridge(g,p)
        XCTAssertEqual(g.collection.dictionaries[roundTrip],pairs)
        XCTAssertEqual(try imported(g,roundTrip),p)
    }

    func testFoundationDictionaryRejectsInvalidKeysNilValuesAndOverflow() throws {
        let g = try guest(), d = try g.make("NSDictionary"), value = try g.make("NSNumber")
        g.collection.dictionaries[d] = ["p123":value]
        XCTAssertThrowsError(try imported(g,d))
        g.collection.dictionaries[d] = ["skey":0]
        XCTAssertThrowsError(try imported(g,d))
        g.collection.dictionaries[d] = Dictionary(uniqueKeysWithValues:(0...4096).map { ("s"+String($0),value) })
        XCTAssertThrowsError(try imported(g,d))
    }

    func testNamedColorKeepsRenderingNameAndUsesUIColorMetadata() throws {
        let g = try guest()
        g.image.imports[9024] = "_OBJC_CLASS_$_UIColor"
        let color = try g.make("systemBlueColor")
        g.namedColors.insert(color)
        g.cpu.x[0] = color
        try g.dispatch("_swift_getObjectType")
        XCTAssertEqual(g.ui.importedClassForMetadata[g.cpu.x[0]],9024)
        XCTAssertEqual(g.type(color),"systemBlueColor")
    }

    private func bridge(_ g:UIKitGuest,_ p:Int) throws -> Int {
        g.cpu.x[0] = p
        try g.dispatch("_$sSD10FoundationE19_bridgeToObjectiveCSo12NSDictionaryCyF")
        XCTAssertEqual(g.type(g.cpu.x[0]),"NSDictionary")
        return g.cpu.x[0]
    }

    private func lookup(_ g:UIKitGuest,_ dictionary:Int,_ key:String) throws -> Int {
        let ref = try g.make("NSString")
        g.stringValues[ref] = key
        XCTAssertTrue(try g.foundation("objectForKey:",dictionary,"NSDictionary",ref))
        return g.cpu.x[0]
    }

    // Model the caller's stores using ABI offsets, independently of the
    // interpreter's bookkeeping. The value initially contains an AnyObject.
    private func put(_ g:UIKitGuest,_ p:Int,_ bucket:Int,_ key:String,_ object:Int) throws {
        let keys = try g.cpu.read(p+48,8), values = try g.cpu.read(p+56,8)
        if try g.cpu.read(p,8) == nsKeys {
            let ref = try g.make("NSString")
            g.stringValues[ref] = key
            try g.cpu.write(keys+8*bucket,ref,8)
        } else {
            let pair = try g.encodeString(key)
            try g.cpu.write(keys+16*bucket,pair.0,8)
            try g.cpu.write(keys+16*bucket+8,pair.1,8)
        }
        try g.cpu.write(values+32*bucket,object,8)
        try g.cpu.write(values+32*bucket+24,objectType,8)
        let word = p+64+8*(bucket/64)
        try g.cpu.write(word,g.cpu.read(word,8) | (1 << (bucket%64)),8)
        try g.cpu.write(p+16,g.cpu.read(p+16,8)+1,8)
    }

    func testNSStringBackedKeysAndBoxedAnyValues() throws {
        let g = try guest()
        let p = try resize(g,nsKeys,3)
        let keys = try g.cpu.read(p+48,8), values = try g.cpu.read(p+56,8)
        XCTAssertEqual(keys,p+72)
        XCTAssertEqual(values,keys+4*8)
        let font = try g.make("UIFont")
        try put(g,p,0,"font",font)
        try put(g,p,3,"label",0)
        let pair = try g.encodeString("見出し")
        try g.cpu.write(values+96,pair.0,8)
        try g.cpu.write(values+104,pair.1,8)
        try g.cpu.write(values+120,stringType,8)
        let d = try bridge(g,p)
        XCTAssertEqual(g.originalKeys[d]?["sfont"],try g.cpu.read(keys,8))
        XCTAssertEqual(try lookup(g,d,"font"),font)
        XCTAssertEqual(try g.text(lookup(g,d,"label")),"見出し")
        XCTAssertEqual(try lookup(g,d,"missing"),0)
    }

    func testStringKeysAcrossOccupancyWordBoundaries() throws {
        let g = try guest()
        let p = try resize(g,strings,49)
        XCTAssertEqual(try g.cpu.read(p+24,8),96)
        XCTAssertEqual(try g.cpu.read(p+48,8),p+80)
        XCTAssertEqual(try g.cpu.read(p+56,8),p+80+128*16)
        let names = ["a","b","長い文字列のキー","end"]
        let objects = try names.map { _ in try g.make("NSNumber") }
        for (i,bucket) in [0,63,64,127].enumerated() { try put(g,p,bucket,names[i],objects[i]) }
        XCTAssertEqual(try g.cpu.read(p+64,8),Int.min | 1)
        XCTAssertEqual(try g.cpu.read(p+72,8),Int.min | 1)
        let d = try bridge(g,p)
        XCTAssertEqual(g.collection.dictionaries[d]?.count,4)
        for i in names.indices { XCTAssertEqual(try lookup(g,d,names[i]),objects[i]) }
    }

    func testGrowthReturnsEmptyBucketsForCallerAndPreservesOriginal() throws {
        let g = try guest()
        for metadata in [strings,nsKeys] {
            let old = try resize(g,metadata,1)
            let value = try g.make("NSObject")
            try put(g,old,1,"one",value)
            let next = try resize(g,metadata,2,from:old)
            XCTAssertTrue(next != old)
            XCTAssertEqual(try g.cpu.read(next+16,8),0)
            XCTAssertEqual(try g.cpu.read(next+24,8),3)
            XCTAssertEqual(try g.cpu.read(next+64,8),~15)
            try put(g,next,2,"one",value)
            try put(g,next,3,"two",value)
            let original = try bridge(g,old), grown = try bridge(g,next)
            XCTAssertEqual(try lookup(g,original,"one"),value)
            XCTAssertEqual(try lookup(g,original,"two"),0)
            XCTAssertEqual(try lookup(g,grown,"two"),value)
            XCTAssertThrowsError(try resize(g,metadata,1,from:next))
        }
    }

    func testResizeRejectsInvalidCapacityStorageAndLayout() throws {
        let g = try guest()
        for size in [-1,0,4097,Int.max] { XCTAssertThrowsError(try resize(g,strings,size)) }
        let p = try resize(g,strings,4096)
        XCTAssertEqual(try g.cpu.read(p+32,1),13)
        XCTAssertThrowsError(try resize(g,nsKeys,2,from:p))
        XCTAssertThrowsError(try resize(g,strings,2,from:p+8))
        XCTAssertThrowsError(try resize(g,0,2))
        let array = try resize(g,arrays,1)
        XCTAssertThrowsError(try bridge(g,array))
    }

    func testSameSizeCopyKeepsSeedAndAgeButHasIndependentBuckets() throws {
        let g = try guest()
        let source = try resize(g,strings,3)
        try g.cpu.write(source+36,97,4)
        try g.cpu.write(source+40,12345,8)
        try put(g,source,2,"key",g.make("NSObject"))
        let copy = try g.allocateDictionary(strings,capacity:3,copying:source)
        XCTAssertEqual(try g.cpu.read(copy+36,4),97)
        XCTAssertEqual(try g.cpu.read(copy+40,8),12345)
        XCTAssertEqual(try g.cpu.read(copy+64,8),~15)
        XCTAssertEqual(try g.cpu.read(source+64,8),~15 | 4)
        XCTAssertEqual(try g.cpu.read(copy+48,8),copy+72)
        XCTAssertEqual(try g.cpu.read(copy+56,8),copy+72+4*16)
    }

    func testRejectsTamperedHeadersAndInconsistentCounts() throws {
        let g = try guest()
        let p = try resize(g,strings,2)
        try put(g,p,0,"name",g.make("NSObject"))
        for offset in [0,24,32,48,56] {
            let original = try g.cpu.read(p+offset,8)
            try g.cpu.write(p+offset,original ^ 1,8)
            XCTAssertThrowsError(try bridge(g,p))
            XCTAssertThrowsError(try resize(g,strings,4,from:p))
            try g.cpu.write(p+offset,original,8)
        }
        for count in [-1,0,2,4] {
            try g.cpu.write(p+16,count,8)
            XCTAssertThrowsError(try bridge(g,p))
        }
        XCTAssertEqual(g.collection.entries,0)
    }

    func testRejectsDuplicateKeysInvalidKeyObjectsAndUnknownAnyMetadata() throws {
        let g = try guest()
        let p = try resize(g,nsKeys,2)
        let object = try g.make("NSObject")
        try put(g,p,0,"same",object)
        try put(g,p,1,"same",object)
        XCTAssertThrowsError(try bridge(g,p))
        let keys = try g.cpu.read(p+48,8), values = try g.cpu.read(p+56,8)
        try g.cpu.write(keys+8,object,8)
        XCTAssertThrowsError(try bridge(g,p))
        let other = try g.make("NSString")
        g.stringValues[other] = "other"
        try g.cpu.write(keys+8,other,8)
        try g.cpu.write(values+32+24,0,8)
        XCTAssertThrowsError(try bridge(g,p))
        XCTAssertEqual(g.collection.entries,0)
    }
}
