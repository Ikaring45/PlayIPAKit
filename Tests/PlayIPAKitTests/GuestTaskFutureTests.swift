import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTaskFutureTests: XCTestCase {
    private let entry = 4096, producer = 4352, waiter = 4360
    private let resultSlot = 8200, voidSlot = 8192
    private let value = 0x123456789abcdef

    private func guest(boolResult:Bool = false) throws -> UIKitGuest {
        // Both functions return via the initial frame's continuation in x22[8].
        let finish:[UInt32] = [0xf94006c9,0xaa1f03f5,0xd61f0120]

        // Producer writes a byte or a full Int at the result address in x0.
        // Record the waiter's phase at that moment in the producer capture.
        let storeResult:[UInt32] = boolResult
            ? [0x39404289,0x39000009]          // ldrb w9,[x20,#16]; strb w9,[x0]
            : [0xf9400a89,0xf9000009]          // ldr x9,[x20,#16]; str x9,[x0]
        let produce = storeResult + [
            0xf9400e8a,0xf9400d49,0xf9001289  // capture[32] = waiterCapture[24]
        ] + finish

        // Match the compiler's await task.value calling convention. Leave
        // frame[16...55] for the wait record. Seed the destination word with
        // capture[32] so we can detect writes on either side of a Bool.
        let destination:UInt32 = boolResult ? 0x9100eec0 : 0x9100e2c0
        let wait:[UInt32] = [
            0x52800029,0xf9000e89,0xf90022d4, // phase = 1, save capture at [x22,#64]
            0xf9401289,0xf9001ec9,            // frame[56] = capture[32]
            destination,0xf9400a81,           // x0 = x22+59 or x22+56, x1 = capture[16]
            0x10000062,0x910042c3,0x1400000a, // x2 = resume, x3 = x22+16, b wait
            0xf94022d4,0xf9401ec9,0xf9001289, // on resume, capture[32] = frame[56]
            0xf9400e89,0x91000529,0xf9000e89  // phase += 1
        ] + finish
        let code = produce + wait
        var data = Data(count:32+272)
        func word(_ offset:Int,_ value:UInt32) {
            for i in 0..<4 { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        for (i,op) in code.enumerated() { word(i*4,op) }
        for (descriptor,pc) in [(producer,entry),(waiter,entry+4*produce.count)] {
            word(descriptor-entry,UInt32(truncatingIfNeeded:pc-descriptor))
            word(descriptor-entry+4,80)
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,272))
        g.image.sections["__text"] = (entry,code.count*4)
        g.image.sections["__const"] = (producer,16)
        g.image.imports[entry+code.count*4] = "_swift_task_future_wait"
        g.image.imports[resultSlot] = boolResult ? "_$sSbN" : "_$sSiN"
        g.image.imports[voidSlot] = "_$sytN"
        g.image.relocated[resultSlot] = resultSlot
        g.image.relocated[voidSlot] = voidSlot
        try g.installAsyncFunctions()
        return g
    }

    @discardableResult
    private func create(_ g:UIKitGuest,_ descriptor:Int,_ capture:Int) throws -> Int {
        g.cpu.x[0] = 0x1c00
        g.cpu.x[1] = 0
        g.cpu.x[2] = descriptor == producer ? resultSlot : (try g.cpu.read(voidSlot,8))+8
        g.cpu.x[3] = descriptor
        g.cpu.x[4] = capture
        try g.dispatch("_swift_task_create")
        return g.cpu.x[0]
    }

    func testFutureWaitReadsAlreadyCompletedIntWithoutRerunningProducer() throws {
        let g = try guest()
        let source = try g.make("Swift.Context"), reader = try g.make("Swift.Context")
        try g.cpu.write(source+16,value,8)
        try g.cpu.write(source+24,reader,8)
        let handle = try create(g,producer,source)
        try g.drainBlocks()
        XCTAssertEqual(g.pendingWorkCount,0)
        try g.cpu.write(source+16,99,8)
        try g.cpu.write(reader+16,handle,8)
        try create(g,waiter,reader)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(source+32,8),0)
        XCTAssertEqual(try g.cpu.read(reader+24,8),2)
        XCTAssertEqual(try g.cpu.read(reader+32,8),value)
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testPendingFutureResumesBothWaitersWithTheirOwnFrames() throws {
        let g = try guest()
        let a = try g.make("Swift.Context"), b = try g.make("Swift.Context")
        let source = try g.make("Swift.Context")
        try create(g,waiter,a)
        try create(g,waiter,b)
        try g.cpu.write(source+16,value,8)
        try g.cpu.write(source+24,a,8)
        let handle = try create(g,producer,source)
        for reader in [a,b] { try g.cpu.write(reader+16,handle,8) }
        XCTAssertEqual(g.pendingWorkCount,3)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(source+32,8),1)
        for reader in [a,b] {
            XCTAssertEqual(try g.cpu.read(reader+24,8),2)
            XCTAssertEqual(try g.cpu.read(reader+32,8),value)
        }
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testBoolFutureWaitChangesOnlyOneByteForPendingAndCompletedResults() throws {
        let g = try guest(boolResult:true)
        let source = try g.make("Swift.Context"), early = try g.make("Swift.Context")
        let late = try g.make("Swift.Context")
        try g.cpu.write(source+16,1,1)
        try g.cpu.write(source+24,early,8)
        try create(g,waiter,early)
        let handle = try create(g,producer,source)
        for reader in [early,late] {
            try g.cpu.write(reader+16,handle,8)
            try g.cpu.write(reader+32,0x1122334455667788,8)
            if reader == late { try create(g,waiter,late) }
            try g.drainBlocks()
            XCTAssertEqual(try g.cpu.read(reader+24,8),2)
            XCTAssertEqual(try g.cpu.read(reader+32,8),0x1122334401667788)
            XCTAssertEqual(g.pendingWorkCount,0)
        }
        XCTAssertEqual(try g.cpu.read(source+32,8),1)
    }

    func testFutureWaitRejectsWaitingForItselfBeforeResumption() throws {
        let g = try guest(), reader = try g.make("Swift.Context")
        let handle = try create(g,waiter,reader)
        try g.cpu.write(reader+16,handle,8)
        XCTAssertThrowsError(try g.drainBlocks())
        XCTAssertEqual(try g.cpu.read(reader+24,8),1)
        XCTAssertEqual(try g.cpu.read(reader+32,8),0)
        XCTAssertEqual(g.pendingWorkCount,0)
    }
}
