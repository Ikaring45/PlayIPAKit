import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestArchiveTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ coder:Int,_ selector:String,_ arg:Int = 0,_ key:Int = 0) throws -> Int {
        g.cpu.x[0] = coder
        g.cpu.x[2] = arg
        g.cpu.x[3] = key
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func writer(_ g:UIKitGuest) throws -> (Int,Int) {
        let data = try g.make("NSMutableData"), coder = try g.make("NSKeyedArchiver")
        g.collection.data[data] = Data()
        XCTAssertEqual(try send(g,coder,"initForWritingWithMutableData:",data),coder)
        return (coder,data)
    }

    func testStringDescriptionUsesAnImmutableValue() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let name = try g.make("NSMutableString")
        g.stringValues[name] = "first"
        let value = try send(g,name,"description")
        g.stringValues[name] = "second"
        XCTAssertEqual(g.type(value),"NSString")
        XCTAssertEqual(try g.text(value),"first")
        XCTAssertEqual(try send(g,value,"description"),value)
    }

    func testArchiveConvenienceCalls() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let name = try g.make("NSString")
        g.stringValues[name] = "Example"
        XCTAssertTrue(try g.foundation("archivedDataWithRootObject:",0,"NSKeyedArchiver",name))
        let data = g.cpu.x[0]
        XCTAssertEqual(g.type(data),"NSData")
        XCTAssertTrue(try g.foundation("unarchiveObjectWithData:",0,"NSKeyedUnarchiver",data))
        XCTAssertEqual(try g.text(g.cpu.x[0]),"Example")
        XCTAssertTrue(try g.foundation("unarchiveObjectWithData:",0,"NSKeyedUnarchiver",0))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testSecureConvenienceChecksNestedTypesAndReportsError() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let archiver = 8192, value = try g.make("NSString"), array = try g.make("NSArray")
        g.image.imports[archiver] = "_OBJC_CLASS_$_NSKeyedArchiver"
        let selector = "archivedDataWithRootObject:requiringSecureCoding:error:"
        let out = try g.cpu.reserve(8)
        g.stringValues[value] = "roundtrip"
        g.collection.arrays[array] = [value]
        g.cpu.x[4] = out
        let data = try send(g,archiver,selector,array,1)
        XCTAssertEqual(g.type(data),"NSData")
        XCTAssertTrue(try g.foundation("unarchiveObjectWithData:",0,"NSKeyedUnarchiver",data))
        let restored = g.cpu.x[0]
        XCTAssertEqual(try g.text(g.collection.arrays[restored]?.first ?? 0),"roundtrip")
        let unsupported = try g.make("UnsupportedObject")
        g.collection.arrays[array] = [unsupported]
        g.cpu.x[4] = out
        XCTAssertEqual(try send(g,archiver,selector,array,1),0)
        let error = try g.cpu.read(out,8)
        XCTAssertEqual(g.type(error),"NSError")
        XCTAssertEqual(g.attributes[error]?["code"],4866)
        g.cpu.x[4] = 0
        XCTAssertEqual(try send(g,archiver,selector,array,1),0)
        XCTAssertEqual(try g.type(send(g,archiver,selector,value,0)),"NSData")
    }

    func testArchiveRootKey() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let (encoder,data) = try writer(g)
        g.image.imports[8192] = "_NSKeyedArchiveRootObjectKey"
        try send(g,encoder,"encodeInteger:forKey:",12,8192)
        try send(g,encoder,"finishEncoding")
        let decoder = try g.make("NSKeyedUnarchiver")
        _ = try send(g,decoder,"initForReadingWithData:",data)
        let root = try g.make("root")
        XCTAssertEqual(try send(g,decoder,"decodeIntegerForKey:",root),12)
    }

    func testKeyedArchiveCapturesValuesAtEncoding() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let (encoder,data) = try writer(g)
        let key = try g.make("records"), count = try g.make("count")
        let name = try g.make("NSMutableString"), empty = try g.make("NSArray"), list = try g.make("NSMutableArray")
        g.stringValues[name] = "東京"
        g.collection.arrays[empty] = []
        g.collection.arrays[list] = [name,empty]
        try send(g,encoder,"encodeObject:forKey:",list,key)
        try send(g,encoder,"encodeInteger:forKey:",-17,count)
        g.stringValues[name] = "変更"
        g.collection.arrays[list] = []
        try send(g,encoder,"finishEncoding")
        let copy = try g.make("NSData"), decoder = try g.make("NSKeyedUnarchiver")
        g.collection.data[copy] = g.collection.data[data]
        XCTAssertEqual(try send(g,decoder,"initForReadingWithData:",copy),decoder)
        XCTAssertEqual(try send(g,decoder,"containsValueForKey:",key),1)
        XCTAssertEqual(try send(g,decoder,"decodeIntegerForKey:",count),-17)
        let restored = try send(g,decoder,"decodeObjectForKey:",key)
        let items = g.collection.arrays[restored] ?? []
        XCTAssertEqual(items.count,2)
        XCTAssertEqual(try g.text(items.first ?? 0),"東京")
        XCTAssertEqual(g.collection.arrays[items.last ?? 0],[])
        XCTAssertEqual(try send(g,decoder,"decodeObjectForKey:",g.make("missing")),0)
        try send(g,decoder,"finishDecoding")
    }

    func testGuestCodingMethodsUseNestedKeySpace() throws {
        var image = Data(count:32)
        // encodeWithCoder: forwards self's field to the coder with key 0x3000.
        // initWithCoder: reads the field using that key and returns the new self.
        for var op:UInt32 in [0xaa0003e8,0xaa0203e0,0xf9400502,0xd2860003,0x1400001c,
                             0xaa0003f3,0xaa1e03f4,0xaa0203e0,0xd2860002,0x94000019,
                             0xf9000660,0xaa1303e0,0xaa1403fe,0xd65f03c0] {
            withUnsafeBytes(of:&op) { image.append(contentsOf:$0) }
        }
        image.append(Data(count:72))
        let g = try UIKitGuest(MachImage(image))
        g.image.segments.append((4096,32,128))
        g.image.imports[4096+128] = "_objc_msgSend$encodeObject:forKey:"
        g.image.imports[4096+136] = "_objc_msgSend$decodeObjectForKey:"
        g.classes[8192] = "Record"
        g.classIDs["Record"] = 8192
        g.image.relocated[8192+8] = 0
        g.image.relocated[8192+32] = 4096+64
        g.addedMethods["Record"] = ["encodeWithCoder:":4096,"initWithCoder:":4096+20]
        let key = 0x3000, record = try g.make("Record"), title = try g.make("NSString")
        g.stringValues[key] = "value"
        g.stringValues[title] = "Saved"
        try g.cpu.write(record+8,title,8)
        let (encoder,data) = try writer(g)
        try send(g,encoder,"encodeObject:forKey:",record,key)
        try send(g,encoder,"finishEncoding")
        try g.cpu.write(record+8,0,8)
        let reader = try g.make("NSKeyedUnarchiver")
        try send(g,reader,"initForReadingWithData:",data)
        let restored = try send(g,reader,"decodeObjectForKey:",key)
        XCTAssertTrue(restored != record)
        XCTAssertEqual(g.type(restored),"Record")
        XCTAssertEqual(try g.text(g.cpu.read(restored+8,8)),"Saved")
        try send(g,reader,"finishDecoding")
    }

    func testCyclesAndForeignArchivesAreRejected() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let (encoder,data) = try writer(g)
        let cycle = try g.make("NSMutableArray"), key = try g.make("key")
        g.collection.arrays[cycle] = [cycle]
        XCTAssertThrowsError(try send(g,encoder,"encodeObject:forKey:",cycle,key))
        try send(g,encoder,"encodeObject:forKey:",0,key)
        try send(g,encoder,"finishEncoding")
        let other = try UIKitGuest(MachImage(Data(count:32)))
        let foreign = try other.make("NSData"), reader = try other.make("NSKeyedUnarchiver")
        other.collection.data[foreign] = g.collection.data[data]
        XCTAssertThrowsError(try send(other,reader,"initForReadingWithData:",foreign))
    }
}
