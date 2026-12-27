import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAnimationTests:XCTestCase {
    func testCaptureAndNextTurnCompletion() throws {
        var data = Data(count:32)
        // Guest block stores 42 and its first argument in the captured buffer.
        for var op:UInt32 in [0xf9401008,0x52800549,0xf9000109,0xf9000501,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,20))
        let out = try g.cpu.reserve(32)
        func block(_ buffer:Int) throws -> Int {
            let descriptor = try g.cpu.reserve(16), p = try g.cpu.reserve(40)
            try g.cpu.write(descriptor+8,40,8)
            try g.cpu.write(p+16,4096,8)
            try g.cpu.write(p+24,descriptor,8)
            try g.cpu.write(p+32,buffer,8)
            return p
        }
        let changes = try block(out), done = try block(out+16)
        g.cpu.fp[0] = Int(0.5.bitPattern)
        g.cpu.fp[1] = Int(0.125.bitPattern)
        g.cpu.x[3] = changes
        g.cpu.x[4] = done
        XCTAssertTrue(try g.foundation("animateWithDuration:delay:options:animations:completion:",13,"UIView",0))
        XCTAssertEqual(try g.cpu.read(out,8),42)
        XCTAssertEqual(try g.cpu.read(out+16,8),0)
        try g.cpu.write(done+32,out,8)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(out+16,8),42)
        XCTAssertEqual(try g.cpu.read(out+24,8),1)
        try g.cpu.write(out+16,0,8)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(out+16,8),0)
        XCTAssertEqual(g.animationDuration,0)
    }

    func testErrorsRestoreAnimationContext() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let block = try g.cpu.reserve(32)
        g.animationDuration = 1.0
        XCTAssertThrowsError(try g.viewAnimation("performWithoutAnimation:",block))
        XCTAssertTrue(g.animationsEnabled)
        g.cpu.fp[0] = Int(0.5.bitPattern)
        XCTAssertThrowsError(try g.viewAnimation("animateWithDuration:animations:",block))
        XCTAssertEqual(g.animationDuration,1)
        XCTAssertTrue(try g.viewAnimation("setAnimationsEnabled:",0))
        XCTAssertTrue(try g.viewAnimation("areAnimationsEnabled",0))
        XCTAssertEqual(g.cpu.x[0],0)
    }
}
