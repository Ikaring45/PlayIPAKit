import Foundation
import Dispatch
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Only the host app can grant access. Use exact, trusted DNS names whose
// records the host trusts. A name check alone cannot constrain DNS answers.
struct GuestHTTPTransport {
    struct Response {
        let data:Data
        let statusCode:Int
        let headers:[String:String]
        let mimeType:String?
        let textEncodingName:String?
        let expectedContentLength:Int64
    }

    private let allowedHosts:Set<String>
    private let byteLimit:Int
    private let timeout:TimeInterval

    init(allowedHosts:Set<String>, byteLimit:Int = 2*1024*1024, timeout:TimeInterval = 8) {
        self.allowedHosts = Set(allowedHosts.filter(Self.validHost).map { $0.lowercased() })
        self.byteLimit = min(max(byteLimit,0),2*1024*1024)
        self.timeout = timeout.isFinite ? min(max(timeout,0),8) : 0
    }

    static func validHost(_ host:String) -> Bool {
        guard host.utf8.count <= 253, host.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let labels = host.lowercased().split(separator:".",omittingEmptySubsequences:false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
              tld.utf8.allSatisfy({ (97...122).contains($0) }),
              !["localhost","local","internal","localdomain","lan","home","arpa","onion",
                "alt","invalid","example","test"].contains(tld) else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
            label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    func request(url:URL, method:String, headers:[String:String]) throws -> URLRequest {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw URLError(.unsupportedURL)
        }
        let raw = url.absoluteString
        guard raw.utf8.count <= 8192, let host = url.host, Self.validHost(host),
              url.user == nil, url.password == nil, url.port == nil,
              let delimiter = raw.range(of:"://"), raw[..<delimiter.lowerBound].lowercased() == scheme,
              raw[delimiter.upperBound...].prefix(while:{ !"/?#".contains($0) }).lowercased() == host.lowercased()
        else { throw URLError(.badURL) }
        guard allowedHosts.contains(host.lowercased()), method == "GET" || method == "HEAD" else {
            throw URLError(.resourceUnavailable)
        }
        guard timeout > 0 else { throw URLError(.timedOut) }
        var request = URLRequest(url:url.absoluteURL,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("PlayIPAKit",forHTTPHeaderField:"User-Agent")
        request.setValue("*",forHTTPHeaderField:"Accept-Language")
        var seen = Set<String>()
        for (name,value) in headers {
            let key = name.lowercased()
            guard ["accept","accept-language","range","if-modified-since","if-none-match",
                   "cache-control","user-agent"].contains(key), seen.insert(key).inserted,
                  name.utf8.allSatisfy({ $0 < 128 }), value.utf8.count <= 4096,
                  value.utf8.allSatisfy({ (32...126).contains($0) })
            else { throw URLError(.resourceUnavailable) }
            request.setValue(value,forHTTPHeaderField:name)
        }
        return request
    }

    // Called by the interpreter's worker. URLSession runs delegate callbacks on
    // its own serial queue. No guest memory or task state crosses that boundary.
    func fetch(url:URL, method:String, headers:[String:String]) throws -> Response {
        let request = try request(url:url,method:method,headers:headers)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let delegate = Receiver(limit:byteLimit)
        let session = URLSession(configuration:configuration,delegate:delegate,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with:request).resume()
        return try delegate.wait(timeout)
    }

    struct Buffer {
        let limit:Int
        private(set) var data = Data()

        mutating func append(_ chunk:Data) throws {
            guard chunk.count <= limit - data.count else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(chunk)
        }

        func response(_ response:HTTPURLResponse) throws -> Response {
            var headers = [String:String]()
            var remaining = 65536
            for (key,value) in response.allHeaderFields {
                guard let name = key as? String, let value = value as? String,
                      !["set-cookie","set-cookie2","proxy-authenticate","www-authenticate",
                        "authorization","proxy-authorization","authentication-info","cookie"].contains(name.lowercased())
                else { continue }
                remaining -= name.utf8.count + value.utf8.count
                guard remaining >= 0, headers.count < 128, name.utf8.count <= 256, value.utf8.count <= 8192
                else { throw URLError(.dataLengthExceedsMaximum) }
                headers[name] = value
            }
            return Response(data:data,statusCode:response.statusCode,headers:headers,
                            mimeType:response.mimeType,textEncodingName:response.textEncodingName,
                            expectedContentLength:response.expectedContentLength)
        }
    }

    private final class Receiver:NSObject, URLSessionDataDelegate, @unchecked Sendable {
        // Only the serial URLSession delegate queue accesses buffer. A single
        // terminal result is published to the interpreter via the semaphore.
        private var buffer:Buffer
        private var result:Result<Response,URLError>?
        private let completed = DispatchSemaphore(value:0)
        init(limit:Int) { buffer = Buffer(limit:limit) }

        private func finish(_ outcome:Result<Response,URLError>) {
            guard result == nil else { return }
            result = outcome
            completed.signal()
        }

        func wait(_ timeout:TimeInterval) throws -> Response {
            guard completed.wait(timeout:.now()+timeout) == .success, let result else { throw URLError(.timedOut) }
            return try result.get()
        }

        func urlSession(_ session:URLSession, task:URLSessionTask,
                        willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest,
                        completionHandler:@escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session:URLSession, task:URLSessionTask, didReceive challenge:URLAuthenticationChallenge,
                        completionHandler:@escaping @Sendable (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) {
            // On Apple platforms, leave certificate validation to the system.
            // FoundationNetworking performs TLS verification in its HTTP backend.
            #if canImport(Darwin)
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
                completionHandler(.performDefaultHandling,nil)
                return
            }
            #endif
            completionHandler(.cancelAuthenticationChallenge,nil)
        }

        func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                        completionHandler:@escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            if dataTask.originalRequest?.httpMethod != "HEAD", response.expectedContentLength > Int64(buffer.limit) {
                finish(.failure(URLError(.dataLengthExceedsMaximum)))
                completionHandler(.cancel)
            } else {
                completionHandler(.allow)
            }
        }

        func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive data:Data) {
            guard result == nil else { return }
            do { try buffer.append(data) }
            catch {
                finish(.failure(URLError(.dataLengthExceedsMaximum)))
                dataTask.cancel()
            }
        }

        func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
            guard result == nil else { return }
            if let error {
                let ns = error as NSError
                let code:URLError.Code? = ns.domain == NSURLErrorDomain ? URLError.Code(rawValue:ns.code) : nil
                finish(.failure(URLError(code ?? .unknown)))
            } else if let response = task.response as? HTTPURLResponse {
                do { finish(.success(try buffer.response(response))) }
                catch { finish(.failure(URLError(.dataLengthExceedsMaximum))) }
            } else {
                finish(.failure(URLError(.badServerResponse)))
            }
        }
    }
}
