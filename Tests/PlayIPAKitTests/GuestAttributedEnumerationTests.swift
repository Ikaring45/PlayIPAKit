import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAttributedEnumerationTests:XCTestCase {
    private let one = "enumerateAttribute:inRange:options:usingBlock:"
    private let all = "enumerateAttributesInRange:options:usingBlock:"

    @discardableResult
    private func send(_ g:UIKitGuest,_ object:Int,_ selector:String,_ args:Int...) throws -> Int {
        g.cpu.x[0] = object
        for (i,arg) in args.enumerated() { g.cpu.x[i+2] = arg }
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func fixture() throws -> (UIKitGuest,Int,Int,Int,Int) {
        var data = Data(count:32)
        // Record x1, x2, x3 and *x4 at the cursor in block+32. The byte at
        // block+40 controls whether the guest requests an early stop.
        for var op:UInt32 in [0xf9401005,0xf90000a1,0xf90004a2,0xf90008a3,
                              0x39400086,0xf9000ca6,0x910080a5,0xf9001005,
                              0x3940a006,0x39000086,0xd65f03c0,
                              // Second block entry calls [captured setAttributes:nil range:{0,1}].
                              0xf9401000,0x52800002,0x52800003,0x52800024] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,60))
        g.image.imports[4096+60] = "_objc_msgSend$setAttributes:range:"
        let block = try g.cpu.reserve(48+32*8)
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+32,block+48,8)
        try g.cpu.write(block+40,0,1)
        let run = try g.make("NSMutableAttributedString"), plain = try g.make("NSString")
        let key = try g.make("NSString"), other = try g.make("NSString")
        let color = try g.make("UIColor"), font = try g.make("UIFont")
        g.stringValues[plain] = "A🚆駅BC"
        g.stringValues[key] = "NSColor"
        g.stringValues[other] = "NSFont"
        try send(g,run,"initWithString:",plain)
        try send(g,run,"addAttribute:value:range:",key,color,1,4)
        try send(g,run,"addAttribute:value:range:",other,font,3,1)
        return (g,run,key,color,block)
    }

    private func records(_ g:UIKitGuest,_ block:Int) throws -> [[Int]] {
        let end = try g.cpu.read(block+32,8)
        return try stride(from:block+48,to:end,by:32).map { start in
            try [0,8,16,24].map { try g.cpu.read(start+$0,8) }
        }
    }

    func testSingleAttributeMergesOtherChangesAndClipsUTF16Ranges() throws {
        let (g,run,key,color,block) = try fixture()
        try send(g,run,one,key,0,6,0,block)
        XCTAssertEqual(try records(g,block),[[0,0,1,0],[color,1,4,0],[0,5,1,0]])
        try g.cpu.write(block+32,block+48,8)
        let immutable = try send(g,run,"copy")
        try send(g,immutable,one,key,1,3,2 | (1 << 20),block)
        XCTAssertEqual(try records(g,block),[[color,3,1,0],[color,1,2,0]])
    }

    func testDictionaryCallbacksAndReverseStop() throws {
        let (g,run,key,color,block) = try fixture()
        try send(g,run,all,0,4,0,block)
        let rows = try records(g,block)
        XCTAssertEqual(rows.map { Array($0.dropFirst()) },[[0,1,0],[1,2,0],[3,1,0]])
        guard rows.count == 3 else { return }
        XCTAssertEqual(g.type(rows[0][0]),"NSDictionary")
        XCTAssertEqual(try send(g,rows[0][0],"count"),0)
        XCTAssertEqual(try send(g,rows[1][0],"objectForKey:",key),color)
        XCTAssertEqual(try send(g,rows[2][0],"count"),2)
        try g.cpu.write(block+32,block+48,8)
        try g.cpu.write(block+40,1,1)
        try send(g,run,all,0,4,2,block)
        XCTAssertEqual(try records(g,block),[rows[2]])
    }

    func testCheckedBoundsOptionsBlockAndEmptyRange() throws {
        let (g,run,key,_,block) = try fixture()
        try send(g,run,all,6,0,0,block)
        XCTAssertThrowsError(try send(g,run,all,-1,1,0,block))
        XCTAssertThrowsError(try send(g,run,one,key,1,Int.max,0,block))
        XCTAssertThrowsError(try send(g,run,all,0,1,1,block))
        XCTAssertThrowsError(try send(g,run,one,0,0,1,0,block))
        XCTAssertThrowsError(try send(g,run,all,0,1,0,0))
        try g.cpu.write(block+16,0,8)
        XCTAssertThrowsError(try send(g,run,all,0,1,0,block))
        XCTAssertEqual(try records(g,block),[])
    }

    func testCallbackCanRestyleItsOwnSpanOnlyAndGuardIsReleased() throws {
        let (g,run,key,color,block) = try fixture()
        try send(g,run,"addAttribute:value:range:",key,color,0,1)
        try g.cpu.write(block+16,4096+44,8)
        try g.cpu.write(block+32,run,8)
        try send(g,run,all,0,1,0,block)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,0,0),0)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,1,0),color)
        try send(g,run,"addAttribute:value:range:",key,color,0,1)
        XCTAssertThrowsError(try send(g,run,all,1,5,0,block)) { error in
            XCTAssertTrue(String(describing:error).contains("列挙中"))
        }
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,0,0),color)
        try send(g,run,"removeAttribute:range:",key,0,1)
        XCTAssertEqual(try send(g,run,"attribute:atIndex:effectiveRange:",key,0,0),0)
    }
}
