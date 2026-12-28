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
