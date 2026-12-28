import Foundation

// Per-interpreter model of an output-only route. No access to host audio
// session controls, inputs, volume, device names or notification services.
struct GuestAudio {
    var session = 0, route = 0, speaker = 0, inputs = 0, outputs = 0
    var strings = [String:Int]()
    var category = "AVAudioSessionCategorySoloAmbient"
    var mode = "AVAudioSessionModeDefault"
    var options = 0
    var active = false
    var commandCenter = 0
    var commands = [String:Int]()
    var commandTargets = [Int:[(target:Int,action:String,block:Int)]]()
}

extension UIKitGuest {
    // Imported NSString constants are symbolic guest references, not inline
    // CFString records. The virtual output and the SDK constant share a value.
    func audioConstant(_ symbol:String) -> String? {
        guard symbol.hasPrefix("_AVAudioSession") else { return nil }
        switch symbol {
        case "_AVAudioSessionPortBuiltInSpeaker": return "Speaker"
        case "_AVAudioSessionPortHeadphones": return "Headphones"
        case "_AVAudioSessionPortBuiltInReceiver": return "Receiver"
        case "_AVAudioSessionPortBuiltInMic": return "MicrophoneBuiltIn"
        default:
            if symbol.hasPrefix("_AVAudioSessionPort") || symbol.hasPrefix("_AVAudioSessionCategory") ||
               symbol.hasPrefix("_AVAudioSessionMode") || symbol.hasSuffix("Notification") ||
               symbol.hasSuffix("Key") { return String(symbol.dropFirst()) }
            return nil
        }
    }
    private func audioString(_ name:String) throws -> Int {
        if let existing = audio.strings[name] { return existing }
        let value = try make("NSString")
        audio.strings[name] = value
        stringValues[value] = name
        return value
    }

    private func audioName(_ ref:Int) -> String? {
        if let symbol = image.imports[ref], symbol.hasPrefix("_AVAudioSession") {
            return String(symbol.dropFirst())
        }
        return stringValues[ref]
    }

    // Remote commands model registration only. Guest callbacks are never
    // registered with the device's media controls or invoked by host events.
    func remoteCommand(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "MPRemoteCommandCenter", selector == "sharedCommandCenter" {
            if audio.commandCenter == 0 { audio.commandCenter = try make(kind) }
            cpu.x[0] = audio.commandCenter
            return true
        }
        if id == audio.commandCenter && id != 0 {
            let name:String
            switch selector {
            case "playCommand","pauseCommand","stopCommand","togglePlayPauseCommand",
                 "nextTrackCommand","previousTrackCommand": name = "MPRemoteCommand"
            case "skipForwardCommand","skipBackwardCommand": name = "MPSkipIntervalCommand"
            case "seekForwardCommand","seekBackwardCommand": name = "MPSeekCommand"
            case "changePlaybackPositionCommand": name = "MPChangePlaybackPositionCommand"
            case "changePlaybackRateCommand": name = "MPChangePlaybackRateCommand"
            case "likeCommand","dislikeCommand","bookmarkCommand": name = "MPFeedbackCommand"
            case "changeRepeatModeCommand": name = "MPChangeRepeatModeCommand"
            case "changeShuffleModeCommand": name = "MPChangeShuffleModeCommand"
            case "ratingCommand": name = "MPRatingCommand"
            default: return false
            }
            if audio.commands[selector] == nil { audio.commands[selector] = try make(name) }
            cpu.x[0] = audio.commands[selector] ?? 0
            return true
        }
        guard audio.commands.values.contains(id) else { return false }
        switch selector {
        case "setEnabled:": attributes[id,default:[:]]["enabled"] = arg & 1
        case "isEnabled": cpu.x[0] = attributes[id]?["enabled"] ?? 1
        case "addTarget:action:","addTargetWithHandler:":
            guard arg != 0, (audio.commandTargets[id]?.count ?? 0) < 128 else { throw Stop("再生操作の登録上限") }
            if selector == "addTargetWithHandler:" {
                let token = try make("MPRemoteCommandTarget")
                let (_,block) = try copyGuestBlock(arg)
                audio.commandTargets[id,default:[]].append((token,"",block))
                cpu.x[0] = token
            } else {
                let action = try selectorName(cpu.x[3])
                audio.commandTargets[id,default:[]].append((arg,action,0))
            }
        case "removeTarget:","removeTarget:action:":
            let action = try selector == "removeTarget:" || cpu.x[3] == 0 ? nil : selectorName(cpu.x[3])
            let removed = (audio.commandTargets[id] ?? []).filter {
                (arg == 0 || $0.target == arg) && (action == nil || $0.action == action)
            }
            audio.commandTargets[id]?.removeAll {
                (arg == 0 || $0.target == arg) && (action == nil || $0.action == action)
            }
            for item in removed where item.block != 0 { try releaseCopiedBlock(item.block) }
        case "setPreferredIntervals:" where kind == "MPSkipIntervalCommand":
            if type(arg) == "NSConstantArray" { _ = try foundation("count",arg,"NSConstantArray",0) }
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)),
                  let values = collection.arrays[arg], values.count <= 128,
                  collection.entries + values.count <= cpu.objectLimit*8 else { throw Stop("スキップ間隔の配列が不正です") }
            for number in values {
                let value = try collection.floating[number] ?? Double(numberValue(number) ?? 0)
                guard value.isFinite && value > 0 else { throw Stop("スキップ間隔が不正です") }
            }
            let list = try make("NSArray")
            collection.arrays[list] = values
            collection.entries += values.count
            attributes[id,default:[:]]["preferredIntervals"] = list
        case "preferredIntervals" where kind == "MPSkipIntervalCommand":
            cpu.x[0] = attributes[id]?["preferredIntervals"] ?? 0
        default: return false
        }
        return true
    }

    func audioCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "AVRouteDetector" {
            // The emulated output route is the sole local speaker. Enabling
            // the detector never initiates discovery on the host network.
            switch selector {
            case "setRouteDetectionEnabled:": attributes[id,default:[:]]["routeDetection"] = arg & 1
            case "isRouteDetectionEnabled","routeDetectionEnabled":
                cpu.x[0] = attributes[id]?["routeDetection"] ?? 0
            case "multipleRoutesDetected": cpu.x[0] = 0
            default: return false
            }
            return true
        }
        if kind == "AVAudioSession" && selector == "sharedInstance" {
            if audio.session == 0 {
                audio.session = try make("AVAudioSession")
                audio.route = try make("AVAudioSessionRouteDescription")
                audio.speaker = try make("AVAudioSessionPortDescription")
                audio.inputs = try make("NSArray")
                audio.outputs = try make("NSArray")
                collection.arrays[audio.inputs] = []
                collection.arrays[audio.outputs] = [audio.speaker]
            }
            cpu.x[0] = audio.session
            return true
        }
        guard audio.session != 0 else { return false }
        if id == audio.route {
            switch selector {
            case "inputs": cpu.x[0] = audio.inputs
            case "outputs": cpu.x[0] = audio.outputs
            default: return false
            }
            return true
        }
        if id == audio.speaker {
            switch selector {
            case "portType": cpu.x[0] = try audioString("Speaker")
            case "portName": cpu.x[0] = try audioString("Speaker")
            case "UID": cpu.x[0] = try audioString("GuestSpeaker")
            case "hasHardwareVoiceCallProcessing": cpu.x[0] = 0
            default: return false
            }
            return true
        }
        guard id == audio.session else { return false }
        switch selector {
        case "currentRoute": cpu.x[0] = audio.route
        case "availableInputs": cpu.x[0] = audio.inputs
        case "isInputAvailable", "inputAvailable", "isOtherAudioPlaying", "otherAudioPlaying",
             "secondaryAudioShouldBeSilencedHint", "inputNumberOfChannels",
             "maximumInputNumberOfChannels", "routeSharingPolicy": cpu.x[0] = 0
        case "outputNumberOfChannels","maximumOutputNumberOfChannels": cpu.x[0] = 2
        case "outputVolume":
            cpu.fp[0] = Int(Float(1).bitPattern)
            cpu.fpHigh[0] = 0
        case "sampleRate", "IOBufferDuration":
            cpu.fp[0] = Int((selector == "sampleRate" ? 48000.0 : 256.0/48000.0).bitPattern)
            cpu.fpHigh[0] = 0
        case "category": cpu.x[0] = try audioString(audio.category)
        case "categoryOptions": cpu.x[0] = audio.options
        case "mode": cpu.x[0] = try audioString(audio.mode)
        case "setActive:error:", "setActive:withOptions:error:":
            audio.active = arg & 255 != 0
            cpu.x[0] = 1
        case "setCategory:error:", "setCategory:withOptions:error:", "setCategory:mode:options:error:",
             "setMode:error:":
            let modeOnly = selector == "setMode:error:"
            let withMode = selector == "setCategory:mode:options:error:"
            let category = modeOnly ? audio.category : audioName(arg)
            let mode = modeOnly ? audioName(arg) : withMode ? audioName(cpu.x[3]) : audio.mode
            guard let category, let mode,
                  ["AVAudioSessionCategorySoloAmbient","AVAudioSessionCategoryAmbient",
                   "AVAudioSessionCategoryPlayback"].contains(category),
                  ["AVAudioSessionModeDefault","AVAudioSessionModeMoviePlayback",
                   "AVAudioSessionModeSpokenAudio"].contains(mode) else {
                cpu.x[0] = 0
                return true
            }
            audio.category = category
            audio.mode = mode
            if !modeOnly {
                audio.options = withMode ? cpu.x[4] : selector.contains("withOptions:") ? cpu.x[3] : 0
            }
            cpu.x[0] = 1
        default: return false
        }
        return true
    }
}
