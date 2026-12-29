import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDeniedTaskTests: XCTestCase {
    private func setupGuest() throws -> (UIKitGuest,Int,Int) {
        var data = Data(count:32)
        // In the block capture, store the received error and count invocations.
        for var op:UInt32 in [0xf9401008,0xf9000103,0xf9400509,0x91000529,0xf9000509,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.appMain = true
        g.argv = g.cpu.x[31]
        g.image.segments.append((4096,32,data.count-32))
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        XCTAssertTrue(try g.urlSessionCall("sharedSession",0,"NSURLSession",0))
        let session = g.cpu.x[0]
        let queue = try XCTUnwrap(g.attributes[session]?["delegateQueue"])
        return (g,session,queue)
    }

    private func start(_ g:UIKitGuest,_ session:Int,_ file:Bool = false) throws -> (task:Int,result:Int) {
        let url = try g.make("NSURL")
        if file {
            g.collection.filePaths[url] = "/App/Documents/local"
            g.collection.files["/App/Documents/local"] = Data([42])
        } else {
            g.collection.urls[url] = URL(string:"https://www.example.com/")
        }
        let request = try g.make("NSURLRequest")
        g.collection.requests[request] = GuestRequest(url:url)
        let block = try g.cpu.reserve(80), result = block+64
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+24,block+40,8)
        try g.cpu.write(block+32,result,8)
        try g.cpu.write(block+48,40,8)
        g.cpu.x[3] = block
        XCTAssertTrue(try g.dataTaskCall("dataTaskWithRequest:completionHandler:",session,"NSURLSession",request))
        let task = g.cpu.x[0]
        XCTAssertTrue(try g.dataTaskCall("resume",task,"NSURLSessionDataTask",0))
        return (task,result)
    }

    func testDenialWithoutUIKitRunLoopCompletesInSameTurn() throws {
        let (g,session,queue) = try setupGuest()
        g.appMain = false
        let requests = try (0..<6).map { _ in try start(g,session) }
        try g.drainBlocks()
        XCTAssertEqual(g.operationCount(queue),0)
        XCTAssertFalse(g.hasTimedWork)
        for (task,result) in requests {
            let error = try g.cpu.read(result,8)
            XCTAssertEqual(g.attributes[error]?["code"],-1008)
            XCTAssertEqual(g.attributes[task]?["error"],error)
            XCTAssertEqual(try g.cpu.read(result+8,8),1)
        }
    }

    func testDeniedBurstYieldsWithoutBlockingFilesOrReissuingRequests() throws {
        let (g,session,queue) = try setupGuest()
        let requests = try (0..<8).map { _ in try start(g,session) }
        let file = try start(g,session,true)
        try g.drainBlocks()
        XCTAssertEqual(g.network.requests,4)
        XCTAssertEqual(g.network.received,0)
        XCTAssertEqual(try g.cpu.read(file.result+8,8),1)
        XCTAssertEqual(try g.cpu.read(file.result,8),0)
        XCTAssertEqual(g.attributes[file.task]?["countOfBytesReceived"],1)
        XCTAssertEqual(g.operationCount(queue),4)
        XCTAssertTrue(g.hasTimedWork)
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertNil(g.nextQueueDeadline)
        // Dispatch timers alone must not flush deferred callbacks.
        try g.dueWork(now:Int.max)
        try g.cooperate { false }
        XCTAssertEqual(g.network.requests,4)
        for i in 4..<requests.count {
            XCTAssertEqual(try g.cpu.read(requests[i].result+8,8),0)
            g.scheduler.timeOffset += 3_000_000_000
            XCTAssertTrue(g.workIsDue(now:0))
            try g.drainBlocks()
            XCTAssertEqual(g.network.requests,i+1)
            XCTAssertEqual(g.operationCount(queue),requests.count-i-1)
        }
        try g.drainBlocks()
        XCTAssertFalse(g.hasTimedWork)
        for (task,result) in requests {
            let error = try g.cpu.read(result,8)
            XCTAssertEqual(g.attributes[error]?["code"],-1008)
            XCTAssertEqual(g.attributes[task]?["error"],error)
            XCTAssertEqual(try g.cpu.read(result+8,8),1)
        }
    }

    func testIdleWaitAdmitsDeferredCompletionButHonorsShorterDeadline() throws {
        let (g,session,queue) = try setupGuest()
        for _ in 0..<4 { _ = try start(g,session) }
        let pending = try start(g,session)
        try g.drainBlocks()
        XCTAssertEqual(g.operationCount(queue),1)
        let deadline = g.scheduler.now + 10_000_000
        try g.waitOnMain(deadline:deadline) { g.scheduler.now >= deadline }
        XCTAssertEqual(try g.cpu.read(pending.result+8,8),0)
        try g.waitOnMain { g.attributes[pending.task]?["state"] == 3 }
        XCTAssertEqual(g.operationCount(queue),0)
        XCTAssertEqual(try g.cpu.read(pending.result+8,8),1)
        XCTAssertEqual(g.attributes[try g.cpu.read(pending.result,8)]?["code"],-1008)
    }

    func testDeferredDenialCanSuspendResumeAndCancel() throws {
        let (g,session,queue) = try setupGuest()
        for _ in 0..<4 { _ = try start(g,session) }
        let paused = try start(g,session), cancelled = try start(g,session)
        try g.drainBlocks()
        XCTAssertTrue(try g.dataTaskCall("suspend",paused.task,"NSURLSessionDataTask",0))
        XCTAssertTrue(try g.dataTaskCall("cancel",cancelled.task,"NSURLSessionDataTask",0))
        XCTAssertTrue(g.workIsDue(now:0))
        try g.drainBlocks()
        XCTAssertEqual(g.attributes[try g.cpu.read(cancelled.result,8)]?["code"],-999)
        g.scheduler.timeOffset += 3_000_000_000
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(paused.result+8,8),0)
        XCTAssertEqual(g.network.requests,4)
        XCTAssertTrue(try g.dataTaskCall("resume",paused.task,"NSURLSessionDataTask",0))
        try g.drainBlocks()
        XCTAssertEqual(g.attributes[try g.cpu.read(paused.result,8)]?["code"],-1008)
        XCTAssertEqual(try g.cpu.read(paused.result+8,8),1)
        XCTAssertEqual(try g.cpu.read(cancelled.result+8,8),1)
        XCTAssertEqual(g.network.requests,5)
        XCTAssertEqual(g.operationCount(queue),0)
    }
}
