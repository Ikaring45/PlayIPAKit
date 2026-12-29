import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAnyArrayTests: XCTestCase {
    func testConditionalStringArrayCastValidatesEveryElementAndWritesPairs() throws {
        let bytes = Data(count:32)+Data("SaySSG".utf8)+Data(count:24)
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,32))
        g.image.imports[5000] = "_$sypN"
        g.cpu.x[0] = 4096
        g.cpu.x[1] = 6
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let target = g.cpu.x[0], src = try g.cpu.reserve(32), dst = try g.cpu.reserve(8)
        let array = try g.make("NSArray"), a = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "short"
        g.stringValues[b] = "長い文字列の確認"
        try g.bridgeObject(array,into:src)
        func cast(_ flags:Int = 6) throws -> Int {
            g.cpu.x[0] = dst
            g.cpu.x[1] = src
            g.cpu.x[2] = 5000
            g.cpu.x[3] = target
            g.cpu.x[4] = flags
            try g.dispatch("_swift_dynamicCast")
            return g.cpu.x[0]
        }
        g.collection.arrays[array] = [a,b]
        XCTAssertEqual(try cast(),1)
        let buffer = try g.cpu.read(dst,8)
        XCTAssertEqual(try g.cpu.read(buffer+16,8),2)
        XCTAssertEqual(try g.swiftString(g.cpu.read(buffer+32,8),g.cpu.read(buffer+40,8)),"short")
        XCTAssertEqual(try g.swiftString(g.cpu.read(buffer+48,8),g.cpu.read(buffer+56,8)),"長い文字列の確認")
        g.collection.arrays[array] = [a,try g.make("NSNumber")]
        XCTAssertEqual(try cast(),0)
        XCTAssertEqual(try g.cpu.read(dst,8),buffer)
        XCTAssertThrowsError(try cast(7))
        g.collection.arrays[array] = []
        XCTAssertEqual(try cast(),1)
        XCTAssertEqual(try g.cpu.read(g.cpu.read(dst,8)+16,8),0)
    }

    func testCountedSetEnumeratesDistinctObjectsAndTracksRepeatedAdds() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let array = try g.make("NSArray")
        let a = try g.make("NSString"), same = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "same"
        g.stringValues[same] = "same"
        g.stringValues[b] = "other"
        g.collection.arrays[array] = [a,b,same]
        XCTAssertTrue(try g.foundation("setWithArray:",0,"NSCountedSet",array))
        let set = g.cpu.x[0]
        func call(_ name:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = set
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend$"+name)
            return g.cpu.x[0]
        }
        XCTAssertEqual(try call("count"),2)
        XCTAssertEqual(try call("countForObject:",same),2)
        let copy = try call("copy")
        _ = try call("removeObject:",same)
        XCTAssertEqual(try call("countForObject:",a),1)
        _ = try call("removeObject:",a)
        XCTAssertEqual(try call("count"),1)
        let all = try call("allObjects")
        XCTAssertEqual(g.collection.arrays[all] ?? [],[b])
        _ = try call("addObject:",a)
        XCTAssertEqual(try call("count"),2)
        XCTAssertTrue(try g.foundation("countForObject:",copy,"NSCountedSet",a))
        XCTAssertEqual(g.cpu.x[0],2)
    }

    func testDictionaryKeyAndObjectEnumeratorsHaveSeparateCursors() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let map = try g.make("NSMutableDictionary")
        g.collection.dictionaries[map] = ["sb":2,"sa":1]
        XCTAssertTrue(try g.foundation("objectEnumerator",map,"NSMutableDictionary",0))
        let values = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("keyEnumerator",map,"NSMutableDictionary",0))
        let keys = g.cpu.x[0]
        for index in 0..<2 {
            XCTAssertTrue(try g.foundation("nextObject",values,"NSEnumerator",0))
            XCTAssertEqual(g.cpu.x[0],index+1)
            XCTAssertTrue(try g.foundation("nextObject",keys,"NSEnumerator",0))
            XCTAssertEqual(try g.text(g.cpu.x[0]),["a","b"][index])
        }
        XCTAssertTrue(try g.foundation("nextObject",values,"NSEnumerator",0))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testArrayRangeUsesBothRegistersAndBoundsBeforeAdding() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSMutableArray")
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        g.collection.arrays[source] = [a,b,a]
        g.cpu.x[0] = source
        g.cpu.x[2] = 1
        g.cpu.x[3] = 2
        try g.dispatch("_objc_msgSend$subarrayWithRange:")
        let copy = g.cpu.x[0]
        XCTAssertEqual(g.type(copy),"NSArray")
        XCTAssertEqual(g.collection.arrays[copy],[b,a])
        g.cpu.x[3] = 2
        XCTAssertTrue(try g.foundation("removeObjectsInRange:",source,"NSMutableArray",1))
        XCTAssertEqual(g.collection.arrays[source],[a])
        XCTAssertEqual(g.collection.arrays[copy],[b,a])
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation("subarrayWithRange:",copy,"NSArray",2))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[])
        for (index,length) in [(1,Int.max),(Int.max,1),(-1,0),(0,-1),(3,0)] {
            g.cpu.x[3] = length
            XCTAssertThrowsError(try g.foundation("subarrayWithRange:",copy,"NSArray",index))
        }
    }

    func testArrayAndDictionaryCopyItemsKeepOrCopyImmediateChildren() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let child = try g.make("NSMutableArray"), leaf = try g.make("NSString")
        g.collection.arrays[child] = [leaf]
        let source = try g.make("NSArray"), dictionary = try g.make("NSDictionary")
        g.collection.arrays[source] = [child]
        g.collection.dictionaries[dictionary] = ["skey":child]
        for flag in [0,1] {
            let array = try g.make("NSArray"), result = try g.make("NSDictionary")
            g.cpu.x[3] = flag
            XCTAssertTrue(try g.foundation("initWithArray:copyItems:",array,"NSArray",source))
            XCTAssertEqual(g.cpu.x[0],array)
            XCTAssertTrue(try g.foundation("initWithDictionary:copyItems:",result,"NSDictionary",dictionary))
            XCTAssertEqual(g.cpu.x[0],result)
            for value in [g.collection.arrays[array]?.first ?? 0,g.collection.dictionaries[result]?["skey"] ?? 0] {
                XCTAssertEqual(value == child,flag == 0)
                XCTAssertEqual(g.collection.arrays[value] ?? [],[leaf])
            }
        }
    }

    private func guest() throws -> UIKitGuest {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "_$sypN"
        g.image.imports[4104] = "_OBJC_CLASS_$_NSObject"
        g.image.imports[4112] = "__swiftEmptyArrayStorage"
        g.image.relocated[4112] = 4112
        try g.installEmptyCollections()
        return g
    }

    private func convert(_ g:UIKitGuest,_ array:Int,metadata:Int = 4096) throws -> Int {
        g.cpu.x[0] = array
        g.cpu.x[1] = metadata
        try g.dispatch("_$sSa10FoundationE36_unconditionallyBridgeFromObjectiveCySayxGSo7NSArrayCSgFZ")
        return g.cpu.x[0]
    }

    func testSwiftBridgeReadsInheritedGuestArrayPrimitivesAndValidatesResults() throws {
        // The guest stores count at +8 and object references at +16 + index*8.
        var data = Data(count:32+192)
        for var word:UInt32 in [0xf9400400,0xd65f03c0,0x8b020c08,0xf9400900,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        let base = 4096, parent = base+64, code = base+192
        g.image.segments.append((base,32,data.count-32))
        let array = try g.make("DerivedContainer")
        g.classes[base] = "DerivedContainer"
        g.classIDs["DerivedContainer"] = base
        g.classes[parent] = "PrimitiveContainer"
        g.classIDs["PrimitiveContainer"] = parent
        g.image.relocated[base+8] = parent
        g.image.relocated[base+32] = base+128
        g.image.relocated[parent+8] = 8192
        g.image.imports[8192] = "_OBJC_CLASS_$_NSMutableArray"
        g.image.imports[8200] = "_$syXlN"
        g.addedMethods["PrimitiveContainer"] = ["count":code,"objectAtIndex:":code+8]
        let a = try g.make("NSString"), b = try g.make("NSObject")
        try g.cpu.write(array+8,2,8)
        try g.cpu.write(array+16,a,8)
        try g.cpu.write(array+24,b,8)
        let first = try convert(g,array,metadata:8200)
        XCTAssertEqual(try g.cpu.read(first+16,8),2)
        XCTAssertEqual(try g.cpu.read(first+32,8),a)
        XCTAssertEqual(try g.cpu.read(first+40,8),b)
        try g.cpu.write(array+16,b,8)
        let second = try convert(g,array,metadata:8200)
        XCTAssertEqual(try g.cpu.read(first+32,8),a)
        XCTAssertEqual(try g.cpu.read(second+32,8),b)
        XCTAssertNil(g.collection.arrays[array])
        try g.cpu.write(array+24,0,8)
        XCTAssertThrowsError(try convert(g,array,metadata:8200))
        try g.cpu.write(array+8,4097,8)
        XCTAssertThrowsError(try convert(g,array,metadata:8200))
        try g.cpu.write(array+8,0,8)
        let empty = try convert(g,array,metadata:8200)
        XCTAssertEqual(try g.cpu.read(empty+16,8),0)
        g.image.imports[8192] = "_OBJC_CLASS_$_NSObject"
        XCTAssertThrowsError(try convert(g,array,metadata:8200))
    }

    func testObjectiveCProtocolArrayUsesOneWordAndChecksConformance() throws {
        let base = 4096
        var data = Data(count:32+352)
        func put(_ offset:Int,_ word:Int) {
            for i in 0..<8 { data[32+offset+i] = UInt8(truncatingIfNeeded:word >> (i*8)) }
        }
        let mangled = "So5Probe_p"
        for (i,b) in mangled.utf8.enumerated() { data[32+i] = b }
        put(32,base+64)
        put(64+8,base+112)
        for (i,b) in "Probe".utf8.enumerated() { data[32+112+i] = b }
        put(128+32,base+192)
        put(192+40,base+256)
        put(256,1)
        put(264,base+64)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,352))
        g.image.sections["__objc_protolist"] = (base+32,8)
        g.cpu.x[0] = base
        g.cpu.x[1] = mangled.utf8.count
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let metadata = g.cpu.x[0], array = try g.make("NSArray")
        let a = try g.make("Observer"), b = try g.make("Observer")
        g.classes[base+128] = "Observer"
        g.classIDs["Observer"] = base+128
        g.collection.arrays[array] = [a,b]
        let storage = try convert(g,array,metadata:metadata)
        XCTAssertEqual(try g.cpu.read(storage+16,8),2)
        XCTAssertEqual(try g.cpu.read(storage+32,8),a)
        XCTAssertEqual(try g.cpu.read(storage+40,8),b)
        g.collection.arrays[array] = [a,try g.make("NSNull")]
        XCTAssertThrowsError(try convert(g,array,metadata:metadata))
    }

    func testGuestSortSelectorUsesReceiverAndArgumentAndPreservesEqualOrder() throws {
        let base = 4096
        var data = Data(count:32+256)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(8,8192)
        put(32,base+64)
        put(64+8,24,4)
        put(64+32,base+128)
        put(128,24,4)
        put(132,1,4)
        put(136,base+168)
        put(152,base+192)
        for (i,byte) in "orderByRank:".utf8.enumerated() { put(168+i,Int(byte),1) }
        put(192,0xf9400808,4) // ldr x8, [x0,#16]
        put(196,0xf9400849,4) // ldr x9, [x2,#16]
        put(200,0xcb090100,4) // sub x0, x8, x9
        put(204,0xd65f03c0,4)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((base,32,256))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSObject"
        g.classes[base] = "Rank"
        g.classIDs["Rank"] = base
        g.initializedClasses.insert(base)
        let a = try g.make("Rank"), b = try g.make("Rank"), c = try g.make("Rank")
        try g.cpu.write(a+16,1,8)
        try g.cpu.write(b+16,0,8)
        try g.cpu.write(c+16,1,8)
        let array = try g.make("NSMutableArray")
        func sort(_ selector:String,_ name:String) throws -> [Int] {
            g.cpu.x[0] = array
            g.cpu.x[2] = try g.registerSelector(name)
            try g.dispatch("_objc_msgSend$"+selector)
            return g.collection.arrays[g.cpu.x[0]] ?? []
        }
        g.collection.arrays[array] = []
        XCTAssertEqual(try sort("sortedArrayUsingSelector:","unknown:"),[])
        g.collection.arrays[array] = [a,c,b]
        XCTAssertEqual(try sort("sortedArrayUsingSelector:","orderByRank:"),[b,a,c])
        XCTAssertEqual(g.collection.arrays[array],[a,c,b])
        XCTAssertThrowsError(try sort("sortUsingSelector:","unknown:"))
        XCTAssertEqual(try sort("sortUsingSelector:","orderByRank:"),[b,a,c])
        XCTAssertEqual(g.collection.arrays[array],[b,a,c])
        let x = try g.make("NSString"), y = try g.make("NSString")
        g.stringValues[x] = "Z"
        g.stringValues[y] = "a"
        g.collection.arrays[array] = [x,y]
        XCTAssertEqual(try sort("sortedArrayUsingSelector:","caseInsensitiveCompare:"),[y,x])
    }

    func testMapTableEnumeratesKeysInBatches() throws {
        let g = try guest(), cpu = g.cpu
        let table = try g.make("NSMapTable"), value = try g.make("NSNumber")
        let first = try g.make("NSObject"), last = try g.make("NSObject")
        for key in [last,first] {
            cpu.x[0] = table
            cpu.x[2] = value
            cpu.x[3] = key
            try g.dispatch("_objc_msgSend$setObject:forKey:")
        }
        let state = try cpu.reserve(64), buffer = try cpu.reserve(8)
        try cpu.write(state,0,8)
        func next() throws -> Int {
            cpu.x[0] = table
            cpu.x[2] = state
            cpu.x[3] = buffer
            cpu.x[4] = 1
            try g.dispatch("_objc_msgSend$countByEnumeratingWithState:objects:count:")
            return cpu.x[0]
        }
        for (index,key) in [first,last].sorted(by:{String($0) < String($1)}).enumerated() {
            XCTAssertEqual(try next(),1)
            XCTAssertEqual(try cpu.read(state,8),index+1)
            XCTAssertEqual(try cpu.read(state+8,8),buffer)
            XCTAssertEqual(try cpu.read(buffer,8),key)
        }
        XCTAssertEqual(try next(),0)
        try cpu.write(state,3,8)
        XCTAssertThrowsError(try next())
    }

    func testAnyArrayKeepsEachDynamicTypeAndSnapshotsMutableInput() throws {
        let g = try guest(), cpu = g.cpu
        let number = try g.make("NSNumber"), object = try g.make("NSObject")
        let items = [number,object,number]
        for kind in ["NSArray","NSMutableArray"] {
            let source = try g.make(kind)
            g.collection.arrays[source] = items
            let storage = try convert(g,source)
            if kind == "NSMutableArray" { g.collection.arrays[source] = [object] }
            XCTAssertEqual(try cpu.read(storage+16,8),items.count)
            for (i,item) in items.enumerated() {
                let slot = storage+32+i*32
                let metadata = try cpu.read(slot+24,8)
                XCTAssertEqual(try cpu.read(slot,8),item)
                XCTAssertEqual(try g.guestObjectType(item),metadata)
                XCTAssertEqual(try g.objectiveCValue(at:slot,metadata:metadata),item)
            }
        }
    }

    func testContiguousObjectArrayCapacityGrowthAndSnapshot() throws {
        let g = try guest(), cpu = g.cpu
        let variable = try cpu.reserve(8)
        try cpu.write(variable,cpu.read(4112,8),8)
        cpu.x[20] = variable
        cpu.x[0] = 2
        try g.dispatch("_$ss15ContiguousArrayV15reserveCapacityyySiFyXl_Ts5")
        let initial = try cpu.read(variable,8)
        let values = [try g.make("NSObject"),try g.make("NSNumber"),try g.make("NSObject")]
        for (i,value) in values.enumerated() {
            cpu.x[0] = i
            try g.dispatch("_$ss15ContiguousArrayV36_reserveCapacityAssumingUniqueBuffer8oldCountySi_tFyXl_Ts5")
            cpu.x[0] = i
            cpu.x[1] = value
            try g.dispatch("_$ss15ContiguousArrayV37_appendElementAssumeUniqueAndCapacity_03newD0ySi_xntFyXl_Ts5")
        }
        try g.dispatch("_$ss15ContiguousArrayV12_endMutationyyFyXl_Ts5")
        let grown = try cpu.read(variable,8)
        XCTAssertNotEqual(grown,initial)
        XCTAssertEqual(try cpu.read(initial+16,8),2)
        let result = try g.bridgeObjectArray(grown)
        XCTAssertEqual(g.collection.arrays[result],values)
        try g.dispatch("_$ss15ContiguousArrayV034_makeUniqueAndReserveCapacityIfNotD0yyFyXl_Ts5")
        XCTAssertNotEqual(try cpu.read(variable,8),grown)
        cpu.x[0] = 8
        XCTAssertThrowsError(try g.dispatch("_$ss15ContiguousArrayV36_reserveCapacityAssumingUniqueBuffer8oldCountySi_tFyXl_Ts5"))
        cpu.x[0] = 4097
        XCTAssertThrowsError(try g.dispatch("_$ss15ContiguousArrayV15reserveCapacityyySiFyXl_Ts5"))
    }

    func testAllocatedContiguousObjectArrayChecksSizeAndMetadataBeforeBridging() throws {
        let base = 4096
        var bytes = Data(count:32+64)
        bytes[32] = 2
        bytes[33] = 31 // Indirect symbolic reference from offset 1 to offset 32.
        for (i,byte) in "yyXlG".utf8.enumerated() { bytes[32+5+i] = byte }
        let g = try UIKitGuest(MachImage(bytes)), cpu = g.cpu
        g.image.segments.append((base,32,64))
        g.image.imports[base+32] = "_$ss23_ContiguousArrayStorageCMn"
        cpu.x[0] = base
        cpu.x[1] = 10
        try g.dispatch("_swift_getTypeByMangledNameInContext2")
        let metadata = cpu.x[0]
        cpu.x[1] = 40
        cpu.x[2] = 7
        try g.dispatch("_swift_allocObject")
        let storage = cpu.x[0], object = try g.make("NSObject")
        XCTAssertEqual(try cpu.read(storage,8),metadata)
        try cpu.write(storage+16,1,8)
        try cpu.write(storage+24,3,8)
        try cpu.write(storage+32,object,8)
        let result = try g.bridgeObjectArray(storage)
        XCTAssertEqual(g.type(result),"NSArray")
        XCTAssertEqual(g.collection.arrays[result],[object])
        try cpu.write(storage+24,(100 << 1) | 1,8)
        XCTAssertThrowsError(try g.bridgeObjectArray(storage))
        try cpu.write(storage+24,3,8)
        try cpu.write(storage,g.make("Swift.Other.Type"),8)
        XCTAssertThrowsError(try g.bridgeObjectArray(storage))
    }

    func testTypedReferenceArrayChecksEveryObjectAndUsesWordStride() throws {
        let g = try guest(), cpu = g.cpu
        g.image.imports[4120] = "_OBJC_CLASS_$_UIView"
        let cls = try g.importedClassMetadata(4120)
        let source = try g.make("NSArray"), view = try g.make("UIView"), label = try g.make("UILabel")
        g.collection.arrays[source] = [view,label]
        let p = try convert(g,source,metadata:cls)
        XCTAssertEqual(try cpu.read(p+32,8),view)
        XCTAssertEqual(try cpu.read(p+40,8),label)
        XCTAssertEqual(try g.objectArrayLimit(p),2)
        let result = try g.bridgeObjectArray(p)
        XCTAssertEqual(g.collection.arrays[result],[view,label])
        g.collection.arrays[source] = [view,try g.make("NSString")]
        XCTAssertThrowsError(try convert(g,source,metadata:cls))
    }

    func testAnyArrayConvertsNilAndEmptySources() throws {
        let g = try guest()
        let empty = try g.make("NSArray")
        g.collection.arrays[empty] = []
        for source in [0,empty] {
            let storage = try convert(g,source)
            XCTAssertNotEqual(storage,0)
            XCTAssertEqual(try g.cpu.read(storage+16,8),0)
        }
    }

    func testAnyArrayRejectsInvalidSourceTypeMetadataElementsAndCount() throws {
        let g = try guest(), number = try g.make("NSNumber")
        let array = try g.make("NSArray"), set = try g.make("NSSet")
        g.collection.arrays[set] = [number]
        g.collection.arrays[array] = [number]
        XCTAssertThrowsError(try convert(g,set))
        XCTAssertThrowsError(try convert(g,array,metadata:0x6000))
        for bad in [0,0x7000] {
            g.collection.arrays[array] = [number,bad]
            XCTAssertThrowsError(try convert(g,array))
        }
        g.collection.arrays[array] = Array(repeating:number,count:4097)
        XCTAssertThrowsError(try convert(g,array))
    }

    func testImportedCoreDataOptionsAreSeparateStringKeys() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "_NSMigratePersistentStoresAutomaticallyOption"
        g.image.imports[4104] = "_NSInferMappingModelAutomaticallyOption"
        g.image.imports[4112] = "_NSSQLiteStoreType"
        for ref in [4096,4104,4112] { XCTAssertEqual(g.type(ref),"NSString") }
        XCTAssertEqual(try g.text(4112),"SQLite")
        let dict = try g.make("NSMutableDictionary")
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        for (key,value) in [(4096,first),(4104,second)] {
            g.cpu.x[3] = key
            XCTAssertTrue(try g.foundation("setObject:forKey:",dict,"NSMutableDictionary",value))
        }
        XCTAssertEqual(g.collection.dictionaries[dict]?.count,2)
        for (key,value) in [(4096,first),(4104,second)] {
            XCTAssertTrue(try g.foundation("objectForKey:",dict,"NSMutableDictionary",key))
            XCTAssertEqual(g.cpu.x[0],value)
        }
    }

    func testGuestModelBundleRequiresCurrentModelAndReturnsEntityHashBytes() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Sample"])
        let expected = Data(repeating:0x12,count:32)
        let versions:[String:Any] = [
            "NSManagedObjectModel_CurrentVersionName":"Demo1",
            "NSManagedObjectModel_VersionHashes":["Demo1":["Example":expected]]
        ]
        g.collection.bundles["/Demo.momd/VersionInfo.plist"] =
            try PropertyListSerialization.data(fromPropertyList:versions,format:.binary,options:0)
        let name = try g.make("NSString"), ext = try g.make("NSString")
        g.stringValues[name] = "Demo"
        g.stringValues[ext] = "momd"
        XCTAssertTrue(try g.foundation("mainBundle",0,"NSBundle",0))
        let bundle = g.cpu.x[0]
        func resource() throws -> Int {
            g.cpu.x[3] = ext
            XCTAssertTrue(try g.foundation("URLForResource:withExtension:",bundle,"NSBundle",name))
            return g.cpu.x[0]
        }
        // The version index alone is not a usable model.
        XCTAssertEqual(try resource(),0)
        let objects:[Any] = ["$null",["NSEntities":2],["$classname":"NSManagedObjectModel"],
                             ["$classname":"NSEntityDescription"],["NSEntityName":4],"Example"]
        let archive:[String:Any] = ["$archiver":"NSKeyedArchiver","$top":["root":1],"$objects":objects]
        g.collection.bundles["/Demo.momd/Demo1.mom"] =
            try PropertyListSerialization.data(fromPropertyList:archive,format:.binary,options:0)
        let url = try resource()
        XCTAssertNotEqual(url,0)
        let kind = "NSManagedObjectModel", receiver = try g.make(kind)
        XCTAssertTrue(try g.foundation("initWithContentsOfURL:",receiver,kind,url))
        let model = g.cpu.x[0]
        XCTAssertNotEqual(model,0)
        XCTAssertTrue(try g.foundation("entityVersionHashesByName",model,kind,0))
        let hashes = g.cpu.x[0]
        XCTAssertEqual(g.collection.dictionaries[hashes]?.count,1)
        let hash = try XCTUnwrap(g.collection.dictionaries[hashes]?["sExample"])
        XCTAssertEqual(g.collection.data[hash],expected)
        let store = "NSPersistentStoreCoordinator", coordinator = try g.make(store)
        XCTAssertTrue(try g.foundation("initWithManagedObjectModel:",coordinator,store,0))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.foundation("initWithManagedObjectModel:",coordinator,store,model))
        XCTAssertEqual(g.cpu.x[0],coordinator)
        XCTAssertTrue(try g.foundation("managedObjectModel",coordinator,store,0))
        XCTAssertEqual(g.cpu.x[0],model)
        XCTAssertTrue(try g.foundation("persistentStores",coordinator,store,0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[])
    }
}
