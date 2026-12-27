import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSharedCountTests: XCTestCase {
    private let releaseWeak = "__ZNSt3__119__shared_weak_count14__release_weakEv"
    private let releaseShared = "__ZNSt3__119__shared_weak_count16__release_sharedEv"
    private let lock = "__ZNSt3__119__shared_weak_count4lockEv"

    private func fixture(strongMinusOne:Int,weakMinusOne:Int) throws -> (UIKitGuest,Int) {
        var data = Data(count:32)
        // Count strong and weak finalizers at +24 and +32. The weak finalizer
        // also records the strong finalizer count at +40 to check their order.
        for var op:UInt32 in [0xf9400c08,0x91000508,0xf9000c08,0xd65f03c0,
                             0xf9401008,0x91000508,0xf9001008,0xf9400c08,0xf9001408,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,40))
        let table = try cpu.reserve(40), object = try cpu.reserve(48)
        try cpu.write(table+16,4096,8)
        try cpu.write(table+32,4112,8)
        try cpu.write(object,table,8)
        try cpu.write(object+8,strongMinusOne,8)
        try cpu.write(object+16,weakMinusOne,8)
        return (g,object)
    }

    func testWeakReleasePreservesZeroOnFinalCall() throws {
        let (g,object) = try fixture(strongMinusOne:-1,weakMinusOne:1)
        g.cpu.x[0] = object
        try g.dispatch(releaseWeak)
        XCTAssertEqual(try g.cpu.read(object+16,8),0)
        XCTAssertEqual(try g.cpu.read(object+32,8),0)
        g.cpu.x[0] = object
        try g.dispatch(releaseWeak)
        XCTAssertEqual(try g.cpu.read(object+16,8),0)
        XCTAssertEqual(try g.cpu.read(object+24,8),0)
        XCTAssertEqual(try g.cpu.read(object+32,8),1)
    }

    func testLockAndLastSharedRelease() throws {
        for extraWeak in [0,1] {
            let (g,object) = try fixture(strongMinusOne:0,weakMinusOne:extraWeak)
            g.cpu.x[0] = object
            try g.dispatch(lock)
            XCTAssertEqual(g.cpu.x[0],object)
            XCTAssertEqual(try g.cpu.read(object+8,8),1)
            try g.dispatch(releaseShared)
            XCTAssertEqual(try g.cpu.read(object+8,8),0)
            XCTAssertEqual(try g.cpu.read(object+16,8),extraWeak)
            XCTAssertEqual(try g.cpu.read(object+24,8),0)
            XCTAssertEqual(try g.cpu.read(object+32,8),0)

            g.cpu.x[0] = object
            try g.dispatch(releaseShared)
            XCTAssertEqual(try g.cpu.read(object+8,8),-1)
            XCTAssertEqual(try g.cpu.read(object+16,8),0)
            XCTAssertEqual(try g.cpu.read(object+24,8),1)
            if extraWeak == 1 {
                XCTAssertEqual(try g.cpu.read(object+32,8),0)
                g.cpu.x[0] = object
                try g.dispatch(lock)
                XCTAssertEqual(g.cpu.x[0],0)
                XCTAssertEqual(try g.cpu.read(object+8,8),-1)
                g.cpu.x[0] = object
                try g.dispatch(releaseWeak)
            }
            XCTAssertEqual(try g.cpu.read(object+32,8),1)
            XCTAssertEqual(try g.cpu.read(object+40,8),1)
        }
    }
}
