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

    func testBackgroundConfigurationIsIsolatedAndCannotStartForegroundTransfer() throws {
        let g = try guest(), cls = 8216
        g.image.imports[cls] = "_OBJC_CLASS_$_NSURLSessionConfiguration"
        let name = try string(g,"test.downloads")
        let config = try send(g,cls,"backgroundSessionConfigurationWithIdentifier:",name)
        g.stringValues[name] = "changed"
        XCTAssertEqual(try g.text(send(g,config,"identifier")),"test.downloads")
        XCTAssertEqual(try send(g,config,"sessionSendsLaunchEvents"),1)
        let session = try send(g,sessionClass,"sessionWithConfiguration:",config)
        try send(g,config,"setSessionSendsLaunchEvents:",0)
        let copy = try send(g,session,"configuration")
        XCTAssertEqual(try g.text(send(g,copy,"identifier")),"test.downloads")
        XCTAssertEqual(try send(g,copy,"sessionSendsLaunchEvents"),1)
        XCTAssertEqual(try send(g,config,"sessionSendsLaunchEvents"),0)
        XCTAssertEqual(try send(g,configuration(g),"identifier"),0)
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/"))
        XCTAssertThrowsError(try send(g,session,"dataTaskWithURL:",url))
        XCTAssertThrowsError(try send(g,cls,"backgroundSessionConfigurationWithIdentifier:",0))
        XCTAssertEqual(g.network.requests,0)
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

    func testResponsePreservesStatusAndHeadersIncludingHTTPErrorBodies() throws {
        let g = try guest()
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/"))
        let result = GuestHTTPTransport.Response(data:Data([0,32,255]),statusCode:404,
            headers:["Content-Type":"application/octet-stream","ETag":"abc"],
            mimeType:"application/octet-stream",textEncodingName:nil,expectedContentLength:-1)
        let (data,response,code) = try g.httpResponse(result,request:GuestRequest(url:url))
        XCTAssertEqual(code,0)
        XCTAssertEqual(g.collection.data[data],Data([0,32,255]))
        XCTAssertEqual(g.type(response),"NSHTTPURLResponse")
        XCTAssertEqual(try send(g,response,"statusCode"),404)
        XCTAssertEqual(try send(g,response,"URL"),url)
        XCTAssertEqual(try send(g,response,"expectedContentLength"),-1)
        XCTAssertEqual(try g.text(send(g,response,"MIMEType")),"application/octet-stream")
        XCTAssertEqual(try send(g,response,"textEncodingName"),0)
        let fields = try send(g,response,"allHeaderFields")
        XCTAssertEqual(try send(g,fields,"count"),2)
        XCTAssertEqual(try g.text(send(g,response,"valueForHTTPHeaderField:",string(g,"etag"))),"abc")
        XCTAssertEqual(try send(g,response,"valueForHTTPHeaderField:",string(g,"Missing")),0)
    }

    func testSessionTaskListsAreAsynchronousAndSessionScoped() throws {
        let g = try guest()
        let session = try send(g,sessionClass,"sharedSession")
        let other = try send(g,sessionClass,"sessionWithConfiguration:",configuration(g))
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/"))
        let task = try send(g,session,"dataTaskWithURL:",url)
        try send(g,other,"dataTaskWithURL:",url)
        let (block,out) = try completion(g)
        try send(g,session,"getTasksWithCompletionHandler:",block)
        XCTAssertEqual(try g.cpu.read(out+24,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(out+24,8),1)
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(out,8)],[task])
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(out+8,8)],[])
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(out+16,8)],[])
        try send(g,task,"cancel")
        try g.drainBlocks()
        let (next,result) = try completion(g)
        try send(g,session,"getAllTasksWithCompletionHandler:",next)
        try g.drainBlocks()
        XCTAssertEqual(g.collection.arrays[try g.cpu.read(result,8)],[])
        XCTAssertEqual(try g.cpu.read(result+24,8),1)
        XCTAssertEqual(g.network.requests,0)
    }

    func testPostRequiresExplicitGrantAndCapturesImmutableBody() throws {
        let g = try guest()
        let source = try g.make("NSMutableData")
        g.collection.data[source] = Data([1,2,3,4])
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/"))
        let cls = 8256
        g.image.imports[cls] = "_OBJC_CLASS_$_NSMutableURLRequest"
        let r = try send(g,cls,"requestWithURL:",url)
        try send(g,r,"setHTTPMethod:",string(g,"POST"))
        try send(g,r,"setHTTPBody:",source)
        g.collection.data[source] = Data()
        let (block,result) = try completion(g)
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        let session = try send(g,sessionClass,"sharedSession")
        let task = try send(g,session,"dataTaskWithRequest:completionHandler:",r,block)
        try send(g,r,"setHTTPBody:",0)
        let copy = try send(g,task,"currentRequest")
        let frozen = try send(g,copy,"HTTPBody")
        XCTAssertEqual(g.collection.data[frozen],Data([1,2,3,4]))
        XCTAssertEqual(try send(g,task,"countOfBytesExpectedToSend"),4)
        try send(g,task,"resume")
        try g.drainBlocks()
        let error = try g.cpu.read(result+16,8)
        XCTAssertEqual(try send(g,error,"code"),-1008)
        XCTAssertEqual(try g.cpu.read(result+24,8),1)
        XCTAssertEqual(try send(g,task,"countOfBytesSent"),0)
        XCTAssertEqual(g.network.submitted,0)
        XCTAssertEqual(g.network.requests,0)
    }

    func testLargeGuestCanAccumulateOneFullHTTPResponseWithinTransferBudget() throws {
        try checkResponseBuffer(imageSize:32<<20,limit:2<<20)
    }

    func testExtendedGuestReceivesLargerChunksWithinOneAllocation() throws {
        try checkResponseBuffer(imageSize:128<<20,limit:4<<20)
    }

    private func checkResponseBuffer(imageSize:Int,limit:Int) throws {
        let g = try UIKitGuest(MachImage(Data(count:imageSize)))
        XCTAssertEqual(g.httpResponseLimit,limit)
        let buffer = try g.make("NSMutableData"), data = try g.make("NSData")
        let first = 1_896_694
        g.collection.data[buffer] = Data()
        g.collection.data[data] = Data(repeating:7,count:first)
        let budget = g.cpu.remainingTransfer
        try send(g,buffer,"appendData:",data)
        XCTAssertEqual(g.collection.data[buffer]?.count,first)
        g.collection.data[data] = Data(repeating:11,count:limit-first)
        try send(g,buffer,"appendData:",data)
        XCTAssertEqual(g.collection.data[buffer]?.count,limit)
        XCTAssertEqual(g.collection.data[buffer]?.last,11)
        XCTAssertEqual(g.cpu.remainingTransfer,budget-limit)
        XCTAssertThrowsError(try send(g,buffer,"appendData:",data))
        XCTAssertEqual(g.collection.data[buffer]?.count,limit)
        g.cpu.remainingTransfer = 4
        XCTAssertThrowsError(try send(g,buffer,"setData:",data))
        XCTAssertEqual(g.cpu.remainingTransfer,4)
        XCTAssertEqual(g.collection.data[buffer]?.count,limit)
    }

    func testAppendDataUsesCurrentBytesAndHandlesSelfAppend() throws {
        let g = try guest()
        let first = try g.make("NSMutableData"), second = try g.make("NSMutableData")
        g.collection.data[first] = Data([1])
        g.collection.data[second] = Data([2])
        let p = try send(g,second,"mutableBytes")
        try g.cpu.write(p,3,1)
        try send(g,first,"appendData:",second)
        try send(g,first,"appendData:",first)
        XCTAssertEqual(g.collection.data[first],Data([1,3,1,3]))
        try send(g,first,"setData:",second)
        XCTAssertEqual(g.collection.data[first],Data([3]))
        g.collection.data[first] = Data(count:1048576)
        XCTAssertThrowsError(try send(g,first,"appendData:",second))
        XCTAssertEqual(g.collection.data[first]?.count,1048576)
    }

    func testDeniedHostAndCancelledTaskDeliverExactlyOneError() throws {
        let g = try guest()
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        let session = try send(g,sessionClass,"sharedSession")
        for cancel in [true,false] {
            let url = try send(g,urlClass,"URLWithString:",string(g,cancel ? "https://example.com/" : "https://www.example.com/"))
            let (block,result) = try completion(g)
            let task = try send(g,session,"dataTaskWithURL:completionHandler:",url,block)
            try send(g,task,"resume")
            if cancel { try send(g,task,"cancel") }
            try g.drainBlocks()
            try g.drainBlocks()
            let error = try g.cpu.read(result+16,8)
            XCTAssertEqual(try send(g,error,"code"),cancel ? -999 : -1008)
            XCTAssertEqual(try g.cpu.read(result+24,8),1)
            XCTAssertEqual(try g.cpu.read(result+8,8),0)
            XCTAssertEqual(try g.cpu.read(result,8),0)
            XCTAssertEqual(g.network.requests,cancel ? 0 : 1)
            XCTAssertEqual(g.network.received,0)
        }
        let other = try guest()
        XCTAssertFalse(other.network.enabled)
    }

    func testInterfaceEnumerationRunsGuestBlockAndDoesNotExposeHostDetails() throws {
        let g = try guest()
        let path = try g.make("OS_nw_path")
        let (block,result) = try completion(g)
        try g.pathCall("_nw_path_enumerate_interfaces",path,block)
        XCTAssertEqual(try g.cpu.read(result+24,8),0)
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        try g.pathCall("_nw_path_enumerate_interfaces",path,block)
        let interface = try g.cpu.read(result,8)
        XCTAssertEqual(g.type(interface),"OS_nw_interface")
        try g.pathCall("_nw_interface_get_name",interface,0)
        let name = g.cpu.x[0]
        let bytes = try (0..<7).map { UInt8(try g.cpu.read(name+$0,1)) }
        XCTAssertEqual(bytes,Array("guest0".utf8)+[0])
        try g.pathCall("_nw_interface_get_index",interface,0)
        XCTAssertEqual(g.cpu.x[0],1)
        try g.pathCall("_nw_interface_get_type",interface,0)
        XCTAssertEqual(g.cpu.x[0],0)
        try g.pathCall("_nw_path_enumerate_interfaces",path,block)
        XCTAssertEqual(try g.cpu.read(result,8),interface)
        XCTAssertEqual(try g.cpu.read(result+24,8),2)
    }

    func testNetworkPermissionDoesNotGrantRawSockets() throws {
        let g = try guest()
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        g.cpu.x[0] = 2
        g.cpu.x[1] = 2
        g.cpu.x[2] = 0
        try g.dispatch("_socket")
        XCTAssertEqual(g.cpu.x[0],0xffffffff)
        try g.dispatch("___error")
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0],4),1)
        XCTAssertEqual(g.network.requests,0)
    }

    func testGuestInterfaceListHasNoHostAddress() throws {
        let g = try guest()
        let out = try g.cpu.reserve(8)
        func list() throws -> Int {
            g.cpu.x[0] = out
            try g.dispatch("_getifaddrs")
            XCTAssertEqual(g.cpu.x[0],0)
            return try g.cpu.read(out,8)
        }
        XCTAssertEqual(try list(),0)
        g.network = GuestHTTPAccess(allowedHosts:["example.com"])
        let first = try list()
        XCTAssertEqual(try g.cpu.read(first,8),0)
        XCTAssertEqual(try g.cpu.read(first+16,4),65)
        let address = try g.cpu.read(first+24,8)
        XCTAssertEqual(try g.cpu.read(first+8,8),address+8)
        XCTAssertEqual(try g.cpu.read(address+1,1),18)
        XCTAssertEqual(try g.cpu.read(address+2,2),1)
        XCTAssertEqual(try g.cpu.read(address+5,1),6)
        XCTAssertEqual(try g.cpu.read(address+6,1),0)
        XCTAssertEqual(try g.cpu.read(first+48,8),0)
        g.cpu.x[0] = first
        try g.dispatch("_freeifaddrs")
        XCTAssertEqual(g.cpu.allocationSize(first),0)
        g.cpu.x[0] = first
        XCTAssertThrowsError(try g.dispatch("_freeifaddrs"))
    }

    func testRouteIsRestrictedToTheLaunchGrant() throws {
        let g = try guest()
        g.network = GuestHTTPAccess(allowedHosts:["Example.com"])
        let slot = try g.cpu.reserve(64)
        for name in ["example.com","www.example.com","EXAMPLE.COM"] {
            for (i,b) in name.utf8CString.enumerated() { try g.cpu.write(slot+i,Int(b),1) }
            try g.pathCall("_SCNetworkReachabilityCreateWithName",0,slot)
            let ref = g.cpu.x[0]
            try g.pathCall("_SCNetworkReachabilityGetFlags",ref,slot+56)
            XCTAssertEqual(try g.cpu.read(slot+56,4),name == "www.example.com" ? 0 : 2)
        }
        let path = try g.make("OS_nw_path")
        try g.pathCall("_nw_path_get_status",path,0)
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertEqual(g.network.requests,0)
    }

    func testZeroTimeoutUsesCapturedSessionDefault() throws {
        let g = try guest()
        let config = try configuration(g)
        g.cpu.fp[0] = Int(Double(3).bitPattern)
        try send(g,config,"setTimeoutIntervalForRequest:")
        let session = try send(g,sessionClass,"sessionWithConfiguration:",config)
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/"))
        g.cpu.fp[0] = 0
        let request = try send(g,requestClass,"requestWithURL:cachePolicy:timeoutInterval:",url,0)
        let task = try send(g,session,"dataTaskWithRequest:",request)
        let frozen = try send(g,task,"originalRequest")
        XCTAssertEqual(g.collection.requests[request]?.timeout,0)
        XCTAssertEqual(g.collection.requests[frozen]?.timeout,3)
        XCTAssertEqual(g.network.requests,0)
    }

    func testBackgroundTimerStaysOnItsOwnRunLoop() throws {
        let g = try guest()
        let (block,result) = try completion(g)
        try send(g,try g.make("NSRunLoop"),"mainRunLoop")
        g.inBackgroundBlock = true
        g.cpu.fp[0] = Int(Double(2).bitPattern)
        g.cpu.x[2] = 0
        g.cpu.x[3] = block
        XCTAssertTrue(try g.timerCall("scheduledTimerWithTimeInterval:repeats:block:",0,"NSTimer",0))
        let timer = g.cpu.x[0]
        XCTAssertEqual(g.timers[timer]?.loop,g.runLoopObjects[0])
        let deadline = try XCTUnwrap(g.timers[timer]?.deadline)
        g.inBackgroundBlock = false
        XCTAssertFalse(g.hasTimedWork)
        try g.runTimers(now:deadline)
        XCTAssertEqual(try g.cpu.read(result+24,8),0)
        g.inBackgroundBlock = true
        try g.runTimers(now:deadline)
        XCTAssertEqual(try g.cpu.read(result+24,8),1)
        XCTAssertEqual(try g.cpu.read(result,8),timer)
        XCTAssertNil(g.timers[timer])
    }

    func testURLPathsUseThePathOnlyAndPreserveQueryOnDeletion() throws {
        let g = try guest()
        let url = try send(g,urlClass,"URLWithString:",string(g,"https://example.com/a/b.dat?x=name.pdf#footer"))
        XCTAssertEqual(try g.text(send(g,url,"pathExtension")),"dat")
        XCTAssertEqual(try g.text(send(g,url,"lastPathComponent")),"b.dat")
        let stripped = try send(g,url,"URLByDeletingPathExtension")
        XCTAssertEqual(try g.text(send(g,stripped,"absoluteString")),"https://example.com/a/b?x=name.pdf#footer")
        let file = try send(g,urlClass,"fileURLWithPath:",string(g,"/App/Documents/image.png"))
        XCTAssertEqual(try g.text(send(g,file,"pathExtension")),"png")
        let path = try send(g,file,"fileSystemRepresentation")
        let expected = Array("/App/Documents/image.png".utf8) + [0]
        XCTAssertEqual(try expected.indices.map { try g.cpu.read(path+$0,1) },expected.map { Int($0) })
        XCTAssertEqual(try send(g,url,"fileSystemRepresentation"),0)
        let parent = try send(g,file,"URLByDeletingLastPathComponent")
        XCTAssertEqual(try g.text(send(g,parent,"path")),"/App/Documents")
        let root = try send(g,urlClass,"fileURLWithPath:",string(g,"/App"))
        XCTAssertThrowsError(try send(g,root,"URLByDeletingLastPathComponent"))
        XCTAssertEqual(g.network.requests,0)
    }

    func testOperationQueueUsesItsDispatchTargetAndKeepsIdentity() throws {
        let g = try guest()
        let queue = try g.make("NSOperationQueue")
        g.cpu.x[0] = 17
        g.cpu.x[1] = 0
        try g.dispatch("_dispatch_get_global_queue")
        let underlying = g.cpu.x[0]
        try send(g,queue,"setUnderlyingQueue:",underlying)
        XCTAssertEqual(try send(g,queue,"underlyingQueue"),underlying)
        g.queueSpecific[underlying] = [88:42]
        g.currentQueue = queue
        g.inBackgroundBlock = true
        XCTAssertEqual(try send(g,queue,"currentQueue"),queue)
        g.cpu.x[0] = 88
        try g.dispatch("_dispatch_get_specific")
        XCTAssertEqual(g.cpu.x[0],42)
        g.currentQueue = 0
        g.inBackgroundBlock = false
        let (block,result) = try completion(g)
        XCTAssertEqual(try send(g,queue,"operationCount"),0)
        try send(g,queue,"addOperationWithBlock:",block)
        XCTAssertEqual(try send(g,queue,"operationCount"),1)
        XCTAssertThrowsError(try send(g,queue,"setUnderlyingQueue:",0))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(result+24,8),1)
        XCTAssertEqual(try send(g,queue,"operationCount"),0)
        try send(g,queue,"setUnderlyingQueue:",0)
        XCTAssertEqual(try send(g,queue,"underlyingQueue"),0)
        XCTAssertThrowsError(try send(g,queue,"setUnderlyingQueue:",queue))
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
