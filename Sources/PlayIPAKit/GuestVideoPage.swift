import Foundation

struct GuestVideoResult: Identifiable, Equatable, Sendable {
    let id:String
    let title:String
    let channel:String
    let duration:String
    let views:String

    var thumbnail:URL? {
        guard id.utf8.count == 11, id.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        return URL(string:"https://i.ytimg.com/vi/"+id+"/mqdefault.jpg")
    }
}

struct GuestVideoPage:Sendable {
    let query:String
    let videos:[GuestVideoResult]
    var pictures = [String:Data]()

    // Text and a bounded set of JPEGs only. This document contains no remote
    // resources, links, or code from the search result page.
    func document() -> String {
        func escape(_ value:String) -> String {
            value.replacingOccurrences(of:"&",with:"&amp;")
                .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
                .replacingOccurrences(of:"\"",with:"&quot;").replacingOccurrences(of:"'",with:"&#39;")
        }
        var html = """
        <!doctype html><html lang="ja"><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>
        :root{color-scheme:light dark;--ink:#17181b;--meta:#63656b;--tile:#eceef1;--paper:#fff}
        @media(prefers-color-scheme:dark){:root{--ink:#f6f6f7;--meta:#b2b4bc;--tile:#28292d;--paper:#101012}}
        *{box-sizing:border-box}
        body{background:var(--paper);margin:0 auto;padding:8px 4px 24px;font:15px/1.45 -apple-system,BlinkMacSystemFont,"Yu Gothic UI",sans-serif;color:var(--ink);max-width:1180px}
        header{display:flex;align-items:baseline;gap:10px;margin:4px 0 16px}
        h1{font-size:19px;line-height:1.4;margin:0;overflow-wrap:anywhere}
        small{font-size:13px;white-space:nowrap;color:var(--meta)}
        main{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,276px),1fr));gap:24px 16px}
        .art{position:relative;aspect-ratio:16/9;background:var(--tile);overflow:hidden;border-radius:12px;display:grid;place-items:center;color:var(--meta);font-size:12px}
        img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
        time{position:absolute;bottom:7px;right:7px;max-width:85%;padding:1px 5px;background:#000c;color:#fff;border-radius:5px;font-variant-numeric:tabular-nums;font-size:12px;font-weight:600}
        article{min-width:0;overflow-wrap:anywhere}
        h2{font-size:16px;line-height:1.45;font-weight:600;margin:9px 0 5px}
        p{margin:0;color:var(--meta);font-size:13px}
        .plain{grid-column:1/-1;display:grid;grid-template-columns:34px minmax(0,1fr);align-items:start;gap:12px;border-top:1px solid var(--tile);padding-top:16px}
        .plain h2{margin-top:0}
        .plain .num{border-radius:9px;background:var(--tile);line-height:34px;text-align:center;font-size:14px;font-weight:600;color:var(--meta)}
        </style><body><header><h1>「\(escape(query))」の検索結果</h1><small>\(videos.count)件</small></header><main>
        """
        if videos.isEmpty { html += "<p>表示できる動画がありません。別の言葉で検索してください。</p>" }
        for (index,video) in videos.enumerated() {
            let title = "<h2 dir=\"auto\">"+escape(video.title)+"</h2>"
            let detail = [video.channel,video.views].filter { !$0.isEmpty }
            if let image = pictures[video.id], Self.isJPEG(image) {
                html += "<article><div class=\"art\"><img alt=\"\" src=\"data:image/jpeg;base64,"+image.base64EncodedString()+"\">"
                if !video.duration.isEmpty { html += "<time>"+escape(video.duration)+"</time>" }
                html += "</div>"+title+"<p dir=\"auto\">"+escape(detail.joined(separator:" · "))+"</p></article>"
            } else {
                let line = (detail + [video.duration]).filter { !$0.isEmpty }.joined(separator:" · ")
                html += "<article class=\"plain\"><span class=\"num\" aria-label=\"サムネイルなし\">"
                html += String(index+1)+"</span><div>"+title+"<p dir=\"auto\">"+escape(line)+"</p></div></article>"
            }
        }
        return html + "</main></body></html>"
    }

    static func isJPEG(_ data:Data) -> Bool {
        data.count <= 160*1024 && data.starts(with:[255,216,255]) && data.suffix(2).elementsEqual([255,217])
    }
}

extension GuestHTTPAccess {
    // Only a user-initiated search. No request body, tracking fields, account
    // information or headers from the guest are forwarded to these endpoints.
    mutating func videoPage(query:String) throws -> GuestVideoPage {
        guard hosts.contains("www.youtube.com") else { throw Stop("検索には www.youtube.com の許可が必要です") }
        var request = GuestRequest(url:0,timeout:8)
        try request.setHeader("Accept-Language","ja",append:false)
        let result = try fetch(request,url:GuestVideoSearch.url(for:query))
        guard result.statusCode == 200 else { throw Stop("検索に失敗しました（HTTP \(result.statusCode)）") }
        let rows = try GuestVideoSearch.results(result.data)
        var page = GuestVideoPage(query:query,videos:rows)
        if hosts.contains("i.ytimg.com") {
            for video in rows {
                try Task.checkCancellation()
                // Leave room in the same per-launch budget for another query.
                guard requests < 30, received < 6 << 20 else { break }
                guard let url = video.thumbnail, let response = try? fetch(GuestRequest(url:0,timeout:3),url:url),
                      response.statusCode == 200, GuestVideoPage.isJPEG(response.data) else { continue }
                page.pictures[video.id] = response.data
            }
        }
        return page
    }
}
