import Foundation

// Request descriptions live entirely in the interpreter. No URLSession, system
// credential store, cookie jar or network transport is attached to these values.
struct GuestRequest {
    var url:Int
    var method = "GET"
    var body = 0
    var protocolProperties = [String:Int]()
    var timeout = 60.0
    var options = [
        "assumesHTTP3Capable":0, "attribution":0, "requiresDNSSEC":0,
        "cachePolicy":0, "mainDocumentURL":0, "networkServiceType":0,
        "allowsCellularAccess":1, "allowsExpensiveNetworkAccess":1,
        "allowsConstrainedNetworkAccess":1, "HTTPShouldHandleCookies":1,
        "HTTPShouldUsePipelining":0
    ]
    fileprivate(set) var headers = [String:(name:String,value:String)]()

    mutating func setHeader(_ name:String,_ value:String?,append:Bool = false) throws {
        guard (1...256).contains(name.utf8.count), name.utf8.allSatisfy({
            (33...126).contains($0) && !"()<>@,;:\\\"/[]?={}".utf8.contains($0)
        }) else { throw Stop("不正なリクエストヘッダー名") }
        let key = name.lowercased()
        guard let value else { headers.removeValue(forKey:key); return }
        let existing = headers[key]
        let combined = (append ? existing.map { $0.value + "," } ?? "" : "") + value
        guard combined.utf8.count <= 8192, combined.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }),
              existing != nil || headers.count < 128 else { throw Stop("不正なリクエストヘッダーまたは上限超過") }
        headers[key] = (existing?.name ?? name,combined)
        guard headers.values.reduce(0,{ $0 + $1.name.utf8.count + $1.value.utf8.count }) <= 65536
        else { throw Stop("リクエストヘッダーの上限超過") }
    }
}

extension UIKitGuest {
    func requestCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "NSURLProtocol" {
            let set = selector == "setProperty:forKey:inRequest:"
            let get = selector == "propertyForKey:inRequest:"
            guard set || get || selector == "removePropertyForKey:inRequest:" else { return false }
            let ref = set ? cpu.x[4] : cpu.x[3]
            guard var request = collection.requests[ref], get || type(ref) == "NSMutableURLRequest" else {
                throw Stop("URL プロトコルの対象が不正です")
            }
            let key = try readString(set ? cpu.x[3] : arg)
            if get { cpu.x[0] = request.protocolProperties[key] ?? 0 }
            else {
                guard request.protocolProperties.count < 128 || request.protocolProperties[key] != nil else {
                    throw Stop("URL プロトコルの項目数上限")
                }
                request.protocolProperties[key] = set && arg != 0 ? arg : nil
                collection.requests[ref] = request
            }
            return true
        }
        guard kind == "NSURLRequest" || kind == "NSMutableURLRequest" else { return false }
        func checkURL(_ id:Int) throws {
            if id == 0 || collection.filePaths[id] != nil { return }
            guard let url = collection.urls[id], url.user == nil, url.password == nil
            else { throw Stop("未対応のリクエスト URL") }
        }
        func readString(_ id:Int) throws -> String {
            guard type(id) == "NSString" || type(id) == "NSMutableString" else {
                throw Stop("リクエストには文字列が必要です")
            }
            let value = try text(id)
            guard value.utf8.count <= 8192 else { throw Stop("リクエスト文字列の上限超過") }
            return value
        }
        func string(_ value:String) throws -> Int {
            let ref = try make("NSString")
            stringValues[ref] = value
            return ref
        }
        func timeout() throws -> Double {
            let seconds = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard seconds.isFinite && seconds >= 0 else { throw Stop("不正なタイムアウト") }
            return seconds
        }
        switch selector {
        case "requestWithURL:", "initWithURL:", "requestWithURL:cachePolicy:timeoutInterval:",
             "initWithURL:cachePolicy:timeoutInterval:":
            guard arg != 0 else { cpu.x[0] = 0; return true }
            try checkURL(arg)
            var request = GuestRequest(url:arg)
            if selector.hasSuffix("timeoutInterval:") {
                request.options["cachePolicy"] = cpu.x[3]
                request.timeout = try timeout()
            }
            let ref = try selector.hasPrefix("init") ? object : make(kind)
            collection.requests[ref] = request
            cpu.x[0] = ref
            return true
        default: break
        }
        guard var request = collection.requests[object] else { return false }
        let setter = selector.hasPrefix("set") || selector == "addValue:forHTTPHeaderField:"
        guard !setter || kind == "NSMutableURLRequest" else { return false }
        switch selector {
        case "copy", "copyWithZone:", "mutableCopy", "mutableCopyWithZone:":
            let copy = try make(selector.hasPrefix("mutable") ? "NSMutableURLRequest" : "NSURLRequest")
            collection.requests[copy] = request
            cpu.x[0] = copy
        case "URL": cpu.x[0] = request.url
        case "setURL:": try checkURL(arg); request.url = arg
        case "timeoutInterval": cpu.fp[0] = Int(truncatingIfNeeded:request.timeout.bitPattern)
        case "setTimeoutInterval:": request.timeout = try timeout()
        case "HTTPMethod": cpu.x[0] = try string(request.method)
        case "setHTTPMethod:":
            let method = try arg == 0 ? "GET" : readString(arg)
            guard (1...64).contains(method.utf8.count), method.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw Stop("不正な HTTP メソッド") }
            let upper = method.uppercased()
            request.method = ["GET","HEAD","POST","PUT","DELETE","CONNECT","OPTIONS","TRACE"].contains(upper) ? upper : method
        case "HTTPBody": cpu.x[0] = request.body
        case "HTTPBodyStream": cpu.x[0] = 0
        case "setHTTPBody:":
            if arg == 0 { request.body = 0 }
            else {
                guard let bytes = collection.data[arg], bytes.count <= 1048576,
                      try foundation("copy",arg,type(arg),0) else { throw Stop("未対応のリクエスト本文") }
                request.body = cpu.x[0]
            }
        case "setValue:forHTTPHeaderField:", "addValue:forHTTPHeaderField:":
            try request.setHeader(readString(cpu.x[3]),arg == 0 ? nil : readString(arg),append:!selector.hasPrefix("set"))
        case "valueForHTTPHeaderField:":
            let key = try readString(arg).lowercased()
            cpu.x[0] = try request.headers[key].map { try string($0.value) } ?? 0
        case "allHTTPHeaderFields":
            guard !request.headers.isEmpty else { cpu.x[0] = 0; return true }
            guard collection.entries + request.headers.count <= cpu.objectLimit*8 else { throw Stop("コレクションの容量超過") }
            collection.entries += request.headers.count
            let ref = try make("NSDictionary")
            for header in request.headers.values {
                let key = "s" + header.name
                originalKeys[ref,default:[:]][key] = try string(header.name)
                collection.dictionaries[ref,default:[:]][key] = try string(header.value)
            }
            cpu.x[0] = ref
        case "setAllHTTPHeaderFields:":
            if type(arg) == "NSConstantDictionary" { _ = try foundation("count",arg,"NSConstantDictionary",0) }
            guard arg == 0 || ["NSDictionary","NSMutableDictionary","NSConstantDictionary"].contains(type(arg))
            else { throw Stop("リクエストヘッダーには辞書が必要です") }
            let fields = collection.dictionaries[arg] ?? [:]
            guard fields.count <= 128 else { throw Stop("リクエストヘッダーの上限超過") }
            request.headers.removeAll()
            for (name,value) in fields {
                guard name.first == "s" else { throw Stop("リクエストヘッダーに文字列キーが必要です") }
                try request.setHeader(String(name.dropFirst()),readString(value))
            }
        default:
            let raw = setter && selector.hasSuffix(":") ? String(selector.dropFirst(3).dropLast()) : selector
            let key = raw.hasPrefix("HTTP") ? raw : raw.prefix(1).lowercased() + raw.dropFirst()
            guard let value = request.options[key] else { return false }
            if setter {
                if key == "mainDocumentURL" { try checkURL(arg) }
                request.options[key] = arg
            } else { cpu.x[0] = value }
        }
        if setter { collection.requests[object] = request }
        return true
    }
}
