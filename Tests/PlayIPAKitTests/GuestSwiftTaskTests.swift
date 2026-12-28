import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSwiftTaskTests: XCTestCase {
    private let entry = 4096, descriptor = 4352, voidSlot = 8192

    // The async entry descriptor points backwards into __text. The first
    // word is a signed displacement, the second the async frame size.
    private func guest(_ code:[UInt32],imports:[String] = [],
                       delta:Int = -256,frameSize:Int = 64) throws -> UIKitGuest {
        var data = Data(count:32+264)
        func word(_ offset:Int,_ value:UInt32) {
            for i in 0..<4 { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        for (i,op) in code.enumerated() { word(4*i,op) }
        word(256,UInt32(truncatingIfNeeded:delta))
        word(260,UInt32(truncatingIfNeeded:frameSize))
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,264))
        g.image.sections["__text"] = (entry,4*code.count)
        g.image.sections["__const"] = (descriptor,8)
        for (i,name) in imports.enumerated() { g.image.imports[entry+4*(code.count+i)] = name }
        g.image.imports[voidSlot] = "_$sytN"
        g.image.relocated[voidSlot] = voidSlot
        return g
    }

    @discardableResult
    private func create(_ g:UIKitGuest,_ capture:Int,flags:Int = 0x1c00) throws -> Int {
        g.cpu.x[0] = flags
        g.cpu.x[1] = 0
        g.cpu.x[2] = voidSlot+8
        g.cpu.x[3] = descriptor
        g.cpu.x[4] = capture
        try g.dispatch("_swift_task_create")
        return g.cpu.x[0]
    }

    // Return success via the completion function with the initial async
    // context still in x22. Returning via the synchronous LR is incorrect.
    private let finish:[UInt32] = [0xf94006c9,0xaa1f03f5,0xd61f0120]

    func testSwiftTaskEnqueuesGuestCodeAndRestoresCallingRegisters() throws {
        // Record the async frame, its parent and SP. Dirty v4 and NZCV.
        let g = try guest([
            0xf9000a96,0xf94002c9,0xf9000e89,0x910003e9,
            0xf9001289,0x4f00e404,0xeb09013f
        ] + finish)
        let c = try g.make("Swift.Context"), cpu = g.cpu
        try cpu.write(c+24,-1,8)
        let handle = try create(g,c)
        XCTAssertNotEqual(handle,0)
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertEqual(try cpu.read(c+16,8),0)
        let sp = cpu.x[31]
        try cpu.write(sp-8,0x12345678,8)
        cpu.x[20] = 123
        cpu.x[22] = 234
        cpu.x[30] = 345
        cpu.fp[4] = 456
        cpu.fpHigh[4] = 567
        cpu.pc = 678
        cpu.zero = false
        cpu.negative = true
        let registers = cpu.x
        try g.drainBlocks()
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertNotEqual(try cpu.read(c+16,8),0)
        XCTAssertEqual(try cpu.read(c+24,8),0)
        let taskSP = try cpu.read(c+32,8)
        XCTAssertTrue(taskSP != 0 && taskSP & 15 == 0)
        XCTAssertEqual(try cpu.read(sp-8,8),0x12345678)
        XCTAssertEqual(cpu.x,registers)
        XCTAssertEqual(cpu.pc,678)
        XCTAssertEqual(cpu.fp[4],456)
        XCTAssertEqual(cpu.fpHigh[4],567)
        XCTAssertEqual(cpu.zero,false)
        XCTAssertEqual(cpu.negative,true)
    }

    func testSwiftTasksSwitchToMainInQueueOrderAndResumeTheirOwnFrames() throws {
        // Save capture in async frame[16]. Increment the shared sequence
        // counter before switching, then tail-call swift_task_switch with
        // the address of instruction 10 and the guest's main executor.
        // On resumption recover capture via x22, check executor, count again.
        let g = try guest([
            0xf9000ad4,0xf9400a89,0xf940012a,0x9100054a,0xf900012a,
            0xf9000e8a,0x10000080,0xf9401281,0xaa1f03e2,0x1400000e,
            0xf9400ad3,0xf9401260,0xaa1f03e1,0x9400000b,0xf9001a60,
            0xf9400a69,0xf940012a,0x9100054a,0xf900012a,0xf900166a
        ] + finish,imports:["_swift_task_switch","_swift_task_isCurrentExecutor"])
        let counter = try g.cpu.reserve(8)
        try g.dispatch("_$sScM6sharedScMvgZ")
        let main = g.cpu.x[0]
        let a = try g.make("Swift.Context"), b = try g.make("Swift.Context")
        for c in [a,b] {
            try g.cpu.write(c+16,counter,8)
            try g.cpu.write(c+32,main,8)
        }
        let first = try create(g,a), second = try create(g,b)
        XCTAssertNotEqual(first,second)
        XCTAssertEqual(g.pendingWorkCount,2)
        XCTAssertEqual(try g.cpu.read(counter,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(a+24,8),1)
        XCTAssertEqual(try g.cpu.read(b+24,8),2)
        XCTAssertEqual(try g.cpu.read(a+40,8),3)
        XCTAssertEqual(try g.cpu.read(b+40,8),4)
        XCTAssertEqual(try g.cpu.read(a+48,8),1)
        XCTAssertEqual(try g.cpu.read(b+48,8),1)
        XCTAssertEqual(g.pendingWorkCount,0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),4)
    }

    func testSwiftTaskYieldResumesCalleeOnceAndHopsBackToMain() throws {
        let g = try guest([
            // Save the capture in the root context, switch to MainActor,
            // record executor identity and increment the shared sequence.
            0xf9000ad4,0x10000080,0xf9401281,0xaa1f03e2,0x14000039,
            0xf9400ad3,0xf9401260,0xaa1f03e1,0x94000034,0xf9002660,
            0xf9400a69,0xf940012a,0x9100054a,0xf900012a,0xf9000e6a,
            // Allocate scratch and callee frames in order. Install the
            // parent and resume PC (instruction 25), set x22 and yield.
            0xd2800400,0x94000029,0xf9000ec0,0xd2800400,0x94000026,
            0xf9000016,0x10000089,0xf9000409,0xaa0003f6,0x14000023,
            // Resume with the callee still in x22. Pop to the parent,
            // release both allocations in reverse order and log the hop.
            0xaa1603e0,0xf94002d6,0x9400001f,0xf9400ec0,0x9400001d,
            0xf9400ad3,0xf9400a69,0xf940012a,0x9100054a,0xf900012a,
            0xf900166a,0xf9401260,0xaa1f03e1,0x94000016,0xf9001e60,
            // Explicitly return to MainActor, check its executor again
            // and record completion in the same sequence.
            0x10000080,0xf9401261,0xaa1f03e2,0x14000012,0xf9400ad3,
            0xf9401260,0xaa1f03e1,0x9400000d,0xf9002260,0xf9400a69,
            0xf940012a,0x9100054a,0xf900012a,0xf9001a6a
        ] + finish,imports:["_swift_task_alloc","_swift_task_dealloc",
            "_$sScTss5NeverORszABRs_rlE5yieldyyYaFZ","_swift_task_isCurrentExecutor","_swift_task_switch"])
        let counter = try g.cpu.reserve(8)
        try g.dispatch("_$sScM6sharedScMvgZ")
        let main = g.cpu.x[0]
        let a = try g.make("Swift.Context"), b = try g.make("Swift.Context")
        for c in [a,b] {
            try g.cpu.write(c+16,counter,8)
            try g.cpu.write(c+32,main,8)
            try g.cpu.write(c+56,-1,8)
            try create(g,c)
        }
        try g.drainBlocks()
        for (index,c) in [a,b].enumerated() {
            XCTAssertEqual(try g.cpu.read(c+24,8),index+1)
            XCTAssertEqual(try g.cpu.read(c+40,8),index+3)
            XCTAssertEqual(try g.cpu.read(c+48,8),index+5)
            XCTAssertEqual(try g.cpu.read(c+72,8),1)
            XCTAssertEqual(try g.cpu.read(c+56,8),0)
            XCTAssertEqual(try g.cpu.read(c+64,8),1)
        }
        XCTAssertEqual(g.pendingWorkCount,0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),6)
    }

    func testSwiftTaskRejectsOutOfOrderDeallocationAtCallSite() throws {
        // Allocate 32 and 64 bytes, record the second address, then free
        // the first while the second is live. A later failure at task
        // completion would incorrectly let the final marker be written.
        let g = try guest([
            0xd2800400,0x9400000b,0xaa0003f3,0xd2800800,0x94000008,
            0xf9000a80,0xaa1303e0,0x94000006,0xf9000e93
        ] + finish,imports:["_swift_task_alloc","_swift_task_dealloc"])
        let c = try g.make("Swift.Context")
        try create(g,c)
        XCTAssertThrowsError(try g.drainBlocks())
        XCTAssertNotEqual(try g.cpu.read(c+16,8),0)
        XCTAssertEqual(try g.cpu.read(c+24,8),0)
    }

    func testSwiftTaskInheritsLocalValueBeforeCallerPopsAndReusesStorage() throws {
        // Read *swift_task_localValueGet(capture[16]) only after a hop.
        let g = try guest([
            0xf9000ad4,0x10000080,0xf9401281,0xaa1f03e2,0x14000009,
            0xf9400ad3,0xf9400a60,0x94000007,0xf9400009,0xf9000e69
        ] + finish,imports:["_swift_task_switch","_swift_task_localValueGet"])
        let key = try g.make("Swift.Context"), c = try g.make("Swift.Context")
        let slot = g.cpu.x[31]-16
        try g.dispatch("_$sScM6sharedScMvgZ")
        try g.cpu.write(c+32,g.cpu.x[0],8)
        try g.cpu.write(c+16,key,8)
        try g.cpu.write(slot,0x100000017,8)
        g.cpu.x[0] = key
        g.cpu.x[1] = slot
        try g.dispatch("_swift_task_localValuePush")
        try create(g,c)
        try g.dispatch("_swift_task_localValuePop")
        try g.cpu.write(slot,91,8)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(c+24,8),0x100000017)
        g.cpu.x[0] = key
        try g.dispatch("_swift_task_localValueGet")
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testSwiftTaskRejectsInvalidDescriptorsAndFlagsBeforeEnqueue() throws {
        for (delta,size) in [(-255,64),(0,64),(-256,0),(-256,0xffffffff)] {
            let g = try guest(finish,delta:delta,frameSize:size)
            let c = try g.make("Swift.Context")
            XCTAssertThrowsError(try create(g,c))
            XCTAssertEqual(g.pendingWorkCount,0)
        }
        let g = try guest(finish), c = try g.make("Swift.Context")
        XCTAssertThrowsError(try create(g,c,flags:0x80001c00))
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testSwiftTaskFailurePropagatesWithoutClobberingCaller() throws {
        let g = try guest([0xd2800034,0x00000000]) // mov x20,#1; undefined instruction
        try create(g,g.make("Swift.Context"))
        g.cpu.x[20] = 78
        let saved = g.cpu.x
        XCTAssertThrowsError(try g.drainBlocks())
        XCTAssertEqual(g.cpu.x,saved)
        XCTAssertEqual(g.pendingWorkCount,0)
    }
}
