import Foundation

extension UIKitGuest {
    // The configuration is captured when the session is created. Its getter
    // also returns a copy, so later edits do not change in-flight requests.
    func urlSessionCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "NSHTTPURLResponse" {
            switch selector {
            case "statusCode","allHeaderFields":
                cpu.x[0] = attributes[id]?[selector] ?? 0
                return true
            case "valueForHTTPHeaderField:":
                let key = "s" + (try text(arg)).lowercased()
                let fields = attributes[id]?["allHeaderFields"] ?? 0
                cpu.x[0] = collection.dictionaries[fields]?.first {
                    $0.key.first == "s" && $0.key.lowercased() == key
                }?.value ?? 0
                return true
            default: break
            }
        }
        if kind == "NSURLResponse" || kind == "NSHTTPURLResponse" {
            switch selector {
            case "URL","expectedContentLength","textEncodingName","MIMEType","suggestedFilename":
                cpu.x[0] = attributes[id]?[selector] ?? (selector == "expectedContentLength" ? -1 : 0)
            case "copy", "copyWithZone:": cpu.x[0] = id
            default: return false
            }
            return true
        }
        switch selector {
        case "sharedSession","sessionWithConfiguration:","sessionWithConfiguration:delegate:delegateQueue:":
            let shared = selector == "sharedSession", custom = selector.hasSuffix("delegateQueue:")
            if shared && collection.sharedSession != 0 { cpu.x[0] = collection.sharedSession; return true }
            let delegate = custom ? cpu.x[3] : 0
            var queue = custom ? cpu.x[4] : 0
            if queue == 0 {
                queue = try make("NSOperationQueue")
                _ = try foundation("setMaxConcurrentOperationCount:",queue,"NSOperationQueue",1)
            }
            if shared { _ = try configurationCall("defaultSessionConfiguration",0,0) }
            else {
                guard type(arg) == "NSURLSessionConfiguration" else { throw Stop("セッション構成がありません") }
                _ = try configurationCall("copy",arg,0)
            }
            let config = cpu.x[0]
            let session = try make("NSURLSession")
            attributes[session] = ["delegate":delegate,"delegateQueue":queue,"configuration":config]
            if shared { collection.sharedSession = session }
            cpu.x[0] = session
        case "getTasksWithCompletionHandler:", "getAllTasksWithCompletionHandler:":
            guard let queue = attributes[id]?["delegateQueue"], arg != 0 else {
                throw Stop("セッションの完了処理がありません")
            }
            let active = attributes.compactMap { ref,info -> Int? in
                guard info["session"] == id, info["state"] != 3, type(ref) == "NSURLSessionDataTask" else { return nil }
                return ref
            }.sorted()
            guard collection.entries + active.count <= cpu.objectLimit*8 else { throw Stop("タスク一覧の上限") }
            let data = try make("NSArray")
            collection.arrays[data] = active
            collection.entries += active.count
            var additional:(Int,Int)?
            if selector == "getTasksWithCompletionHandler:" {
                let uploads = try make("NSArray"), downloads = try make("NSArray")
                collection.arrays[uploads] = []
                collection.arrays[downloads] = []
                additional = (uploads,downloads)
            }
            try enqueueOperation(arg,queue:queue,argument:data,additional:additional)
            cpu.x[0] = 0
        case "delegate", "delegateQueue", "sessionDescription": cpu.x[0] = attributes[id]?[selector] ?? 0
        case "setSessionDescription:": attributes[id,default:[:]]["sessionDescription"] = arg
        case "configuration":
            guard let config = attributes[id]?["configuration"] else { throw Stop("セッション構成がありません") }
            _ = try configurationCall("copy",config,0)
        case "finishTasksAndInvalidate","invalidateAndCancel":
            if id != collection.sharedSession {
                attributes[id,default:[:]]["invalidated"] = 1
                if selector == "invalidateAndCancel" {
                    let tasks = attributes.compactMap { $0.value["session"] == id ? $0.key : nil }
                    for task in tasks.sorted() where type(task) == "NSURLSessionDataTask" {
                        _ = try dataTaskCall("cancel",task,"NSURLSessionDataTask",0)
                    }
                }
            }
        default: return false
        }
        return true
    }
}
