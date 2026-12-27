import Foundation

struct GuestPicture {
    let bytes:Data
    let width:Int, height:Int
    let scale:Double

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
