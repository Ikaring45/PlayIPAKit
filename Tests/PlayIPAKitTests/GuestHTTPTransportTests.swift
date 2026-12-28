import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import PlayIPAKit

final class GuestHTTPTransportTests:XCTestCase {
    private let transport = GuestHTTPTransport(allowedHosts:["EXAMPLE.com"])
    private let url = URL(string:"https://example.com/path?q=value")!

    func testOnlyExplicitDNSNames() {
        XCTAssertTrue(GuestHTTPTransport.validHost("a-3.EXAMPLE.com"))
        for name in ["","*","*.example.com","a..org","a.org.","-abc.org","a-.org","example.com:443",
                     "localhost","node.localhost","printer.local","local.home.arpa","localhost.localdomain",
                     "example.test","example.invalid","hello.internal","10.0.0.1","127.1","0x7f000001",
                     "2130706433","0x7f.0x0.0x0.0x1","[::1]","::1",String(repeating:"a",count:64)+".com"] {
            XCTAssertFalse(GuestHTTPTransport.validHost(name),name)
        }
    }

    func testRequestRequiresExactHostAndPlainAuthority() throws {
        let disabled = GuestHTTPTransport(allowedHosts:[])
        XCTAssertThrowsError(try disabled.request(url:url,method:"GET",headers:[:]))
        for value in ["http://www.example.com/","https://example.com.other.org/",
                      "https://example.com:443/","https://user@example.com/",
                      "http://user:pass@example.com/","ftp://example.com/a","file:///tmp/file",
                      "https://example.com./","http://127.0.0.1/","http://[::1]/"] {
            let other = try XCTUnwrap(URL(string:value))
            XCTAssertThrowsError(try transport.request(url:other,method:"GET",headers:[:]),value)
        }
        for method in ["POST","CONNECT","PATCH","DELETE","get","GET\r\n"] {
            XCTAssertThrowsError(try transport.request(url:url,method:method,headers:[:]))
        }
        let noTime = GuestHTTPTransport(allowedHosts:["example.com"],timeout:0)
        XCTAssertThrowsError(try noTime.request(url:url,method:"GET",headers:[:])) { error in
            XCTAssertEqual((error as? URLError)?.code,.timedOut)
        }
    }

    func testRequestsDoNotUseCookiesOrCache() throws {
        for scheme in ["http","https"] {
            let target = try XCTUnwrap(URL(string:scheme+"://EXAMPLE.com/path?q=value"))
            for method in ["GET","HEAD"] {
                let request = try transport.request(url:target,method:method,headers:["Accept":"application/json"])
                XCTAssertEqual(request.httpMethod,method)
                XCTAssertEqual(request.value(forHTTPHeaderField:"accept"),"application/json")
                XCTAssertEqual(request.url?.query,"q=value")
                XCTAssertNil(request.httpBody)
                XCTAssertFalse(request.httpShouldHandleCookies)
                XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
                XCTAssertEqual(request.timeoutInterval,8)
            }
        }
    }

    func testRejectsDisallowedHeadersAndControlBytes() {
        for header in ["Authorization","Cookie","Proxy-Authorization","Host","Content-Length",
                       "Transfer-Encoding","Connection","X-API-Key","Referer"] {
            XCTAssertThrowsError(try transport.request(url:url,method:"GET",headers:[header:"test"]))
        }
        for headers in [["accept":"a","Accept":"b"],["Accept":"a\r\nb"],["Range":"a\0b"],
                        ["User-Agent":String(repeating:"a",count:4097)]] {
            XCTAssertThrowsError(try transport.request(url:url,method:"GET",headers:headers))
        }
    }

    func testPOSTRequiresIndependentPermissionAndExactHost() throws {
        let bytes = Data([0,1,127,255])
        XCTAssertThrowsError(try transport.request(url:url,method:"POST",headers:[:],body:bytes)) { error in
            XCTAssertEqual((error as? URLError)?.code,.resourceUnavailable)
        }
        let permitted = GuestHTTPTransport(allowedHosts:["example.com"],allowPOST:true)
        let other = try XCTUnwrap(URL(string:"https://www.example.com/"))
        XCTAssertThrowsError(try permitted.request(url:other,method:"POST",headers:[:],body:bytes))
        for method in ["GET","HEAD","PUT","DELETE","post","POST\n"] {
            XCTAssertThrowsError(try permitted.request(url:url,method:method,headers:[:],body:bytes))
        }
        for scheme in ["http","https"] {
            let target = try XCTUnwrap(URL(string:scheme+"://example.com/echo?format=json"))
            let request = try permitted.request(url:target,method:"POST",headers:[:],body:bytes)
            XCTAssertEqual(request.httpMethod,"POST")
            XCTAssertEqual(request.httpBody,bytes)
            XCTAssertNil(request.httpBodyStream)
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertNil(request.value(forHTTPHeaderField:"Authorization"))
        }
    }

    func testPOSTBodyLimitAndNoBodyOnReadMethods() throws {
        let permitted = GuestHTTPTransport(allowedHosts:["example.com"],allowPOST:true)
        let bytes = Data(repeating:0xAB,count:512*1024)
        XCTAssertEqual(try permitted.request(url:url,method:"POST",headers:[:],body:bytes).httpBody,bytes)
        XCTAssertThrowsError(try permitted.request(url:url,method:"POST",headers:[:],body:bytes+Data([1]))) { error in
            XCTAssertEqual((error as? URLError)?.code,.dataLengthExceedsMaximum)
        }
        XCTAssertNoThrow(try permitted.request(url:url,method:"POST",headers:[:]))
        for method in ["GET","HEAD"] {
            XCTAssertThrowsError(try permitted.request(url:url,method:method,headers:[:],body:Data()))
        }
    }

    func testPOSTHeaderAllowlistAndCredentialRejection() throws {
        let permitted = GuestHTTPTransport(allowedHosts:["example.com"],allowPOST:true)
        let headers = [
            "Content-Type":"application/octet-stream", "Content-Encoding":"identity",
            "X-Goog-API-Format-Version":"2", "X-YouTube-Client-Name":"TEST",
            "X-YouTube-Client-Version":"1.0"
        ]
        let request = try permitted.request(url:url,method:"POST",headers:headers)
        for (name,value) in headers {
            XCTAssertEqual(request.value(forHTTPHeaderField:name),value)
            XCTAssertThrowsError(try permitted.request(url:url,method:"GET",headers:[name:value]))
        }
        for name in ["Authorization","Proxy-Authorization","Cookie","X-Goog-API-Key","X-Api-Key",
                     "X-Goog-Visitor-Id","X-Device-ID","X-YouTube-Device","Content-Length",
                     "Transfer-Encoding","Host","Content-Type\r\n"] {
            XCTAssertThrowsError(try permitted.request(url:url,method:"POST",headers:[name:"test"]))
        }
        for malformed in [["Content-Type":"x\r\ny"],["Content-Encoding":"a\0b"],
                          ["Content-Type":"a","content-type":"b"],["X-Goog-API-Format-Version":"1\n"]] {
            XCTAssertThrowsError(try permitted.request(url:url,method:"POST",headers:malformed))
        }
        for name in ["key","apiKey","X-Goog-Api-Key","access_token","device-id","visitorId","%61uth"] {
            let target = try XCTUnwrap(URL(string:"https://example.com/?v=1&"+name+"=test"))
            XCTAssertThrowsError(try permitted.request(url:target,method:"POST",headers:[:]))
        }
    }

    func testStreamingCapCoversMultipleChunksWithoutContentLength() throws {
        var buffer = GuestHTTPTransport.Buffer(limit:5)
        try buffer.append(Data([1,2]))
        try buffer.append(Data([3,4,5]))
        XCTAssertThrowsError(try buffer.append(Data([6]))) { error in
            XCTAssertEqual((error as? URLError)?.code,.dataLengthExceedsMaximum)
        }
        XCTAssertEqual(buffer.data,Data([1,2,3,4,5]))
    }

    func testHTTPErrorStatusAndHeadersAreDeliveredWithoutCookies() throws {
        let http = try XCTUnwrap(HTTPURLResponse(url:url,statusCode:404,httpVersion:"HTTP/1.1",headerFields:[
            "Content-Type":"text/plain; charset=utf-8","X-Example":"abc","Set-Cookie":"ignored",
            "WWW-Authenticate":"ignored","Proxy-Authenticate":"ignored"
        ]))
        var buffer = GuestHTTPTransport.Buffer(limit:4)
        try buffer.append(Data("Oops".utf8))
        let response = try buffer.response(http)
        XCTAssertEqual(response.statusCode,404)
        XCTAssertEqual(response.data,Data("Oops".utf8))
        XCTAssertEqual(response.mimeType,"text/plain")
        XCTAssertEqual(response.headers.first(where:{ $0.key.lowercased() == "x-example" })?.value,"abc")
        XCTAssertFalse(response.headers.values.contains("ignored"))
    }
}
