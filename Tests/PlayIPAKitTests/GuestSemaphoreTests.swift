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

    func testPthreadOnceRunsGuestInitializerOncePerControl() throws {
        var data = Data(count:32)
        // Increment the guest word addressed by x19.
        for word:UInt32 in [0xf9400268,0x91000508,0xf9000268,0xd65f03c0] {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,16))
        g.image.sections["__text"] = (4096,16)
        let first = try cpu.reserve(16), next = try cpu.reserve(16), count = try cpu.reserve(8)
        cpu.x[19] = count
        try cpu.write(count,0,8)
        for control in [first,next] {
            try cpu.write(control,0x30b1bcba,8)
            try cpu.write(control+8,0,8)
        }
        func run(_ control:Int,_ pc:Int = 4096) throws {
            cpu.x[0] = control
            cpu.x[1] = pc
            try g.dispatch("_pthread_once")
        }
        XCTAssertThrowsError(try run(first,4112))
        XCTAssertEqual(try cpu.read(first+8,8),0)
        try run(first)
        XCTAssertEqual(cpu.x[0],0)
        XCTAssertEqual(try cpu.read(first,8),0x4f4e4345)
        XCTAssertEqual(try cpu.read(first+8,8),-1)
        try run(first)
        XCTAssertEqual(try cpu.read(count,8),1)
        try run(next)
        XCTAssertEqual(try cpu.read(count,8),2)
    }

    private func mach(_ g:UIKitGuest,_ symbol:String,_ args:Int...) throws -> Int {
        for (index,value) in args.enumerated() { g.cpu.x[index] = value }
        try g.dispatch(symbol)
        return g.cpu.x[0]
    }

    func testMachSemaphoreUsesSendRightAndConsumesPermits() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,-1,8)
        XCTAssertEqual(try mach(g,"_semaphore_create",task,slot,0,1),0)
        let port = try g.cpu.read(slot,4)
        XCTAssertTrue(port != 0 && port != 0xffffffff)
        XCTAssertEqual(try g.cpu.read(slot+4,4),0xffffffff)
        XCTAssertEqual(try mach(g,"_mach_port_type",task,port,slot),0)
        XCTAssertEqual(try g.cpu.read(slot,4),0x10000)
        XCTAssertEqual(try mach(g,"_semaphore_wait",port),0)
        XCTAssertEqual(try mach(g,"_semaphore_timedwait",port,0),49)
        XCTAssertEqual(try mach(g,"_semaphore_signal",port),0)
        XCTAssertEqual(try mach(g,"_semaphore_timedwait",port,0),0)
        XCTAssertEqual(try mach(g,"_semaphore_timedwait",port,0),49)
        XCTAssertEqual(try mach(g,"_semaphore_destroy",task,port),0)
        XCTAssertEqual(try mach(g,"_semaphore_signal",port),4)
    }

    func testMachSemaphoreRejectsInvalidTaskPolicyAndSignedCount() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let slot = try g.cpu.reserve(8)
        try g.cpu.write(slot,0x12345678,8)
        for (owner,policy,count) in [(0,0,1),(task,1,1),(task,0,-1),(task,0,0xffffffff)] {
            XCTAssertEqual(try mach(g,"_semaphore_create",owner,slot,policy,count),4)
            XCTAssertEqual(try g.cpu.read(slot,8),0x12345678)
        }
    }

    func testMachSemaphoreDeallocationDoesNotAffectDispatchSemaphore() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), task = g.guestTask.name
        let slot = try g.cpu.reserve(8)
        let dispatch = try invoke(g,"create",1)
        XCTAssertEqual(try mach(g,"_semaphore_create",task,slot,0,0),0)
        let port = try g.cpu.read(slot,4)
        XCTAssertEqual(try mach(g,"_semaphore_timedwait",port,0),49)
        XCTAssertThrowsError(try invoke(g,"signal",port))
        XCTAssertEqual(try mach(g,"_mach_port_deallocate",task,port),0)
        XCTAssertEqual(try mach(g,"_semaphore_signal",port),4)
        XCTAssertEqual(try mach(g,"_semaphore_timedwait",port,0),4)
        XCTAssertEqual(try invoke(g,"wait",dispatch),0)
        XCTAssertTrue(try invoke(g,"wait",dispatch) != 0)
    }
}
