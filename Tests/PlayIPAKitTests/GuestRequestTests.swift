import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestRequestTests: XCTestCase {
    private func string(_ g:UIKitGuest,_ text:String) throws -> Int {
        let id = try g.make("NSString")
        g.stringValues[id] = text
        return id
    }

    @discardableResult private func send(_ g:UIKitGuest,_ ref:Int,_ name:String,_ first:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = ref
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$" + name)
        return g.cpu.x[0]
    }

    private func fixture() throws -> (UIKitGuest,Int,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let text = try string(g,"https://example.invalid/test")
        let url = try send(g,g.make("NSURL"),"URLWithString:",text)
        let request = try send(g,g.make("NSMutableURLRequest"),"requestWithURL:",url)
        return (g,request,url)
    }

    func testGuestRequestConstructorsAndOptions() throws {
        let (g,request,url) = try fixture()
        XCTAssertEqual(try send(g,request,"URL"),url)
        XCTAssertEqual(try g.text(send(g,request,"HTTPMethod")),"GET")
        try send(g,request,"timeoutInterval")
        XCTAssertEqual(g.cpu.fp[0],Int(Double(60).bitPattern))
        g.cpu.fp[0] = Int(Double(5.25).bitPattern)
        let second = try g.make("NSMutableURLRequest")
        XCTAssertEqual(try send(g,second,"initWithURL:cachePolicy:timeoutInterval:",url,2),second)
        XCTAssertEqual(try send(g,second,"cachePolicy"),2)
        try send(g,request,"timeoutInterval")
        try send(g,second,"timeoutInterval")
        XCTAssertEqual(g.cpu.fp[0],Int(Double(5.25).bitPattern))
        try send(g,second,"setAssumesHTTP3Capable:",1)
        XCTAssertEqual(try send(g,second,"assumesHTTP3Capable"),1)
        XCTAssertEqual(try send(g,request,"assumesHTTP3Capable"),0)
        try send(g,second,"setAllowsCellularAccess:",0)
        XCTAssertEqual(try send(g,second,"allowsCellularAccess"),0)
        XCTAssertEqual(try send(g,request,"allowsCellularAccess"),1)
        try send(g,second,"setURL:",0)
        XCTAssertEqual(try send(g,second,"URL"),0)
        XCTAssertThrowsError(try send(g,second,"setURL:",request))
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,second,"setTimeoutInterval:"))
    }

    func testGuestRequestHeadersAndCopies() throws {
        let (g,request,_) = try fixture()
        let name = try string(g,"X-Example"), lower = try string(g,"x-example")
        try send(g,request,"setValue:forHTTPHeaderField:",string(g,"one"),name)
        let copy = try send(g,request,"copy")
        XCTAssertEqual(g.type(copy),"NSURLRequest")
        try send(g,request,"addValue:forHTTPHeaderField:",string(g,"two"),lower)
        XCTAssertEqual(try g.text(send(g,copy,"valueForHTTPHeaderField:",lower)),"one")
        XCTAssertEqual(try g.text(send(g,request,"valueForHTTPHeaderField:",name)),"one,two")
        let fields = try send(g,request,"allHTTPHeaderFields")
        XCTAssertEqual(try g.text(send(g,fields,"objectForKey:",name)),"one,two")
        let mutable = try send(g,copy,"mutableCopy")
        try send(g,mutable,"setAllHTTPHeaderFields:",fields)
        try send(g,request,"setValue:forHTTPHeaderField:",0,name)
        XCTAssertEqual(try send(g,request,"valueForHTTPHeaderField:",lower),0)
        XCTAssertEqual(try g.text(send(g,mutable,"valueForHTTPHeaderField:",name)),"one,two")
        XCTAssertThrowsError(try send(g,mutable,"setValue:forHTTPHeaderField:",string(g,"bad\nvalue"),name))
        XCTAssertThrowsError(try send(g,mutable,"setValue:forHTTPHeaderField:",string(g,String(repeating:"a",count:8193)),name))
        XCTAssertEqual(try g.text(send(g,mutable,"valueForHTTPHeaderField:",name)),"one,two")
    }

    func testRequestCategoryOnMutableSubclass() throws {
        let base = 4096
        var image = Data(count:32+128)
        func put(_ offset:Int,_ value:Int,_ size:Int = 4) {
            for i in 0..<size { image[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(0,24)
        put(4,1)
        put(8,base+48,8)
        put(24,base+80,8)
        for (i,c) in "sampleValue".utf8.enumerated() { put(48+i,Int(c),1) }
        put(80,0x52800540)
        put(84,0xd65f03c0)
        let g = try UIKitGuest(MachImage(image))
        g.image.segments.append((base,32,128))
        g.categories["NSURLRequest"] = [base]
        let object = try g.make("NSMutableURLRequest")
        try send(g,object,"sampleValue")
        XCTAssertEqual(g.cpu.continuation,base+80)
        g.cpu.continuation = nil
        try g.cpu.execute(base+80,call:g.dispatch)
        XCTAssertEqual(g.cpu.x[0],42)
        g.classes[8192] = "Child"
        g.image.relocated[8192] = 8224
        g.image.relocated[8224+32] = 8304
        g.image.relocated[8304+32] = 0
        g.image.relocated[8192+8] = 9000
        g.image.imports[9000] = "_OBJC_CLASS_$_NSURLRequest"
        g.categories["+NSURLRequest"] = [base]
        XCTAssertEqual(try g.inheritedMethod(8192,"sampleValue",isClass:true),base+80)
    }

    func testGuestRequestProtocolProperties() throws {
        let (g,request,_) = try fixture()
        let proto = try g.make("NSURLProtocol")
        let key = try string(g,"flag"), value = try string(g,"x")
        g.cpu.x[4] = request
        try send(g,proto,"setProperty:forKey:inRequest:",value,key)
        let copy = try send(g,request,"copy")
        try send(g,proto,"removePropertyForKey:inRequest:",key,request)
        XCTAssertEqual(try send(g,proto,"propertyForKey:inRequest:",key,request),0)
        XCTAssertEqual(try send(g,proto,"propertyForKey:inRequest:",key,copy),value)
        XCTAssertEqual(try send(g,request,"allHTTPHeaderFields"),0)
        XCTAssertThrowsError(try send(g,proto,"removePropertyForKey:inRequest:",key,copy))
    }

    func testGuestRequestBodySnapshot() throws {
        let (g,request,_) = try fixture()
        let payload = try g.make("NSMutableData")
        g.collection.data[payload] = Data([1,2,3])
        try send(g,request,"setHTTPMethod:",string(g,"post"))
        XCTAssertEqual(try g.text(send(g,request,"HTTPMethod")),"POST")
        try send(g,request,"setHTTPBody:",payload)
        let snapshot = try send(g,request,"HTTPBody")
        XCTAssertNotEqual(snapshot,payload)
        try send(g,payload,"setLength:",0)
        XCTAssertEqual(g.collection.data[snapshot],Data([1,2,3]))
        try send(g,request,"setHTTPBody:",0)
        XCTAssertEqual(try send(g,request,"HTTPBody"),0)
    }
}
