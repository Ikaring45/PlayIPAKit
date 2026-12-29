import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVideoSearchTests:XCTestCase {
    private typealias Object = [String:Any]

    private func page(_ groups:[[Object]]) throws -> Data {
        let items = groups.map { ["itemSectionRenderer":["contents":$0]] }
        let primary:Object = ["sectionListRenderer":["contents":items]]
        let columns:Object = ["primaryContents":primary,"secondaryContents":video("Secondary00","別の一覧")]
        let root:Object = ["contents":["twoColumnSearchResultsRenderer":columns]]
        let encoded = try JSONSerialization.data(withJSONObject:root)
        var bytes = Data(#"<html><script>unrelated();</script><script nonce="test">  var ytInitialData = "#.utf8)
        bytes.append(encoded)
        bytes.append(Data(";\n</script></html>".utf8))
        return bytes
    }

    private func video(_ id:String,_ title:String) -> Object {
        ["videoRenderer":["videoId":id,"title":["runs":[["text":title]]]]]
    }

    func testQueryEncodesPlusAndSeparatorsAsPartOfSingleTerm() throws {
        let term = "新潟 鉄道 + &=#?%"
        let url = try GuestVideoSearch.url(for:"  "+term+" ")
        let parts = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false))
        XCTAssertEqual(parts.scheme,"https")
        XCTAssertEqual(parts.host,"www.youtube.com")
        XCTAssertEqual(parts.path,"/results")
        XCTAssertNil(parts.fragment)
        XCTAssertEqual(parts.queryItems,[URLQueryItem(name:"search_query",value:term)])
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        for invalid in ["  ","a\nb","a\u{0}b",String(repeating:"あ",count:171)] {
            XCTAssertThrowsError(try GuestVideoSearch.url(for:invalid))
        }
    }

    func testDirectVideosOnlyWithStructuredFieldsAndStableOrder() throws {
        let details:Object = [
            "videoId":"A-b_Cd01234",
            "title":["runs":[["text":"  1 } ; "],["text":"\"2\" 新潟\n鉄道"]]],
            "longBylineText":["runs":[["text":"投稿者"]]],
            "lengthText":["simpleText":"3:21"],
            "viewCountText":["runs":[["text":"42 回視聴"]]]
        ]
        let data = try page([
            [["adSlotRenderer":video("Promoted000","広告")],
             ["shelfRenderer":video("ShelfVideo0","別枠")],
             ["videoRenderer":details]],
            [video("A-b_Cd01234","重複"), video("01234567890","次の動画")]
        ])
        let rows = try GuestVideoSearch.results(data)
        XCTAssertEqual(rows,[
            GuestVideoResult(id:"A-b_Cd01234",title:"1 } ; \"2\" 新潟 鉄道",channel:"投稿者",duration:"3:21",views:"42 回視聴"),
            GuestVideoResult(id:"01234567890",title:"次の動画",channel:"",duration:"",views:"")
        ])
    }

    func testInvalidRowsAreExcludedBeforeDeduplicationAndLimit() throws {
        let invalid = [video("1234567890","短い"),video("123456789012","長い"),
                       video("1234567890/","記号"),video("12345678あ","非ASCII"),
                       video("01234567890","  "),video("01234567890",String(repeating:"x",count:1025)),
                       ["videoRenderer":["videoId":"12345678901","adInfo":true,"title":["simpleText":"広告"]]]]
        XCTAssertEqual(try GuestVideoSearch.results(page([invalid])),[])
        let valid = (0..<20).map { video(String(10000000000+$0),"動画 "+String($0)) }
        let rows = try GuestVideoSearch.results(page([invalid,valid]))
        XCTAssertEqual(rows.count,16)
        XCTAssertEqual(rows.first?.id,"10000000000")
        XCTAssertEqual(rows.last?.id,"10000000015")
    }

    func testMissingAndMalformedDataAreDistinctFromEmptyResults() throws {
        XCTAssertEqual(try GuestVideoSearch.results(page([])),[])
        for source in ["","<html></html>","<script>var ytInitialData = {};</script>",
                       "<script>var ytInitialData = {</script>","<script>var ytInitialData = JSON.parse('{}');</script>"] {
            XCTAssertThrowsError(try GuestVideoSearch.results(Data(source.utf8)))
        }
        let html = String(decoding:try page([[video("01234567890","動画")]]),as:UTF8.self)
        let extra = html.replacingOccurrences(of:";\n</script>",with:";other();</script>")
        XCTAssertThrowsError(try GuestVideoSearch.results(Data(extra.utf8)))
        var oversized = try page([])
        oversized.append(Data(count:2*1024*1024))
        XCTAssertThrowsError(try GuestVideoSearch.results(oversized))
    }
}
