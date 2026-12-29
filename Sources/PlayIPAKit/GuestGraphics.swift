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
            var fillChannels = 1
            var fill:[UInt8] = [0,0,0,255]
            var stroke:[UInt8] = [0,0,0,255]
            var blend = 0
            var antialias = true, allowsAntialias = true
            var interpolation = 0
            var x = 0.0, y = 0.0, sx = 1.0, sy = 1.0
            var mask:[UInt8]?
        }
        let context:Int, renderer:Renderer
        var image:GuestRaster
        var state = State()
        // Quartz text state is independent of the saved graphics state.
        var textPosition = CGPoint.zero
        var textMatrix = [1.0,0,0,1,0,0]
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

    func consumePixels(_ count:Int) throws {
        guard count > 0, count <= artwork.remainingPixels else { throw Stop("描画ピクセル数の上限") }
        artwork.remainingPixels -= count
    }

    func rgbaBytes(_ color:Int) throws -> [UInt8] {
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
                            rect:[Double],alpha:Double,mode:Int? = nil,quartz:Bool = false,clip:Bool = false) throws {
        let state = canvas.state
        var pixels = [state.x+rect[0]*state.sx,state.y+rect[1]*state.sy,
                      rect[2]*state.sx,rect[3]*state.sy].map { $0*canvas.renderer.format.scale }
        if state.sx < 0 { pixels[0] += pixels[2]; pixels[2] = -pixels[2] }
        if state.sy < 0 { pixels[1] += pixels[3]; pixels[3] = -pixels[3] }
        guard pixels.allSatisfy({ $0.isFinite }), alpha.isFinite else { throw Stop("描画座標または不透明度が不正です") }
        try consumePixels(canvas.image.width*canvas.image.height)
        let blend = mode ?? canvas.state.blend
        guard [0,16,17,18,20,22,23].contains(blend) else {
            throw Stop("未対応の画像ブレンドモード " + String(blend))
        }
        let flipY = quartz != (state.sy < 0)
        if clip {
            guard var coverage = GuestRaster(width:canvas.image.width,height:canvas.image.height) else {
                throw Stop("描画マスクのサイズが不正です")
            }
            coverage.draw(source,rect:pixels,alpha:1,flipX:state.sx < 0,flipY:flipY,mask:state.mask,
                          antialias:!quartz && state.antialias && state.allowsAntialias,
                          interpolation:state.interpolation)
            canvas.state.mask = stride(from:3,to:coverage.pixels.count,by:4).map { coverage.pixels[$0] }
            return
        }
        canvas.image.draw(source,rect:pixels,alpha:state.alpha*max(0,min(alpha,1)),blend:blend,
                          flipX:state.sx < 0,flipY:flipY,mask:state.mask,
                          antialias:state.antialias && state.allowsAntialias,interpolation:state.interpolation)
    }

    private func fillRect(_ canvas:GuestArtwork.Canvas) throws {
        guard var fill = GuestRaster(width:1,height:1) else { throw Stop("塗りつぶしに失敗") }
        fill.pixels = canvas.state.fill
        try drawRaster(fill,in:canvas,rect:(0..<4).map(graphicsValue),alpha:1)
    }

    private func beginCanvas(_ renderer:GuestArtwork.Renderer,legacy:Bool) throws -> GuestArtwork.Canvas {
        guard artwork.active.count < 4 else { throw Stop("画像描画の入れ子の上限") }
        try consumePixels(renderer.width * renderer.height)
        guard let bitmap = GuestRaster(width:renderer.width,height:renderer.height) else {
            throw Stop("描画領域が不正です")
        }
        let context = try make(legacy ? "CGContext" : "UIGraphicsImageRendererContext")
        let canvas = GuestArtwork.Canvas(context,renderer,bitmap)
        artwork.active.append(canvas)
        return canvas
    }

    private func drawingSettings(_ format:GuestArtwork.Format) throws -> GuestArtwork.Renderer {
        let size = [graphicsValue(0),graphicsValue(1)]
        let extent = size.map { ceil($0*format.scale) }
        guard format.scale.isFinite, (0.01...128).contains(format.scale),
              size.allSatisfy({ $0.isFinite && $0 > 0 }),
              extent.allSatisfy({(1...4000).contains($0)}), extent[0]*extent[1] <= 4_194_304 else {
            throw Stop("画像描画サイズが不正または上限を超えています")
        }
        return .init(size:size,width:Int(extent[0]),height:Int(extent[1]),format:format)
    }

    private func renderActions(_ renderer:GuestArtwork.Renderer,drawing:Int,
                               completion:Int = 0) throws -> GuestArtwork.Canvas {
        let outer = artwork.active
        let canvas = try beginCanvas(renderer,legacy:false)
        defer { artwork.active = outer }
        // Both blocks run synchronously with the same current context. The
        // completion block may obtain its own snapshot using currentImage.
        func invoke(_ block:Int) throws {
            guard block > 0, block <= Int.max-24 else { throw Stop("描画ブロックが不正です") }
            let entry = try cpu.read(block+16,8)
            try runBlockHelper(entry,block,canvas.context)
            guard artwork.active.last === canvas else { throw Stop("描画コンテキストが閉じられていません") }
        }
        try invoke(drawing)
        if completion != 0 { try invoke(completion) }
        return canvas
    }

    func graphicsFunction(_ symbol:String,_ id:Int) throws {
        if symbol == "_CGImageGetWidth" || symbol == "_CGImageGetHeight" {
            guard let image = pictures[id] else { throw Stop("CGImage がありません") }
            cpu.x[0] = symbol == "_CGImageGetWidth" ? image.width : image.height
            return
        }
        if symbol == "_UIGraphicsBeginImageContextWithOptions" || symbol == "_UIGraphicsBeginImageContext" {
            let options = symbol.hasSuffix("WithOptions")
            let scale = options ? graphicsValue(2) : 1
            let format = GuestArtwork.Format(scale:scale == 0 ? 3 : scale,opaque:options && id & 255 != 0)
            _ = try beginCanvas(drawingSettings(format),legacy:true)
            return
        }
        if symbol == "_UIGraphicsGetImageFromCurrentImageContext" || symbol == "_UIGraphicsEndImageContext" {
            guard let canvas = artwork.active.last, type(canvas.context) == "CGContext" else {
                throw Stop("ビットマップコンテキストがありません")
            }
            if symbol == "_UIGraphicsEndImageContext" { artwork.active.removeLast() }
            else { cpu.x[0] = try registerPicture(canvas.image,scale:canvas.renderer.format.scale) }
            return
        }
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
        guard let canvas = artwork.active.last, id == canvas.context || symbol.hasPrefix("_UIRectFill") else {
            throw Stop("アクティブな描画コンテキストがありません")
        }
        switch symbol {
        case "_CGContextSetTextPosition":
            let x = graphicsValue(0), y = graphicsValue(1)
            guard x.isFinite, y.isFinite else { throw Stop("文字の描画位置が不正です") }
            canvas.textPosition = CGPoint(x:x,y:y)
        case "_CGContextGetTextPosition":
            graphicsResult([Double(canvas.textPosition.x),Double(canvas.textPosition.y)])
        case "_CGContextSetTextMatrix":
            let base = cpu.x[1]
            guard base > 0, base <= Int.max-48 else { throw Stop("文字の変換行列が不正です") }
            let matrix = try (0..<6).map { Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(base+8*$0,8))) }
            guard matrix.allSatisfy({ $0.isFinite }) else { throw Stop("文字の変換行列が不正です") }
            canvas.textMatrix = matrix
        case "_CGContextGetTextMatrix":
            for (i,v) in canvas.textMatrix.enumerated() {
                try cpu.write(cpu.x[8] &+ (i*8),Int(truncatingIfNeeded:v.bitPattern),8)
            }
        case "_CGContextGetCTM":
            // UIKit image contexts start at the upper left. Report the
            // complete user-to-device transform in the ARM64 indirect result.
            let s = canvas.state, scale = canvas.renderer.format.scale
            let matrix = [s.sx*scale, 0.0, 0.0, -s.sy*scale, s.x*scale,
                          Double(canvas.renderer.height)-s.y*scale]
            guard matrix.allSatisfy({ $0.isFinite }) else { throw Stop("描画変換が不正です") }
            for (i,value) in matrix.enumerated() {
                try cpu.write(cpu.x[8] &+ (i*8),Int(truncatingIfNeeded:value.bitPattern),8)
            }
        case "_CGContextSetShouldAntialias": canvas.state.antialias = cpu.x[1] & 255 != 0
        case "_CGContextSetInterpolationQuality":
            let quality = cpu.x[1] & 0xffffffff
            guard (0...4).contains(quality) else { throw Stop("補間品質が不正です") }
            canvas.state.interpolation = quality
        case "_CGContextGetInterpolationQuality": cpu.x[0] = canvas.state.interpolation
        case "_CGContextSetAllowsAntialiasing": canvas.state.allowsAntialias = cpu.x[1] & 255 != 0
        case "_CGContextTranslateCTM","_CGContextScaleCTM":
            let x = graphicsValue(0), y = graphicsValue(1)
            guard x.isFinite, y.isFinite else { throw Stop("描画変換が不正です") }
            if symbol == "_CGContextScaleCTM" {
                canvas.state.sx *= x; canvas.state.sy *= y
            } else {
                canvas.state.x += x*canvas.state.sx; canvas.state.y += y*canvas.state.sy
            }
        case "_CGContextGetClipBoundingBox":
            // Masks use top-left raster coordinates. Return their covered
            // pixel bounds in the current user space, even after a CTM change.
            let state = canvas.state, scale = canvas.renderer.format.scale
            let w = canvas.image.width, h = canvas.image.height
            var left = 0, top = 0, right = w, bottom = h
            if let mask = state.mask {
                guard mask.count == w*h else { throw Stop("描画マスクの寸法が不正です") }
                try consumePixels(w*h)
                left = w
                top = h
                right = 0
                bottom = 0
                for i in mask.indices where mask[i] != 0 {
                    let x = i % w, y = i / w
                    left = min(left,x)
                    top = min(top,y)
                    right = max(right,x+1)
                    bottom = max(bottom,y+1)
                }
            }
            guard left < right, top < bottom, state.sx != 0, state.sy != 0 else {
                graphicsResult([0,0,0,0])
                return
            }
            let x0 = (Double(left)/scale-state.x)/state.sx
            let x1 = (Double(right)/scale-state.x)/state.sx
            let y0 = (Double(top)/scale-state.y)/state.sy
            let y1 = (Double(bottom)/scale-state.y)/state.sy
            let rect = [min(x0,x1),min(y0,y1),abs(x1-x0),abs(y1-y0)]
            guard rect.allSatisfy({ $0.isFinite }) else { throw Stop("描画変換が不正です") }
            graphicsResult(rect)
        case "_CGContextClipToRect":
            guard var solid = GuestRaster(width:1,height:1) else { throw Stop("描画マスクの作成に失敗") }
            solid.pixels = [255,255,255,255]
            var rect = (0..<4).map(graphicsValue)
            for i in 0..<2 where rect[i+2] < 0 {
                rect[i] += rect[i+2]
                rect[i+2] = -rect[i+2]
            }
            try drawRaster(solid,in:canvas,rect:rect,alpha:1,clip:true)
        case "_CGContextClipToMask","_CGContextDrawImage":
            guard let picture = pictures[cpu.x[1]] else { throw Stop("描画対象 CGImage がありません") }
            try consumePixels(picture.width*picture.height)
            guard let source = GuestRaster(png:picture.bytes) else { throw Stop("未対応の描画マスクです") }
            try drawRaster(source,in:canvas,rect:(0..<4).map(graphicsValue),alpha:1,quartz:true,
                           clip:symbol == "_CGContextClipToMask")
        case "_CGContextSetFillColorSpace":
            let space = cpu.x[1]
            guard type(space) == "CGColorSpace", let channels = attributes[space]?["colorChannels"],
                  channels == 1 || channels == 3 else { throw Stop("不明な塗りつぶし色空間") }
            canvas.state.fillChannels = channels
            canvas.state.fill = [0,0,0,255]
        case "_CGContextSetFillColor":
            let p = cpu.x[1], count = canvas.state.fillChannels
            guard p != 0 else { throw Stop("塗りつぶし色の成分がありません") }
            let bytes = try (0...count).map { i -> UInt8 in
                let value = Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(p &+ i*8,8)))
                guard value.isFinite else { throw Stop("塗りつぶし色が不正です") }
                return UInt8((min(1,max(0,value))*255).rounded())
            }
            canvas.state.fill = count == 1 ? [bytes[0],bytes[0],bytes[0],bytes[1]] : bytes
        case "_CGContextSetRGBFillColor","_CGContextSetGrayFillColor",
             "_CGContextSetRGBStrokeColor","_CGContextSetGrayStrokeColor":
            let indices = symbol.contains("RGB") ? [0,1,2,3] : [0,0,0,1]
            let values = indices.map(graphicsValue)
            guard values.allSatisfy({$0.isFinite}) else { throw Stop("塗りつぶし色が不正です") }
            let bytes = values.map { UInt8((min(1,max(0,$0))*255).rounded()) }
            if symbol.contains("Stroke") { canvas.state.stroke = bytes }
            else {
                canvas.state.fillChannels = symbol.contains("RGB") ? 3 : 1
                canvas.state.fill = bytes
            }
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
        case "_CGContextSetFillColorWithColor":
            canvas.state.fill = try rgbaBytes(cpu.x[1])
            let space = attributes[cpu.x[1]]?["colorSpace"] ?? 0
            canvas.state.fillChannels = attributes[space]?["colorChannels"] == 1 ? 1 : 3
        case "_CGContextSetStrokeColorWithColor": canvas.state.stroke = try rgbaBytes(cpu.x[1])
        case "_CGContextSetBlendMode": canvas.state.blend = cpu.x[1] & 0xffffffff
        case "_UIRectFillUsingBlendMode":
            let previous = canvas.state.blend
            defer { canvas.state.blend = previous }
            canvas.state.blend = id & 0xffffffff
            try fillRect(canvas)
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
                var format = GuestArtwork.Format()
                if selector.hasSuffix("format:"), arg != 0 {
                    guard type(arg) == "UIGraphicsImageRendererFormat" else { throw Stop("画像フォーマットが不正です") }
                    format = artwork.formats[arg] ?? format
                }
                artwork.renderers[id] = try drawingSettings(format)
                cpu.x[0] = id
            case "format","imageWithActions:","PNGDataWithActions:","runDrawingActions:completionActions:error:":
                guard let renderer = artwork.renderers[id] else { throw Stop("未初期化の画像レンダラー") }
                if selector == "format" { cpu.x[0] = try formatObject(renderer.format) }
                else if selector == "runDrawingActions:completionActions:error:" {
                    let completion = cpu.x[3], errorOut = cpu.x[4]
                    _ = try renderActions(renderer,drawing:arg,completion:completion)
                    if errorOut != 0 { try cpu.write(errorOut,0,8) }
                    cpu.x[0] = 1
                } else {
                    let canvas = try renderActions(renderer,drawing:arg)
                    let result = try registerPicture(canvas.image,scale:renderer.format.scale)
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
        if ["setFill","setStroke","set"].contains(selector), let canvas = artwork.active.last {
            let bytes = try rgbaBytes(id)
            if selector != "setStroke" {
                canvas.state.fillChannels = 3
                canvas.state.fill = bytes
            }
            if selector != "setFill" { canvas.state.stroke = bytes }
            return true
        }
        guard kind == "UIImage", let picture = pictures[id] else { return false }
        switch selector {
        case "imageRendererFormat": cpu.x[0] = try formatObject(.init(scale:picture.scale))
        case "drawInRect:", "drawInRect:blendMode:alpha:", "drawAtPoint:", "drawAtPoint:blendMode:alpha:":
            guard let canvas = artwork.active.last else { throw Stop("画像描画のコンテキストがありません") }
            let blending = selector.hasSuffix("blendMode:alpha:")
            let point = selector.hasPrefix("drawAtPoint:")
            let width = Double(picture.width)/picture.scale, height = Double(picture.height)/picture.scale
            let rect = point ? [graphicsValue(0),graphicsValue(1),width,height] : (0..<4).map(graphicsValue)
            try consumePixels(picture.width*picture.height)
            guard let source = GuestRaster(png:picture.bytes) else { throw Stop("描画元 PNG が未対応です") }
            try drawRaster(source,in:canvas,rect:rect,alpha:blending ? graphicsValue(point ? 2 : 4) : 1,
                           mode:blending ? arg & 0xffffffff : nil)
        case "CGImage": cpu.x[0] = id
        case "imageWithTintColor:", "imageWithTintColor:renderingMode:":
            let color = try rgbaBytes(arg)
            try consumePixels(picture.width*picture.height)
            guard var tinted = GuestRaster(png:picture.bytes) else { throw Stop("着色元 PNG が未対応です") }
            for offset in stride(from:0,to:tinted.pixels.count,by:4) {
                for i in 0..<3 { tinted.pixels[offset+i] = color[i] }
                tinted.pixels[offset+3] = UInt8((Int(tinted.pixels[offset+3])*Int(color[3])+127)/255)
            }
            let ref = try registerPicture(tinted,scale:picture.scale)
            attributes[ref,default:[:]]["flipsRTL"] = attributes[id]?["flipsRTL"]
            attributes[ref,default:[:]]["renderingMode"] = selector.hasSuffix("renderingMode:") ? cpu.x[3] : (attributes[id]?["renderingMode"] ?? 0)
            cpu.x[0] = ref
        case "renderingMode": cpu.x[0] = attributes[id]?["renderingMode"] ?? 0
        case "imageWithRenderingMode:":
            let ref = try make("UIImage")
            pictures[ref] = picture
            attributes[ref,default:[:]]["flipsRTL"] = attributes[id]?["flipsRTL"]
            attributes[ref,default:[:]]["renderingMode"] = arg
            cpu.x[0] = ref
        default: return false
        }
        return true
    }
}
