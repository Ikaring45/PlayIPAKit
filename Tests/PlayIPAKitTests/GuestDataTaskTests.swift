import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDataTaskTests: XCTestCase {
    private let sessionClass = 8192, urlClass = 8200, requestClass = 8208

    private func guest() throws -> UIKitGuest {
        var data = Data(count:32)
        // The completion block stores x1 (data), x2 (response), x3 (error)
        // in its captured result buffer and increments a delivery counter.
        for var op:UInt32 in [0xf9401008,0xf9000101,0xf9000502,0xf9000903,
                             0xf9400d09,0x91000529,0xf9000d09,0xd65f03c0,
                             // Delegate methods store session, task, data and then task, error.
                             0xf9000402,0xf9000803,0xf9000c04,0xd65f03c0,
                             0xf9001003,0xf9001404,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.argv = g.cpu.x[31]
        g.image.segments.append((4096,32,data.count-32))
        g.image.imports[sessionClass] = "_OBJC_CLASS_$_NSURLSession"
        g.image.imports[urlClass] = "_OBJC_CLASS_$_NSURL"
        g.image.imports[requestClass] = "_OBJC_CLASS_$_NSURLRequest"
        return g
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,
                      _ first:Int = 0,_ second:Int = 0,_ third:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        g.cpu.x[4] = third
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func configuration(_ g:UIKitGuest) throws -> Int {
        XCTAssertTrue(try g.foundation("ephemeralSessionConfiguration",0,"NSURLSessionConfiguration",0))
        return g.cpu.x[0]
    }

    private func string(_ g:UIKitGuest,_ value:String) throws -> Int {
        let id = try g.make("NSString")
        g.stringValues[id] = value
        return id
    }

    private func completion(_ g:UIKitGuest) throws -> (block:Int,result:Int) {
        let block = try g.cpu.reserve(96), result = block+64
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+24,block+40,8)
        try g.cpu.write(block+32,result,8)
        try g.cpu.write(block+48,40,8)
        return (block,result)
    }

    func testSessionCopiesConfigurationAndPreservesDelegateQueue() throws {
        let g = try guest()
        let shared = try send(g,sessionClass,"sharedSession")
        XCTAssertEqual(g.type(shared),"NSURLSession")
        XCTAssertEqual(try send(g,sessionClass,"sharedSession"),shared)
        XCTAssertEqual(try send(g,shared,"delegate"),0)
        XCTAssertEqual(try g.type(send(g,shared,"delegateQueue")),"NSOperationQueue")
        let config = try configuration(g), delegate = try g.make("NSObject"), queue = try g.make("NSOperationQueue")
        try send(g,config,"setHTTPMaximumConnectionsPerHost:",3)
        let session = try send(g,sessionClass,"sessionWithConfiguration:delegate:delegateQueue:",config,delegate,queue)
        XCTAssertTrue(session != shared)
        XCTAssertEqual(try send(g,session,"delegate"),delegate)
        XCTAssertEqual(try send(g,session,"delegateQueue"),queue)
        try send(g,session,"setSessionDescription:",string(g,"Test session"))
        XCTAssertEqual(try g.text(send(g,session,"sessionDescription")),"Test session")
        try send(g,config,"setHTTPMaximumConnectionsPerHost:",9)
        let snapshot = try send(g,session,"configuration")
        XCTAssertEqual(try send(g,snapshot,"HTTPMaximumConnectionsPerHost"),3)
        try send(g,snapshot,"setHTTPMaximumConnectionsPerHost:",7)
        let next = try send(g,session,"configuration")
        XCTAssertEqual(try send(g,next,"HTTPMaximumConnectionsPerHost"),3)
        XCTAssertThrowsError(try send(g,sessionClass,"sessionWithConfiguration:",0))
    }

    func testGuestFileTaskFinishesAfterSessionInvalidation() throws {
        let g = try guest(), bytes = Data([0,42,255,128])
        let path = "/App/Documents/sample.bin"
        g.collection.files[path] = bytes
        let session = try send(g,sessionClass,"sessionWithConfiguration:",configuration(g))
        let url = try send(g,urlClass,"fileURLWithPath:",string(g,path))
        let (block,result) = try completion(g)
        let create = "dataTaskWithURL:completionHandler:"
        let task = try send(g,session,create,url,block)
        try g.cpu.write(block+32,0,8) // Only the copied completion still has its capture.
        XCTAssertEqual(g.type(task),"NSURLSessionDataTask")
        XCTAssertEqual(try send(g,task,"taskIdentifier"),1)
        XCTAssertEqual(try send(g,task,"state"),1)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result+24,8),0)
        try send(g,task,"resume")
        XCTAssertEqual(try send(g,task,"state"),0)
        try send(g,task,"suspend")
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result+24,8),0)
        try send(g,task,"resume")
        try send(g,session,"finishTasksAndInvalidate")
        XCTAssertThrowsError(try send(g,session,create,url,block))
        XCTAssertEqual(try g.cpu.read(result+24,8),0)
        try g.drainBlocks()
        let data = try g.cpu.read(result,8), response = try g.cpu.read(result+8,8)
        XCTAssertEqual(try send(g,task,"state"),3)
        XCTAssertEqual(try send(g,task,"response"),response)
        XCTAssertEqual(try send(g,task,"countOfBytesReceived"),bytes.count)
        XCTAssertEqual(g.type(data),"NSData")
        XCTAssertEqual(g.collection.data[data],bytes)
        XCTAssertEqual(g.type(response),"NSURLResponse")
        XCTAssertEqual(try send(g,response,"expectedContentLength"),bytes.count)
        let responseURL = try send(g,response,"URL")
        XCTAssertEqual(try g.text(send(g,responseURL,"path")),path)
        XCTAssertEqual(try g.cpu.read(result+16,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result+24,8),1)
    }

    func testGuestFileTaskUsesDelegateWithoutCompletionBlock() throws {
        let g = try guest(), delegate = try g.make("TaskDelegate")
        g.classes[8320] = "TaskDelegate"
        g.classIDs["TaskDelegate"] = 8320
        g.addedMethods["TaskDelegate"] = [
            "URLSession:dataTask:didReceiveData:":4128,
            "URLSession:task:didCompleteWithError:":4144
        ]
        try g.cpu.write(delegate+40,-1,8)
        let session = try send(g,sessionClass,"sessionWithConfiguration:delegate:delegateQueue:",configuration(g),delegate)
        let path = "/App/tmp/record.bin", bytes = Data([5,0,7])
        g.collection.files[path] = bytes
        let url = try send(g,urlClass,"fileURLWithPath:",string(g,path))
        let task = try send(g,session,"dataTaskWithURL:",url)
        try send(g,task,"resume")
        XCTAssertEqual(try g.cpu.read(delegate+8,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(delegate+8,8),session)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),task)
        let data = try g.cpu.read(delegate+24,8)
        XCTAssertEqual(g.collection.data[data],bytes)
        XCTAssertEqual(try g.cpu.read(delegate+32,8),task)
        XCTAssertEqual(try g.cpu.read(delegate+40,8),0)
    }

    func testGuestOfflineAndCancelledRequests() throws {
        let g = try guest()
        let session = try send(g,sessionClass,"sessionWithConfiguration:",configuration(g))
        let create = "dataTaskWithRequest:completionHandler:"
        let cases:[(url:String,action:String?,code:Int)] = [
            ("http://example.invalid/",nil,-1009),
            ("https://example.invalid/",nil,-1009),
            ("file:///App/Documents/missing.bin",nil,-1100),
            ("https://example.invalid/","cancel",-999),
            ("https://example.invalid/","invalidateAndCancel",-999)
        ]
        for (index,scenario) in cases.enumerated() {
            let url = try send(g,urlClass,"URLWithString:",string(g,scenario.url))
            let request = try send(g,requestClass,"requestWithURL:",url)
            let (block,result) = try completion(g)
            let task = try send(g,session,create,request,block)
            XCTAssertEqual(try send(g,task,"taskIdentifier"),index+1)
            try send(g,task,"resume")
            if let action = scenario.action {
                if action == "cancel" { try send(g,task,action) }
                else {
                    try send(g,session,action)
                    XCTAssertThrowsError(try send(g,session,create,request,block))
                }
                XCTAssertEqual(try send(g,task,"state"),2)
            }
            XCTAssertEqual(try g.cpu.read(result+24,8),0)
            try g.drainBlocks()
            let error = try g.cpu.read(result+16,8)
            XCTAssertEqual(g.type(error),"NSError")
            XCTAssertEqual(try g.text(send(g,error,"domain")),"NSURLErrorDomain")
            XCTAssertEqual(try send(g,error,"code"),scenario.code)
            XCTAssertEqual(try send(g,task,"state"),3)
            XCTAssertEqual(try send(g,task,"error"),error)
            XCTAssertEqual(try g.cpu.read(result,8),0)
            XCTAssertEqual(try g.cpu.read(result+8,8),0)
            try g.drainBlocks()
            XCTAssertEqual(try g.cpu.read(result+24,8),1)
        }
    }
}
