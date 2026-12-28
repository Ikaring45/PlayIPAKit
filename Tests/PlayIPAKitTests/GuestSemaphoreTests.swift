import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSemaphoreTests: XCTestCase {
    private func invoke(_ g:UIKitGuest,_ operation:String,_ value:Int,_ timeout:Int = 0) throws -> Int {
        g.cpu.x[0] = value
        g.cpu.x[1] = timeout
        try g.dispatch("_dispatch_semaphore_" + operation)
        return g.cpu.x[0]
    }

    func testSemaphorePermitsAreConsumedIndependently() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = try invoke(g,"create",2), second = try invoke(g,"create",0)
        XCTAssertNotEqual(first,0)
        XCTAssertNotEqual(second,0)
        XCTAssertNotEqual(first,second)
        XCTAssertNotEqual(try invoke(g,"wait",second),0)
        XCTAssertEqual(try invoke(g,"wait",first),0)
        XCTAssertEqual(try invoke(g,"wait",first,-1),0)
        XCTAssertNotEqual(try invoke(g,"wait",first),0)
        XCTAssertEqual(try invoke(g,"signal",second),0)
        XCTAssertNotEqual(try invoke(g,"wait",first),0)
        XCTAssertEqual(try invoke(g,"wait",second),0)
        XCTAssertNotEqual(try invoke(g,"wait",second),0)
    }

    func testSemaphoreRejectsNegativeCountAndUnrelatedObjects() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertEqual(try invoke(g,"create",-1),0)
        let other = try g.make("NSObject")
        for invalid in [0,other,-1] {
            XCTAssertThrowsError(try invoke(g,"wait",invalid))
            XCTAssertThrowsError(try invoke(g,"signal",invalid))
        }
    }

    private func signallingGuest() throws -> (UIKitGuest,Int,Int,Int) {
        var data = Data(count:32)
        // Preserve x19/LR, save the callback argument at result+8, signal
        // the captured semaphore, then store the return value at result.
        for var word:UInt32 in [0xa9bf7bf3,0xf9401413,0xf9000661,0xf9401000,0x94000004,
                                0xf9000260,0xa8c17bf3,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,32))
        g.image.imports[4096+32] = "_dispatch_semaphore_signal"
        let semaphore = try invoke(g,"create",0)
        let block = try cpu.reserve(80), result = block+64
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+48,8)
        try cpu.write(block+32,semaphore,8)
        try cpu.write(block+40,result,8)
        try cpu.write(block+56,48,8)
        return (g,semaphore,block,result)
    }

    func testSemaphoreWaitRunsWorkerAndConsumesItsSignal() throws {
        let (g,semaphore,block,result) = try signallingGuest()
        let cpu = g.cpu
        g.queues[2000] = "worker"
        cpu.x[0] = 2000
        cpu.x[1] = block
        try g.dispatch("_dispatch_async")
        // An immediate poll must not schedule the pending worker.
        XCTAssertNotEqual(try invoke(g,"wait",semaphore),0)
        XCTAssertEqual(try cpu.read(result,8),0)
        cpu.x[19] = 42
        cpu.pc = 120
        let sp = cpu.x[31]
        XCTAssertEqual(try invoke(g,"wait",semaphore,-1),0)
        XCTAssertEqual(cpu.x[19],42)
        XCTAssertEqual(cpu.pc,120)
        XCTAssertEqual(cpu.x[31],sp)
        XCTAssertEqual(g.currentQueue,0)
        XCTAssertNotEqual(try cpu.read(result,8),0)
        XCTAssertNotEqual(try invoke(g,"wait",semaphore),0)
    }

    func testFiniteSemaphoreWaitRunsNotificationCompletionOnQueueZero() throws {
        let (g,semaphore,block,result) = try signallingGuest()
        let kind = "UNUserNotificationCenter"
        XCTAssertTrue(try g.foundation("currentNotificationCenter",0,kind,0))
        let center = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("getNotificationSettingsWithCompletionHandler:",center,kind,block))
        XCTAssertEqual(g.currentQueue,0)
        // An expired deadline leaves this system completion pending.
        XCTAssertNotEqual(try invoke(g,"wait",semaphore,1),0)
        XCTAssertEqual(try g.cpu.read(result+8,8),0)
        XCTAssertEqual(try invoke(g,"wait",semaphore,Int.max),0)
        let settings = try g.cpu.read(result+8,8)
        XCTAssertEqual(g.type(settings),"UNNotificationSettings")
        XCTAssertNotEqual(try g.cpu.read(result,8),0)
        XCTAssertEqual(g.currentQueue,0)
        XCTAssertNotEqual(try invoke(g,"wait",semaphore),0)
    }

    func testUnresolvableForeverWaitRetiresItsWaiter() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let semaphore = try invoke(g,"create",0)
        XCTAssertThrowsError(try invoke(g,"wait",semaphore,-1))
        // The failed wait must not swallow a later signal.
        XCTAssertEqual(try invoke(g,"signal",semaphore),0)
        XCTAssertEqual(try invoke(g,"wait",semaphore),0)
        XCTAssertNotEqual(try invoke(g,"wait",semaphore),0)
    }
}
