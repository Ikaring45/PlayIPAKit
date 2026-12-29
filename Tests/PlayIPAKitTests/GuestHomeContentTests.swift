import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestHomeContentTests:XCTestCase {
    private func varint(_ number:Int) -> Data {
        var n = number, out = Data()
        while n >= 128 {
            out.append(UInt8(n & 127) | 128)
            n >>= 7
        }
        out.append(UInt8(n))
        return out
    }

    private func wrap(_ path:[Int],_ payload:Data) -> Data {
        path.reversed().reduce(payload) { body,field in
            varint((field << 3) | 2) + varint(body.count) + body
        }
    }

    private func sample(tab:String = "FEwhat_to_watch", heading:Data = Data("案内".utf8),
                        more:Data = Data()) -> Data {
        let route = [1,50195462,1,153515154,172660663,1,168777401,5]
        let search = wrap(route + [413471385,1,451459602,2],Data("探す".utf8))
        let body = wrap([4,1],heading) + wrap([5,1],Data("希望するキーワードを入力".utf8))
        let notice = wrap(route + [364429200,2],body)
        let sections = wrap([4,49399797],search + notice + more)
        return wrap([9,58173949,1,58174010],sections + wrap([11],Data(tab.utf8)))
    }

    func testHomeRendererPathsAndUnknownFields() {
        var data = Data([8,128,1,17,0,0,0,0,0,0,0,0,29,1,2,3,4])
        data.append(sample())
        data.append(wrap([777],Data(repeating:255,count:256)))
        XCTAssertEqual(GuestHomeContent.parse(data),GuestHomeContent(searchPrompt:"探す",
                       heading:"案内",message:"希望するキーワードを入力"))
        XCTAssertNil(GuestHomeContent.parse(wrap([777],sample())))
        XCTAssertNil(GuestHomeContent.parse(sample(tab:"other")))
        XCTAssertNil(GuestHomeContent.parse(sample(more:wrap([1],Data([8,1])))))
        XCTAssertNil(GuestHomeContent.parse(sample() + sample()))
    }

    func testOnlyApprovedSuccessfulHomeResponsesReachTheFrame() throws {
        let address = try XCTUnwrap(URL(string:"https://youtubei.googleapis.com/youtubei/v1/browse"))
        let result = GuestHTTPTransport.Response(data:sample(),statusCode:200,headers:[:],mimeType:nil,
                                                 textEncodingName:nil,expectedContentLength:-1)
        var offline = GuestHTTPAccess(allowedHosts:[])
        offline.observeHome(result,url:address,method:"POST")
        XCTAssertNil(offline.videoHome)
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.network = GuestHTTPAccess(allowedHosts:["youtubei.googleapis.com"],allowPOST:true)
        g.network.observeHome(result,url:address,method:"GET")
        g.network.observeHome(result,url:address.appendingPathComponent("other"),method:"POST")
        XCTAssertNil(g.network.videoHome)
        g.network.observeHome(result,url:address,method:"POST")
        let view = try g.make("UIView")
        let frame = try g.frameForView(view)
        XCTAssertEqual(frame.videoHome?.heading,"案内")
        XCTAssertEqual(frame.videoHome?.searchPrompt,"探す")
        XCTAssertEqual(frame.frozen(after:"test").videoHome,frame.videoHome)
    }

    func testRejectsMalformedWireAndExcessiveInput() {
        let data = sample()
        for cut in 0..<data.count {
            XCTAssertNil(GuestHomeContent.parse(data.prefix(cut)))
        }
        let overflow:[UInt8] = [10] + Array(repeating:255,count:9)
        let trailers:[[UInt8]] = [[0],[10,3,1],[11],[8,128,0],overflow + [2],overflow + [1]]
        for trailer in trailers {
            XCTAssertNil(GuestHomeContent.parse(data + Data(trailer)))
        }
        XCTAssertNil(GuestHomeContent.parse(data + wrap([777],Data(count:2 * 1024 * 1024))))
        var fields = data
        for _ in 0..<512 { fields.append(contentsOf:[8,0]) }
        XCTAssertNil(GuestHomeContent.parse(fields))
    }

    func testRejectsUnusableDisplayText() {
        for invalid in [Data(),Data("   ".utf8),Data([255]),Data([65,0,66]),Data(repeating:65,count:2049)] {
            XCTAssertNil(GuestHomeContent.parse(sample(heading:invalid)))
        }
    }
}
