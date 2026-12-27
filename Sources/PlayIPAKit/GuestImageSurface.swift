#if canImport(SwiftUI) && canImport(ImageIO)
import Foundation
import SwiftUI
import ImageIO

struct GuestImageSurface: View {
    let picture:GuestPicture
    let mode:Int

    var body:some View {
        if picture.frames.count >= 2, picture.duration.isFinite, picture.duration > 0 {
            GuestAnimatedImage(picture:picture,mode:mode)
        } else {
            GuestImageFrame(picture:picture,mode:mode)
        }
    }
}

private struct GuestAnimatedImage: View {
    let picture:GuestPicture
    let mode:Int
    @State private var start = Date()

    var body:some View {
        let interval = max(1.0/60.0,picture.duration/Double(picture.frames.count))
        TimelineView(.periodic(from:start,by:interval)) { tick in
            // Compute from the original start so skipped ticks never slow the loop.
            // Date subtraction can round a scheduled boundary slightly downward.
            let elapsed = max(0,tick.date.timeIntervalSince(start)) + 0.000001
            let index = picture.frameIndex(elapsed:elapsed)
            let frame = picture.frames.indices.contains(index) ? picture.frames[index] : picture
            GuestImageFrame(picture:frame,mode:mode).equatable()
        }
    }
}

private struct GuestImageFrame: View, Equatable {
    let picture:GuestPicture
    let mode:Int

    // Avoid decoding the same frame on unrelated view updates or repeated frames.
    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.mode == rhs.mode && lhs.picture.scale == rhs.picture.scale &&
            lhs.picture.width == rhs.picture.width && lhs.picture.height == rhs.picture.height &&
            lhs.picture.bytes == rhs.picture.bytes
    }

    private var image:Image? {
        // Inspect the encoded dimensions before asking ImageIO to decode pixels.
        guard (1...4000).contains(picture.width), (1...4000).contains(picture.height),
              picture.scale.isFinite, picture.scale > 0,
              (Double(max(picture.width,picture.height)) / picture.scale).isFinite,
              let source = CGImageSourceCreateWithData(picture.bytes as CFData,nil),
              CGImageSourceGetCount(source) > 0,
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
              (info[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue == picture.width,
              (info[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue == picture.height,
              let bitmap = CGImageSourceCreateImageAtIndex(source,0,nil),
              bitmap.width == picture.width, bitmap.height == picture.height else { return nil }
        let orientation:Image.Orientation
        switch (info[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue {
        case 2: orientation = .upMirrored
        case 3: orientation = .down
        case 4: orientation = .downMirrored
        case 5: orientation = .leftMirrored
        case 6: orientation = .right
        case 7: orientation = .rightMirrored
        case 8: orientation = .left
        default: orientation = .up
        }
        return Image(decorative:bitmap,scale:CGFloat(picture.scale),orientation:orientation)
    }

    var body:some View {
        if let image {
            switch mode {
            case 1: image.resizable().scaledToFit()
            case 2: image.resizable().scaledToFill()
            case 4: image.fixedSize()
            default: image.resizable()
            }
        }
    }
}
#endif
