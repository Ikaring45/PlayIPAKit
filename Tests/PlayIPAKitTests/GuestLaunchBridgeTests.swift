import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLaunchBridgeTests:XCTestCase {
    private func send(_ g:UIKitGuest,_ object:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = object
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testSceneRoleAndBundleKeyHaveOneSharedGlobalSlotPerImport() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let role = try g.make("NSString")
        g.stringValues[role] = "UIWindowSceneSessionRoleApplication"
        g.sceneRole = role
        let roleName = "_UIWindowSceneSessionRoleApplication", key = "_kCFBundleVersionKey"
        g.image.imports[4096] = roleName
        g.image.imports[4104] = roleName
        g.image.imports[4112] = key
        try g.bindLaunchConstants(role:role,bundleKeys:[key:"CFBundleVersion"])
        let slot = try g.cpu.read(4096,8)
        XCTAssertNotEqual(slot,role)
        XCTAssertEqual(try g.cpu.read(4104,8),slot)
        let value = try g.cpu.read(slot,8)
        let actual = try send(g,g.make("UISceneSession"),"role")
        XCTAssertEqual(value,actual)
        XCTAssertEqual(try send(g,actual,"isEqualToString:",value),1)
        let keySlot = try g.cpu.read(4112,8)
        XCTAssertNotEqual(keySlot,slot)
        XCTAssertEqual(try g.text(g.cpu.read(keySlot,8)),"CFBundleVersion")
    }

    func testImportedGeometryUsesComponentStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports = [4096:"_CGRectZero",4104:"_CGRectZero",4112:"_CGAffineTransformIdentity",4120:"_CGPointZero"]
        try g.bindLaunchConstants(role:0,bundleKeys:[:])
        let rect = try g.cpu.read(4096,8), affine = try g.cpu.read(4112,8)
        XCTAssertEqual(try g.cpu.read(4104,8),rect)
        XCTAssertEqual(try (0..<4).map { try g.cpu.read(rect+8*$0,8) },[0,0,0,0])
        let one = Int(1.0.bitPattern)
        XCTAssertEqual(try (0..<6).map { try g.cpu.read(affine+8*$0,8) },[one,0,0,one,0,0])
        XCTAssertEqual(try g.cpu.read(g.cpu.read(4120,8)+8,8),0)
    }

    func testWindowFitsRootInLocalCoordinatesWhenViewOrControllerArrivesFirst() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let window = try g.make("UIWindow"), scene = try g.make("UIWindowScene")
        _ = try send(g,window,"initWithWindowScene:",scene)
        let controller = try g.make("UIViewController"), view = try g.make("UIView")
        g.viewFrames[view] = [0,0,0,0]
        _ = try send(g,controller,"setView:",view)
        _ = try send(g,window,"setRootViewController:",controller)
        XCTAssertEqual(g.viewFrames[view],[0,0,390,844])
        let other = try g.make("UIViewController")
        _ = try send(g,window,"setRootViewController:",other)
        XCTAssertNil(g.attributes[other]?["view"])
        for (i,n) in [10.0,30,200,400].enumerated() { g.cpu.fp[i] = Int(n.bitPattern) }
        _ = try send(g,window,"setFrame:")
        let later = try g.make("UIView")
        _ = try send(g,other,"setView:",later)
        XCTAssertEqual(g.viewFrames[later],[0,0,200,400])
        _ = try send(g,controller,"setView:",view)
        XCTAssertEqual(g.viewFrames[view],[0,0,390,844])
        _ = try send(g,window,"setRootViewController:",0)
        XCTAssertNil(g.attributes[other]?["rootWindow"])
    }

    func testDarkWindowStylePropagatesToSubviewsAndResets() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let window = try g.make("UIWindow"), view = try g.make("UIView")
        _ = try send(g,window,"addSubview:",view)
        func style(_ target:Int) throws -> Int {
            let traits = try send(g,target,"traitCollection")
            return try send(g,traits,"userInterfaceStyle")
        }
        XCTAssertEqual(try send(g,window,"overrideUserInterfaceStyle"),0)
        _ = try send(g,window,"setOverrideUserInterfaceStyle:",2)
        XCTAssertEqual(try style(view),2)
        _ = try send(g,view,"setOverrideUserInterfaceStyle:",1)
        XCTAssertEqual(try style(view),1)
        XCTAssertEqual(try style(window),2)
        _ = try send(g,view,"setOverrideUserInterfaceStyle:",0)
        XCTAssertEqual(try style(view),2)
        _ = try send(g,window,"setOverrideUserInterfaceStyle:",0)
        XCTAssertEqual(try style(view),1)
        XCTAssertThrowsError(try send(g,window,"setOverrideUserInterfaceStyle:",7))
    }

    func testRepeatedQueryInspectionDoesNotSpendGuestObjectBudget() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let source = try g.make("NSString"), revised = try g.make("NSString")
        g.stringValues[source] = "https://example.org/?a=1&a=2&b"
        g.stringValues[revised] = "a=3"
        let url = try send(g,g.make("NSURLComponents"),"initWithString:",source)
        let first = try send(g,url,"queryItems")
        let items = try XCTUnwrap(g.collection.arrays[first])
        XCTAssertEqual(items.count,3)
        func read() throws {
            XCTAssertEqual(try send(g,url,"queryItems"),first)
            for item in items {
                _ = try send(g,item,"name")
                _ = try send(g,item,"value")
            }
        }
        try read()
        let start = g.objects.count
        for _ in 0..<2000 { try read() }
        XCTAssertEqual(g.objects.count,start)
        _ = try send(g,url,"setQuery:",revised)
        let second = try send(g,url,"queryItems")
        XCTAssertNotEqual(first,second)
        XCTAssertEqual(try g.text(send(g,items[0],"value")),"1")
        XCTAssertEqual(try g.text(send(g,items[1],"value")),"2")
        XCTAssertEqual(try send(g,items[2],"value"),0)
        let item = try XCTUnwrap(g.collection.arrays[second]?.first)
        XCTAssertEqual(try g.text(send(g,item,"value")),"3")
        _ = try send(g,url,"setQueryItems:",first)
        XCTAssertEqual(try g.text(send(g,url,"query")),"a=1&a=2&b")
        _ = try send(g,url,"setPercentEncodedQuery:",0)
        XCTAssertEqual(try send(g,url,"queryItems"),0)
    }

    func testSimultaneousSessionTasksRemainDistinctInDelegateMap() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let session = try g.make("NSURLSession"), other = try g.make("NSURLSession")
        let url = try g.make("NSURL")
        g.collection.urls[url] = URL(string:"https://example.org/")
        let tasks = try [session,session,other].map { try send(g,$0,"dataTaskWithURL:",url) }
        XCTAssertEqual(try tasks.map { try send(g,$0,"taskIdentifier") },[1,2,1])
        let map = try g.make("NSMutableDictionary")
        let routes = try (0..<3).map { _ in try g.make("NSObject") }
        for i in tasks.indices {
            g.cpu.x[3] = tasks[i]
            _ = try send(g,map,"setObject:forKey:",routes[i])
        }
        XCTAssertEqual(try send(g,map,"count"),3)
        for i in [1,0,2] {
            XCTAssertEqual(try send(g,map,"objectForKey:",tasks[i]),routes[i])
            _ = try send(g,map,"removeObjectForKey:",tasks[i])
            XCTAssertEqual(try send(g,map,"objectForKey:",tasks[i]),0)
        }
        let a = try g.make("NSString"), b = try g.make("NSMutableString")
        g.stringValues[a] = "NSURLSessionDataTask"
        g.stringValues[b] = g.stringValues[a]
        g.cpu.x[3] = a
        _ = try send(g,map,"setObject:forKey:",routes[0])
        XCTAssertEqual(try send(g,map,"objectForKey:",b),routes[0])
        XCTAssertEqual(try send(g,map,"objectForKey:",tasks[0]),0)
    }

    func testWindowReportsGuestCanvasAndKeyStatus() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let w = try g.make("UIWindow"), scene = try g.make("UIWindowScene")
        let manager = try send(g,scene,"statusBarManager")
        XCTAssertEqual(try send(g,scene,"statusBarManager"),manager)
        XCTAssertEqual(try send(g,manager,"windowScene"),scene)
        XCTAssertEqual(try send(g,manager,"isStatusBarHidden"),1)
        g.cpu.fp[3] = Int(Double(5).bitPattern)
        _ = try send(g,manager,"statusBarFrame")
        XCTAssertEqual(Array(g.cpu.fp.prefix(4)),[0,0,0,0])
        _ = try send(g,w,"initWithWindowScene:",scene)
        XCTAssertEqual(try send(g,w,"isKeyWindow"),0)
        _ = try send(g,w,"makeKeyAndVisible")
        XCTAssertEqual(try send(g,w,"isKeyWindow"),1)
        XCTAssertEqual(try send(g,w,"screen"),try send(g,scene,"screen"))
        for i in 0..<4 { g.cpu.fp[i] = Int(Double(120).bitPattern) }
        _ = try send(g,w,"safeAreaInsets")
        XCTAssertEqual(Array(g.cpu.fp.prefix(4)),[0,0,0,0])
        g.cpu.fp[0] = Int(Double(5).bitPattern)
        _ = try send(g,w,"setWindowLevel:")
        g.cpu.fp[0] = 0
        _ = try send(g,w,"windowLevel")
        XCTAssertEqual(g.cpu.fp[0],Int(Double(5).bitPattern))
    }

    func testGuestRandomBytesRespectsBoundsAndStatus() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let ptr = try g.cpu.reserve(32)
        try g.cpu.write(ptr,123,1)
        try g.cpu.write(ptr+14,231,1)
        let budget = g.cpu.remainingTransfer
        g.cpu.x[0] = 0
        g.cpu.x[1] = 13
        g.cpu.x[2] = ptr+1
        try g.dispatch("_SecRandomCopyBytes")
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.cpu.remainingTransfer,budget-13)
        XCTAssertEqual(try g.cpu.read(ptr,1),123)
        XCTAssertEqual(try g.cpu.read(ptr+14,1),231)
        g.cpu.x[0] = 42
        try g.dispatch("_SecRandomCopyBytes")
        XCTAssertNotEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.cpu.remainingTransfer,budget-13)
    }

    func testCompareDataUsesCurrentMutableBytesInEitherPosition() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let x = try g.make("NSData"), y = try g.make("NSMutableData")
        g.collection.data[x] = Data([0,2,0])
        g.collection.data[y] = Data([0,2,0])
        XCTAssertEqual(try send(g,x,"isEqualToData:",y),1)
        let bytes = try send(g,y,"mutableBytes")
        try g.cpu.write(bytes+1,1,1)
        XCTAssertEqual(try send(g,x,"isEqualToData:",y),0)
        XCTAssertEqual(try send(g,y,"isEqual:",x),0)
        try g.cpu.write(bytes+1,2,1)
        XCTAssertEqual(try send(g,y,"isEqualToData:",x),1)
        XCTAssertEqual(try send(g,x,"isEqualToData:",0),0)
        XCTAssertEqual(try send(g,x,"isEqual:",g.make("NSObject")),0)
    }

    func testAppendingOneFormattedCharacterDoesNotAllocateAGuestStringPerCall() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let receiver = try g.make("NSMutableString"), format = try g.make("NSString")
        g.stringValues[receiver] = "prefix"
        g.stringValues[format] = "%C"
        try g.cpu.write(g.cpu.x[31],65,8)
        let count = g.objects.count, heap = g.cpu.heap.count
        // More append calls than this image has object slots.
        for _ in 0..<10000 {
            XCTAssertTrue(try g.foundation("appendFormat:",receiver,"NSMutableString",format))
        }
        XCTAssertEqual(try g.text(receiver),"prefix"+String(repeating:"A",count:10000))
        XCTAssertEqual(g.objects.count,count)
        XCTAssertEqual(g.cpu.heap.count,heap)
        let full = String(repeating:"b",count:65536)
        g.stringValues[receiver] = full
        XCTAssertThrowsError(try g.foundation("appendFormat:",receiver,"NSMutableString",format))
        XCTAssertEqual(try g.text(receiver),full)
    }

    func testPointerEnumerationPreservesHolesAndSignalsMutation() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let kind = "NSPointerArray"
        XCTAssertTrue(try g.foundation("weakObjectsPointerArray",0,kind,0))
        let list = g.cpu.x[0], a = try g.make("NSObject"), b = try g.make("NSObject")
        for item in [a,0,b] { _ = try send(g,list,"addPointer:",item) }
        let state = try g.cpu.reserve(64), buffer = try g.cpu.reserve(16)
        func next() throws -> Int {
            g.cpu.x[3] = buffer
            g.cpu.x[4] = 2
            return try send(g,list,"countByEnumeratingWithState:objects:count:",state)
        }
        XCTAssertEqual(try next(),2)
        XCTAssertEqual(try g.cpu.read(buffer,8),a)
        XCTAssertEqual(try g.cpu.read(buffer+8,8),0)
        let word = try g.cpu.read(state+16,8)
        let before = try g.cpu.read(word,8)
        XCTAssertEqual(try next(),1)
        XCTAssertEqual(try g.cpu.read(buffer,8),b)
        XCTAssertEqual(try next(),0)
        _ = try send(g,list,"compact")
        XCTAssertNotEqual(try g.cpu.read(word,8),before)
        XCTAssertThrowsError(try next())
    }
}
