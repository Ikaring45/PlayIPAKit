import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestQueuePredicateTests:XCTestCase {
    func testPredicateMetadataAndMainQueue() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "_$s8Dispatch0A9PredicateO7onQueueyACSo17OS_dispatch_queueCcACmFWC"
        g.image.relocated[4096] = 4096
        try g.installDispatchPredicates()
        let tag = try g.cpu.read(g.cpu.read(4096,8),4)
        XCTAssertEqual(tag,0)
        try g.dispatch("_$s8Dispatch0A9PredicateOMa")
        let metadata = g.cpu.x[0], table = try g.cpu.read(metadata-8,8)
        let size = try g.cpu.read(table+64,8)
        XCTAssertEqual(size,16)
        let predicate = try g.cpu.reserve(size)
        try g.dispatch("_$sSo17OS_dispatch_queueC8DispatchE4mainABvgZ")
        let queue = g.cpu.x[0]
        XCTAssertEqual(try g.swiftMainQueue(),queue)
        try g.cpu.write(predicate,queue,8)
        for expected in [0,2] {
            g.cpu.x[0] = predicate
            g.cpu.x[1] = expected
            g.cpu.x[2] = metadata
            try g.cpu.execute(g.cpu.read(table+104,8),call:g.dispatch)
            XCTAssertEqual(try g.cpu.read(predicate,8),queue)
            g.cpu.x[0] = predicate
            g.cpu.x[1] = metadata
            try g.cpu.execute(g.cpu.read(table+88,8),call:g.dispatch)
            XCTAssertEqual(g.cpu.x[0],expected)
            g.cpu.x[0] = predicate
            try g.dispatch("_$s8Dispatch25_dispatchPreconditionTestySbAA0A9PredicateOF")
            XCTAssertEqual(g.cpu.x[0],expected == 0 ? 1 : 0)
        }
        try g.cpu.write(predicate+8,1,8)
        XCTAssertThrowsError(try g.dispatchPredicateResult(predicate))
    }

    func testQueueAssertionsValidateCurrentAndTargetQueues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let main = try g.swiftMainQueue(), q = try g.make("OS_dispatch_queue")
        g.queues[q] = "worker"
        g.cpu.x[0] = main
        try g.dispatch("_dispatch_assert_queue$V2")
        XCTAssertThrowsError(try g.dispatch("_dispatch_assert_queue_not"))
        g.currentQueue = q
        try g.dispatch("_dispatch_assert_queue_not$V2")
        XCTAssertThrowsError(try g.dispatch("_dispatch_assert_queue$V2"))
        g.attributes[q] = ["target":main]
        try g.dispatch("_dispatch_assert_queue")
        g.cpu.x[0] = q
        try g.dispatch("_dispatch_assert_queue$V2")
        g.cpu.x[0] = 0
        XCTAssertThrowsError(try g.dispatch("_dispatch_assert_queue_not$V2"))
    }

    func testQueueMembershipRespectsTargetsAndBackgroundWork() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4096] = "__dispatch_main_q"
        let main = try g.swiftMainQueue()
        XCTAssertEqual(main,4096)
        let a = try g.make("OS_dispatch_queue")
        let b = try g.make("OS_dispatch_queue")
        g.queues[a] = "first"
        g.queues[b] = "second"
        g.inBackgroundBlock = true
        XCTAssertEqual(try g.matchesQueue(main),false)
        g.currentQueue = a
        XCTAssertEqual(try g.matchesQueue(a),true)
        XCTAssertEqual(try g.matchesQueue(b),false)
        g.attributes[a] = ["target":b]
        XCTAssertEqual(try g.matchesQueue(b),true)
        g.attributes[b] = ["target":main]
        XCTAssertEqual(try g.matchesQueue(main),true)
        g.attributes[b] = ["target":a]
        XCTAssertThrowsError(try g.matchesQueue(main))
        XCTAssertThrowsError(try g.matchesQueue(0))
    }
}
