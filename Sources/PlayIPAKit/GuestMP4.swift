import Foundation

// Admit small self-contained movies. The decoder still determines whether
// the compressed samples are playable. External references are also disabled
// on the AVURLAsset itself.
enum GuestMP4 {
    static func validate(_ data:Data) throws {
        let invalid = Stop("単独で再生できる MP4 が必要です")
        guard (24...16<<20).contains(data.count) else { throw invalid }
        try data.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            func word(_ i:Int) -> Int {
                Int(UInt32(bigEndian:bytes.loadUnaligned(fromByteOffset:i,as:UInt32.self)))
            }
            var budget = 4096
            typealias Box = (type:String,body:Range<Int>)
            func boxes(_ region:Range<Int>) throws -> [Box] {
                var offset = region.lowerBound, result = [Box]()
                while offset < region.upperBound {
                    guard budget > 0, region.upperBound - offset >= 8 else { throw invalid }
                    budget -= 1
                    let size = word(offset)
                    guard size >= 8, size <= region.upperBound - offset else { throw invalid }
                    let name = String(decoding:bytes[(offset+4)..<(offset+8)],as:UTF8.self)
                    result.append((name,(offset+8)..<(offset+size)))
                    offset += size
                }
                return result
            }
            func one(_ name:String,_ boxes:[Box]) throws -> Range<Int> {
                let selected = boxes.filter { $0.type == name }
                guard selected.count == 1 else { throw invalid }
                return selected[0].body
            }
            let top = try boxes(0..<bytes.count)
            guard top.first?.type == "ftyp", try one("ftyp",top).count >= 8,
                  top.contains(where:{ $0.type == "mdat" && !$0.body.isEmpty }),
                  top.allSatisfy({ ["ftyp","moov","mdat","free","skip","wide"].contains($0.type) }) else { throw invalid }
            let movie = try boxes(one("moov",top))
            let tracks = movie.filter { $0.type == "trak" }
            guard (1...8).contains(tracks.count), !movie.contains(where:{ ["rmra","cmov","mvex"].contains($0.type) }) else { throw invalid }
            var hasVideo = false
            for track in tracks {
                let media = try boxes(one("mdia",boxes(track.body)))
                let handler = try one("hdlr",media)
                guard handler.count >= 12 else { throw invalid }
                let type = word(handler.lowerBound+8)
                guard type == 0x76696465 || type == 0x736f756e else { throw invalid } // vide, soun
                if type == 0x76696465 { hasVideo = true }
                let mediaInfo = try boxes(one("minf",media))
                let refs = try one("dref",boxes(one("dinf",mediaInfo)))
                guard refs.count >= 8, word(refs.lowerBound+4) == 1 else { throw invalid }
                let reference = try boxes((refs.lowerBound+8)..<refs.upperBound)
                guard reference.count == 1, reference[0].type == "url ", reference[0].body.count == 4,
                      word(reference[0].body.lowerBound) == 1 else { throw invalid }
            }
            guard hasVideo else { throw invalid }
        }
    }
}
