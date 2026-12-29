import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLaunchWorkTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testLocalNotificationSnapshotsAndCancellationStayInOneGuest() throws {
        let a = try UIKitGuest(MachImage(Data(count:32)))
        let b = try UIKitGuest(MachImage(Data(count:32)))
        let firstApp = try a.make("UIApplication"), secondApp = try b.make("UIApplication")
        let x = try a.make("UILocalNotification"), y = try a.make("UILocalNotification")
        let other = try b.make("UILocalNotification")
        func scheduled(_ g:UIKitGuest,_ app:Int) throws -> [Int] {
            let snapshot = try send(g,app,"scheduledLocalNotifications")
            XCTAssertEqual(g.type(snapshot),"NSArray")
            return try XCTUnwrap(g.collection.arrays[snapshot])
        }
        try send(a,firstApp,"scheduleLocalNotification:",x)
        try send(a,firstApp,"scheduleLocalNotification:",y)
        let snapshot = try send(a,firstApp,"scheduledLocalNotifications")
        XCTAssertEqual(try send(a,snapshot,"count"),2)
        XCTAssertEqual(try scheduled(b,secondApp),[])
        try send(b,secondApp,"scheduleLocalNotification:",other)
        try send(a,firstApp,"cancelLocalNotification:",x)
        XCTAssertEqual(try scheduled(a,firstApp),[y])
        try send(a,firstApp,"cancelAllLocalNotifications")
        XCTAssertEqual(try scheduled(a,firstApp),[])
        XCTAssertEqual(try scheduled(b,secondApp),[other])
        XCTAssertEqual(try send(a,snapshot,"objectAtIndex:",0),x)
        XCTAssertEqual(try send(a,snapshot,"objectAtIndex:",1),y)
        try send(a,firstApp,"setScheduledLocalNotifications:",snapshot)
        XCTAssertEqual(try scheduled(a,firstApp),[x,y])
        try send(a,firstApp,"setScheduledLocalNotifications:",0)
        XCTAssertEqual(try scheduled(a,firstApp),[])
    }

    func testInvalidOrExcessLocalNotificationsLeaveExistingRequestsIntact() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let app = try g.make("UIApplication")
        let requests = try (0..<64).map { _ in try g.make("UILocalNotification") }
        let list = try g.make("NSMutableArray")
        g.collection.arrays[list] = requests
        try send(g,app,"setScheduledLocalNotifications:",list)
        try send(g,list,"removeAllObjects")
        XCTAssertThrowsError(try send(g,app,"scheduleLocalNotification:",g.make("UILocalNotification")))
        g.collection.arrays[list] = [app]
        XCTAssertThrowsError(try send(g,app,"setScheduledLocalNotifications:",list))
        XCTAssertThrowsError(try send(g,app,"setScheduledLocalNotifications:",app))
        let snapshot = try send(g,app,"scheduledLocalNotifications")
        XCTAssertEqual(g.collection.arrays[snapshot],requests)
    }

    func testLaunchDrainKeepsResubmittedMainQueueWorkForNextTurn() throws {
        // Each producer tail-calls dispatch_async with its captured queue
        // and consumer block. Each consumer increments a shared guest word.
        let code:[UInt32] = [
            0xf9401401, 0xf9401000, 0x14000006,
            0xf9401008, 0xf9400109, 0x91000529, 0xf9000109, 0xd65f03c0
        ]
        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        let entry = 4096, queue = 8192, size = code.count*4
        g.image.segments.append((entry,32,size))
        g.image.sections["__text"] = (entry,size)
        g.image.imports[entry+size] = "_dispatch_async"
        g.image.imports[queue] = "__dispatch_main_q"
        g.argv = cpu.x[31]
        g.launchUI.active = true
        let producer = try cpu.reserve(48), consumer = try cpu.reserve(40)
        let count = try cpu.reserve(8)
        for (block,invoke,bytes) in [(producer,entry,48),(consumer,entry+12,40)] {
            let descriptor = try cpu.reserve(16)
            try cpu.write(descriptor+8,bytes,8)
            try cpu.write(block+16,invoke,8)
            try cpu.write(block+24,descriptor,8)
        }
        try cpu.write(producer+32,queue,8)
        try cpu.write(producer+40,consumer,8)
        try cpu.write(consumer+32,count,8)
        for _ in 0..<256 {
            cpu.x[0] = queue
            cpu.x[1] = producer
            try g.dispatch("_dispatch_async")
        }
        XCTAssertEqual(g.pendingWorkCount,256)
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(count,8),0)
        XCTAssertEqual(g.pendingWorkCount,256)
        XCTAssertTrue(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(count,8),256)
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertFalse(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(count,8),256)
    }
}
