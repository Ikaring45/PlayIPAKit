import Foundation

extension UIKitGuest {
    func dataTaskCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "NSURLSession" {
            let fromURL:Bool
            switch selector {
            case "dataTaskWithURL:", "dataTaskWithURL:completionHandler:": fromURL = true
            case "dataTaskWithRequest:", "dataTaskWithRequest:completionHandler:": fromURL = false
            default: return false
            }
            guard attributes[object]?["invalidated"] != 1 else { throw Stop("無効化されたセッションです") }
            let configuration = attributes[object]?["configuration"] ?? 0
            guard attributes[configuration]?["identifier"] == nil else { throw Stop("バックグラウンド転送は未対応です") }
            let handler = selector.hasSuffix("completionHandler:") ? cpu.x[3] : 0
            // Freeze the request at creation, including mutable request headers.
            let request:Int
            if fromURL {
                guard arg != 0, try requestCall("requestWithURL:",0,"NSURLRequest",arg) else {
                    throw Stop("データタスクの URL が不正です")
                }
                request = cpu.x[0]
            } else {
                guard let snapshot = collection.requests[arg] else { throw Stop("データタスクのリクエストが不正です") }
                request = try make("NSURLRequest")
                collection.requests[request] = snapshot
            }
            // Zero lets the virtual session provide the default request interval.
            if collection.requests[request]?.timeout == 0 {
                let bits = attributes[configuration]?["timeoutIntervalForRequest"] ?? 0
                let interval = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                collection.requests[request]?.timeout = interval.isFinite && interval > 0 ? interval : 60
            }
            let task = try make("NSURLSessionDataTask")
            let (entry,block) = try handler == 0 ? (0,0) : copyGuestBlock(handler)
            let identifier = (attributes[object]?["lastTaskIdentifier"] ?? 0) + 1
            attributes[object,default:[:]]["lastTaskIdentifier"] = identifier
            let body = collection.requests[request]?.body ?? 0
            attributes[task] = [
                "session":object, "taskIdentifier":identifier, "state":1, "suspensions":1,
                "originalRequest":request, "currentRequest":request, "entry":entry, "block":block,
                "countOfBytesExpectedToReceive":-1, "countOfBytesExpectedToSend":collection.data[body]?.count ?? -1
            ]
            cpu.x[0] = task
            return true
        }
        guard kind == "NSURLSessionDataTask" || kind == "NSURLSessionTask", var task = attributes[object],
              let session = task["session"], let state = task["state"] else { return false }
        switch selector {
        case "taskIdentifier", "state", "originalRequest", "currentRequest", "response", "error",
             "countOfBytesReceived", "countOfBytesSent", "countOfBytesExpectedToReceive",
             "countOfBytesExpectedToSend", "taskDescription":
            cpu.x[0] = task[selector] ?? 0
        case "setTaskDescription:":
            if arg == 0 { attributes[object]?["taskDescription"] = nil }
            else {
                let value = try text(arg)
                let ref = try make("NSString")
                stringValues[ref] = value
                attributes[object]?["taskDescription"] = ref
            }
        case "priority": cpu.fp[0] = task["priority"] ?? Int(Float(0.5).bitPattern)
        case "setPriority:":
            let priority = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            guard priority.isFinite else { throw Stop("データタスクの優先度が不正です") }
            attributes[object]?["priority"] = Int(min(1,max(0,priority)).bitPattern)
        case "resume", "suspend", "cancel":
            // NSURLSessionTaskState: running 0, suspended 1, canceling 2, completed 3.
            guard state < 2 else { return true }
            if selector == "cancel" {
                task["state"] = 2
            } else if selector == "suspend" {
                task["suspensions",default:0] += 1
                task["state"] = 1
            } else {
                guard state == 1 else { return true }
                task["suspensions",default:1] -= 1
                if task["suspensions"] == 0 { task["state"] = 0 }
            }
            if task["state"] != 1, task["queued"] != 1 {
                let queue = attributes[session]?["delegateQueue"] ?? 0
                try enqueueDataTask(object,queue:queue)
                task["queued"] = 1
            }
            attributes[object] = task
        default: return false
        }
        return true
    }

    // Files never leave the guest store. Only a launch with explicit host
    // permissions may forward a network request when its queued task runs.
    private func readTaskData(_ request:GuestRequest) throws -> (data:Int,response:Int,code:Int) {
        let ref = request.url
        let url = collection.urls[ref]
        let path:String
        if let file = collection.filePaths[ref] { path = file }
        else if let url, url.isFileURL, url.host?.isEmpty != false { path = url.path }
        else {
            switch url?.scheme?.lowercased() {
            case "http", "https":
                guard let url else { return (0,0,-1000) }
                return try readHTTP(request,url:url)
            case nil: return (0,0,-1000)
            default: return (0,0,-1002)
            }
        }
        guard path.hasPrefix("/App/"), !path.split(separator:"/").contains("..") else { return (0,0,-1102) }
        guard let bytes = collection.files[path] else { return (0,0,-1100) }
        let data = try make("NSData")
        collection.data[data] = bytes
        let response = try make("NSURLResponse")
        attributes[response] = ["URL":ref,"expectedContentLength":bytes.count]
        return (data,response,0)
    }

    func completeDataTask(_ task:Int) throws {
        guard let info = attributes[task], info["queued"] == 1, info["state"] != 3,
              let session = info["session"], let request = collection.requests[info["currentRequest"] ?? 0]
        else { return }
        if info["state"] == 0, info["paced"] == nil, info["response"] == nil,
           let url = collection.urls[request.url], let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http",
           !network.hosts.contains(url.host?.lowercased() ?? "") || (request.method == "POST" && !network.allowPOST),
           try postponeDeniedTask(task,queue:attributes[session]?["delegateQueue"] ?? 0) {
            // Defer before readTaskData so no network attempt is duplicated.
            attributes[task]?["paced"] = 1
            return
        }
        attributes[task]?["queued"] = nil
        guard info["state"] != 1 else { return }
        let block = info["block"] ?? 0
        let delegate = attributes[session]?["delegate"] ?? 0
        func notify(_ name:String,_ value:Int) throws {
            guard delegate != 0, let cls = classIDs[type(delegate)],
                  let method = try inheritedMethod(cls,name,isClass:classes[delegate] != nil) else { return }
            try runBlockHelper(method,delegate,registerSelector(name),session,task,value)
        }
        var data = 0, response = info["response"] ?? 0, code = 0
        if info["state"] == 2 { code = -999 }
        else if response == 0 {
            (data,response,code) = try readTaskData(request)
            if response != 0 {
                let count = collection.data[data]?.count ?? 0
                attributes[task]?["response"] = response
                let expected = attributes[response]?["expectedContentLength"] ?? count
                attributes[task]?["countOfBytesExpectedToReceive"] = expected
                attributes[task]?["countOfBytesReceived"] = count
                let sent = attributes[response]?["bytesSent"] ?? 0
                attributes[task]?["countOfBytesSent"] = sent
                if block == 0, count > 0 {
                    try notify("URLSession:dataTask:didReceiveData:",data)
                    // The delegate can suspend or cancel here. A later resume
                    // uses the response above and never delivers the data twice.
                    guard attributes[task]?["state"] == 0, attributes[task]?["queued"] != 1 else { return }
                }
            }
        }
        var failure = 0
        if code != 0 {
            let domain = try make("NSString")
            stringValues[domain] = "NSURLErrorDomain"
            failure = try make("NSError")
            attributes[failure] = ["domain":domain,"code":code]
            attributes[task]?["error"] = failure
        }
        // Publish terminal state before invoking arbitrary guest callbacks.
        attributes[task]?["state"] = 3
        attributes[task]?["block"] = nil
        attributes[task]?["entry"] = nil
        if block == 0 {
            try notify("URLSession:task:didCompleteWithError:",failure)
        } else {
            do {
                try runBlockHelper(info["entry"] ?? 0,block,data,response,failure)
            } catch {
                try? releaseCopiedBlock(block)
                throw error
            }
            try releaseCopiedBlock(block)
        }
    }
}
