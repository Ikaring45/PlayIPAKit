import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestStoreTests: XCTestCase {
    private let path = "/App/Documents/A.sqlite"
    private let hashes = ["Record":Data(repeating:0x31,count:32)]

    private func row(_ id:Int,_ title:String,_ amount:Int) throws -> GuestSQLite.ModelRow {
        let values:[String:Any] = ["title":title,"amount":amount]
        let data = try PropertyListSerialization.data(fromPropertyList:values,format:.binary,options:0)
        return GuestSQLite.ModelRow(id:id,entity:"Record",payload:data)
    }

    func testStoreCreatesUpdatesAndDeletesBinaryPlistRows() throws {
        let db = GuestSQLite()
        try db.attachModel(path,hashes:hashes,readOnly:false)
        XCTAssertTrue(try db.readModel(path,entity:"Record").isEmpty)
        let first = try row(0,"はじめ",4294967303)
        let ids = try db.saveModel(path,rows:[first],deleted:[])
        let id = try XCTUnwrap(ids.first)
        XCTAssertTrue(id > 0)
        let created = try db.readModel(path,entity:"Record")
        XCTAssertEqual(created.map { $0.id },[id])
        XCTAssertEqual(created.map { $0.entity },["Record"])
        XCTAssertEqual(created.map { $0.payload },[first.payload])

        let updated = try row(id,"更新",8589934601)
        XCTAssertEqual(try db.saveModel(path,rows:[updated],deleted:[]),[id])
        XCTAssertEqual(try db.readModel(path,entity:"Record").map { $0.payload },[updated.payload])
        XCTAssertEqual(try db.saveModel(path,rows:[],deleted:[id]),[])
        XCTAssertTrue(try db.readModel(path,entity:"Record").isEmpty)
        XCTAssertThrowsError(try db.saveModel(path,rows:[updated],deleted:[]))
        XCTAssertThrowsError(try db.saveModel(path,rows:[],deleted:[id]))
    }

    func testStoreReattachmentChecksVersionAndIsolatesSessions() throws {
        let db = GuestSQLite(), other = GuestSQLite()
        let saved = try row(0,"Original",7)
        try db.attachModel(path,hashes:hashes,readOnly:false)
        let ids = try db.saveModel(path,rows:[saved],deleted:[])
        try db.attachModel(path,hashes:hashes,readOnly:false)
        try db.attachModel(path,hashes:hashes,readOnly:true)
        XCTAssertEqual(try db.readModel(path,entity:"Record").map { $0.id },ids)
        let different = ["Record":Data(repeating:0x32,count:32)]
        XCTAssertThrowsError(try db.attachModel(path,hashes:different,readOnly:false))
        XCTAssertThrowsError(try db.attachModel(path,hashes:different,readOnly:true))

        XCTAssertThrowsError(try other.attachModel(path,hashes:hashes,readOnly:true))
        XCTAssertTrue(!other.contains(path))
        try other.attachModel(path,hashes:hashes,readOnly:false)
        XCTAssertTrue(try other.readModel(path,entity:"Record").isEmpty)
        let separate = try row(0,"Independent",8)
        _ = try other.saveModel(path,rows:[separate],deleted:[])
        XCTAssertEqual(try other.readModel(path,entity:"Record").map { $0.payload },[separate.payload])
        XCTAssertEqual(try db.readModel(path,entity:"Record").map { $0.payload },[saved.payload])
    }

    func testStoreRejectsInvalidPathsMissingStoresAndUnknownEntities() throws {
        let db = GuestSQLite()
        for invalid in ["/tmp/A.sqlite","/App/../A.sqlite","/App/Documents/../../A.sqlite",
                        "A.sqlite","file:///App/Documents/A.sqlite",":memory:"] {
            XCTAssertThrowsError(try db.attachModel(invalid,hashes:hashes,readOnly:false))
            XCTAssertTrue(!db.contains(invalid))
        }
        XCTAssertThrowsError(try db.readModel(path,entity:"Record"))
        XCTAssertThrowsError(try db.attachModel(path,hashes:["Record":Data(count:31)],readOnly:false))
        try db.attachModel(path,hashes:hashes,readOnly:false)
        XCTAssertThrowsError(try db.readModel(path,entity:"Unknown"))
        let item = try row(0,"Unused",1)
        let invalid = GuestSQLite.ModelRow(id:0,entity:"Unknown",payload:item.payload)
        XCTAssertThrowsError(try db.saveModel(path,rows:[invalid],deleted:[]))
        XCTAssertTrue(try db.readModel(path,entity:"Record").isEmpty)
    }

    func testStoreRollsBackAnEarlierDeleteAndUpdateWhenTheLastIDIsMissing() throws {
        let db = GuestSQLite()
        try db.attachModel(path,hashes:hashes,readOnly:false)
        let a = try row(0,"First",1), b = try row(0,"Second",2)
        let ids = try db.saveModel(path,rows:[a,b],deleted:[])
        XCTAssertEqual(ids.count,2)
        let first = try XCTUnwrap(ids.first), second = try XCTUnwrap(ids.last)
        XCTAssertNotEqual(first,second)
        let changed = try row(first,"Changed",3)
        let missing = try row(max(first,second)+1,"Missing",4)
        XCTAssertThrowsError(try db.saveModel(path,rows:[changed,missing],deleted:[second]))
        let original = try db.readModel(path,entity:"Record")
        XCTAssertEqual(original.map { $0.id },ids)
        XCTAssertEqual(original.map { $0.payload },[a.payload,b.payload])
        XCTAssertEqual(try db.saveModel(path,rows:[changed],deleted:[second]),[first])
        XCTAssertEqual(try db.readModel(path,entity:"Record").map { $0.payload },[changed.payload])
    }
}
