import Foundation
import Dispatch

// Per interpreter instance. Never derive permissions from the guest's bundle ID,
// Info.plist, DNS requests, or URLSessionConfiguration.
struct GuestHTTPAccess {
    let hosts:Set<String>
    let allowPOST:Bool
    private(set) var submitted = 0
    private(set) var requests = 0
    private(set) var received = 0
    private var remaining:TimeInterval = 24
    private(set) var videoHome:GuestHomeContent?

    mutating func observeHome(_ result:GuestHTTPTransport.Response, url:URL, method:String) {
        guard method == "POST", allowPOST, url.scheme == "https", url.host == "youtubei.googleapis.com",
              hosts.contains("youtubei.googleapis.com"), url.path == "/youtubei/v1/browse",
              result.statusCode == 200, let home = GuestHomeContent.parse(result.data) else { return }
        videoHome = home
    }

    var enabled:Bool { !hosts.isEmpty }

    init(allowedHosts:Set<String>, allowPOST:Bool = false) {
        self.allowPOST = allowPOST
        hosts = Set(allowedHosts.filter(GuestHTTPTransport.validHost).map { $0.lowercased() })
    }

    mutating func fetch(_ request:GuestRequest, url:URL, body:Data? = nil) throws -> GuestHTTPTransport.Response {
        guard enabled else { throw URLError(.notConnectedToInternet) }
        guard requests < 32 else { throw URLError(.resourceUnavailable) }
        guard (request.body == 0) == (body == nil) else { throw URLError(.cannotDecodeContentData) }
        if request.method == "POST" {
            guard allowPOST, let host = url.host, hosts.contains(host.lowercased()) else {
                throw URLError(.resourceUnavailable)
            }
            let bytes = body?.count ?? 0
            guard bytes <= GuestHTTPTransport.postBodyLimit, bytes <= (2 << 20) - submitted else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            // Include failed uploads in the per-launch budget.
            submitted += bytes
        } else if body != nil { throw URLError(.resourceUnavailable) }
        let capacity = (8 << 20) - received
        guard capacity > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let timeout = min(remaining,request.timeout)
        guard timeout.isFinite, timeout > 0 else { throw URLError(.timedOut) }
        let transport = GuestHTTPTransport(allowedHosts:hosts,byteLimit:capacity,timeout:timeout,allowPOST:allowPOST)
        let start = DispatchTime.now().uptimeNanoseconds
        defer { remaining -= Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 }
        requests += 1
        let result = try transport.fetch(url:url,method:request.method,
                                         headers:request.headers.mapValues { $0.value },body:body)
        received += result.data.count
        return result
    }
}

extension UIKitGuest {
    func readHTTP(_ request:GuestRequest,url:URL) throws -> (data:Int,response:Int,code:Int) {
        let result:GuestHTTPTransport.Response
        let body = request.body == 0 ? nil : collection.data[request.body]
        do { result = try network.fetch(request,url:url,body:body) }
        catch let error as URLError { return (0,0,error.errorCode) }
        network.observeHome(result,url:url,method:request.method)
        return try httpResponse(result,request:request)
    }

    func httpResponse(_ result:GuestHTTPTransport.Response,request:GuestRequest) throws -> (data:Int,response:Int,code:Int) {
        func string(_ value:String?) throws -> Int {
            guard let value else { return 0 }
            let id = try make("NSString")
            stringValues[id] = value
            return id
        }
        guard collection.entries + result.headers.count <= cpu.objectLimit*8 else {
            throw Stop("レスポンスヘッダーの容量超過")
        }
        let data = try make("NSData"), response = try make("NSHTTPURLResponse")
        let fields = try make("NSDictionary")
        collection.entries += result.headers.count
        for name in result.headers.keys.sorted() {
            let key = "s" + name
            originalKeys[fields,default:[:]][key] = try string(name)
            collection.dictionaries[fields,default:[:]][key] = try string(result.headers[name])
        }
        collection.data[data] = result.data
        attributes[response] = [
            "URL":request.url, "statusCode":result.statusCode, "allHeaderFields":fields,
            "MIMEType":try string(result.mimeType), "textEncodingName":try string(result.textEncodingName),
            "expectedContentLength":Int(result.expectedContentLength), "bytesSent":result.bytesSent
        ]
        return (data,response,0)
    }
}
