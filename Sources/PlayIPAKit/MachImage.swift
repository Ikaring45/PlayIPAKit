import Foundation

/// All addresses below belong to the guest. No guest pointer is a host pointer.
final class MachImage {
    let bytes: Data
    private var libraries = [(start:Int,data:Data)]()
    // For large executables mark aligned pointer sites with one bit each.
    // Resolve their targets only when the guest reads them.
    private var rebases = [Int:Data]()
    var dependencies = [String]()
    private var sources = [Int:Int]()
    private var exports = [String:Int]()
    private(set) var links = [Int:Int]()
    private(set) var modules = [Int:String]()
    var sections = [String: (address: Int, size: Int)]()
    var segments = [(address: Int, offset: Int, size: Int)]()
    private(set) var guestProtection = [Int:(current:Int,maximum:Int)]()
    var imports = [Int: String]()
    var relocated = [Int: Int]()
    var base = 0, start = 0
    private var frameworkText = [Range<Int>]()
    struct SectionKey:Hashable {
        let segment:String, name:String
    }
    private var mappedSections = [Int:[SectionKey:(address:Int,size:Int)]]()

    func mappedSection(header:Int,segment:String,name:String) -> (address:Int,size:Int)? {
        guard header == base || modules[header] != nil else { return nil }
        let slide = header == base ? 0 : header
        guard let match = mappedSections[slide]?[SectionKey(segment:segment,name:name)] else { return nil }
        return (match.address+slide,match.size)
    }

    func containsInstruction(_ address:Int) -> Bool {
        guard address >= 0, address & 3 == 0 else { return false }
        if let s = sections["__text"], address >= s.address, address-s.address <= s.size-4 { return true }
        return frameworkText.contains { address >= $0.lowerBound && address <= $0.upperBound-4 }
    }

    func read(_ p: Int, _ size: Int = 4) throws -> Int {
        if p >= bytes.count, let lib = libraries.last(where: { $0.start <= p }) {
            let index = p - lib.start
            guard index <= lib.data.count-size else { throw Stop("Framework 範囲外") }
            var v = 0
            for i in 0..<size { v |= Int(lib.data[index+i]) << (8*i) }
            return v
        }
        guard p >= 0, p <= bytes.count - size else { throw Stop("Mach-O 範囲外 \(p)") }
        var v = 0
        for i in 0..<size { v |= Int(bytes[p+i]) << (8*i) }
        return v
    }
    func string(_ p: Int, limit: Int = 2048) throws -> String {
        if p >= bytes.count, let lib = libraries.last(where:{ $0.start <= p }) {
            let i = p - lib.start
            guard i < lib.data.count else { throw Stop("Framework 文字列が不正です") }
            return String(decoding:lib.data[i..<min(lib.data.count,i+limit)].prefix { $0 != 0 },as:UTF8.self)
        }
        guard p >= 0, p < bytes.count else { throw Stop("文字列の参照先が不正です") }
        let end = min(bytes.count, p + limit)
        return String(decoding: bytes[p..<end].prefix { $0 != 0 }, as: UTF8.self)
    }
    func offset(_ address: Int) throws -> Int {
        for s in segments where address >= s.address && address < s.address + s.size {
            return s.offset + (address - s.address)
        }
        throw Stop("未配置のゲストアドレス 0x" + String(UInt(bitPattern: address), radix: 16))
    }
    func load(_ a: Int, _ size: Int = 8) throws -> Int {
        if size == 8, let v = relocated[a] { return v }
        let p = try offset(a)
        let raw = try read(p,size)
        if size == 8, !rebases.isEmpty, p < bytes.count, p & 3 == 0 {
            for (encoding,map) in rebases where map[p >> 5] & (1 << ((p >> 2) & 7)) != 0 {
                return (raw & 0xfffffffff) + (encoding == 6 ? base : 0)
            }
        }
        return raw
    }
    func cString(_ a: Int) throws -> String { try string(offset(a)) }

    static func thin(_ data: Data) throws -> Data {
        guard data.starts(with: [0xca,0xfe,0xba,0xbe]) else { return data }
        func be(_ p: Int) throws -> Int {
            guard p + 4 <= data.count else { throw Stop("FAT ヘッダ不正") }
            return data[p..<p+4].reduce(0) { $0 << 8 | Int($1) }
        }
        for i in 0..<min(64, try be(4)) {
            let p = 8 + 20*i
            if try be(p) != 0x0100000c { continue }
            let pos = try be(p+8), size = try be(p+12)
            guard pos <= data.count - size else { throw Stop("ARM64 スライス不正") }
            return data.subdata(in: pos..<pos+size)
        }
        throw Stop("ARM64 スライスがありません")
    }

    init(_ data: Data) throws {
        bytes = data
        var p = 32, symbols = 0, symbolCount = 0, strings = 0, indirect = 0, fixups = 0
        var bind = 0, bindSize = 0
        var tables = [(address: Int, count: Int, stride: Int, first: Int, stub: Bool)]()
        let n = try read(16)
        guard n <= 4096 else { throw Stop("ロードコマンド数超過") }
        for _ in 0..<n {
            let command = try read(p), length = try read(p+4)
            guard length >= 8, p + length <= data.count else { throw Stop("ロードコマンド不正") }
            switch command {
            case 0x19:
                let vm = try read(p+24,8), file = try read(p+40,8), size = try read(p+48,8)
                let count = try read(p+64)
                guard vm >= 0, vm < 1<<46, file >= 0, size >= 0, size <= data.count,
                      file <= data.count-size, 72+80*count <= length, segments.count < 128
                else { throw Stop("セグメント不正") }
                let segment = try string(p+8,limit:16)
                if segment == "__TEXT" { base = vm }
                segments.append((vm,file,size))
                if size > 0 { guestProtection[vm] = (try read(p+60) & 7,try read(p+56) & 7) }
                for j in 0..<count {
                    let q = p + 72 + j*80
                    let name = try string(q,limit:16), address = try read(q+32,8), span = try read(q+40,8)
                    guard address >= 0, address < 1<<46, span >= 0, span < 1<<32 else { throw Stop("セクション不正") }
                    if name == "crashpad_info" {
                        // Only the small, file-backed record in writable data
                        // can be overlaid. Never treat an arbitrary named section
                        // as a writable region.
                        guard try string(p+8,limit:16) == "__DATA", try read(p+60) & 2 != 0,
                              span > 0, span <= 4096, address >= vm, address-vm <= size-span,
                              try read(q+48) == file + (address-vm) else { continue }
                    }
                    // Index only bytes actually mapped from this Mach-O.
                    // Sections in separate segments can have identical names.
                    if address >= vm, address-vm <= size-span, try read(q+48) == file+(address-vm),
                       try string(q+16,limit:16) == segment {
                        guard (mappedSections[0]?.count ?? 0) < 16384 else { throw Stop("セクションの数が上限を超えました") }
                        mappedSections[0,default:[:]][SectionKey(segment:segment,name:name)] = (address,span)
                    }
                    sections[name] = (address,span)
                    let kind = try read(q+64) & 255
                    if [6,7,8].contains(kind) {
                        let step = kind == 8 ? try read(q+72) : 8
                        if step > 0 { tables.append((address,span/step,step,try read(q+68),kind == 8)) }
                    }
                }
            case 2: symbols = try read(p+8); symbolCount = try read(p+12); strings = try read(p+16)
            case 0xc, 0x80000018, 0x8000001f, 0x80000023:
                let index = try read(p+8)
                guard index < length, dependencies.count < 512 else { throw Stop("ライブラリ参照が不正です") }
                dependencies.append(try string(p+index,limit:min(2048,length-index)))
            case 11: indirect = try read(p+56)
            case 0x80000028: start = try read(p+8)
            case 0x2c,0x21:
                guard length >= 20, try read(p+16) == 0 else { throw Stop("暗号化された実行ファイルは非対応です") }
            case 0x80000034: fixups = try read(p+8)
            case 0x80000022, 0x22: bind = try read(p+16); bindSize = try read(p+20)
            default: break
            }
            p += length
        }
        start += base
        if try read(12) == 6, symbols > 0 {
            guard symbolCount <= 200000 else { throw Stop("Framework シンボル数超過") }
            for i in 0..<symbolCount {
                let row = symbols + 16*i
                guard try read(row+4,1) & 0xef == 0x0f else { continue }
                let name = try string(strings+read(row))
                let address = try read(row+8,8)
                if let text = sections["__text"], address >= text.address && address < text.address + text.size {
                    exports[name] = address
                }
            }
        }
        if indirect != 0, symbols != 0 {
            var budget = 200000
            for table in tables {
                budget -= table.count
                guard budget >= 0 else { throw Stop("シンボル数超過") }
                for i in 0..<table.count {
                    let index = try read(indirect + (table.first+i)*4)
                    if index & 0xc0000000 != 0 { continue }
                    let name = try string(strings + read(symbols+16*index))
                    let a = table.address + i*table.stride
                    imports[a] = name
                    sources[a] = try read(symbols+16*index+7,1)
                    if !table.stub { relocated[a] = a }
                }
            }
        }
        if fixups != 0 { try chains(fixups) }
        else if bindSize > 0 { try bindings(bind,bindSize) }
    }

    // Map each library into a distinct guest address range. No host loader is involved.
    func link(_ provider:(String) throws -> Data?) throws {
        // Collect imports by install name. A shared dependency is mapped once,
        // even for a diamond or a cycle. Bind only after the graph is complete.
        var queue = [String]()
        var requests = [String:[Int]]()
        var functions = [String:[String:Int]]()
        func collect(_ source:MachImage, slide:Int) throws {
            var names = [Int:String]()
            for (index,name) in source.dependencies.enumerated() {
                let prefixes = ["@rpath/","@executable_path/Frameworks/","@loader_path/../"]
                guard let prefix = prefixes.first(where:{ name.hasPrefix($0) }) else { continue }
                let relative = String(name.dropFirst(prefix.count))
                let parts = relative.split(separator:"/",omittingEmptySubsequences:false)
                guard parts.count == 2, !parts[1].isEmpty, parts[1] != ".", parts[1] != "..",
                      parts[0] == parts[1] + ".framework" else { continue }
                names[index+1] = relative
                if requests[relative] == nil {
                    guard queue.count < 16 else { throw Stop("Framework 数超過") }
                    queue.append(relative)
                    requests[relative] = []
                }
            }
            for (a,ordinal) in source.sources {
                if let name = names[ordinal] { requests[name]?.append(slide+a) }
            }
        }
        try collect(self,slide:0)
        var cursor = 0, total = bytes.count
        while cursor < queue.count {
            let relative = queue[cursor]
            cursor += 1
            guard let data = try provider(relative) else { throw Stop("同梱 Framework がありません: " + relative) }
            guard modules.count < 16, total + data.count <= 320<<20 else { throw Stop("Framework 容量超過") }
            let lib = try MachImage(MachImage.thin(data))
            guard try lib.read(0) == 0xfeedfacf, try lib.read(4) == 0x0100000c, try lib.read(12) == 6,
                  lib.base == 0, lib.segments.allSatisfy({ $0.address+$0.size < 0x10000000 }),
                  let text = lib.sections["__text"], text.address < 0x10000000,
                  text.size <= 0x10000000-text.address else { throw Stop("未対応の Framework 形式: " + relative) }
            let slide = 0x200000000 + modules.count * 0x10000000
            let file = total
            modules[slide] = relative
            mappedSections[slide] = lib.mappedSections[0]
            frameworkText.append((slide+text.address)..<(slide+text.address+text.size))
            libraries.append((file,lib.bytes))
            total += lib.bytes.count
            for s in lib.segments {
                segments.append((slide+s.address,file+s.offset,s.size))
                if let access = lib.guestProtection[s.address] { guestProtection[slide+s.address] = access }
            }
            for (a,sym) in lib.imports where a >= 0 && a < 0x10000000 { imports[slide+a] = sym }
            for (a,v) in lib.relocated where a >= 0 && a < 0x10000000 && v >= 0 && v < 0x10000000 {
                relocated[slide+a] = slide+v
            }
            functions[relative] = lib.exports.mapValues { slide + $0 }
            try collect(lib,slide:slide)
        }
        for (name,addresses) in requests {
            for a in addresses {
                if let symbol = imports[a], let target = functions[name]?[symbol] {
                    links[a] = target
                }
            }
        }
    }

    private func chains(_ p: Int) throws {
        let starts = try p + read(p+4), table = try p + read(p+8), names = try p + read(p+12)
        let format = try read(p+20), count = try read(starts)
        guard count <= segments.count, (1...3).contains(format) else { throw Stop("未対応の chained imports") }
        let compact = bytes.count >= 32<<20 && (try? read(12)) == 2
        var budget = compact ? 8000000 : 500000
        for i in 0..<count {
            let rel = try read(starts+4+i*4)
            if rel == 0 { continue }
            let q = starts+rel, page = try read(q+4,2), encoding = try read(q+6,2)
            guard encoding == 2 || encoding == 6 else { throw Stop("未対応のポインタ形式 \(encoding)") }
            for j in 0..<(try read(q+20,2)) {
                let first = try read(q+22+j*2,2)
                if first == 65535 { continue }
                guard first < page else { throw Stop("未対応のページ形式") }
                var a = segments[i].address + j*page + first
                while true {
                    budget -= 1
                    guard budget > 0 else { throw Stop("再配置数超過") }
                    let site = try offset(a)
                    let bits = try read(site,8)
                    if bits < 0 {
                        let index = bits & 0xffffff
                        let off = table + index * [0,4,8,16][format]
                        let name = try format == 3 ? read(off+4) : read(off) >> 9
                        imports[a] = try string(names+name)
                        sources[a] = try read(off,format == 3 ? 2 : 1)
                        relocated[a] = a
                    } else if compact && site & 3 == 0 {
                        if rebases[encoding] == nil { rebases[encoding] = Data(count:(bytes.count+31)/32) }
                        rebases[encoding]![site >> 5] |= 1 << ((site >> 2) & 7)
                    } else {
                        relocated[a] = (bits & 0xfffffffff) + (encoding == 6 ? base : 0)
                    }
                    let next = (bits >> 51) & 4095
                    if next == 0 { break }
                    a += next*4
                }
            }
        }
    }

    private func bindings(_ pos: Int, _ size: Int) throws {
        var p = pos, a = 0, name = "", budget = 200000
        func number() throws -> Int {
            var value = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                let byte = try read(p,1)
                p += 1
                value |= (byte & 127) << shift
                if byte < 128 { return value }
            }
            throw Stop("ULEB128 不正")
        }
        guard size <= 8<<20 else { throw Stop("bind サイズ超過") }
        while p < pos+size {
            let op = try read(p,1), imm = op & 15
            p += 1
            switch op & 240 {
            case 0: return
            case 16,48,80: break
            case 32,96: _ = try number()
            case 64: name = try string(p); p += name.utf8.count+1
            case 112:
                guard imm < segments.count else { throw Stop("bind 番号不正") }
                a = try segments[imm].address &+ number()
            case 128: a = try a &+ number()
            case 144,160,176,192:
                let count = op == 192 ? try number() : 1
                let skip = op == 192 || op == 160 ? try number() : (op & 240 == 176 ? imm*8 : 0)
                guard count >= 0, count <= budget else { throw Stop("bind 数超過") }
                budget -= count
                for _ in 0..<count {
                    imports[a] = name
                    relocated[a] = a
                    a = a &+ 8 &+ skip
                }
            default: throw Stop("未対応の dyld bind")
            }
        }
    }
}

