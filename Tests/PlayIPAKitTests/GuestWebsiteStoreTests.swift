import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestWebsiteStoreTests: XCTestCase {
    func testReadOnlyCookieStoreIsPerDataStoreAndDeliversAnEmptyArrayOnce() throws {
        // The guest block records its NSArray argument and increments a counter.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9401008,0xf9000101,0xf9400509,0x91000529,0xf9000509,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,24))
        g.image.imports[8192] = "__NSConcreteStackBlock"
        g.image.imports[8200] = "_OBJC_CLASS_$_WKWebsiteDataStore"
        g.argv = g.cpu.x[31]
        @discardableResult
        func send(_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = arg
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        let store = try send(8200,"defaultDataStore"), other = try send(8200,"nonPersistentDataStore")
        let cookies = try send(store,"httpCookieStore")
        XCTAssertEqual(g.type(cookies),"WKHTTPCookieStore")
        XCTAssertEqual(try send(store,"httpCookieStore"),cookies)
        XCTAssertNotEqual(try send(other,"httpCookieStore"),cookies)
        let observer = try g.make("NSObject")
        try send(cookies,"addObserver:",observer)
        let result = try g.cpu.reserve(16), descriptor = try g.cpu.reserve(16), ref = g.cpu.low+256
        try g.cpu.write(descriptor+8,40,8)
        try g.cpu.write(ref,8192,8)
        try g.cpu.write(ref+16,4096,8)
        try g.cpu.write(ref+24,descriptor,8)
        try g.cpu.write(ref+32,result,8)
        try send(cookies,"getAllCookies:",ref)
        try g.cpu.write(ref+32,0,8)
        try send(cookies,"removeObserver:",observer)
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertEqual(try g.cpu.read(result,8),0)
        try g.drainBlocks()
        try g.drainBlocks()
        let array = try g.cpu.read(result,8)
        XCTAssertEqual(g.type(array),"NSArray")
        XCTAssertEqual(try send(array,"count"),0)
        XCTAssertEqual(try g.cpu.read(result+8,8),1)
    }

    func testPrivateStoreHasNoHostRecordsAndRepliesOnNextDrain() throws {
        // The fetch callback saves its array argument. Removal increments a counter.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9401008,0xf9000101,0xd65f03c0,
                                0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,32))
        g.image.imports[8192] = "__NSConcreteStackBlock"
        g.image.imports[8200] = "_OBJC_CLASS_$_WKWebsiteDataStore"
        g.argv = g.cpu.x[31]
        let result = try g.cpu.reserve(16), descriptor = try g.cpu.reserve(16), ref = g.cpu.low+256
        try g.cpu.write(descriptor+8,40,8)
        try g.cpu.write(ref,8192,8)
        try g.cpu.write(ref+16,4096,8)
        try g.cpu.write(ref+24,descriptor,8)
        try g.cpu.write(ref+32,result,8)
        @discardableResult
        func send(_ id:Int,_ selector:String,_ a:Int = 0,_ b:Int = 0,_ c:Int = 0) throws -> Int {
            g.cpu.x[0] = id
            g.cpu.x[2] = a
            g.cpu.x[3] = b
            g.cpu.x[4] = c
            try g.dispatch("_objc_msgSend$"+selector)
            return g.cpu.x[0]
        }
        let store = try send(8200,"defaultDataStore"), types = try send(8200,"allWebsiteDataTypes")
        XCTAssertEqual(g.type(store),"WKWebsiteDataStore")
        XCTAssertEqual(try send(8200,"defaultDataStore"),store)
        XCTAssertNotEqual(try send(8200,"nonPersistentDataStore"),store)
        XCTAssertEqual(g.type(types),"NSSet")
        try send(store,"fetchDataRecordsOfTypes:completionHandler:",types,ref)
        try g.cpu.write(ref+16,4108,8)
        try g.cpu.write(ref+32,result+8,8)
        XCTAssertEqual(try g.cpu.read(result,8),0)
        try g.drainBlocks()
        let records = try g.cpu.read(result,8)
        XCTAssertEqual(g.type(records),"NSArray")
        XCTAssertEqual(try send(records,"count"),0)
        try send(store,"removeDataOfTypes:forDataRecords:completionHandler:",types,records,ref)
        XCTAssertEqual(try g.cpu.read(result+8,8),0)
        try g.drainBlocks()
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result+8,8),1)
    }
}
