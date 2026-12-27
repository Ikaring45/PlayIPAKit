import Foundation
#if canImport(zlib)
import zlib
#else
import CZlib
#endif

// Straight (unassociated) RGBA, in rows from the top left.
struct GuestRaster {
    let width:Int, height:Int
    var pixels:[UInt8]

    private static func validSize(_ width:Int,_ height:Int) -> Bool {
        (1...4096).contains(width) && (1...4096).contains(height) && width*height <= 4_194_304
    }

    init?(width:Int,height:Int) {
        guard Self.validSize(width,height) else { return nil }
        self.width = width
        self.height = height
        pixels = [UInt8](repeating:0,count:width*height*4)
    }

    mutating func draw(_ source:GuestRaster,rect:[Double],alpha:Double,blend:Int = 0,
                       flipX:Bool = false,flipY:Bool = false,mask:[UInt8]? = nil,antialias:Bool = false,
                       interpolation:Int = 0) {
        guard rect.count == 4, rect.allSatisfy({ $0.isFinite }), rect[2] > 0, rect[3] > 0,
              alpha.isFinite, alpha >= 0, pixels.count == width*height*4,
              source.pixels.count == source.width*source.height*4,
              mask == nil || mask?.count == width*height else { return }
        // Sample at destination pixel centers. Clip before conversion to Int,
        // but keep the original rectangle for the source coordinate transform.
        func edge(_ value:Double,_ limit:Int,end:Bool = false) -> Int {
            let pixel = antialias ? (end ? ceil(value) : floor(value)) : ceil(value-0.5)
            return Int(min(Double(limit),max(0,pixel)))
        }
        let left = edge(rect[0],width), right = edge(rect[0]+rect[2],width,end:true)
        let top = edge(rect[1],height), bottom = edge(rect[1]+rect[3],height,end:true)
        guard left < right, top < bottom else { return }
        let opacity = min(1,alpha)
        let bilinear = (2...4).contains(interpolation) &&
            (rect[2] != Double(source.width) || rect[3] != Double(source.height))
        typealias Sample = (first:Int,second:Int,fraction:Double)
        func sample(_ p:Int,_ axis:Int,_ length:Int,_ step:Int) -> Sample {
            let t = (Double(p)+0.5-rect[axis])/rect[axis+2]
            let flipped = axis == 0 ? flipX : flipY
            // The first source pixel is centered half a pixel inside the image.
            let position = t*Double(length) - (bilinear ? 0.5 : 0)
            let bounded = min(Double(length-1),max(0,position))
            let i = Int(bounded), j = min(length-1,i+1)
            let first = flipped ? length-1-i : i
            let second = flipped ? length-1-j : j
            return (first*step,second*step,bilinear ? bounded-Double(i) : 0)
        }
        func color(_ column:Sample,_ row:Sample) -> SIMD4<Double> {
            let s = row.first+column.first
            let x = column.fraction, y = row.fraction
            if x == 0 && y == 0 {
                return SIMD4(Double(source.pixels[s]),Double(source.pixels[s+1]),
                             Double(source.pixels[s+2]),Double(source.pixels[s+3]))
            }
            // Weight RGB by alpha before interpolation to prevent invisible
            // colors bleeding into edges. Convert to straight RGBA just once.
            let r = row.first+column.second
            let b = row.second+column.first
            let br = row.second+column.second
            let w0 = Double(source.pixels[s+3])*(1-x)*(1-y)
            let w1 = Double(source.pixels[r+3])*x*(1-y)
            let w2 = Double(source.pixels[b+3])*(1-x)*y
            let w3 = Double(source.pixels[br+3])*x*y
            let total = w0+w1+w2+w3
            guard total > 0 else { return .zero }
            func channel(_ c:Int) -> Double {
                let top = Double(source.pixels[s+c])*w0 + Double(source.pixels[r+c])*w1
                let bottom = Double(source.pixels[b+c])*w2 + Double(source.pixels[br+c])*w3
                return min(255,(top+bottom)/total)
            }
            return SIMD4(channel(0),channel(1),channel(2),min(255,total))
        }
        func overlap(_ p:Int,_ axis:Int) -> Double {
            let begin = max(rect[axis],Double(p))
            return max(0,min(rect[axis]+rect[axis+2],Double(p+1))-begin)
        }
        let columns = (left..<right).map { sample($0,0,source.width,4) }
        for y in top..<bottom {
            let row = sample(y,1,source.height,source.width*4)
            for x in left..<right {
                let d = (y*width+x)*4
                var coverage = mask.map { Double($0[d/4])/255 } ?? 1
                if antialias { coverage *= overlap(x,0)*overlap(y,1) }
                if coverage == 0 { continue }
                let rgba = color(columns[x-left],row)
                let a = opacity*rgba[3]
                if blend != 0 {
                    // Porter-Duff in straight RGBA. Masks affect only the
                    // clipped region, including transparent source pixels.
                    let da = Double(pixels[d+3])
                    let src,dst:Double
                    switch blend {
                    case 16: src = 0; dst = 0
                    case 17: src = a; dst = 0
                    case 18: src = a*da/255; dst = 0
                    case 20: src = a*da/255; dst = da*(1-a/255)
                    case 22: src = 0; dst = da*a/255
                    case 23: src = 0; dst = da*(1-a/255)
                    default: return
                    }
                    let fromSource = src*coverage, fromDest = dst*coverage + da*(1-coverage)
                    let sum = fromSource+fromDest
                    for c in 0..<3 {
                        let v = rgba[c]*fromSource + Double(pixels[d+c])*fromDest
                        pixels[d+c] = sum == 0 ? 0 : UInt8(min(255,(v/sum).rounded()))
                    }
                    pixels[d+3] = UInt8(min(255,sum.rounded()))
                    continue
                }
                if a == 0 { continue }
                let combined = a*coverage + Double(pixels[d+3])*(1-a*coverage/255)
                guard combined > 0 else { continue }
                let mix = a*coverage/combined
                for c in 0..<3 {
                    let old = Double(pixels[d+c])
                    pixels[d+c] = UInt8((old + (rgba[c]-old)*mix).rounded())
                }
                pixels[d+3] = UInt8(combined.rounded())
            }
        }
    }

    private static let signature:[UInt8] = [137,80,78,71,13,10,26,10]

    private static func crc(_ bytes:[UInt8],_ range:Range<Int>) -> UInt32 {
        bytes.withUnsafeBufferPointer {
            UInt32(truncatingIfNeeded:crc32(0,$0.baseAddress! + range.lowerBound,UInt32(range.count)))
        }
    }

    func png() -> Data? {
        guard pixels.count == width*height*4 else { return nil }
        let stride = width*4
        var rows = [UInt8]()
        rows.reserveCapacity((stride+1)*height)
        for offset in Swift.stride(from:0,to:pixels.count,by:stride) {
            rows.append(0) // PNG filter None
            rows.append(contentsOf:pixels[offset..<offset+stride])
        }
        let length = uLong(rows.count)
        var size = compressBound(length)
        var compressed = [UInt8](repeating:0,count:Int(size))
        guard compress2(&compressed,&size,rows,length,Z_BEST_SPEED) == Z_OK else { return nil }
        compressed.removeLast(compressed.count-Int(size))
        func be(_ value:UInt32) -> [UInt8] {
            [24,16,8,0].map { UInt8(truncatingIfNeeded:value >> $0) }
        }
        var result = Self.signature
        func chunk(_ name:String,_ body:[UInt8]) {
            result += be(UInt32(body.count))
            let start = result.count
            result += name.utf8
            result += body
            let checksum = Self.crc(result,start..<result.count)
            result += be(checksum)
        }
        chunk("IHDR",be(UInt32(width)) + be(UInt32(height)) + [8,6,0,0,0])
        chunk("IDAT",compressed)
        chunk("IEND",[])
        return Data(result)
    }

    // Only single-frame, non-interlaced, 8-bit truecolor PNG. In particular,
    // CgBI images use a different pixel order and compression convention.
    init?(png:Data) {
        guard png.count <= 20*1024*1024, png.starts(with:Self.signature) else { return nil }
        let bytes = [UInt8](png)
        func read(_ p:Int) -> Int {
            (Int(bytes[p]) << 24) | (Int(bytes[p+1]) << 16) | (Int(bytes[p+2]) << 8) | Int(bytes[p+3])
        }
        var offset = 8, chunks = 0, w = 0, h = 0, channels = 0
        var palette = false, started = false, ended = false, complete = false
        var transparent:[UInt8]?
        var compressed = [UInt8]()
        while offset <= bytes.count-12 {
            chunks += 1
            let size = read(offset), p = offset+8, end = p+size
            guard chunks <= 8192, end <= bytes.count-4,
                  Self.crc(bytes,offset+4..<end) == UInt32(read(end)) else { return nil }
            let type = bytes[offset+4..<p]
            guard type.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                  bytes[offset+6] & 32 == 0 else { return nil }
            let name = String(decoding:type,as:UTF8.self)
            guard chunks > 1 || name == "IHDR" else { return nil }
            if started && name != "IDAT" { ended = true }
            offset = end+4
            switch name {
            case "IHDR":
                guard chunks == 1, size == 13 else { return nil }
                w = read(p); h = read(p+4)
                guard Self.validSize(w,h), bytes[p+8] == 8, bytes[p+9] == 2 || bytes[p+9] == 6,
                      bytes[p+10] == 0, bytes[p+11] == 0, bytes[p+12] == 0 else { return nil }
                channels = bytes[p+9] == 2 ? 3 : 4
            case "PLTE":
                guard !started, !palette, transparent == nil, (3...768).contains(size), size%3 == 0 else { return nil }
                palette = true
            case "tRNS":
                guard !started, channels == 3, transparent == nil, size == 6,
                      bytes[p] == 0, bytes[p+2] == 0, bytes[p+4] == 0 else { return nil }
                transparent = [bytes[p+1],bytes[p+3],bytes[p+5]]
            case "IDAT":
                guard !ended else { return nil }
                started = true
                compressed.append(contentsOf:bytes[p..<end])
            case "IEND":
                guard size == 0, !compressed.isEmpty, offset == bytes.count else { return nil }
                complete = true
            case "acTL","fcTL","fdAT": return nil
            default:
                guard type.first! & 32 != 0 else { return nil } // unknown critical chunk
            }
        }
        guard complete else { return nil }
        // Enforce both the exact decompressed size and the end of the zlib
        // stream. No allocation depends on an untrusted DEFLATE length.
        let stride = w*channels+1
        var rows = [UInt8](repeating:0,count:stride*h)
        var outputSize = uLong(rows.count), inputSize = uLong(compressed.count)
        guard uncompress2(&rows,&outputSize,compressed,&inputSize) == Z_OK,
              Int(outputSize) == rows.count, Int(inputSize) == compressed.count else { return nil }
        width = w
        height = h
        pixels = []
        pixels.reserveCapacity(w*h*4)
        for y in 0..<h {
            let base = y*stride, filter = rows[base]
            guard filter <= 4 else { return nil }
            if filter != 0 {
                for i in 1..<stride {
                    let p = base+i
                    let left = i > channels ? Int(rows[p-channels]) : 0
                    let up = y > 0 ? Int(rows[p-stride]) : 0
                    let predicted:Int
                    switch filter {
                    case 1: predicted = left
                    case 2: predicted = up
                    case 3: predicted = (left+up)/2
                    default:
                        let corner = i > channels && y > 0 ? Int(rows[p-stride-channels]) : 0
                        let estimate = left+up-corner
                        let a = abs(estimate-left), b = abs(estimate-up), c = abs(estimate-corner)
                        predicted = a <= b && a <= c ? left : (b <= c ? up : corner)
                    }
                    rows[p] &+= UInt8(predicted)
                }
            }
            if channels == 4 {
                pixels.append(contentsOf:rows[base+1..<base+stride])
            } else {
                for p in Swift.stride(from:base+1,to:base+stride,by:3) {
                    pixels.append(contentsOf:rows[p..<p+3])
                    let clear = transparent.map { rows[p] == $0[0] && rows[p+1] == $0[1] && rows[p+2] == $0[2] } ?? false
                    pixels.append(clear ? 0 : 255)
                }
            }
        }
    }
}
