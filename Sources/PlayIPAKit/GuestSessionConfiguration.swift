import Foundation

extension UIKitGuest {
    // Settings only. No host connection, cookies or credentials are shared.
    func configurationCall(_ selector:String,_ object:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "backgroundSessionConfigurationWithIdentifier:", "backgroundSessionConfiguration:":
            // Only model the configuration inside this guest. Never register a
            // guest-selected identifier or a persistent transfer with the OS.
            guard arg != 0 else { throw Stop("バックグラウンド構成の識別子がありません") }
            let name = try text(arg)
            guard !name.isEmpty, name.utf8.count <= 1024 else { throw Stop("バックグラウンド構成の識別子が不正です") }
            let identifier = try make("NSString")
            stringValues[identifier] = name
            _ = try configurationCall("defaultSessionConfiguration",0,0)
            attributes[cpu.x[0]]?["identifier"] = identifier
            attributes[cpu.x[0]]?["sessionSendsLaunchEvents"] = 1
        case "defaultSessionConfiguration","ephemeralSessionConfiguration":
            let config = try make("NSURLSessionConfiguration")
            let ephemeral = selector == "ephemeralSessionConfiguration"
            if !ephemeral && collection.urlCache == 0 { collection.urlCache = try make("NSURLCache") }
            let cache = try ephemeral ? make("NSURLCache") : collection.urlCache
            attributes[config] = [
                "URLCache":cache, "HTTPShouldSetCookies":1, "HTTPMaximumConnectionsPerHost":6,
                "allowsCellularAccess":1, "allowsExpensiveNetworkAccess":1, "allowsConstrainedNetworkAccess":1,
                "timeoutIntervalForRequest":Int(Double(60).bitPattern),
                "timeoutIntervalForResource":Int(Double(604800).bitPattern)
            ]
            cpu.x[0] = config
        case "copy", "copyWithZone:":
            let copy = try make("NSURLSessionConfiguration")
            attributes[copy] = attributes[object]
            cpu.x[0] = copy
        case "identifier": cpu.x[0] = attributes[object]?["identifier"] ?? 0
        case "timeoutIntervalForRequest", "timeoutIntervalForResource":
            cpu.fp[0] = attributes[object]?[selector] ?? 0
        case "setTimeoutIntervalForRequest:", "setTimeoutIntervalForResource:":
            let key = selector == "setTimeoutIntervalForRequest:" ? "timeoutIntervalForRequest" : "timeoutIntervalForResource"
            attributes[object,default:[:]][key] = cpu.fp[0]
        default:
            let setter = selector.hasPrefix("set") && selector.hasSuffix(":")
            let raw = setter ? String(selector.dropFirst(3).dropLast()) : selector
            let key = raw.hasPrefix("HTTP") || raw.hasPrefix("URL") || raw.hasPrefix("TLS") ?
                raw : raw.prefix(1).lowercased() + raw.dropFirst()
            switch key {
            case "HTTPAdditionalHeaders","HTTPMaximumConnectionsPerHost","HTTPShouldSetCookies",
                 "HTTPShouldUsePipelining","HTTPCookieStorage","HTTPCookieAcceptPolicy","URLCache",
                 "URLCredentialStorage","requestCachePolicy","networkServiceType","protocolClasses",
                 "allowsCellularAccess","allowsExpensiveNetworkAccess","allowsConstrainedNetworkAccess",
                 "waitsForConnectivity","connectionProxyDictionary","multipathServiceType",
                 "sessionSendsLaunchEvents","sharedContainerIdentifier",
                 "discretionary","shouldUseExtendedBackgroundIdleMode":
                if setter { attributes[object,default:[:]][key] = arg }
                else { cpu.x[0] = attributes[object]?[key] ?? 0 }
            case "isDiscretionary": cpu.x[0] = attributes[object]?["discretionary"] ?? 0
            default: return false
            }
        }
        return true
    }
}

extension UIKitGuest {
    // Report the virtual route granted at launch, never host interface data.
    // A usable route does not guarantee a particular request will succeed.
    func pathCall(_ symbol:String,_ id:Int,_ arg:Int) throws {
        switch symbol {
        case "_SCNetworkReachabilityCreateWithAddress", "_SCNetworkReachabilityCreateWithName":
            guard arg != 0 else { cpu.x[0] = 0; return }
            var allowed = false
            if symbol.hasSuffix("Address") {
                let length = try cpu.read(arg,1), family = try cpu.read(arg &+ 1,1)
                guard (family == 2 && length == 16) || (family == 30 && length == 28) else {
                    cpu.x[0] = 0
                    return
                }
                _ = try cpu.read(arg &+ (length-1),1)
                // Only the unspecified address asks about the default route.
                let offsets = family == 2 ? 4..<8 : 8..<24
                allowed = network.enabled
                for i in offsets where try cpu.read(arg &+ i,1) != 0 { allowed = false }
            } else {
                var n = 0
                while n < 256, try cpu.read(arg &+ n,1) != 0 { n += 1 }
                guard (1...255).contains(n) else { cpu.x[0] = 0; return }
                let bytes = try (0..<n).map { UInt8(try cpu.read(arg &+ $0,1)) }
                if let name = String(bytes:bytes,encoding:.ascii) { allowed = network.hosts.contains(name.lowercased()) }
            }
            cpu.x[0] = try make("SCNetworkReachability")
            attributes[cpu.x[0],default:[:]]["routeFlags"] = allowed ? 2 : 0
        case "_SCNetworkReachabilitySetCallback":
            guard type(id) == "SCNetworkReachability" else { cpu.x[0] = 0; return }
            let context = cpu.x[2]
            var info = 0, release = 0
            if arg != 0, context != 0 {
                guard try cpu.read(context,8) == 0 else { cpu.x[0] = 0; return }
                info = try cpu.read(context &+ 8,8)
                let retain = try cpu.read(context &+ 16,8)
                release = try cpu.read(context &+ 24,8)
                _ = try cpu.read(context &+ 32,8)
                if retain != 0 { info = try runBlockHelper(retain,info,0) }
            }
            let old = attributes[id]
            attributes[id,default:[:]]["reachHandler"] = arg == 0 ? nil : arg
            attributes[id,default:[:]]["reachInfo"] = info
            attributes[id,default:[:]]["reachRelease"] = release
            try scheduleReachability(id)
            if let previous = old?["reachRelease"], previous != 0 {
                try runBlockHelper(previous,old?["reachInfo"] ?? 0,0)
            }
            cpu.x[0] = 1
        case "_SCNetworkReachabilitySetDispatchQueue":
            guard type(id) == "SCNetworkReachability", attributes[id]?["reachLoop"] == nil,
                  arg == 0 || queues[arg] != nil || image.imports[arg] == "__dispatch_main_q" else {
                cpu.x[0] = 0
                return
            }
            attributes[id,default:[:]]["reachQueue"] = arg == 0 ? nil : arg
            try scheduleReachability(id)
            cpu.x[0] = 1
        case "_SCNetworkReachabilityScheduleWithRunLoop", "_SCNetworkReachabilityUnscheduleFromRunLoop":
            let mode = cpu.x[2]
            guard type(id) == "SCNetworkReachability", type(arg) == "CFRunLoop", mode != 0,
                  attributes[id]?["reachQueue"] == nil else { cpu.x[0] = 0; return }
            if symbol.hasSuffix("UnscheduleFromRunLoop") {
                guard attributes[id]?["reachLoop"] == arg, attributes[id]?["reachMode"] == mode else {
                    cpu.x[0] = 0
                    return
                }
                attributes[id]?["reachLoop"] = nil
                attributes[id]?["reachMode"] = nil
            } else {
                guard attributes[id]?["reachLoop"] == nil else { cpu.x[0] = 0; return }
                attributes[id,default:[:]]["reachLoop"] = arg
                attributes[id,default:[:]]["reachMode"] = mode
            }
            try scheduleReachability(id)
            cpu.x[0] = 1
        case "_SCNetworkReachabilityGetFlags":
            guard type(id) == "SCNetworkReachability", arg != 0 else { cpu.x[0] = 0; return }
            try cpu.write(arg,attributes[id]?["routeFlags"] ?? 0,4)
            cpu.x[0] = 1
        case "_nw_path_monitor_create", "_nw_path_monitor_create_with_type":
            cpu.x[0] = try make("OS_nw_path_monitor")
        case "_nw_path_monitor_set_queue", "_nw_path_monitor_set_update_handler":
            guard type(id) == "OS_nw_path_monitor", attributes[id]?["started"] == nil,
                  attributes[id]?["cancelled"] == nil else { throw Stop("ネットワーク監視設定が無効です") }
            if symbol.hasSuffix("_queue") { attributes[id,default:[:]]["queue"] = arg }
            else { attributes[id,default:[:]]["handler"] = try copyGuestBlock(arg).1 }
        case "_nw_path_monitor_start":
            guard type(id) == "OS_nw_path_monitor", let state = attributes[id],
                  state["started"] == nil, state["cancelled"] == nil,
                  let handler = state["handler"], let queue = state["queue"], queue != 0 else {
                throw Stop("ネットワーク監視を開始できません")
            }
            let path = try make("OS_nw_path")
            try enqueuePathUpdate(handler,path:path,queue:queue,monitor:id)
            attributes[id]?["started"] = 1
        case "_nw_path_monitor_cancel":
            guard type(id) == "OS_nw_path_monitor" else { throw Stop("不正な監視対象") }
            attributes[id,default:[:]]["cancelled"] = 1
        case "_nw_path_enumerate_interfaces":
            guard type(id) == "OS_nw_path", arg != 0 else { throw Stop("不正なネットワーク経路または列挙ブロック") }
            guard network.enabled else { return }
            let interface:Int
            if let stored = attributes[id]?["interface"] { interface = stored }
            else {
                interface = try make("OS_nw_interface")
                attributes[id,default:[:]]["interface"] = interface
            }
            // One virtual interface of type 'other'. Each enumeration runs
            // synchronously and shares neither names nor indexes with the host.
            try runBlockHelper(cpu.read(arg &+ 16,8),arg,interface)
        case "_nw_interface_get_name","_nw_interface_get_index","_nw_interface_get_type":
            guard type(id) == "OS_nw_interface" else { throw Stop("通信インターフェイスが不正です") }
            if symbol.hasSuffix("_type") { cpu.x[0] = 0 }
            else if symbol.hasSuffix("_index") { cpu.x[0] = 1 }
            else if let pointer = attributes[id]?["nameBytes"] { cpu.x[0] = pointer }
            else {
                let pointer = try cpu.reserve(8)
                for (i,b) in "guest0".utf8CString.enumerated() { try cpu.write(pointer+i,Int(b),1) }
                attributes[id,default:[:]]["nameBytes"] = pointer
                cpu.x[0] = pointer
            }
        case "_nw_path_uses_interface_type":
            cpu.x[0] = type(id) == "OS_nw_path" && network.enabled && arg == 0 ? 1 : 0
        case "_nw_path_get_status": cpu.x[0] = type(id) == "OS_nw_path" ? (network.enabled ? 1 : 2) : 0
        case "_nw_path_has_dns": cpu.x[0] = type(id) == "OS_nw_path" && network.enabled ? 1 : 0
        case "_nw_path_is_expensive", "_nw_path_is_constrained", "_nw_path_has_ipv4",
             "_nw_path_has_ipv6",
             "_nw_path_get_unsatisfied_reason", "_nw_path_copy_effective_local_endpoint",
             "_nw_path_copy_effective_remote_endpoint": cpu.x[0] = 0
        default: throw Stop("未対応の外部関数 " + symbol)
        }
    }
}
