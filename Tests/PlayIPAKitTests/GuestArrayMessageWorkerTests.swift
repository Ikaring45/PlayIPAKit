import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestArrayMessageWorkerTests: XCTestCase {
    private let entry = 4096

    private func guest(withObject:Bool) throws -> UIKitGuest {
        let code:[UInt32] = [
            // The dispatch block and the nested sender share this body.
            // Send the selector to the captured array, then count returns.
            0xa9bf7bf3,0xaa0003f3,0xf9401662,0xf9401a63,
            0xf9401260,0x94000017,0xf9401e68,0xf9400109,
            0x91000529,0xf9000109,0xa8c17bf3,0xd65f03c0,
            // The receiver saves _cmd and the argument, counts entries,
            // waits on its own group, then saves the result and counts exits.
            0xa9bf7bf3,0xaa0003f3,0xf9001261,0xf9001662,
            0xf9400a69,0x91000529,0xf9000a69,0xf9400660,
            0x92800001,0x94000008,0xf9001a60,0xf9400e69,
            0x91000529,0xf9000e69,0xa8c17bf3,0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        let size = code.count*4
        g.image.segments.append((entry,32,size))
        g.image.sections["__text"] = (entry,size)
        g.image.imports[entry+size] = "_objc_msgSend$makeObjectsPerformSelector:" + (withObject ? "withObject:" : "")
        g.image.imports[entry+size+4] = "_dispatch_group_wait"
        g.launchUI.active = true
        g.argv = g.cpu.x[31]
        return g
    }

    private func exerciseBatch(withObject:Bool,nested:Bool) throws {
        let g = try guest(withObject:withObject), cpu = g.cpu
        @discardableResult
        func call(_ name:String,_ args:Int...) throws -> Int {
            for (i,value) in args.enumerated() { cpu.x[i] = value }
            try g.dispatch("_dispatch_" + name)
            return cpu.x[0]
        }
        let name = withObject ? "consume:" : "consume"
        let selector = try g.registerSelector(name), token = try g.make("NSObject")
        let receivers = try (0..<3).map { _ in try g.make("BatchReceiver") }
        let sender = try g.make("BatchSender")
        func install(_ type:String,_ address:Int,_ imp:Int) {
            g.initializedClasses.insert(address)
            g.classes[address] = type
            g.classIDs[type] = address
            g.addedMethods[type] = [name:imp]
        }
        install("BatchReceiver",8192,entry+48)
        install("BatchSender",8320,entry)
        var gates = [Int]()
        for receiver in receivers {
            let gate = try call("group_create")
            try call("group_enter",gate)
            try cpu.write(receiver+8,gate,8)
            try cpu.write(receiver+48,-1,8)
            gates.append(gate)
        }

        let returns = try cpu.reserve(16)
        func configure(_ address:Int,_ items:[Int],_ counter:Int) throws {
            let array = try g.make(withObject ? "NSMutableArray" : "NSArray")
            g.collection.arrays[array] = items
            try cpu.write(address+32,array,8)
            try cpu.write(address+40,selector,8)
            try cpu.write(address+48,token,8)
            try cpu.write(address+56,counter,8)
        }
        let block = try cpu.reserve(80)
        try cpu.write(block+16,entry,8)
        try cpu.write(block+24,block+64,8)
        try cpu.write(block+72,64,8)
        if nested {
            try configure(sender,Array(receivers.prefix(2)),returns+8)
            try configure(block,[sender,receivers[2]],returns)
        } else {
            try configure(block,receivers,returns)
        }
        let queue = try call("queue_create",0,0), completion = try call("group_create")
        try call("group_async",completion,queue,block)

        // An extra drain with each gate closed must never replay a receiver.
        for stage in 0...receivers.count {
            for _ in 0..<2 {
                try g.drainBlocks()
                for (i,receiver) in receivers.enumerated() {
                    let entered = i <= stage, returned = i < stage
                    XCTAssertEqual(try cpu.read(receiver+16,8),entered ? 1 : 0)
                    XCTAssertEqual(try cpu.read(receiver+24,8),returned ? 1 : 0)
                    XCTAssertEqual(try cpu.read(receiver+32,8),entered ? selector : 0)
                    XCTAssertEqual(try cpu.read(receiver+40,8),entered && withObject ? token : 0)
                    XCTAssertEqual(try cpu.read(receiver+48,8),returned ? 0 : -1)
                }
                let done = stage == receivers.count
                XCTAssertEqual(try cpu.read(returns,8),done ? 1 : 0)
                XCTAssertEqual(try cpu.read(returns+8,8),nested && stage >= 2 ? 1 : 0)
                XCTAssertEqual(g.groups[completion],done ? 0 : 1)
                XCTAssertEqual(g.scheduler.workers.count,done ? 0 : 1)
                if !done {
                    let worker = try XCTUnwrap(g.scheduler.workers.values.first)
                    XCTAssertNotNil(worker.wait)
                    let depth = nested ? [2,1,0] : [1,1,0]
                    XCTAssertEqual(worker.messageBatches.count,depth[stage])
                }
            }
            if stage < gates.count { try call("group_leave",gates[stage]) }
        }
        XCTAssertEqual(g.scheduler.stackBytes,0)
        XCTAssertTrue(g.scheduler.order.isEmpty)
    }

    func testArraySelectorResumesAfterEachReceiverWaits() throws {
        try exerciseBatch(withObject:false,nested:false)
    }

    func testNestedMutableArraySelectorPreservesArgumentAndBothReturnAddresses() throws {
        try exerciseBatch(withObject:true,nested:true)
    }
}
