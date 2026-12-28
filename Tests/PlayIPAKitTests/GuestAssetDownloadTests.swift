import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAssetDownloadTests: XCTestCase {
    private let assetClass = 8192, configClass = 8200, sessionClass = 8208
    private let create = "sessionWithConfiguration:assetDownloadDelegate:delegateQueue:"
    private let list = "getAllTasksWithCompletionHandler:"

    private func guest() throws -> UIKitGuest {
        var data = Data(count:32)
        // Completion saves the array (x1) through its captured pointer.
        // Invalidation saves session, error, then the first callback's result.
        for var op:UInt32 in [0xf9401008,0xf9000101,0xd65f03c0,
                             0xf9000402,0xf9000803,0xf9401008,0xf9000c08,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.argv = g.cpu.x[31]
        g.image.segments.append((4096,32,data.count-32))
        g.image.imports[assetClass] = "_OBJC_CLASS_$_AVAssetDownloadURLSession"
        g.image.imports[configClass] = "_OBJC_CLASS_$_NSURLSessionConfiguration"
        g.image.imports[sessionClass] = "_OBJC_CLASS_$_NSURLSession"
        return g
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,
                      _ a:Int = 0,_ b:Int = 0,_ c:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = a
        g.cpu.x[3] = b
        g.cpu.x[4] = c
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func background(_ g:UIKitGuest,_ name:String = "example.assets") throws -> Int {
        try send(g,configClass,"backgroundSessionConfigurationWithIdentifier:",g.modelText(name))
    }

    func testBackgroundIdentitySnapshotAndDelegateQueue() throws {
        let g = try guest(), config = try background(g), delegate = try g.make("NSObject")
        let queue = try g.make("NSOperationQueue")
        let session = try send(g,assetClass,create,config,delegate,queue)
        XCTAssertEqual(g.type(session),"AVAssetDownloadURLSession")
        XCTAssertEqual(try send(g,session,"isKindOfClass:",sessionClass),1)
        XCTAssertEqual(try send(g,assetClass,create,background(g)),session)
        XCTAssertEqual(try send(g,session,"delegate"),delegate)
        XCTAssertEqual(try send(g,session,"delegateQueue"),queue)
        try send(g,config,"setSessionSendsLaunchEvents:",0)
        let copy = try send(g,session,"configuration")
        XCTAssertNotEqual(copy,config)
        XCTAssertEqual(try g.text(send(g,copy,"identifier")),"example.assets")
        XCTAssertEqual(try send(g,copy,"sessionSendsLaunchEvents"),1)
        try send(g,copy,"setSessionSendsLaunchEvents:",0)
        XCTAssertEqual(try send(g,send(g,session,"configuration"),"sessionSendsLaunchEvents"),1)
        let title = try g.modelText("Offline assets")
        try send(g,session,"setSessionDescription:",title)
        g.stringValues[title] = "Changed"
        XCTAssertEqual(try g.text(send(g,session,"sessionDescription")),"Offline assets")
        let second = try send(g,assetClass,create,background(g,"example.second"))
        XCTAssertNotEqual(second,session)
        let serial = try send(g,second,"delegateQueue")
        XCTAssertEqual(g.type(serial),"NSOperationQueue")
        XCTAssertEqual(try send(g,serial,"maxConcurrentOperationCount"),1)
    }

    func testTaskListAndInvalidationAreDeliveredInOrder() throws {
        let g = try guest(), delegate = try g.make("AssetDelegate"), config = try background(g)
        g.classes[8320] = "AssetDelegate"
        g.classIDs["AssetDelegate"] = 8320
        g.addedMethods["AssetDelegate"] = ["URLSession:didBecomeInvalidWithError:":4108]
        try g.cpu.write(delegate+16,-1,8)
        let session = try send(g,assetClass,create,config,delegate)
        let queue = try send(g,session,"delegateQueue")
        let block = try g.cpu.reserve(64)
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+24,block+40,8)
        try g.cpu.write(block+32,delegate+32,8)
        try g.cpu.write(block+48,40,8)
        try send(g,session,list,block)
        try g.cpu.write(block+32,0,8)
        try send(g,session,"finishTasksAndInvalidate")
        try send(g,session,"invalidateAndCancel")
        XCTAssertEqual(g.operationCount(queue),2)
        XCTAssertEqual(try g.cpu.read(delegate+32,8),0)
        XCTAssertEqual(try g.cpu.read(delegate+8,8),0)
        XCTAssertThrowsError(try send(g,session,list,block))
        let replacement = try send(g,assetClass,create,config)
        XCTAssertNotEqual(replacement,session)
        try g.drainBlocks()
        let array = try g.cpu.read(delegate+32,8)
        XCTAssertEqual(g.type(array),"NSArray")
        XCTAssertEqual(try send(g,array,"count"),0)
        XCTAssertEqual(try g.cpu.read(delegate+24,8),array)
        XCTAssertEqual(try g.cpu.read(delegate+8,8),session)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),0)
        XCTAssertEqual(try send(g,session,"delegate"),0)
        XCTAssertEqual(try send(g,assetClass,create,config),replacement)
        XCTAssertEqual(g.operationCount(queue),0)
        XCTAssertEqual(g.network.requests,0)
    }

    func testRejectsWrongConfigurationAndUnavailableTransfers() throws {
        let g = try guest(), config = try background(g)
        XCTAssertThrowsError(try send(g,assetClass,create,send(g,configClass,"ephemeralSessionConfiguration")))
        XCTAssertThrowsError(try send(g,assetClass,create,config,0,g.make("NSObject")))
        XCTAssertThrowsError(try send(g,assetClass,"sessionWithConfiguration:",config))
        let session = try send(g,assetClass,create,config)
        XCTAssertThrowsError(try send(g,session,list))
        for selector in ["assetDownloadTaskWithConfiguration:","assetDownloadTaskWithURLAsset:assetTitle:assetArtworkData:options:",
                         "aggregateAssetDownloadTaskWithURLAsset:mediaSelections:assetTitle:assetArtworkData:options:",
                         "dataTaskWithURL:","downloadTaskWithRequest:"] {
            XCTAssertThrowsError(try send(g,session,selector))
        }
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertEqual(g.network.requests,0)
    }
}
