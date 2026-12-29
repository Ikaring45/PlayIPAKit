import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPointerKeyTests: XCTestCase {
    @discardableResult
    private func send(_ g: UIKitGuest, _ receiver: Int, _ selector: String,
                      _ first: Int = 0, _ second: Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testAtomicStructCopyPreservesOverlapAndChargesTransferBudget() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let start = cpu.low + 32
        for i in 0..<4 { try cpu.write(start + i*8,100+i,8) }
        func copy(_ dest:Int,_ from:Int,_ count:Int) throws {
            cpu.x[0] = dest
            cpu.x[1] = from
            cpu.x[2] = count
            cpu.x[3] = 1
            cpu.x[4] = 0
            try g.dispatch("_objc_copyStruct")
        }
        cpu.remainingTransfer = 48
        try copy(start+8,start,32)
        for i in 0..<4 { XCTAssertEqual(try cpu.read(start+8+i*8,8),100+i) }
        try copy(start,start+8,16)
        XCTAssertEqual(try cpu.read(start+8,8),101)
        XCTAssertEqual(cpu.remainingTransfer,0)
        XCTAssertThrowsError(try copy(start,start+8,16))
        XCTAssertThrowsError(try copy(start,start+8,-1))
    }

    func testURLIdentityUsesResolvedValueForEqualityHashAndDictionaryLookup() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSURL"
        func url(_ name:String,_ base:Int = 0) throws -> Int {
            let ref = try g.modelText(name)
            return try send(g,8192,"URLWithString:relativeToURL:",ref,base)
        }
        let base = try url("https://example.org/path/")
        let first = try url("image.png?version=1",base)
        let again = try url("https://example.org/path/image.png?version=1")
        let other = try url("image.png?version=2",base)
        XCTAssertNotEqual(first,again)
        XCTAssertEqual(try send(g,first,"isEqual:",again),1)
        XCTAssertEqual(try send(g,first,"hash"),try send(g,again,"hash"))
        XCTAssertEqual(try send(g,first,"isEqual:",other),0)
        XCTAssertEqual(try send(g,first,"isEqual:",0),0)
        let map = try g.make("NSMutableDictionary")
        try send(g,map,"setObject:forKey:",base,first)
        try send(g,map,"setObject:forKey:",first,other)
        XCTAssertEqual(try send(g,map,"objectForKey:",again),base)
        XCTAssertEqual(try send(g,map,"count"),2)
    }

    func testHashTableAnyObjectDoesNotConsumeTheEntry() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let table = try g.make("NSHashTable"), member = try g.make("NSObject")
        XCTAssertEqual(try send(g,table,"anyObject"),0)
        try send(g,table,"addObject:",member)
        XCTAssertEqual(try send(g,table,"anyObject"),member)
        XCTAssertEqual(try send(g,table,"count"),1)
        try send(g,table,"removeObject:",member)
        XCTAssertEqual(try send(g,table,"anyObject"),0)
    }

    func testMapTableUsesGuestEqualityExceptInPointerMode() throws {
        var data = Data(count:32)
        // All instances of this test class compare equal. The two map
        // personalities must nevertheless disagree about their identity.
        for word:UInt32 in [0x52800020,0xd65f03c0] {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        g.classes[8192] = "GroupKey"
        g.classIDs["GroupKey"] = 8192
        g.initializedClasses.insert(8192)
        g.addedMethods["GroupKey"] = ["isEqual:":4096]
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        g.objects[a] = "GroupKey"
        g.objects[b] = "GroupKey"
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        for options in [0,5,0x200,0x205] {
            let map = try g.make("NSMapTable")
            g.cpu.x[4] = 4
            try send(g,map,"initWithKeyOptions:valueOptions:capacity:",options,0)
            try send(g,map,"setObject:forKey:",first,a)
            let pointerMode = options & 0x200 != 0
            XCTAssertEqual(try send(g,map,"objectForKey:",b),pointerMode ? 0 : first)
            try send(g,map,"setObject:forKey:",second,b)
            XCTAssertEqual(try send(g,map,"count"),pointerMode ? 2 : 1)
            XCTAssertEqual(try send(g,map,"objectForKey:",a),pointerMode ? first : second)
            try send(g,map,"removeObjectForKey:",b)
            XCTAssertEqual(try send(g,map,"count"),pointerMode ? 1 : 0)
        }
    }

    func testMapTableLooksUpEquivalentStringsAndNumbersByValue() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let map = try g.make("NSMapTable"), entry = try g.make("NSObject")
        let s1 = try g.modelText("key"), s2 = try g.modelText("key")
        let n1 = try g.make("NSNumber"), n2 = try g.make("NSNumber")
        g.collection.numbers[n1] = 11
        g.collection.numbers[n2] = 11
        for (a,b) in [(s1,s2),(n1,n2)] {
            try send(g,map,"setObject:forKey:",entry,a)
            XCTAssertEqual(try send(g,map,"objectForKey:",b),entry)
        }
        XCTAssertEqual(try send(g,map,"count"),2)
    }

    func testDistinctPointersAndReboxedLookups() throws {
        let g = try UIKitGuest(MachImage(Data(count: 32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSValue"
        let a = try g.make("NSObject"), b = try g.make("NSObject")
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        for selector in ["valueWithNonretainedObject:", "valueWithPointer:"] {
            let map = try g.make("NSMutableDictionary")
            let keyA = try send(g, 8192, selector, a)
            let keyB = try send(g, 8192, selector, b)
            try send(g, map, "setObject:forKeyedSubscript:", first, keyA)
            XCTAssertEqual(try send(g, map, "objectForKeyedSubscript:", keyB), 0)
            try send(g, map, "setObject:forKeyedSubscript:", second, keyB)
            let again = try send(g, 8192, selector, a)
            XCTAssertNotEqual(again, keyA)
            XCTAssertEqual(try send(g, map, "objectForKey:", again), first)
            XCTAssertEqual(try send(g, map, "objectForKey:", keyB), second)
            try send(g, map, "setObject:forKey:", second, again)
            XCTAssertEqual(try send(g, map, "count"), 2)
            XCTAssertEqual(try send(g, map, "objectForKey:", keyA), second)
        }
    }

    func testPointerKeyIsDistinctFromStringAndNumberKeys() throws {
        let g = try UIKitGuest(MachImage(Data(count: 32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_NSValue"
        g.image.imports[8200] = "_OBJC_CLASS_$_NSNumber"
        let map = try g.make("NSMutableDictionary")
        let address = try g.make("NSObject")
        let pointer = try send(g, 8192, "valueWithPointer:", address)
        let number = try send(g, 8200, "numberWithInteger:", address)
        let name = try g.make("NSString"), digits = try g.make("NSString")
        g.stringValues[name] = "NSValue"
        g.stringValues[digits] = String(address)
        let keys = [pointer, number, name, digits]
        for key in keys { try send(g, map, "setObject:forKey:", key, key) }
        XCTAssertEqual(try send(g, map, "count"), keys.count)
        for key in keys { XCTAssertEqual(try send(g, map, "objectForKey:", key), key) }
    }
}
