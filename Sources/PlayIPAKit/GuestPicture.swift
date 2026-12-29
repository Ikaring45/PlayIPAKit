import Foundation

struct GuestPicture:Equatable {
    let bytes:Data
    let width:Int, height:Int
    let scale:Double
    var frames:[GuestPicture] = []
    var duration:Double = 0

    func frameIndex(elapsed:Double) -> Int {
        guard frames.count > 1, elapsed.isFinite, elapsed > 0,
              duration.isFinite, duration > 0 else { return 0 }
        let fraction = elapsed.truncatingRemainder(dividingBy:duration)/duration
        return min(frames.count-1,Int(fraction*Double(frames.count)))
    }

    init?(_ data:Data,scale:Double) {
        guard scale.isFinite, (0.01...128).contains(scale), (33...4<<20).contains(data.count),
              data.prefix(16).elementsEqual([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]),
              data.suffix(12).elementsEqual([0,0,0,0,73,69,78,68,174,66,96,130]) else { return nil }
        func dimension(_ i:Int) -> Int { data.dropFirst(i).prefix(4).reduce(0) { ($0 << 8) | Int($1) } }
        width = dimension(16)
        height = dimension(20)
        guard (1...4000).contains(width), (1...4000).contains(height) else { return nil }
        bytes = data
        self.scale = scale
    }
}

extension UIKitGuest {
    struct PictureLayout:Equatable {
        var cap = [Int](repeating:0,count:4)
        var alignment = [Int](repeating:0,count:4)
        var resizingMode = 0
    }
    func dataAssetMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "initWithName:", "initWithName:bundle:":
            let bundle = selector == "initWithName:" ? 0 : cpu.x[3]
            let name = try text(arg)
            guard !name.isEmpty, name.utf8.count <= 255, !name.contains("\\"), !name.contains("\0"),
                  name.split(separator:"/",omittingEmptySubsequences:false).allSatisfy({
                      !$0.isEmpty && $0 != "." && $0 != ".."
                  }) else { cpu.x[0] = 0; return true }
            var prefix = ""
            if bundle != 0 && bundle != mainBundle {
                guard type(bundle) == "NSBundle", let last = collection.filePaths[bundle]?.split(separator:"/").last,
                      last.hasSuffix(".bundle") else { cpu.x[0] = 0; return true }
                prefix = String(last)
            }
            let key = prefix+"/Assets.car"
            if let bytes = collection.bundles[key], attemptedCatalogs.insert(key).inserted {
                catalogs[key] = GuestCatalog(bytes)
            }
            guard let entry = catalogs[key]?.dataAsset(named:name) else { cpu.x[0] = 0; return true }
            guard entry.data.count <= cpu.remainingTransfer else { throw Stop("データアセットの転送上限") }
            cpu.remainingTransfer -= entry.data.count
            let data = try make("NSData")
            collection.data[data] = entry.data
            let label = try modelText(name)
            let uti = try modelText(entry.typeIdentifier ?? "public.data")
            attributes[id,default:[:]]["name"] = label
            attributes[id]?["data"] = data
            attributes[id]?["typeIdentifier"] = uti
            cpu.x[0] = id
        case "name", "data", "typeIdentifier": cpu.x[0] = attributes[id]?[selector] ?? 0
        case "copy", "copyWithZone:": cpu.x[0] = id
        default: return false
        }
        return true
    }

    private func namedPicture(_ key:Int,_ bundle:Int) throws -> Int {
        let name = try text(key)
        guard !name.isEmpty, name.utf8.count <= 255, !name.contains("\\"), !name.contains("\0"),
              name.split(separator:"/",omittingEmptySubsequences:false).allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".."
              }) else { return 0 }
        var prefix = ""
        if bundle != 0 && bundle != mainBundle {
            guard let last = collection.filePaths[bundle]?.split(separator:"/").last,
                  last.hasSuffix(".bundle") else { return 0 }
            prefix = String(last)
        }
        let stem = name.lowercased().hasSuffix(".png") ? String(name.dropLast(4)) : name
        // An asset name can contain namespace components. It is never a path
        // to open or a way to cross the current bundle's resource boundary.
        let catalogKey = prefix+"/Assets.car"
        if let data = collection.bundles[catalogKey] {
            let lookup = catalogKey+"\0"+stem
            if let result = namedImages[lookup] { return result }
            if attemptedCatalogs.insert(catalogKey).inserted {
                catalogs[catalogKey] = GuestCatalog(data)
            }
            if let entry = catalogs[catalogKey]?.image(stem) {
                let ref = try registerPicture(entry.raster,scale:entry.scale)
                namedImages[lookup] = ref
                return ref
            }
        }
        guard !stem.contains("/") else { return 0 }
        let explicit = stem.hasSuffix("@3x") || stem.hasSuffix("@2x") || stem.hasSuffix("@1x")
        for suffix in explicit ? [""] : ["@3x","@2x","","@1x"] {
            let base = stem + suffix
            let path = prefix + "/" + base + (name.hasSuffix(".PNG") ? ".PNG" : ".png")
            if let image = namedImages[path] { return image }
            let scale:Double = base.hasSuffix("@3x") ? 3 : base.hasSuffix("@2x") ? 2 : 1
            if let bytes = collection.bundles[path], let image = GuestPicture(bytes,scale:scale) {
                let ref = try make("UIImage")
                pictures[ref] = image
                namedImages[path] = ref
                return ref
            }
        }
        return 0
    }

    func pictureCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        switch (kind,selector) {
        case ("UIImage","isEqual:"):
            if id == arg { cpu.x[0] = 1; return true }
            guard type(arg) == "UIImage", let lhs = pictures[id], let rhs = pictures[arg] else {
                cpu.x[0] = 0
                return true
            }
            let sameLayout = (pictureLayouts[id] ?? PictureLayout()) == (pictureLayouts[arg] ?? PictureLayout())
            let sameFlags = ["renderingMode","flipsRTL"].allSatisfy {
                (attributes[id]?[$0] ?? 0) == (attributes[arg]?[$0] ?? 0)
            }
            cpu.x[0] = sameLayout && sameFlags && lhs == rhs ? 1 : 0
        case ("UIImage","hash"):
            cpu.x[0] = pictures[id]?.bytes.hashValue ?? id
        case ("UIImage","imageFlippedForRightToLeftLayoutDirection"):
            // The current guest trait environment is left-to-right. Preserve
            // the pixels and mark the derived image for automatic mirroring.
            if attributes[id]?["flipsRTL"] == 1 { cpu.x[0] = id; return true }
            let ref = try make("UIImage")
            pictures[ref] = pictures[id]
            pictureLayouts[ref] = pictureLayouts[id]
            attributes[ref] = attributes[id] ?? [:]
            attributes[ref]?["flipsRTL"] = 1
            cpu.x[0] = ref
        case ("UIImage","flipsForRightToLeftLayoutDirection"):
            cpu.x[0] = attributes[id]?["flipsRTL"] ?? 0
        case ("UIImage","animatedImageWithImages:duration:"):
            let duration = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard duration.isFinite, duration > 0, duration <= 86400,
                  let refs = collection.arrays[arg], (1...256).contains(refs.count),
                  var animation = pictures[refs[0]] else { cpu.x[0] = 0; return true }
            var frames = [GuestPicture]()
            for ref in refs {
                guard let frame = pictures[ref], frame.frames.isEmpty,
                      frame.width == animation.width, frame.height == animation.height,
                      frame.scale == animation.scale else { cpu.x[0] = 0; return true }
                frames.append(frame)
            }
            let result = try make("UIImage"), array = try make("NSArray")
            collection.arrays[array] = refs
            attributes[result,default:[:]]["images"] = array
            animation.frames = frames
            animation.duration = duration
            pictures[result] = animation
            cpu.x[0] = result
        case ("UIImage","images"): cpu.x[0] = attributes[id]?["images"] ?? 0
        case ("UIImage","duration"):
            cpu.fp[0] = Int(truncatingIfNeeded:(pictures[id]?.duration ?? 0).bitPattern)
            cpu.fpHigh[0] = 0
        case ("UIImage","imageWithCGImage:"), ("UIImage","imageWithCGImage:scale:orientation:"),
             ("UIImage","initWithCGImage:"), ("UIImage","initWithCGImage:scale:orientation:"):
            let options = selector.hasSuffix("orientation:")
            guard let original = pictures[arg] else { cpu.x[0] = 0; return true }
            guard !options || cpu.x[3] == 0 else { throw Stop("未対応の CGImage の向き") }
            let scale = options ? Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])) : 1
            guard let result = GuestPicture(original.bytes,scale:scale) else { cpu.x[0] = 0; return true }
            let ref = try selector.hasPrefix("init") ? id : make("UIImage")
            pictures[ref] = result
            cpu.x[0] = ref
        case ("UIImage","imageOrientation"):
            guard pictures[id] != nil else { return false }
            cpu.x[0] = 0 // All accepted guest images are upright.
        case ("UIImage","capInsets"), ("UIImage","alignmentRectInsets"):
            let layout = pictureLayouts[id] ?? PictureLayout()
            let edges = selector == "capInsets" ? layout.cap : layout.alignment
            for i in 0..<4 { cpu.fp[i] = edges[i]; cpu.fpHigh[i] = 0 }
        case ("UIImage","resizingMode"): cpu.x[0] = pictureLayouts[id]?.resizingMode ?? 0
        case ("UIImage","resizableImageWithCapInsets:"), ("UIImage","resizableImageWithCapInsets:resizingMode:"),
             ("UIImage","imageWithAlignmentRectInsets:"):
            let edges = Array(cpu.fp.prefix(4))
            guard let image = pictures[id],
                  edges.allSatisfy({ Double(bitPattern:UInt64(truncatingIfNeeded:$0)).isFinite }) else {
                throw Stop("画像余白が不正です")
            }
            var layout = pictureLayouts[id] ?? PictureLayout()
            if selector == "imageWithAlignmentRectInsets:" { layout.alignment = edges }
            else {
                layout.cap = edges
                layout.resizingMode = selector.hasSuffix("resizingMode:") ? arg : 0
            }
            let ref = try make("UIImage")
            pictures[ref] = image
            pictureLayouts[ref] = layout
            attributes[ref,default:[:]]["renderingMode"] = attributes[id]?["renderingMode"]
            cpu.x[0] = ref
        case ("UIImage","imageNamed:"), ("UIImage","imageNamed:inBundle:compatibleWithTraitCollection:"):
            cpu.x[0] = try namedPicture(arg,selector == "imageNamed:" ? 0 : cpu.x[3])
        case ("UIImage","imageWithData:"), ("UIImage","imageWithData:scale:"),
             ("UIImage","initWithData:"), ("UIImage","initWithData:scale:"):
            let scale = selector.hasSuffix("scale:") ? Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])) : 1
            guard let bytes = collection.data[arg], let picture = GuestPicture(bytes,scale:scale) else { cpu.x[0] = 0; return true }
            let ref = try selector.hasPrefix("init") ? id : make("UIImage")
            pictures[ref] = picture
            cpu.x[0] = ref
        case ("UIImage","size"), ("UIImage","scale"):
            guard let image = pictures[id] else { return false }
            let width = selector == "scale" ? image.scale : Double(image.width)/image.scale
            cpu.fp[0] = Int(width.bitPattern)
            cpu.fpHigh[0] = 0
            if selector == "size" {
                cpu.fp[1] = Int((Double(image.height)/image.scale).bitPattern)
                cpu.fpHigh[1] = 0
            }
        case ("UIImage","copy"), ("UIImage","copyWithZone:"): cpu.x[0] = id
        case ("UIImageView","image"): cpu.x[0] = attributes[id]?["image"] ?? 0
        case ("UIImageView","initWithImage:"), ("UIImageView","setImage:"):
            guard arg == 0 || pictures[arg] != nil else { throw Stop("未知の画像です") }
            attributes[id,default:[:]]["image"] = arg
            if selector == "initWithImage:" {
                if let image = pictures[arg] {
                    viewFrames[id] = [0,0,Double(image.width)/image.scale,Double(image.height)/image.scale]
                }
                cpu.x[0] = id
            }
            labels[id,default:GuestLabel()].rect = viewFrames[id] ?? [0,0,0,0]
        default: return false
        }
        return true
    }
}
