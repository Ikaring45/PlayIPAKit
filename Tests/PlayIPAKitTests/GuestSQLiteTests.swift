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
