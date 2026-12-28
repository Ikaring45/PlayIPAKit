import Foundation
import Dispatch

// Per interpreter instance. Never derive permissions from the guest's bundle ID,
// Info.plist, DNS requests, or URLSessionConfiguration.
struct GuestHTTPAccess {
    let hosts:Set<String>
    private(set) var requests = 0
    private(set) var received = 0
    private var remaining:TimeInterval = 24
    var enabled:Bool { !hosts.isEmpty }

    init(allowedHosts:Set<String>) {
        hosts = Set(allowedHosts.filter(GuestHTTPTransport.validHost).map { $0.lowercased() })
    }

    mutating func fetch(_ request:GuestRequest, url:URL) throws -> GuestHTTPTransport.Response {
        guard enabled else { throw URLError(.notConnectedToInternet) }
        guard request.body == 0, requests < 32 else { throw URLError(.resourceUnavailable) }
        let capacity = (8 << 20) - received
        guard capacity > 0 else { throw URLError(.dataLengthExceedsMaximum) }
        let timeout = min(remaining,request.timeout)
        guard timeout.isFinite, timeout > 0 else { throw URLError(.timedOut) }
        let transport = GuestHTTPTransport(allowedHosts:hosts,byteLimit:capacity,timeout:timeout)
        let start = DispatchTime.now().uptimeNanoseconds
        defer { remaining -= Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 }
        requests += 1
        let result = try transport.fetch(url:url,method:request.method,
                                         headers:request.headers.mapValues { $0.value })
        received += result.data.count
        return result
    }
}

extension UIKitGuest {
    func readHTTP(_ request:GuestRequest,url:URL) throws -> (data:Int,response:Int,code:Int) {
        let result:GuestHTTPTransport.Response
        do { result = try network.fetch(request,url:url) }
        catch let error as URLError { return (0,0,error.errorCode) }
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
            "expectedContentLength":Int(result.expectedContentLength)
        ]
        return (data,response,0)
    }
}
