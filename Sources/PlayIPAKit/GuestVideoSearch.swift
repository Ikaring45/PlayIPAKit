import Foundation

// Parse public search results only. Home responses, related videos, ads and
// recommendations elsewhere in the document are not search results.
enum GuestVideoSearch {
    private typealias Object = [String:Any]

    static func url(for query:String) throws -> URL {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let unreserved = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard !term.isEmpty, term.utf8.count <= 512,
              term.rangeOfCharacter(from:.controlCharacters) == nil,
              let encoded = term.addingPercentEncoding(withAllowedCharacters:unreserved),
              let url = URL(string:"https://www.youtube.com/results?search_query="+encoded) else {
            throw Stop("検索語を512バイト以内で入力してください")
        }
        return url
    }

    // Only accept a script whose body consists of the data assignment.
    // JSONSerialization checks the entire literal, including nested strings
    // with escaped quotes or braces. No script is ever evaluated.
    private static func initialData(_ data:Data) throws -> Object {
        guard !data.isEmpty, data.count <= 2*1024*1024 else { throw Stop("検索ページのサイズが不正です") }
        let opening = Data("<script".utf8), closing = Data("</script>".utf8)
        let marker = Data("var ytInitialData".utf8)
        let space:Set<UInt8> = [9,10,13,32]
        var start = data.startIndex
        while let tag = data.range(of:opening,in:start..<data.endIndex) {
            start = tag.upperBound
            guard start < data.endIndex, data[start] == 62 || space.contains(data[start]) else { continue }
            guard let first = data[start...].firstIndex(of:62),
                  let end = data.range(of:closing,in:(first+1)..<data.endIndex) else { break }
            start = end.upperBound
            var i = first+1, j = end.lowerBound
            while i < j, space.contains(data[i]) { i += 1 }
            guard data[i..<j].starts(with:marker) else { continue }
            i += marker.count
            while i < j, space.contains(data[i]) { i += 1 }
            guard i < j, data[i] == 61 else { continue }
            i += 1
            while i < j, space.contains(data[i]) { i += 1 }
            while j > i, space.contains(data[j-1]) { j -= 1 }
            if j > i, data[j-1] == 59 { j -= 1 }
            guard i < j, data[i] == 123,
                  let root = try? JSONSerialization.jsonObject(with:data[i..<j]) as? Object else {
                throw Stop("検索データの形式が不正です")
            }
            return root
        }
        throw Stop("検索データが見つかりません")
    }

    private static func text(_ field:Any?,limit:Int) -> String {
        guard let object = field as? Object else { return "" }
        var value = ""
        if let simple = object["simpleText"] as? String {
            guard simple.utf8.count <= limit else { return "" }
            value = simple
        } else if let runs = object["runs"] as? [Any], runs.count <= 64 {
            for run in runs {
                guard let part = (run as? Object)?["text"] as? String,
                      part.utf8.count <= limit-value.utf8.count else { return "" }
                value += part
            }
        }
        return value.components(separatedBy:.whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator:" ")
    }

    private static func validID(_ id:String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func results(_ data:Data) throws -> [GuestVideoResult] {
        let root = try initialData(data)
        guard let contents = root["contents"] as? Object,
              let columns = contents["twoColumnSearchResultsRenderer"] as? Object,
              let primary = columns["primaryContents"] as? Object,
              let list = primary["sectionListRenderer"] as? Object,
              let sections = list["contents"] as? [Any] else {
            throw Stop("動画検索の一覧が見つかりません")
        }
        var seen = Set<String>(), results = [GuestVideoResult]()
        for section in sections {
            guard let group = (section as? Object)?["itemSectionRenderer"] as? Object,
                  let rows = group["contents"] as? [Any] else { continue }
            for row in rows {
                guard let item = row as? Object, item["adSlotRenderer"] == nil,
                      let video = item["videoRenderer"] as? Object,
                      video["adInfo"] == nil, video["adTrackingParams"] == nil,
                      let id = video["videoId"] as? String, validID(id), !seen.contains(id) else { continue }
                let title = text(video["title"],limit:1024)
                guard !title.isEmpty else { continue }
                let channel = ["ownerText","longBylineText","shortBylineText"]
                    .lazy.map { text(video[$0],limit:512) }.first { !$0.isEmpty } ?? ""
                let views = text(video["viewCountText"],limit:128)
                seen.insert(id)
                results.append(GuestVideoResult(id:id,title:title,channel:channel,
                    duration:text(video["lengthText"],limit:64),
                    views:views.isEmpty ? text(video["shortViewCountText"],limit:128) : views))
                if results.count == 16 { return results }
            }
        }
        return results
    }
}
