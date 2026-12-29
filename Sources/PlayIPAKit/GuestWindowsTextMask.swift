#if os(Windows)
import Foundation
import typealias WinSDK.BITMAPINFO
import typealias WinSDK.XFORM
import func WinSDK.CreateCompatibleDC
import func WinSDK.DeleteDC
import func WinSDK.CreateDIBSection
import func WinSDK.SelectObject
import func WinSDK.CreateFontW
import func WinSDK.DeleteObject
import func WinSDK.SetBkMode
import func WinSDK.SetTextColor
import func WinSDK.SetTextAlign
import func WinSDK.SetGraphicsMode
import func WinSDK.SetWorldTransform
import func WinSDK.TextOutW
import func WinSDK.GdiFlush

extension UIKitGuest {
    // Draw a real system face in an offscreen, top-down DIB. GDI does not
    // provide Core Text's font matching or shaping. The guest compositor
    // supplies color, alpha, clipping and blend mode after this coverage pass.
    func windowsLineMask(_ text:Int,_ start:Int,_ length:Int,_ canvas:GuestArtwork.Canvas,
                         _ x:Double,_ y:Double) throws -> [UInt8] {
        let w = canvas.image.width, h = canvas.image.height
        let state = canvas.state, scale = canvas.renderer.format.scale, m = canvas.textMatrix
        guard (1...4000).contains(w), (1...4000).contains(h), w*h <= 4_194_304,
              w == canvas.renderer.width, h == canvas.renderer.height,
              scale.isFinite, scale > 0, m.count == 6, m.allSatisfy({ $0.isFinite }),
              let source = stringValues[text], source.utf8.count <= 65536,
              start >= 0, start <= source.utf16.count, (0...8192).contains(length),
              length <= source.utf16.count-start else { throw Stop("Windows の文字描画範囲が不正です") }
        var units = Array(source.utf16.dropFirst(start).prefix(length))
        while let last = units.last, last == 10 || last == 13 || last == 0x2028 || last == 0x2029 {
            units.removeLast()
        }
        if units.isEmpty { return [UInt8](repeating:0,count:w*h) }
        guard !(0xdc00...0xdfff).contains(units[0]),
              !(0xd800...0xdbff).contains(units[units.count-1]) else {
            throw Stop("UTF-16 文字の途中で分割されています")
        }

        let runs = guestTextRuns(text)
        func fontID(_ style:Int) -> Int { collection.dictionaries[style]?["sNSFont"] ?? 0 }
        let font = fontID(runs.last(where:{ $0.start <= start })?.style ?? 0)
        for run in runs where run.start > start && run.start < start+units.count {
            guard fontID(run.style) == font else { throw Stop("Windows の混合フォント描画には未対応です") }
        }
        let fields = font == 0 ? nil : attributes[font]
        let size = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["size"] ?? Int(17.0.bitPattern)))
        let weight = Double(bitPattern:UInt64(truncatingIfNeeded:fields?["weight"] ?? 0))
        guard font == 0 || type(font) == "UIFont", size > 0, size <= 4096, weight.isFinite else {
            throw Stop("文字描画用のフォントが不正です")
        }

        // x and y already specify the text baseline. GDI's logical y-axis
        // points down, so negate its second basis vector before applying CTM.
        let sx = state.sx*scale, sy = state.sy*scale
        let a = sx*m[0]*size, b = sy*m[1]*size, c = -sx*m[2]*size, d = -sy*m[3]*size
        let tx = scale*state.x+sx*x, ty = scale*state.y+sy*y
        guard abs(tx) <= 1e7, abs(ty) <= 1e7, [a,b,c,d].allSatisfy({ abs($0) <= 4096 }) else {
            throw Stop("Windows の文字描画変換が範囲外です")
        }
        if a*d == b*c { return [UInt8](repeating:0,count:w*h) }
        let em = max(1,hypot(c,d).rounded())
        var transform = XFORM()
        transform.eM11 = Float(a/em)
        transform.eM12 = Float(b/em)
        transform.eM21 = Float(c/em)
        transform.eM22 = Float(d/em)
        transform.eDx = Float(tx)
        transform.eDy = Float(ty)

        guard let dc = CreateCompatibleDC(nil) else { throw Stop("Windows の描画先を作成できません") }
        defer { DeleteDC(dc) }
        var info = BITMAPINFO()
        info.bmiHeader.biSize = UInt32(MemoryLayout.size(ofValue:info.bmiHeader))
        info.bmiHeader.biWidth = Int32(w)
        info.bmiHeader.biHeight = -Int32(h)
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        var bytes:UnsafeMutableRawPointer?
        guard let bitmap = CreateDIBSection(dc,&info,0,&bytes,nil,0) else { throw Stop("文字マスクの作成に失敗しました") }
        defer { DeleteObject(bitmap) }
        guard let bytes, let previous = SelectObject(dc,bitmap) else { throw Stop("文字マスクの選択に失敗しました") }
        defer { SelectObject(dc,previous) }

        let face = Array("Segoe UI".utf16)+[0]
        let heavy = Int32(min(900,max(100,(400+weight*750).rounded())))
        let italic:UInt32 = fields?["italic"] == 1 ? 1 : 0
        let quality:UInt32 = state.antialias && state.allowsAntialias ? 4 : 3
        let selected = face.withUnsafeBufferPointer {
            CreateFontW(-Int32(em),0,0,0,heavy,italic,0,0,1,0,0,quality,0,$0.baseAddress)
        }
        guard let selected else { throw Stop("Windows のフォントを作成できません") }
        defer { DeleteObject(selected) }
        guard let old = SelectObject(dc,selected) else { throw Stop("Windows のフォントを選択できません") }
        defer { SelectObject(dc,old) }

        // Transparent background, baseline alignment and grayscale antialiasing.
        guard SetBkMode(dc,1) != 0, SetTextAlign(dc,24) != UInt32.max,
              SetTextColor(dc,0x00ffffff) != UInt32.max, SetGraphicsMode(dc,2) != 0,
              SetWorldTransform(dc,&transform) else { throw Stop("Windows の文字描画設定が不正です") }
        let rgb = bytes.bindMemory(to:UInt8.self,capacity:w*h*4)
        rgb.initialize(repeating:0,count:w*h*4)
        let ok = units.withUnsafeBufferPointer { TextOutW(dc,0,0,$0.baseAddress,Int32($0.count)) }
        guard GdiFlush(), ok else { throw Stop("Windows の文字描画に失敗しました") }
        // BGRX's last byte is undefined. White on black yields the coverage.
        return (0..<(w*h)).map { rgb[$0*4] }
    }
}
#endif
