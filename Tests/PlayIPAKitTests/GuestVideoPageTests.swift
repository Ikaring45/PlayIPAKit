import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVideoPageTests:XCTestCase {
    private let row = GuestVideoResult(id:"A2345678Z-_",title:"<script>bad()</script> & 海",channel:"A < B",
                                       duration:"1:02",views:"42回")

    func testDocumentEscapesTextAndEmbedsOnlyLocalImages() throws {
        var page = GuestVideoPage(query:"a<b",videos:[row])
        let plain = page.document()
        XCTAssertFalse(plain.contains("<script>"))
        XCTAssertTrue(plain.contains("a&lt;b"))
        XCTAssertTrue(plain.contains("A &lt; B"))
        XCTAssertTrue(plain.contains("サムネイルなし"))
        XCTAssertTrue(plain.contains("class=\"plain\""))
        XCTAssertFalse(plain.contains("class=\"art\""))
        XCTAssertTrue(plain.contains("1:02"))
        XCTAssertTrue(plain.contains("42回"))
        XCTAssertFalse(plain.contains("https://"))
        page.pictures[row.id] = Data("<svg/>".utf8)
        XCTAssertFalse(page.document().contains("<img "))
        page.pictures[row.id] = Data([255,216,255,217])
        XCTAssertTrue(page.document().contains("data:image/jpeg;base64,"))
        XCTAssertTrue(page.document().contains("default-src 'none'"))
    }

    func testSearchRequiresUserGrantAndImageHostIsFixed() throws {
        var network = GuestHTTPAccess(allowedHosts:["youtubei.googleapis.com"],allowPOST:true)
        XCTAssertThrowsError(try network.videoPage(query:"test"))
        XCTAssertEqual(network.requests,0)
        XCTAssertEqual(row.thumbnail?.absoluteString,"https://i.ytimg.com/vi/A2345678Z-_/mqdefault.jpg")
        let bad = GuestVideoResult(id:"bad/param?#",title:"T",channel:"",duration:"",views:"")
        XCTAssertNil(bad.thumbnail)
        XCTAssertTrue(GuestVideoPage(query:"term",videos:[]).document().contains("表示できる動画がありません"))
    }

    func testSearchOnlyAfterGuestHome() async throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let session = GuestSession(g)
        do {
            _ = try await session.searchVideos("test")
            XCTFail("A guest home response is required")
        } catch let error as Stop { XCTAssertEqual(error.errorDescription,"ホーム応答がありません") }
    }
}
