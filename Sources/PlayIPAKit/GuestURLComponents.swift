import Foundation

extension UIKitGuest {
    // URL construction and decomposition only. No DNS, host files or transport.
    func componentCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        func string(_ s:String?) throws -> Int {
            guard let s else { return 0 }
            guard s.utf8.count <= 8192 else { throw Stop("URL 文字列の上限") }
            let result = try make("NSString")
            stringValues[result] = s
            return result
        }
        func item(_ value:URLQueryItem) throws -> Int {
            let result = try make("NSURLQueryItem")
            collection.queryItems[result] = value
            return result
        }
        // Foundation requires prevalidated input to the percentEncoded setters.
        func validEncoding(_ value:String,query:Bool) -> Bool {
            var digits = 0
            for byte in value.utf8 {
                if digits > 0 {
                    guard (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte) else { return false }
                    digits -= 1
                } else if byte == 37 { digits = 2 }
                else if !(48...57).contains(byte) && !(65...90).contains(byte) && !(97...122).contains(byte)
                            && !"-._~!$&'()*+,;=:@/".utf8.contains(byte) && !(query && byte == 63) { return false }
            }
            return digits == 0
        }
        switch (kind,selector) {
        case ("NSURLQueryItem","queryItemWithName:value:"),("NSURLQueryItem","initWithName:value:"):
            let name = try text(arg), value = try second == 0 ? nil : text(second)
            guard arg != 0, name.utf8.count + (value?.utf8.count ?? 0) <= 8192 else { throw Stop("URL 項目の上限") }
            let target = try selector.hasPrefix("init") ? object : make(kind)
            collection.queryItems[target] = URLQueryItem(name:name,value:value)
            attributes[target]?["name"] = nil
            attributes[target]?["value"] = nil
            cpu.x[0] = target
        case ("NSURLQueryItem","name"), ("NSURLQueryItem","value"):
            // Readonly string properties are stable across repeated inspection
            // of the same item. Do not intern values across requests.
            if let cached = attributes[object]?[selector] { cpu.x[0] = cached; return true }
            let field = collection.queryItems[object]
            let result = try string(selector == "name" ? field?.name : field?.value)
            attributes[object,default:[:]][selector] = result
            cpu.x[0] = result
        case ("NSURLQueryItem","copy"), ("NSURLQueryItem","copyWithZone:"): cpu.x[0] = object
        case ("NSURLComponents","init"), ("NSURLComponents","new"),
             ("NSURLComponents","componentsWithString:"), ("NSURLComponents","initWithString:"),
             ("NSURLComponents","componentsWithURL:resolvingAgainstBaseURL:"),
             ("NSURLComponents","initWithURL:resolvingAgainstBaseURL:"):
            let value:URLComponents?
            if selector.hasSuffix("String:") {
                let source = try text(arg)
                guard source.utf8.count <= 8192 else { throw Stop("URL 文字列の上限") }
                value = URLComponents(string:source)
            } else if selector.hasSuffix("BaseURL:") {
                guard let url = collection.urls[arg] else { cpu.x[0] = 0; return true }
                value = URLComponents(url:url,resolvingAgainstBaseURL:second != 0)
            } else { value = URLComponents() }
            guard let value else { cpu.x[0] = 0; return true }
            let target = try selector.hasPrefix("init") ? object : make(kind)
            collection.components[target] = value
            attributes[target]?["querySnapshot"] = nil
            cpu.x[0] = target
        case ("NSURLComponents",_):
            guard var parts = collection.components[object] else { return false }
            switch selector {
            case "copy","copyWithZone:":
                let copy = try make(kind)
                collection.components[copy] = parts
                cpu.x[0] = copy
            case "URL","URLRelativeToURL:":
                let url = selector == "URL" ? parts.url : parts.url(relativeTo:collection.urls[arg])
                guard let url, !url.isFileURL, url.absoluteString.utf8.count <= 8192 else {
                    cpu.x[0] = 0
                    return true
                }
                let ref = try make("NSURL")
                collection.urls[ref] = url
                cpu.x[0] = ref
            case "string": cpu.x[0] = try string(parts.string)
            case "path": cpu.x[0] = try string(parts.path)
            case "host": cpu.x[0] = try string(parts.host)
            case "scheme": cpu.x[0] = try string(parts.scheme)
            case "query": cpu.x[0] = try string(parts.query)
            case "fragment": cpu.x[0] = try string(parts.fragment)
            case "percentEncodedPath": cpu.x[0] = try string(parts.percentEncodedPath)
            case "percentEncodedQuery": cpu.x[0] = try string(parts.percentEncodedQuery)
            case "port":
                guard let port = parts.port else { cpu.x[0] = 0; return true }
                let number = try make("NSNumber")
                collection.numbers[number] = port
                cpu.x[0] = number
            case "queryItems":
                // NSURLComponents returns an immutable snapshot. Keep it alive
                // for existing readers even when a later setter changes the URL.
                if let cached = attributes[object]?["querySnapshot"] { cpu.x[0] = cached; return true }
                guard let items = parts.queryItems else { cpu.x[0] = 0; return true }
                guard items.count <= 1024 else { throw Stop("URL 項目数の上限") }
                let list = try make("NSArray")
                collection.arrays[list] = try items.map(item)
                attributes[object,default:[:]]["querySnapshot"] = list
                cpu.x[0] = list
            case "setQueryItems:":
                if arg == 0 { parts.queryItems = nil }
                else {
                    guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)) else { throw Stop("URL 項目には配列が必要です") }
                    if type(arg) == "NSConstantArray" { _ = try foundation("count",arg,"NSConstantArray",0) }
                    let refs = collection.arrays[arg] ?? []
                    guard refs.count <= 1024 else { throw Stop("URL 項目数の上限") }
                    var size = 0
                    parts.queryItems = try refs.map { ref in
                        guard let value = collection.queryItems[ref] else { throw Stop("不明な URL 項目") }
                        size += value.name.utf8.count + (value.value?.utf8.count ?? 0)
                        guard size <= 8192 else { throw Stop("URL 項目の上限") }
                        return value
                    }
                }
            case "setPort:":
                let port = try numberValue(arg)
                guard arg == 0 || (0...65535).contains(port ?? -1) else { throw Stop("不正なポート番号") }
                parts.port = port
            case "setPath:","setQuery:","setFragment:","setHost:","setScheme:","setPercentEncodedQuery:","setPercentEncodedPath:":
                let value = try arg == 0 ? nil : text(arg)
                guard (value?.utf8.count ?? 0) <= 8192 else { throw Stop("URL 文字列の上限") }
                switch selector {
                case "setPath:": parts.path = value ?? ""
                case "setQuery:": parts.query = value
                case "setFragment:": parts.fragment = value
                case "setHost:": parts.host = value
                case "setScheme:":
                    if let value {
                        guard let parsed = URLComponents(string:value + "://example.invalid"), parsed.scheme == value else {
                            throw Stop("URL スキームが不正です")
                        }
                    }
                    parts.scheme = value
                case "setPercentEncodedQuery:":
                    if let value {
                        guard validEncoding(value,query:true), URLComponents(string:"?" + value)?.percentEncodedQuery == value else { throw Stop("不正なクエリです") }
                    }
                    parts.percentEncodedQuery = value
                default:
                    let path = value ?? ""
                    guard validEncoding(path,query:false), URLComponents(string:"/x" + path)?.percentEncodedPath == "/x" + path else { throw Stop("不正な URL パスです") }
                    parts.percentEncodedPath = path
                }
            default: return false
            }
            if selector.hasPrefix("set") {
                guard (parts.string?.utf8.count ?? 0) <= 8192 else { throw Stop("URL 全長の上限") }
                if selector == "setQuery:" || selector == "setPercentEncodedQuery:" || selector == "setQueryItems:" {
                    attributes[object]?["querySnapshot"] = nil
                }
                collection.components[object] = parts
            }
        default: return false
        }
        return true
    }
}
