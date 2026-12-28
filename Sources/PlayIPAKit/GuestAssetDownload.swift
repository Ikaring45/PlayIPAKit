import Foundation

extension UIKitGuest {
    // Only this guest owns the identifier, configuration and queue. No host
    // background session is registered and no previous host tasks are visible.
    func assetDownloadCall(_ selector:String,_ session:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "sessionWithConfiguration:assetDownloadDelegate:delegateQueue:":
            guard type(arg) == "NSURLSessionConfiguration",
                  let identifier = attributes[arg]?["identifier"], identifier != 0 else {
                throw Stop("アセットの取得にはバックグラウンド構成が必要です")
            }
            let name = try text(identifier)
            guard !name.isEmpty, name.utf8.count <= 1024 else { throw Stop("不正なセッション識別子です") }
            if let active = assetSessions[name] {
                cpu.x[0] = active
                return true
            }
            let delegate = cpu.x[3]
            var queue = cpu.x[4]
            if queue == 0 {
                queue = try make("NSOperationQueue")
                attributes[queue] = ["limit":1]
            } else if type(queue) != "NSOperationQueue" {
                throw Stop("アセットの通知先には操作キューが必要です")
            }
            _ = try configurationCall("copy",arg,0)
            let copy = cpu.x[0]
            let result = try make("AVAssetDownloadURLSession")
            attributes[result] = ["delegate":delegate,"delegateQueue":queue,"configuration":copy]
            assetSessions[name] = result
            cpu.x[0] = result
        case "configuration","delegate","delegateQueue","sessionDescription":
            return try urlSessionCall(selector,session,"AVAssetDownloadURLSession",arg)
        case "setSessionDescription:":
            attributes[session,default:[:]]["sessionDescription"] = try arg == 0 ? nil : modelText(text(arg))
        case "getTasksWithCompletionHandler:":
            guard attributes[session]?["invalidated"] == nil else { throw Stop("無効なアセットセッションです") }
            return try urlSessionCall(selector,session,"AVAssetDownloadURLSession",arg)
        case "getAllTasksWithCompletionHandler:":
            guard attributes[session]?["invalidated"] == nil, let queue = attributes[session]?["delegateQueue"],
                  arg != 0 else { throw Stop("無効なアセットセッションまたは完了処理です") }
            // Transfers are rejected below, so a live guest session owns no
            // download tasks. An empty array is distinct from a nil result.
            let snapshot = try make("NSArray")
            collection.arrays[snapshot] = []
            try enqueueOperation(arg,queue:queue,argument:snapshot)
            cpu.x[0] = 0
        case "finishTasksAndInvalidate","invalidateAndCancel":
            guard attributes[session]?["invalidated"] == nil else { cpu.x[0] = 0; return true }
            guard let config = attributes[session]?["configuration"],
                  let identifier = attributes[config]?["identifier"],
                  let queue = attributes[session]?["delegateQueue"] else { throw Stop("不正なアセットセッションです") }
            let name = try text(identifier)
            // Queue the final delegate message after all previously submitted
            // callbacks. The old session must not unregister a later one.
            try enqueueDataTask(session,queue:queue)
            attributes[session]?["invalidated"] = 1
            if assetSessions[name] == session { assetSessions[name] = nil }
            cpu.x[0] = 0
        case "sharedSession","sessionWithConfiguration:","sessionWithConfiguration:delegate:delegateQueue:":
            throw Stop("アセット専用のセッション作成が必要です")
        default:
            if selector.hasPrefix("assetDownloadTask") || selector.hasPrefix("aggregateAssetDownloadTask") ||
               selector.hasPrefix("dataTask") || selector.hasPrefix("downloadTask") ||
               selector.hasPrefix("uploadTask") || selector.hasPrefix("streamTask") || selector.hasPrefix("webSocketTask") {
                throw Stop("アセットのバックグラウンド転送は未対応です")
            }
            return false
        }
        return true
    }

    func completeAssetInvalidation(_ session:Int) throws {
        guard attributes[session]?["invalidated"] == 1, let delegate = attributes[session]?["delegate"] else { return }
        defer { attributes[session]?["delegate"] = nil }
        let name = "URLSession:didBecomeInvalidWithError:"
        guard delegate != 0, let cls = classIDs[type(delegate)],
              let entry = try inheritedMethod(cls,name,isClass:classes[delegate] != nil) else { return }
        try runBlockHelper(entry,delegate,registerSelector(name),session,0)
    }
}
