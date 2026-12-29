import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCFDataCopyTests:XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ a:Int,_ b:Int = 0,_ c:Int = 0,_ d:Int = 0) throws -> Int {
        g.cpu.x[0] = a
        g.cpu.x[1] = b
        g.cpu.x[2] = c
        g.cpu.x[3] = d
        try g.dispatch("_CFData"+name)
        return g.cpu.x[0]
    }

    private func read(_ g:UIKitGuest,_ ref:Int,_ start:Int = 0,_ size:Int = 4) throws -> Int {
        let out = try g.cpu.reserve(size)
        try call(g,"GetBytes",ref,start,size,out)
        return try g.cpu.read(out,size)
    }

    func testCopySnapshotsLiveMutableBytesAndRejectsMutations() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try call(g,"CreateMutable",0)
        try call(g,"SetLength",source,4)
        let pointer = try call(g,"GetMutableBytePtr",source)
        try g.cpu.write(pointer,0x44332211,4)
        let copy = try call(g,"CreateCopy",0,source)
        XCTAssertEqual(g.type(copy),"NSData")
        XCTAssertNotEqual(copy,source)
        try g.cpu.write(pointer+1,0xff,1)
        XCTAssertEqual(try read(g,source),0x4433ff11)
        XCTAssertEqual(try read(g,copy,1,2),0x3322)
        try call(g,"SetLength",source,1)
        XCTAssertThrowsError(try call(g,"GetMutableBytePtr",copy))
        XCTAssertThrowsError(try call(g,"AppendBytes",copy,pointer,1))
        XCTAssertThrowsError(try call(g,"SetLength",copy,0))
        XCTAssertEqual(try call(g,"GetLength",copy),4)
        XCTAssertEqual(try read(g,copy),0x44332211)
        let again = try call(g,"CreateCopy",0,copy)
        XCTAssertEqual(try read(g,again),0x44332211)
    }

    func testMutableCopyOwnsItsBytesAndEnforcesDestinationCapacity() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try call(g,"CreateMutable",0,4)
        try call(g,"SetLength",source,4)
        let input = try call(g,"GetMutableBytePtr",source)
        try g.cpu.write(input,0x04030201,4)
        let copy = try call(g,"CreateMutableCopy",0,6,source)
        XCTAssertEqual(g.type(copy),"NSMutableData")
        XCTAssertEqual(try call(g,"GetLength",copy),4)
        let output = try call(g,"GetMutableBytePtr",copy)
        XCTAssertNotEqual(output,input)
        try g.cpu.write(input,0x55,1)
        try g.cpu.write(output+1,0x66,1)
        XCTAssertEqual(try read(g,source),0x04030255)
        XCTAssertEqual(try read(g,copy),0x04036601)
        try call(g,"AppendBytes",copy,input,2)
        XCTAssertEqual(try read(g,copy,4,2),0x0255)
        XCTAssertThrowsError(try call(g,"IncreaseLength",copy,1))
        XCTAssertEqual(try call(g,"GetLength",copy),6)
        XCTAssertThrowsError(try call(g,"IncreaseLength",source,1))
        XCTAssertEqual(try read(g,source),0x04030255)
    }

    func testZeroCapacityMutableCopyCanGrowFromImmutableOrEmptyData() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let bytes = try g.cpu.reserve(4)
        try g.cpu.write(bytes,0x12345678,4)
        for length in [0,4] {
            let source = try call(g,"Create",0,bytes,length)
            let copy = try call(g,"CreateMutableCopy",0,0,source)
            XCTAssertEqual(try call(g,"GetLength",copy),length)
            try call(g,"AppendBytes",copy,bytes,4)
            XCTAssertEqual(try read(g,copy,length),0x12345678)
            XCTAssertEqual(try call(g,"GetLength",source),length)
        }
    }

    func testCopyRejectsInvalidInputsWithoutChangingOriginal() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try call(g,"CreateMutable",0)
        try call(g,"SetLength",source,4)
        try g.cpu.write(call(g,"GetMutableBytePtr",source),0x12345678,4)
        for invalid in [0,try g.make("NSString")] {
            XCTAssertThrowsError(try call(g,"CreateCopy",0,invalid))
            XCTAssertThrowsError(try call(g,"CreateMutableCopy",0,0,invalid))
        }
        XCTAssertThrowsError(try call(g,"CreateCopy",1,source))
        XCTAssertThrowsError(try call(g,"CreateMutableCopy",1,4,source))
        for capacity in [-1,3,1048577,Int.max] {
            XCTAssertThrowsError(try call(g,"CreateMutableCopy",0,capacity,source))
        }
        XCTAssertEqual(try call(g,"GetLength",source),4)
        XCTAssertEqual(try read(g,source),0x12345678)
        let exact = try call(g,"CreateMutableCopy",0,4,source)
        XCTAssertEqual(try read(g,exact),0x12345678)
        XCTAssertThrowsError(try call(g,"IncreaseLength",exact,1))
    }
}
