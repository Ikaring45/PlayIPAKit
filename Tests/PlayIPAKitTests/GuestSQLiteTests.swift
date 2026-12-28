import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSQLiteTests: XCTestCase {
    private func call(_ g:UIKitGuest,_ operation:String,_ args:Int...) throws -> Int {
        for i in 0..<8 { g.cpu.x[i] = i < args.count ? args[i] : 0 }
        try g.dispatch("_sqlite3_" + operation)
        return g.cpu.x[0]
    }

    private func string(_ g:UIKitGuest,_ value:String) throws -> Int {
        let address = try g.cpu.reserve(value.utf8.count+1)
        for (i,byte) in value.utf8CString.enumerated() { try g.cpu.write(address+i,Int(byte),1) }
        return address
    }

    func testNullDiagnosticsAfterFailedOpenRejectOtherInvalidHandles() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,-1,8)
        XCTAssertEqual(try call(g,"open",string(g,"/outside.db"),slot),14)
        XCTAssertEqual(try g.cpu.read(slot,8),0)
        XCTAssertEqual(try call(g,"errcode",0),7)
        XCTAssertEqual(try call(g,"extended_errcode",0),7)
        let message = try call(g,"errmsg",0), expected = try call(g,"errstr",7)
        XCTAssertNotEqual(message,0)
        for i in 0..<128 {
            let b = try g.cpu.read(expected+i,1)
            XCTAssertEqual(try g.cpu.read(message+i,1),b)
            if b == 0 { break }
        }
        XCTAssertThrowsError(try call(g,"errcode",slot))
    }

    private func open(_ g:UIKitGuest,_ path:String = ":memory:") throws -> Int {
        let slot = try g.cpu.reserve(8)
        XCTAssertEqual(try call(g,"open",string(g,path),slot),0)
        let db = try g.cpu.read(slot,8)
        XCTAssertNotEqual(db,0)
        return db
    }

    private func prepare(_ g:UIKitGuest,_ db:Int,_ sql:String) throws -> Int {
        let slot = try g.cpu.reserve(8)
        XCTAssertEqual(try call(g,"prepare_v2",db,string(g,sql),-1,slot,0),0)
        let statement = try g.cpu.read(slot,8)
        XCTAssertNotEqual(statement,0)
        return statement
    }

    func testManagedStoreRowsVisibleToGuestSQLiteAndRetainedAfterClose() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let path = "/App/Documents/Shared.sqlite"
        let hashes = ["Note":Data(repeating:8,count:32)]
        try g.sql.attachModel(path,hashes:hashes,readOnly:false)
        let payload = try PropertyListSerialization.data(fromPropertyList:["title":"テスト"],format:.binary,options:0)
        let keys = try g.sql.saveModel(path,rows:[.init(id:0,entity:"Note",payload:payload)],deleted:[])
        let db = try open(g,path)
        let query = try prepare(g,db,"SELECT r.id,r.payload,length(m.versionHash) FROM PlayIPARows r JOIN PlayIPAModel m ON m.entity=r.entity")
        XCTAssertEqual(try call(g,"step",query),100)
        XCTAssertEqual(try call(g,"column_int64",query,0),keys[0])
        XCTAssertEqual(try call(g,"column_int",query,2),32)
        let ptr = try call(g,"column_blob",query,1)
        XCTAssertEqual(try call(g,"column_bytes",query,1),payload.count)
        for index in payload.indices { XCTAssertEqual(try g.cpu.read(ptr+index,1),Int(payload[index])) }
        XCTAssertThrowsError(try g.sql.saveModel(path,rows:[],deleted:keys))
        XCTAssertEqual(try call(g,"finalize",query),0)
        XCTAssertEqual(try call(g,"close",db),0)
        XCTAssertEqual(try g.sql.readModel(path,entity:"Note").first?.payload,payload)
    }

    func testSQLiteBindAndReadValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let db = try open(g)
        let stmt = try prepare(g,db,"SELECT ?1, ?2, ?3, ?4, ?5")
        let label = "東京🚆"
        let text = try string(g,label)
        let blob = try g.cpu.reserve(4)
        try g.cpu.write(blob,0xff008001,4)
        let number = -9_000_000_001
        let bits = Int(truncatingIfNeeded:Double(-3.25).bitPattern)
        XCTAssertEqual(try call(g,"bind_int64",stmt,1,number),0)
        g.cpu.fp[0] = bits
        XCTAssertEqual(try call(g,"bind_double",stmt,2),0)
        g.cpu.fp[0] = 0
        XCTAssertEqual(try call(g,"bind_text",stmt,3,text,-1,-1),0)
        XCTAssertEqual(try call(g,"bind_blob",stmt,4,blob,4,-1),0)
        XCTAssertEqual(try call(g,"bind_null",stmt,5),0)
        // SQLITE_TRANSIENT requires a copy before the bind call returns.
        try g.cpu.write(text,0,1)
        try g.cpu.write(blob,0,4)
        XCTAssertEqual(try call(g,"step",stmt),100)
        XCTAssertEqual(try call(g,"column_count",stmt),5)
        XCTAssertEqual(try call(g,"column_int64",stmt,0),number)
        _ = try call(g,"column_double",stmt,1)
        XCTAssertEqual(g.cpu.fp[0],bits)
        let output = try call(g,"column_text",stmt,2)
        XCTAssertEqual(try call(g,"column_bytes",stmt,2),label.utf8.count)
        for (i,byte) in label.utf8CString.enumerated() {
            XCTAssertEqual(try g.cpu.read(output+i,1),Int(UInt8(bitPattern:byte)))
        }
        let bytes = try call(g,"column_blob",stmt,3)
        XCTAssertEqual(try call(g,"column_bytes",stmt,3),4)
        XCTAssertEqual(try g.cpu.read(bytes,4),0xff008001)
        XCTAssertEqual(try call(g,"column_type",stmt,4),5)
        XCTAssertEqual(try call(g,"column_text",stmt,4),0)
        XCTAssertEqual(try call(g,"step",stmt),101)
        XCTAssertEqual(try call(g,"finalize",stmt),0)
        XCTAssertEqual(try call(g,"close",db),0)
    }

    func testNamedMemoryKeepsSeparateHandlesTransactionsAndSessionBoundaries() throws {
        let first = try UIKitGuest(MachImage(Data(count:32)))
        let other = try UIKitGuest(MachImage(Data(count:32)))
        let path = "/App/Library/queue.sqlite"
        let a = try open(first,path)
        XCTAssertEqual(try call(first,"exec",a,string(first,"CREATE TABLE items (id INTEGER)")),0)
        let isolated = try open(other,path)
        XCTAssertEqual(try call(other,"exec",isolated,string(other,"SELECT * FROM items")),1)
        if !GuestSQLite.sharesNamedMemory {
            let slot = try first.cpu.reserve(8)
            XCTAssertEqual(try call(first,"open",string(first,path),slot),5)
            XCTAssertEqual(try first.cpu.read(slot,8),0)
            return
        }
        let b = try open(first,path)
        XCTAssertNotEqual(a,b)
        XCTAssertEqual(try call(first,"exec",b,string(first,"INSERT INTO items VALUES (42)")),0)
        let query = try prepare(first,a,"SELECT id FROM items")
        XCTAssertEqual(try call(first,"step",query),100)
        XCTAssertEqual(try call(first,"column_int",query,0),42)
        XCTAssertEqual(try call(first,"finalize",query),0)
        XCTAssertEqual(try call(first,"exec",b,string(first,"BEGIN")),0)
        XCTAssertEqual(try call(first,"get_autocommit",a),1)
        XCTAssertEqual(try call(first,"get_autocommit",b),0)
        XCTAssertEqual(try call(first,"close",a),0)
        XCTAssertEqual(try call(first,"get_autocommit",b),0)
        XCTAssertEqual(try call(first,"close",b),0)
        let c = try open(first,path)
        XCTAssertEqual(try call(first,"exec",c,string(first,"SELECT * FROM items")),0)
    }

    func testSQLiteRollbackAndReopen() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let path = "/App/Library/test.sqlite"
        let db = try open(g,path)
        for sql in ["CREATE TABLE items(id INTEGER PRIMARY KEY)", "INSERT INTO items VALUES(7)",
                    "BEGIN", "INSERT INTO items VALUES(8)", "ROLLBACK"] {
            let stmt = try prepare(g,db,sql)
            XCTAssertEqual(try call(g,"step",stmt),101)
            XCTAssertEqual(try call(g,"finalize",stmt),0)
        }
        XCTAssertEqual(try call(g,"close",db),0)
        let reopened = try open(g,path)
        let query = try prepare(g,reopened,"SELECT id FROM items ORDER BY id")
        XCTAssertEqual(try call(g,"step",query),100)
        XCTAssertEqual(try call(g,"column_int",query,0),7)
        XCTAssertEqual(try call(g,"step",query),101)
        XCTAssertEqual(try call(g,"finalize",query),0)
        XCTAssertEqual(try call(g,"close",reopened),0)
    }

    func testSQLiteSessionAndFileIsolation() throws {
        let first = try UIKitGuest(MachImage(Data(count:32)))
        let second = try UIKitGuest(MachImage(Data(count:32)))
        let path = "/App/Library/db.sqlite"
        let db = try open(first,path)
        XCTAssertEqual(try call(first,"exec",db,string(first,"CREATE TABLE items (id INTEGER)")),0)
        let result = try first.cpu.reserve(8)
        for path in ["/tmp/outside.sqlite", "/App/../outside.sqlite", "file:other.db"] {
            XCTAssertEqual(try call(first,"open",string(first,path),result),14)
            XCTAssertEqual(try first.cpu.read(result,8),0)
        }
        for sql in ["ATTACH ':memory:' AS other","PRAGMA temp_store=FILE","PRAGMA writable_schema=ON"] {
            XCTAssertEqual(try call(first,"exec",db,string(first,sql),0,0,result),23)
            let message = try first.cpu.read(result,8)
            XCTAssertNotEqual(message,0)
            _ = try call(first,"free",message)
        }
        XCTAssertEqual(try call(first,"close",db),0)
        let isolated = try open(second,path)
        let query = try prepare(second,isolated,"SELECT count(*) FROM sqlite_master WHERE name='items'")
        XCTAssertEqual(try call(second,"step",query),100)
        XCTAssertEqual(try call(second,"column_int",query,0),0)
        XCTAssertEqual(try call(second,"finalize",query),0)
        XCTAssertEqual(try call(second,"close",isolated),0)
    }

    func testSQLitePrepareTailAndWorkBudget() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let db = try open(g)
        let slot = try g.cpu.reserve(16)
        let sql = try string(g,"SELECT 1;SELECT 2")
        XCTAssertEqual(try call(g,"prepare_v3",db,sql,-1,0,slot,slot+8),0)
        XCTAssertEqual(try g.cpu.read(slot+8,8),sql+9)
        let stmt = try g.cpu.read(slot,8)
        XCTAssertEqual(try call(g,"finalize",stmt),0)
        let recursive = "WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<10000000) SELECT max(x) FROM n"
        let limited = try prepare(g,db,recursive)
        XCTAssertEqual(try call(g,"step",limited),9)
        XCTAssertEqual(try call(g,"finalize",limited),9)
        XCTAssertEqual(try call(g,"exec",db,string(g,"SELECT 1")),0)
        XCTAssertEqual(try call(g,"close",db),0)
    }

    func testSQLiteSyntaxErrorAndBusyClose() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let db = try open(g)
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,123,8)
        XCTAssertEqual(try call(g,"prepare_v2",db,string(g,"SELECT FROM"),-1,slot,0),1)
        XCTAssertEqual(try g.cpu.read(slot,8),0)
        let stmt = try prepare(g,db,"SELECT 1")
        XCTAssertEqual(try call(g,"close",db),5)
        XCTAssertEqual(try call(g,"step",stmt),100)
        XCTAssertEqual(try call(g,"finalize",stmt),0)
        XCTAssertEqual(try call(g,"close",db),0)
    }
}
