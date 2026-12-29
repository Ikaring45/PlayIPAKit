import Foundation

// A narrow reader for raster and raw data facets in a BOM asset catalog.
final class GuestCatalog {
    private enum Failure:Error { case invalid }

    // A Data subsequence keeps its original indices. All offsets passed to
    // this wrapper are relative to the start of the particular BOM block.
    private struct Block {
        let bytes:Data
        func part(_ offset:Int,_ length:Int) throws -> Block {
            guard offset >= 0, length >= 0, offset <= bytes.count-length else { throw Failure.invalid }
            let start = bytes.startIndex+offset
            return Block(bytes:bytes[start..<(start+length)])
        }
        func uint(_ offset:Int,_ length:Int = 4,big:Bool = false) throws -> Int {
            guard offset >= 0, offset <= bytes.count-length else { throw Failure.invalid }
            var value = 0
            for i in 0..<length {
                let byte = bytes[bytes.startIndex+offset+i]
                value |= Int(byte) << (8*(big ? length-1-i : i))
            }
            return value
        }
        func be(_ offset:Int,_ length:Int = 4) throws -> Int {
            try uint(offset,length,big:true)
        }
        func check(_ offset:Int,_ magic:String) throws {
            guard try part(offset,magic.utf8.count).bytes.elementsEqual(magic.utf8) else { throw Failure.invalid }
        }
    }

    // BOM offsets, variables and tree nodes are big-endian. The payload in a
    // rendition, including its attribute keys, is little-endian.
    private struct Store {
        let file:Block, index:Block
        let count:Int
        var variables = [String:Int]()

        init(_ bytes:Data) throws {
            guard bytes.count <= 64<<20 else { throw Failure.invalid }
            file = Block(bytes:bytes)
            try file.check(0,"BOMStore")
            guard try file.be(8) == 1 else { throw Failure.invalid }
            index = try file.part(file.be(16),file.be(20))
            count = try index.be(0)
            guard count <= 131072, count*8+4 <= index.bytes.count else { throw Failure.invalid }
            let names = try file.part(file.be(24),file.be(28))
            let n = try names.be(0)
            guard n <= 256 else { throw Failure.invalid }
            var pos = 4
            for _ in 0..<n {
                let length = try names.uint(pos+4,1)
                let key = try names.part(pos+5,length)
                variables[String(decoding:key.bytes,as:UTF8.self)] = try names.be(pos)
                pos += 5+length
            }
        }

        func block(_ id:Int) throws -> Block {
            guard id > 0, id < count else { throw Failure.invalid }
            return try file.part(index.be(4+8*id),index.be(8+8*id))
        }
        func variable(_ key:String) throws -> Block {
            guard let id = variables[key] else { throw Failure.invalid }
            return try block(id)
        }
        func walk(_ key:String,limit:Int,_ visit:(Block,Block) throws -> Void) throws {
            let tree = try variable(key)
            try tree.check(0,"tree")
            let total = try tree.be(16)
            guard total <= limit else { throw Failure.invalid }
            var stack = [try tree.be(8)]
            var seen = Set<Int>()
            var remaining = total
            while let id = stack.popLast() {
                guard seen.count < 4096, seen.insert(id).inserted else { throw Failure.invalid }
                let node = try block(id)
                let leaf = try node.be(0,2), n = try node.be(2,2)
                guard n <= 4096 else { throw Failure.invalid }
                if leaf == 1 {
                    guard n <= remaining else { throw Failure.invalid }
                    remaining -= n
                    for i in 0..<n {
                        try visit(block(node.be(16+8*i)),block(node.be(12+8*i)))
                    }
                } else {
                    // An internal node has one more child than separator keys.
                    guard leaf == 0, stack.count+n+1 <= 4096 else { throw Failure.invalid }
                    for i in 0...n { stack.append(try node.be(12+8*i)) }
                }
            }
            guard remaining == 0 else { throw Failure.invalid }
        }
    }

    private struct KeyFormat {
        var positions = [Int:Int]()
        let scale:Int
        init(_ block:Block) throws {
            try block.check(0,"tmfk")
            let count = try block.uint(8)
            guard (1...32).contains(count) else { throw Failure.invalid }
            for i in 0..<count { positions[try block.uint(12+4*i)] = i }
            guard positions.count == count, let slot = positions[12] else { throw Failure.invalid }
            scale = slot
        }
        func key(_ block:Block,offset:Int,count:Int) throws -> [Int] {
            guard count <= 32 else { throw Failure.invalid }
            var key = [Int](repeating:0,count:positions.count)
            for i in 0..<count {
                let tag = try block.uint(offset+i*4,2)
                if tag == 0 { break }
                guard let slot = positions[tag] else { throw Failure.invalid }
                key[slot] = try block.uint(offset+i*4+2,2)
            }
            return key
        }
    }

    private let format:KeyFormat
    private var facets = [String:[Int]]()
    private var records = [[Int]:Block]()

    init?(_ file:Data) {
        do {
            let store = try Store(file)
            format = try KeyFormat(store.variable("KEYFORMAT"))
            try store.walk("FACETKEYS",limit:16384) { name,value in
                guard (1...512).contains(name.bytes.count),
                      let text = String(data:name.bytes,encoding:.utf8) else { return }
                facets[text] = try? format.key(value,offset:6,count:value.uint(4,2))
            }
            try store.walk("RENDITIONS",limit:32768) { key,value in
                guard key.bytes.count == format.positions.count*2 else { return }
                let fields = try (0..<format.positions.count).map { try key.uint(2*$0,2) }
                records[fields] = value
            }
        } catch { return nil }
    }

    func image(_ name:String) -> (raster:GuestRaster,scale:Double)? {
        guard var key = facets[name] else { return nil }
        for scale in [3,2,1] {
            key[format.scale] = scale
            if let record = records[key], let raster = try? decode(record,scale:scale) {
                return (raster,Double(scale))
            }
        }
        return nil
    }

    func dataAsset(named name:String) -> (data:Data, typeIdentifier:String?)? {
        guard var key = facets[name] else { return nil }
        key[format.scale] = 1
        guard let record = records[key] else { return nil }
        do {
            try record.check(0,"ISTC")
            try record.check(24,"ATAD")
            guard try record.uint(36) == 1000, try record.uint(20) == 100 else { return nil }
            let metadata = try record.part(184,record.uint(168))
            let blob = try record.part(184+metadata.bytes.count,record.uint(180))
            try blob.check(0,"DWAR")
            let size = try blob.uint(8)
            guard try blob.uint(4) == 1, size <= 4<<20, size == blob.bytes.count-12 else { return nil }

            // Tag 1005 includes the terminating NUL in its 64-bit byte count.
            var identifier:String?
            var pos = 0
            for _ in 0..<128 {
                if pos == metadata.bytes.count { break }
                let tag = try metadata.uint(pos)
                let value = try metadata.part(pos+8,metadata.uint(pos+4))
                pos += 8+value.bytes.count
                guard tag == 1005 else { continue }
                let count = try value.uint(0,8)
                guard identifier == nil, (2...1024).contains(count), count == value.bytes.count-8,
                      value.bytes.last == 0 else { return nil }
                let bytes = try value.part(8,count-1).bytes
                guard !bytes.contains(0), let text = String(data:bytes,encoding:.utf8) else { return nil }
                identifier = text
            }
            guard pos == metadata.bytes.count else { return nil }
            return (Data(try blob.part(12,size).bytes),identifier)
        } catch { return nil }
    }

    private func decode(_ record:Block,scale:Int) throws -> GuestRaster {
        try record.check(0,"ISTC")
        try record.check(24," 8AG")
        let width = try record.uint(12), height = try record.uint(16)
        guard try record.uint(20) == scale*100, try record.uint(36) == 1003,
              (1...2048).contains(width), (1...2048).contains(height) else { throw Failure.invalid }
        let metadata = try record.part(184,record.uint(168))
        var pos = 0
        for _ in 0..<128 {
            let tag = try metadata.uint(pos)
            let payload = try metadata.part(pos+8,metadata.uint(pos+4))
            pos += 8+payload.bytes.count
            guard tag == 1010 else { continue }
            try payload.check(0,"KLNI")
            guard try payload.uint(16) == width, try payload.uint(20) == height else { throw Failure.invalid }
            let length = try payload.uint(26)
            guard length%4 == 0, length <= payload.bytes.count-30 else { throw Failure.invalid }
            let key = try format.key(payload,offset:30,count:length/4)
            guard key[format.scale] == scale, let atlas = records[key] else { throw Failure.invalid }
            return try crop(atlas,x:payload.uint(8),bottom:payload.uint(12),width:width,height:height,scale:scale)
        }
        throw Failure.invalid
    }

    private func crop(_ atlas:Block,x:Int,bottom:Int,width:Int,height:Int,scale:Int) throws -> GuestRaster {
        try atlas.check(0,"ISTC")
        try atlas.check(24," 8AG")
        let w = try atlas.uint(12), h = try atlas.uint(16)
        guard try atlas.uint(20) == scale*100, try atlas.uint(36) == 1004,
              w <= 2048, h <= 2048, x+width <= w, bottom+height <= h else { throw Failure.invalid }
        let blob = try atlas.part(184+atlas.uint(168),atlas.uint(180))
        try blob.check(0,"MLEC")
        guard try blob.uint(8) == 11, try blob.uint(16) == 1, try blob.uint(20) == 2 else { throw Failure.invalid }
        try blob.check(32,"dmp2")
        let encoding = try blob.uint(36)
        let interleaved = encoding == 0x020a0103
        guard interleaved || encoding == 0x020a0102, try blob.uint(40,2) == w, try blob.uint(42,2) == h
        else { throw Failure.invalid }
        let compressed = try blob.part(48,blob.uint(44))
        let pixels = w*h
        let expected = interleaved ? pixels*2 : (pixels*3+h+15) & ~15
        guard compressed.bytes.count <= 8<<20,
              let raw = guestLZFSE(Data(compressed.bytes),expected:expected), raw.count == expected,
              var result = GuestRaster(width:width,height:height) else { throw Failure.invalid }
        // KLNI's y is measured from the bottom. The bitmap is stored top down.
        let top = h-bottom-height
        for row in 0..<height {
            let y = top+row
            if !interleaved, raw[raw.startIndex+pixels+y] != 0 { throw Failure.invalid }
            for col in 0..<width {
                let index = y*w+x+col, dest = (row*width+col)*4
                let gray:UInt8, alpha:UInt8
                if interleaved {
                    let offset = raw.startIndex+index*2
                    let g = Int(raw[offset]), a = Int(raw[offset+1])
                    guard g <= a else { throw Failure.invalid }
                    gray = a == 0 ? 0 : UInt8((g*255+a/2)/a)
                    alpha = UInt8(a)
                } else {
                    // Support only the black mask subset of planar GA8. Leave
                    // predictive grayscale and other channel layouts unsupported.
                    let plane = raw.startIndex+pixels+h+index
                    guard raw[plane] == 0, raw[plane+pixels] == 0 else { throw Failure.invalid }
                    gray = 0
                    alpha = raw[raw.startIndex+index]
                }
                result.pixels[dest] = gray
                result.pixels[dest+1] = gray
                result.pixels[dest+2] = gray
                result.pixels[dest+3] = alpha
            }
        }
        return result
    }
}
