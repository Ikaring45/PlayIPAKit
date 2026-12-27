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
