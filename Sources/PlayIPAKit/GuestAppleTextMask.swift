#if canImport(CoreText)
import Foundation
import CoreGraphics
import CoreText

extension UIKitGuest {
    // Render the native line into a separate 8-bit coverage bitmap. The guest
    // renderer applies its own color, alpha, clip mask and blend mode once.
    func appleLineMask(_ text:Int,_ start:Int,_ length:Int,_ canvas:GuestArtwork.Canvas,
                       _ x:Double,_ y:Double,run:GuestRunDraw? = nil) throws -> [UInt8] {
        let w = canvas.image.width, h = canvas.image.height
        let state = canvas.state, scale = canvas.renderer.format.scale, matrix = canvas.textMatrix
        guard (1...4000).contains(w), (1...4000).contains(h), w*h <= 4_194_304,
              w == canvas.renderer.width, h == canvas.renderer.height,
              scale.isFinite, scale > 0, x.isFinite, y.isFinite,
              matrix.count == 6, matrix.allSatisfy({ $0.isFinite })
        else { throw Stop("Core Text の描画領域または文字変換が不正です") }
        let sx = scale*state.sx, sy = -scale*state.sy
        let tx = scale*state.x, ty = Double(h)-scale*state.y
        guard sx.isFinite, sy.isFinite, tx.isFinite, ty.isFinite else { throw Stop("Core Text の描画変換が不正です") }

        let line = try appleNativeLine(text,start,length)
        var mask = [UInt8](repeating:0,count:w*h)
        try mask.withUnsafeMutableBytes { (bytes:UnsafeMutableRawBufferPointer) in
            guard let data = bytes.baseAddress,
                  let context = CGContext(data:data,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                          space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
            else { throw Stop("Core Text の文字マスクを作成できません") }
            // Quartz maps the top row of bitmap memory to the upper device
            // edge. Match the guest CTM here without reversing the bytes again.
            context.concatenate(CGAffineTransform(a:CGFloat(sx),b:0,c:0,d:CGFloat(sy),tx:CGFloat(tx),ty:CGFloat(ty)))
            context.setAllowsAntialiasing(state.allowsAntialias)
            context.setShouldAntialias(state.antialias)
            context.setTextDrawingMode(.fill)
            context.setFillColor(gray:1,alpha:1)
            context.textMatrix = CGAffineTransform(a:CGFloat(matrix[0]),b:CGFloat(matrix[1]),
                                                   c:CGFloat(matrix[2]),d:CGFloat(matrix[3]),
                                                   tx:CGFloat(matrix[4]),ty:CGFloat(matrix[5]))
            context.textPosition = CGPoint(x:CGFloat(x),y:CGFloat(y))
            if let run {
                // Keep native shaping and visual order, including ligatures
                // and RTL. A CTRun retains its offset within the original line.
                let runs = CTLineGetGlyphRuns(line)
                guard run.ordinal >= 0, run.ordinal < CFArrayGetCount(runs),
                      let ref = CFArrayGetValueAtIndex(runs,run.ordinal) else { throw Stop("グリフ区間がありません") }
                let native = Unmanaged<CTRun>.fromOpaque(ref).takeUnretainedValue()
                guard run.glyphs.upperBound <= CTRunGetGlyphCount(native) else { throw Stop("グリフの範囲外") }
                CTRunDraw(native,context,CFRange(location:run.glyphs.lowerBound,length:run.glyphs.count))
            } else {
                CTLineDraw(line,context)
            }
            context.flush()
        }
        return mask
    }
}
#endif
