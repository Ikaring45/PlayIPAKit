import Foundation

struct GuestRunDraw {
    let ordinal:Int, glyphs:Range<Int>, style:Int
    var first:Int, length:Int
    var x = 0.0, y = 0.0
}

extension UIKitGuest {
    // Only code reached through CTRunDraw, CTLineDraw or CTFrameDraw can add pixels.
    // Measuring a string or storing it on a node never publishes a label.
    func drawGuestText(_ id:Int,_ context:Int,frame:Bool,run:GuestRunDraw? = nil) throws {
        guard let canvas = artwork.active.last, canvas.context == context,
              let ref = attributes[id] else { throw Stop("文字の描画先がありません") }
        let lines:[Int], dx:Double, dy:Double
        if frame {
            guard type(id) == "CTFrame", let list = ref["lines"], let rows = collection.arrays[list],
                  let path = ref["path"] else { throw Stop("文字フレームが不正です") }
            lines = rows
            let rect = try textFrameRect(path)
            dx = Double(rect.minX)
            dy = Double(rect.minY)
        } else {
            guard type(id) == "CTLine" else { throw Stop("文字行が不正です") }
            lines = [id]
            dx = Double(canvas.textPosition.x)
            dy = Double(canvas.textPosition.y)
        }
        let w = canvas.image.width, h = canvas.image.height, state = canvas.state
        guard state.mask == nil || state.mask?.count == w*h,
              [dx,dy,state.sx,state.sy,state.x,state.y].allSatisfy({ $0.isFinite }),
              var solid = GuestRaster(width:1,height:1) else { throw Stop("文字描画の変換が不正です") }
        for line in lines {
            guard let fields = attributes[line], let text = fields["text"],
                  let lineStart = fields["start"], let lineLength = fields["length"] else { throw Stop("文字行が不正です") }
            let first = run?.first ?? lineStart, count = run?.length ?? lineLength
            if count == 0 { continue }
            func value(_ key:String) -> Double {
                Double(bitPattern:UInt64(truncatingIfNeeded:fields[key] ?? 0))
            }
            let matrix = canvas.textMatrix
            let rx = run?.x ?? 0, ry = run?.y ?? 0
            let x = dx + (frame ? value("originX") : matrix[0]*rx + matrix[2]*ry)
            let y = dy + (frame ? value("originY") : matrix[1]*rx + matrix[3]*ry)
            let runs = run == nil ? guestTextRuns(text) : []
            var colors = Set<Int>()
            if let run { colors.insert(collection.dictionaries[run.style]?["sNSColor"] ?? 0) }
            for (i,run) in runs.enumerated() where run.start < first+count {
                if i+1 == runs.count || runs[i+1].start > first {
                    colors.insert(collection.dictionaries[run.style]?["sNSColor"] ?? 0)
                }
            }
            guard colors.count == 1, let color = colors.first else { throw Stop("一行内の複数の文字色には未対応です") }
            solid.pixels = try color == 0 ? state.fill : rgbaBytes(color)
            guard solid.pixels.count == 4 else { throw Stop("文字描画の色が不正です") }
            try consumePixels(w*h)
            #if canImport(CoreText)
            var coverage = try appleLineMask(text,lineStart,lineLength,canvas,x,y,run:run)
            #elseif os(Windows)
            var coverage = try windowsLineMask(text,first,count,canvas,x,y)
            #else
            var coverage = [UInt8]()
            #endif
            guard coverage.count == w*h else { throw Stop("文字の描画マスクを取得できません") }
            if let clip = state.mask {
                for i in coverage.indices { coverage[i] = UInt8((Int(coverage[i])*Int(clip[i])+127)/255) }
            }
            canvas.image.draw(solid,rect:[0,0,Double(w),Double(h)],alpha:state.alpha,blend:state.blend,mask:coverage)
            if !frame && run == nil {
                let advance = value("width")
                canvas.textPosition = CGPoint(x:x+canvas.textMatrix[0]*advance,y:y+canvas.textMatrix[1]*advance)
            }
        }
    }
}
