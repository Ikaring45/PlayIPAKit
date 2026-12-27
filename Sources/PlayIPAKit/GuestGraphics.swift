import Foundation

struct GuestArtwork {
    struct Format {
        var scale = 3.0 // Guest UIScreen.scale
        var opaque = false
        var range = 0
    }

    struct Renderer {
        let size:[Double]
        let width:Int, height:Int
        let format:Format
    }

    final class Canvas {
        struct State {
            var alpha = 1.0
            var fill:[UInt8] = [0,0,0,255]
        }
        let context:Int, renderer:Renderer
        var image:GuestRaster
        var state = State()
        var stack = [State]()

        init(_ id:Int,_ settings:Renderer,_ surface:GuestRaster) {
            context = id
            renderer = settings
            image = surface
            if settings.format.opaque {
                for i in stride(from:3,to:image.pixels.count,by:4) { image.pixels[i] = 255 }
            }
        }
    }

    var formats = [Int:Format]()
    var renderers = [Int:Renderer]()
    var active = [Canvas]()
    var remainingBytes = 24 << 20
    var remainingPixels = 64 << 20
}

extension UIKitGuest {
    private func graphicsValue(_ index:Int) -> Double {
        Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[index]))
    }

    private func graphicsResult(_ values:[Double]) {
        for (i,value) in values.enumerated() {
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    private func formatObject(_ format:GuestArtwork.Format) throws -> Int {
        let id = try make("UIGraphicsImageRendererFormat")
        artwork.formats[id] = format
        return id
    }

    func registerPicture(_ raster:GuestRaster,scale:Double) throws -> Int {
        guard let bytes = raster.png(), bytes.count <= artwork.remainingBytes,
              let picture = GuestPicture(bytes,scale:scale) else { throw Stop("描画した画像の保存上限") }
        let id = try make("UIImage")
        artwork.remainingBytes -= bytes.count
        pictures[id] = picture
        return id
    }

    private func consumePixels(_ count:Int) throws {
        guard count > 0, count <= artwork.remainingPixels else { throw Stop("描画ピクセル数の上限") }
        artwork.remainingPixels -= count
    }

    private func rgbaBytes(_ color:Int) throws -> [UInt8] {
        let resolved = try resolvedColor(color)
        if let values = collection.rgba[resolved], values.count == 4, values.allSatisfy({$0.isFinite}) {
            return values.map { UInt8((min(1,max(0,$0))*255).rounded()) }
        }
        switch type(resolved) {
        case "whiteColor": return [255,255,255,255]
        case "blackColor": return [0,0,0,255]
        case "redColor": return [255,0,0,255]
        case "greenColor": return [0,255,0,255]
        case "blueColor": return [0,0,255,255]
        case "clearColor": return [0,0,0,0]
        default: throw Stop("描画色に変換できません")
        }
    }

    private func drawRaster(_ source:GuestRaster,in canvas:GuestArtwork.Canvas,
                            rect:[Double],alpha:Double) throws {
        let pixels = rect.map { $0*canvas.renderer.format.scale }
        guard pixels.allSatisfy({ $0.isFinite }), alpha.isFinite else { throw Stop("描画座標または不透明度が不正です") }
        try consumePixels(canvas.image.width*canvas.image.height)
        canvas.image.draw(source,rect:pixels,alpha:canvas.state.alpha*max(0,min(alpha,1)))
    }

    private func fillRect(_ canvas:GuestArtwork.Canvas) throws {
        guard var fill = GuestRaster(width:1,height:1) else { throw Stop("塗りつぶしに失敗") }
        fill.pixels = canvas.state.fill
        try drawRaster(fill,in:canvas,rect:(0..<4).map(graphicsValue),alpha:1)
    }

    private func imageAction(_ renderer:GuestArtwork.Renderer,block:Int) throws -> Int {
        guard block != 0, artwork.active.count < 4 else { throw Stop("画像描画ブロックまたは入れ子の上限") }
        let entry = try cpu.read(block &+ 16,8)
        try consumePixels(renderer.width * renderer.height)
        guard entry != 0, let bitmap = GuestRaster(width:renderer.width,height:renderer.height) else {
            throw Stop("描画領域が不正です")
        }
        let context = try make("UIGraphicsImageRendererContext")
        let canvas = GuestArtwork.Canvas(context,renderer,bitmap)
        artwork.active.append(canvas)
        defer { artwork.active.removeLast() }
        // UIKit invokes the nonescaping block synchronously. Preserve its
        // captured fields and restore the caller's CPU state on either path.
        try runBlockHelper(entry,block,context)
        return try registerPicture(canvas.image,scale:renderer.format.scale)
    }

    func graphicsFunction(_ symbol:String,_ id:Int) throws {
        if symbol == "_UIImagePNGRepresentation" {
            guard let picture = pictures[id] else { cpu.x[0] = 0; return }
            let result = try make("NSData")
            collection.data[result] = picture.bytes
            cpu.x[0] = result
            return
        }
        if symbol == "_UIGraphicsGetCurrentContext" {
            cpu.x[0] = artwork.active.last?.context ?? 0
            return
        }
        guard let canvas = artwork.active.last, id == canvas.context || symbol == "_UIRectFill" else {
            throw Stop("アクティブな描画コンテキストがありません")
        }
        switch symbol {
        case "_CGContextSaveGState":
            guard canvas.stack.count < 64 else { throw Stop("描画状態の保存上限") }
            canvas.stack.append(canvas.state)
        case "_CGContextRestoreGState":
            guard let previous = canvas.stack.popLast() else { throw Stop("描画状態がありません") }
            canvas.state = previous
        case "_CGContextSetAlpha":
            let value = graphicsValue(0)
            guard value.isFinite else { throw Stop("描画の不透明度が不正です") }
            canvas.state.alpha = min(1,max(0,value))
        case "_CGContextSetFillColorWithColor": canvas.state.fill = try rgbaBytes(cpu.x[1])
        case "_CGContextFillRect", "_UIRectFill": try fillRect(canvas)
        default: throw Stop("未対応の描画関数 " + symbol)
        }
    }

    func graphicsCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UIGraphicsImageRendererFormat" || kind == "UIGraphicsRendererFormat" {
            var format = artwork.formats[id] ?? GuestArtwork.Format()
            switch selector {
            case "preferredFormat", "defaultFormat": cpu.x[0] = try formatObject(.init())
            case "init": artwork.formats[id] = .init(); cpu.x[0] = id
            case "copy", "copyWithZone:": cpu.x[0] = try formatObject(format)
            case "scale": graphicsResult([format.scale])
            case "setScale:":
                let scale = graphicsValue(0)
                guard scale.isFinite, (0...128).contains(scale) else { throw Stop("画像倍率が不正です") }
                format.scale = scale == 0 ? GuestArtwork.Format().scale : scale
                artwork.formats[id] = format
            case "opaque", "isOpaque": cpu.x[0] = format.opaque ? 1 : 0
            case "setOpaque:": format.opaque = arg & 255 != 0; artwork.formats[id] = format
            case "preferredRange": cpu.x[0] = format.range
            case "setPreferredRange:": format.range = arg; artwork.formats[id] = format
            default: return false
            }
            return true
        }
        if kind == "UIGraphicsImageRenderer" {
            switch selector {
            case "preferredFormat", "defaultFormat": cpu.x[0] = try formatObject(.init())
            case "initWithSize:", "initWithSize:format:":
                let size = [graphicsValue(0),graphicsValue(1)]
                var format = GuestArtwork.Format()
                if selector.hasSuffix("format:"), arg != 0 {
                    guard type(arg) == "UIGraphicsImageRendererFormat" else { throw Stop("画像フォーマットが不正です") }
                    format = artwork.formats[arg] ?? format
                }
                let extent = size.map { ceil($0*format.scale) }
                guard size.allSatisfy({ $0.isFinite && $0 > 0 }),
                      extent.allSatisfy({(1...4000).contains($0)}), extent[0]*extent[1] <= 4_194_304 else {
                    throw Stop("画像描画サイズが不正または上限を超えています")
                }
                artwork.renderers[id] = .init(size:size,width:Int(extent[0]),height:Int(extent[1]),format:format)
                cpu.x[0] = id
            case "format","imageWithActions:","PNGDataWithActions:":
                guard let renderer = artwork.renderers[id] else { throw Stop("未初期化の画像レンダラー") }
                if selector == "format" { cpu.x[0] = try formatObject(renderer.format) }
                else {
                    let result = try imageAction(renderer,block:arg)
                    cpu.x[0] = result
                    if selector == "PNGDataWithActions:" { try graphicsFunction("_UIImagePNGRepresentation",result) }
                }
            default: return false
            }
            return true
        }
        if kind == "UIGraphicsImageRendererContext" || kind == "UIGraphicsRendererContext" {
            guard let canvas = artwork.active.last, canvas.context == id else { throw Stop("描画コンテキストの有効期間外です") }
            switch selector {
            case "CGContext": cpu.x[0] = id
            case "format": cpu.x[0] = try formatObject(canvas.renderer.format)
            case "currentImage": cpu.x[0] = try registerPicture(canvas.image,scale:canvas.renderer.format.scale)
            case "fillRect:": try fillRect(canvas)
            default: return false
            }
            return true
        }
        if selector == "setFill", let canvas = artwork.active.last {
            canvas.state.fill = try rgbaBytes(id)
            return true
        }
        guard kind == "UIImage", let picture = pictures[id] else { return false }
        switch selector {
        case "drawInRect:", "drawInRect:blendMode:alpha:", "drawAtPoint:", "drawAtPoint:blendMode:alpha:":
            guard let canvas = artwork.active.last else { throw Stop("画像描画のコンテキストがありません") }
            let blending = selector.hasSuffix("blendMode:alpha:")
            guard !blending || arg == 0 else { throw Stop("未対応の画像ブレンドモード") }
            let point = selector.hasPrefix("drawAtPoint:")
            let width = Double(picture.width)/picture.scale, height = Double(picture.height)/picture.scale
            let rect = point ? [graphicsValue(0),graphicsValue(1),width,height] : (0..<4).map(graphicsValue)
            try consumePixels(picture.width*picture.height)
            guard let source = GuestRaster(png:picture.bytes) else { throw Stop("描画元 PNG が未対応です") }
            try drawRaster(source,in:canvas,rect:rect,alpha:blending ? graphicsValue(point ? 2 : 4) : 1)
        case "imageWithTintColor:", "imageWithTintColor:renderingMode:":
            let color = try rgbaBytes(arg)
            try consumePixels(picture.width*picture.height)
            guard var tinted = GuestRaster(png:picture.bytes) else { throw Stop("着色元 PNG が未対応です") }
            for offset in stride(from:0,to:tinted.pixels.count,by:4) {
                for i in 0..<3 { tinted.pixels[offset+i] = color[i] }
                tinted.pixels[offset+3] = UInt8((Int(tinted.pixels[offset+3])*Int(color[3])+127)/255)
            }
            let ref = try registerPicture(tinted,scale:picture.scale)
            attributes[ref,default:[:]]["renderingMode"] = selector.hasSuffix("renderingMode:") ? cpu.x[3] : (attributes[id]?["renderingMode"] ?? 0)
            cpu.x[0] = ref
        case "renderingMode": cpu.x[0] = attributes[id]?["renderingMode"] ?? 0
        case "imageWithRenderingMode:":
            let ref = try make("UIImage")
            pictures[ref] = picture
            attributes[ref,default:[:]]["renderingMode"] = arg
            cpu.x[0] = ref
        default: return false
        }
        return true
    }
}
