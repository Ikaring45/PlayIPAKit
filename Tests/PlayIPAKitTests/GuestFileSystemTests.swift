import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestFileSystemTests: XCTestCase {
    private func string(_ g:UIKitGuest,_ value:String) throws -> Int {
        let id = try g.make("NSString")
        g.stringValues[id] = value
        return id
    }

    private func attributes(_ g:UIKitGuest,_ path:String,_ error:Int) throws -> Int {
        XCTAssertTrue(try g.foundation("defaultManager",0,"NSFileManager",0))
        let manager = g.cpu.x[0], name = try string(g,path)
        g.cpu.x[3] = error
        XCTAssertTrue(try g.foundation("attributesOfFileSystemForPath:error:",manager,"NSFileManager",name))
        return g.cpu.x[0]
    }

    func testGuestFreeSpaceTracksWritesAndReplacements() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let error = try g.cpu.reserve(8), file = try string(g,"/App/tmp/foo")
        try g.cpu.write(error,0x12345678,8)
        func size(_ dict:Int,_ key:String) throws -> Int {
            XCTAssertTrue(try g.foundation("objectForKey:",dict,"NSDictionary",string(g,key)))
            XCTAssertEqual(g.type(g.cpu.x[0]),"NSNumber")
            return try g.numberValue(g.cpu.x[0]) ?? -1
        }
        let initial = try attributes(g,"/App/Library",error)
        let total = try size(initial,"NSFileSystemSize")
        let free = try size(initial,"NSFileSystemFreeSize")
        XCTAssertTrue(total >= free && free >= 3)
        g.image.imports[9000] = "_NSFileSystemFreeSize"
        XCTAssertEqual(g.type(9000),"NSString")
        XCTAssertTrue(try g.foundation("objectForKey:",initial,"NSDictionary",9000))
        XCTAssertEqual(try g.numberValue(g.cpu.x[0]),free)
        for bytes in [Data([1,2,3]),Data([4])] {
            let data = try g.make("NSData")
            g.collection.data[data] = bytes
            g.cpu.x[3] = 1
            XCTAssertTrue(try g.foundation("writeToFile:atomically:",data,"NSData",file))
            XCTAssertEqual(g.cpu.x[0],1)
            let current = try attributes(g,"/App/tmp",error)
            XCTAssertEqual(try size(current,"NSFileSystemSize"),total)
            XCTAssertEqual(try size(current,"NSFileSystemFreeSize"),free-bytes.count)
        }
        XCTAssertEqual(try g.cpu.read(error,8),0x12345678)
    }

    func testGuestFileWriteRejectsAnOverBudgetReplacement() throws {
        var volume = UIKitGuest.Collections()
        let chunk = Data(count:1 << 20)
        for i in 0..<64 {
            XCTAssertTrue(volume.storeFile(chunk,at:"/App/tmp/\(i)"))
        }
        XCTAssertEqual(volume.freeFileBytes,0)
        XCTAssertTrue(!volume.storeFile(Data(count:chunk.count+1),at:"/App/tmp/1"))
        XCTAssertEqual(volume.files["/App/tmp/1"]?.count,chunk.count)
        XCTAssertTrue(volume.storeFile(Data(),at:"/App/tmp/1"))
        XCTAssertEqual(volume.freeFileBytes,chunk.count)
    }

    func testGuestFileSystemRejectsMissingAndOutsidePaths() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let error = try g.cpu.reserve(8)
        for path in ["/App/Library/missing","/outside","/App/../App/tmp","relative"] {
            try g.cpu.write(error,0,8)
            XCTAssertEqual(try attributes(g,path,error),0)
            let failure = try g.cpu.read(error,8)
            XCTAssertTrue(failure != 0)
            XCTAssertEqual(g.type(failure),"NSError")
            XCTAssertEqual(try attributes(g,path,0),0)
        }
    }
}
