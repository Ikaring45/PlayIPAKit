import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestMutableCFDataTests:XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ name:String,_ a:Int,_ b:Int = 0,_ c:Int = 0,_ d:Int = 0) throws -> Int {
        g.cpu.x[0] = a
        g.cpu.x[1] = b
        g.cpu.x[2] = c
        g.cpu.x[3] = d
        try g.dispatch("_CFData"+name)
        return g.cpu.x[0]
    }

    func testGuestPointerWritesAreReadByRangesResizesAndCache() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let bytes = try g.cpu.reserve(8), out = try g.cpu.reserve(8)
        try g.cpu.write(bytes,0x434241,4)
        let ref = try call(g,"CreateMutable",0)
        try call(g,"AppendBytes",ref,bytes,3,71)
        XCTAssertEqual(g.cpu.x[3],71)
        XCTAssertEqual(try call(g,"GetLength",ref),3)
        let mutable = try call(g,"GetMutableBytePtr",ref)
        XCTAssertEqual(try call(g,"GetBytePtr",ref),mutable)
        try g.cpu.write(mutable+1,0x58,1)
        try call(g,"GetBytes",ref,1,2,out)
        XCTAssertEqual(try g.cpu.read(out,2),0x4358)
        let cache = try g.make("NSCache"), value = try g.make("NSObject")
        g.cpu.x[3] = ref
        XCTAssertTrue(try g.foundation("setObject:forKey:",cache,"NSCache",value))
        let copy = try call(g,"Create",0,mutable,3)
        XCTAssertTrue(try g.foundation("objectForKey:",cache,"NSCache",copy))
        XCTAssertEqual(g.cpu.x[0],value)
        let other = try call(g,"Create",0,bytes,3)
        XCTAssertTrue(try g.foundation("objectForKey:",cache,"NSCache",other))
        XCTAssertEqual(g.cpu.x[0],0)
        try call(g,"IncreaseLength",ref,1)
        XCTAssertEqual(g.collection.data[ref],Data([65,88,67,0]))
        try call(g,"SetLength",ref,2)
        XCTAssertEqual(g.collection.data[ref],Data([65,88]))
        XCTAssertThrowsError(try call(g,"GetMutableBytePtr",other))
        XCTAssertThrowsError(try call(g,"SetLength",other,0))
    }

    func testBoundsAreCheckedBeforeMutation() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertThrowsError(try call(g,"CreateMutable",1))
        XCTAssertThrowsError(try call(g,"CreateMutable",0,-1))
        let ref = try call(g,"CreateMutable",0,4)
        try call(g,"SetLength",ref,4)
        XCTAssertThrowsError(try call(g,"AppendBytes",ref,1,1))
        XCTAssertThrowsError(try call(g,"GetBytes",ref,3,2,0))
        XCTAssertThrowsError(try call(g,"GetBytes",ref,-1,1,0))
        XCTAssertThrowsError(try call(g,"IncreaseLength",ref,Int.max))
        XCTAssertEqual(try call(g,"GetLength",ref),4)
    }
}
