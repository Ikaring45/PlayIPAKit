import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestBlockOperationTests: XCTestCase {
    private let entry = 4096, operationClass = 8192

    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ argument:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = argument
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    private func fixture() throws -> (guest:UIKitGuest,queue:Int,operation:Int,state:Int) {
        let code:[UInt32] = [
            // Preserve x19 and LR, then increment the captured invocation count.
            0xa9bf7bf3,0xf9401013,0xf9400269,0x91000529,0xf9000269,
            // Read the operation at state + 16 and record isExecuting at state + 8.
            0xf9400a60,0x94000004,0xf9000660,0xa8c17bf3,0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code {
            withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((entry,32,code.count*4))
        g.image.sections["__text"] = (entry,code.count*4)
        g.image.imports[entry+code.count*4] = "_objc_msgSend$isExecuting"
        g.image.imports[operationClass] = "_OBJC_CLASS_$_NSBlockOperation"
        g.argv = cpu.x[31]
        g.launchUI.active = true
        let queue = try g.make("NSOperationQueue")
        let state = try cpu.reserve(24), block = try cpu.reserve(40), descriptor = try cpu.reserve(16)
        try cpu.write(descriptor+8,40,8)
        try cpu.write(block+16,entry,8)
        try cpu.write(block+24,descriptor,8)
        try cpu.write(block+32,state,8)
        let operation = try send(g,operationClass,"blockOperationWithBlock:",block)
        XCTAssertEqual(g.type(operation),"NSBlockOperation")
        try cpu.write(state+16,operation,8)
        // The operation must already own a copy before addOperation: is sent.
        let replacement = try cpu.reserve(24)
        try cpu.write(block+32,replacement,8)
        return (g,queue,operation,state)
    }

    func testSuspendedQueueRunsCopiedOperationExactlyOnceAfterResume() throws {
        let (g,queue,operation,state) = try fixture()
        XCTAssertEqual(try send(g,operation,"queuePriority"),0)
        try send(g,operation,"setQueuePriority:",4)
        XCTAssertEqual(try send(g,operation,"queuePriority"),4)
        XCTAssertEqual(try send(g,queue,"isSuspended"),0)
        try send(g,queue,"setSuspended:",1)
        XCTAssertEqual(try send(g,queue,"isSuspended"),1)
        try send(g,queue,"addOperation:",operation)
        XCTAssertThrowsError(try send(g,queue,"addOperation:",operation))
        try g.drainBlocks()
        XCTAssertEqual(try send(g,queue,"operationCount"),1)
        XCTAssertEqual(try send(g,operation,"isCancelled"),0)
        XCTAssertEqual(try send(g,operation,"isExecuting"),0)
        XCTAssertEqual(try send(g,operation,"isFinished"),0)
        XCTAssertEqual(try g.cpu.read(state,8),0)
        try send(g,queue,"setSuspended:",0)
        XCTAssertEqual(try send(g,queue,"isSuspended"),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(state,8),1)
        XCTAssertEqual(try g.cpu.read(state+8,8),1)
        XCTAssertEqual(try send(g,operation,"isExecuting"),0)
        XCTAssertEqual(try send(g,operation,"isFinished"),1)
        XCTAssertEqual(try send(g,operation,"isCancelled"),0)
        XCTAssertEqual(try send(g,queue,"operationCount"),0)
    }

    func testCancellingEnqueuedOperationFinishesWithoutInvokingItsBlock() throws {
        let (g,queue,operation,state) = try fixture()
        try send(g,queue,"addOperation:",operation)
        XCTAssertEqual(try send(g,queue,"operationCount"),1)
        try send(g,operation,"cancel")
        XCTAssertEqual(try send(g,operation,"isCancelled"),1)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(state,8),0)
        XCTAssertEqual(try send(g,operation,"isExecuting"),0)
        XCTAssertEqual(try send(g,operation,"isFinished"),1)
        XCTAssertEqual(try send(g,operation,"isCancelled"),1)
        XCTAssertEqual(try send(g,queue,"operationCount"),0)
    }
}
