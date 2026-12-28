import Foundation
#if canImport(VideoToolbox)
import VideoToolbox
#endif

// A render request, not a claim that a decoder has opened the media.
struct GuestVideo {
    let player:Int
    let item:Int
    let bytes:Data
    let rate:Float
    let muted:Bool
    let volume:Float
    let gravity:String
}

extension UIKitGuest {
    // Only the codec fourCC crosses this boundary. No session or output is
    // created by a capability query.
    static func hardwareDecodeAvailable(_ codec:UInt32) -> Bool {
        #if canImport(VideoToolbox)
        return VTIsHardwareDecodeSupported(codec)
        #else
        return false
        #endif
    }

    // Resolve only guest file handles. Never pass a guest path or URL to a
    // host player. The renderer validates the bytes before opening the media.
    private func videoSource(_ item:Int) -> (bytes:Data?,error:Int) {
        guard item != 0 else { return (nil,0) }
        let asset = attributes[item]?["asset"] ?? 0
        let url = attributes[asset]?["URL"] ?? 0
        guard let path = collection.filePaths[url] else {
            switch collection.urls[url]?.scheme?.lowercased() {
            case "http","https": return (nil,-1009)
            case nil: return (nil,-1000)
            default: return (nil,-1002)
            }
        }
        guard path.hasPrefix("/App/"), !path.split(separator:"/").contains("..") else { return (nil,-1102) }
        guard let bytes = collection.files[path] else { return (nil,-1100) }
        guard !bytes.isEmpty else { return (nil,-1016) }
        return (bytes,0)
    }

    private func videoError(_ item:Int,_ code:Int) throws -> Int {
        guard code != 0 else { return 0 }
        if let cached = attributes[item]?["error"], attributes[cached]?["code"] == code { return cached }
        let domain = try make("NSString")
        stringValues[domain] = "NSURLErrorDomain"
        let error = try make("NSError")
        attributes[error] = ["domain":domain,"code":code]
        attributes[item,default:[:]]["error"] = error
        return error
    }

    private func videoFloat(_ player:Int,_ key:String) -> Float {
        let bits = attributes[player]?[key] ?? Int(Float(key == "rate" ? 0 : 1).bitPattern)
        return Float(bitPattern:UInt32(truncatingIfNeeded:bits))
    }

    private func videoGravity(_ layer:Int) -> String {
        stringValues[attributes[layer]?["videoGravity"] ?? 0] ?? "resizeAspect"
    }

    func videoForLayer(_ layer:Int) throws -> GuestVideo? {
        guard let player = attributes[layer]?["player"], player != 0,
              let item = attributes[player]?["currentItem"], let bytes = videoSource(item).bytes else { return nil }
        return GuestVideo(player:player,item:item,bytes:bytes,rate:videoFloat(player,"rate"),
                          muted:attributes[player]?["muted"] == 1,volume:videoFloat(player,"volume"),
                          gravity:videoGravity(layer))
    }

    func videoCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        func makeAsset(_ url:Int,receiver:Int? = nil) throws -> Int {
            guard url != 0, collection.filePaths[url] != nil || collection.urls[url] != nil else {
                throw Stop("動画の URL が不正です")
            }
            let asset = try receiver ?? make("AVURLAsset")
            attributes[asset,default:[:]]["URL"] = url
            return asset
        }
        func makeItem(_ asset:Int,receiver:Int? = nil) throws -> Int {
            guard type(asset) == "AVURLAsset" || type(asset) == "AVAsset",
                  attributes[asset]?["URL"] != nil else { throw Stop("未対応の動画アセットです") }
            let item = try receiver ?? make("AVPlayerItem")
            attributes[item,default:[:]]["asset"] = asset
            return item
        }
        func replace(_ player:Int,_ item:Int) throws {
            guard item == 0 || type(item) == "AVPlayerItem" else { throw Stop("動画の再生項目が不正です") }
            attributes[player,default:[:]]["currentItem"] = item
            if videoSource(item).bytes == nil { attributes[player]?["rate"] = 0 }
        }
        func inputFloat() throws -> Float {
            let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("動画の設定値が不正です") }
            return value
        }
        func outputFloat(_ value:Float) {
            cpu.fp[0] = Int(value.bitPattern)
            cpu.fpHigh[0] = 0
        }
        func setGravity(_ value:String) throws {
            let gravity:String
            switch value {
            case "resize","AVLayerVideoGravityResize","_AVLayerVideoGravityResize": gravity = "resize"
            case "resizeAspect","AVLayerVideoGravityResizeAspect","_AVLayerVideoGravityResizeAspect": gravity = "resizeAspect"
            case "resizeAspectFill","AVLayerVideoGravityResizeAspectFill","_AVLayerVideoGravityResizeAspectFill": gravity = "resizeAspectFill"
            default: throw Stop("未対応の動画表示モードです")
            }
            if attributes[object]?["videoGravity"] != nil, videoGravity(object) == gravity { return }
            let ref = try make("NSString")
            stringValues[ref] = gravity
            attributes[object,default:[:]]["videoGravity"] = ref
        }
        switch kind {
        case "AVAsset","AVURLAsset":
            switch selector {
            case "assetWithURL:", "URLAssetWithURL:options:", "initWithURL:", "initWithURL:options:":
                guard !selector.hasSuffix("options:") || cpu.x[3] == 0 else {
                    throw Stop("動画アセットの追加オプションは未対応です")
                }
                cpu.x[0] = try makeAsset(arg,receiver:selector.hasPrefix("init") ? object : nil)
            case "URL": cpu.x[0] = attributes[object]?["URL"] ?? 0
            case "copy","copyWithZone:": cpu.x[0] = object
            default: return false
            }
        case "AVPlayerItem":
            switch selector {
            case "playerItemWithURL:", "initWithURL:", "playerItemWithAsset:", "initWithAsset:",
                 "playerItemWithAsset:automaticallyLoadedAssetKeys:", "initWithAsset:automaticallyLoadedAssetKeys:":
                guard !selector.hasSuffix("automaticallyLoadedAssetKeys:") || cpu.x[3] == 0 else {
                    throw Stop("動画アセットのキー自動読み込みは未対応です")
                }
                let asset = try selector.hasSuffix("URL:") ? makeAsset(arg) : arg
                cpu.x[0] = try makeItem(asset,receiver:selector.hasPrefix("init") ? object : nil)
            case "asset": cpu.x[0] = attributes[object]?["asset"] ?? 0
            case "status": cpu.x[0] = videoSource(object).error == 0 ? 0 : 2
            case "error": cpu.x[0] = try videoError(object,videoSource(object).error)
            case "isPlaybackLikelyToKeepUp", "isPlaybackBufferFull": cpu.x[0] = 0
            default: return false
            }
        case "AVPlayer":
            let item = attributes[object]?["currentItem"] ?? 0
            switch selector {
            // The virtual display currently exposes only an SDR surface.
            case "eligibleForHDRPlayback","isEligibleForHDRPlayback","availableHDRModes": cpu.x[0] = 0
            case "init": cpu.x[0] = object
            case "playerWithURL:", "initWithURL:", "playerWithPlayerItem:", "initWithPlayerItem:":
                let player = try selector.hasPrefix("init") ? object : make("AVPlayer")
                let source = try selector.hasSuffix("URL:") ? makeItem(makeAsset(arg)) : arg
                try replace(player,source)
                cpu.x[0] = player
            case "replaceCurrentItemWithPlayerItem:": try replace(object,arg)
            case "currentItem": cpu.x[0] = item
            case "status": cpu.x[0] = videoSource(item).error == 0 ? 0 : 2
            case "error": cpu.x[0] = try videoError(item,videoSource(item).error)
            case "play", "pause", "setRate:", "playImmediatelyAtRate:":
                let rate:Float
                if selector == "play" { rate = videoFloat(object,"defaultRate") }
                else if selector == "pause" { rate = 0 }
                else { rate = try inputFloat() }
                guard (0...4).contains(rate) else { throw Stop("動画の再生速度が範囲外です") }
                attributes[object,default:[:]]["rate"] = videoSource(item).bytes == nil ? 0 : Int(rate.bitPattern)
            case "rate": outputFloat(videoSource(item).bytes == nil ? 0 : videoFloat(object,"rate"))
            case "timeControlStatus":
                // A positive requested rate means waiting, not verified playback.
                cpu.x[0] = videoSource(item).bytes != nil && videoFloat(object,"rate") > 0 ? 1 : 0
            case "setDefaultRate:":
                let rate = try inputFloat()
                guard rate > 0, rate <= 4 else { throw Stop("動画の既定再生速度が不正です") }
                attributes[object,default:[:]]["defaultRate"] = Int(rate.bitPattern)
            case "setVolume:":
                let value = try inputFloat()
                attributes[object,default:[:]]["volume"] = Int(min(1,max(0,value)).bitPattern)
            case "volume","defaultRate": outputFloat(videoFloat(object,selector))
            case "setMuted:": attributes[object,default:[:]]["muted"] = arg & 1
            case "isMuted","muted": cpu.x[0] = attributes[object]?["muted"] ?? 0
            default: return false
            }
        case "AVPlayerLayer":
            switch selector {
            case "layer": cpu.x[0] = try make(kind)
            case "init": cpu.x[0] = object
            case "playerLayerWithPlayer:", "setPlayer:":
                guard arg == 0 || type(arg) == "AVPlayer" else { throw Stop("動画レイヤーのプレイヤーが不正です") }
                let layer = try selector == "setPlayer:" ? object : make(kind)
                attributes[layer,default:[:]]["player"] = arg
                if selector != "setPlayer:" { cpu.x[0] = layer }
            case "player": cpu.x[0] = attributes[object]?["player"] ?? 0
            case "setVideoGravity:":
                if let symbol = image.imports[arg], symbol.hasPrefix("_AVLayerVideoGravity") {
                    try setGravity(symbol)
                } else { try setGravity(text(arg)) }
            case "videoGravity":
                if attributes[object]?["videoGravity"] == nil { try setGravity("resizeAspect") }
                cpu.x[0] = attributes[object]?["videoGravity"] ?? 0
            case "isReadyForDisplay": cpu.x[0] = 0
            default: return false
            }
        default: return false
        }
        return true
    }
}
