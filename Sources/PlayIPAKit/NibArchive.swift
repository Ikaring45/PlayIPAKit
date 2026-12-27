import Foundation

/// Decode the four NIBArchive tables into inert records, never host classes.
struct NibArchive {
    enum Value {
        case number(Double), data(Data), ref(Int), none
    }
    struct Record {
        let type: String
        let fields: ArraySlice<(String,Value)>
        subscript(_ key: String) -> Value { fields.first { $0.0 == key }?.1 ?? .none }
        func number(_ key: String, _ fallback: Double = 0) -> Double {
            if case .number(let value) = self[key], value.isFinite { return value }
            return fallback
        }
        func ref(_ key: String) -> Int? {
            if case .ref(let id) = self[key] { return id }
            return nil
        }
    }
    let records: [Record]
    subscript(_ i: Int?) -> Record? {
        guard let i, records.indices.contains(i) else { return nil }
        return records[i]
    }
    func string(_ id: Int?) -> String? {
        guard let item = self[id], case .data(let bytes) = item["NS.bytes"], bytes.count <= 16384 else { return nil }
        return String(data:bytes,encoding:.utf8)
    }

    init(_ data: Data) throws {
        let bad = Stop("NIBArchive の形式または参照が不正です")
        guard data.starts(with: "NIBArchive".utf8), data.count >= 50, data.count <= 8<<20 else { throw bad }
        var cursor = 18
        func take(_ length: Int) throws -> Data {
            guard length >= 0, cursor >= 0, cursor <= data.count-length else { throw bad }
            defer { cursor += length }
            return data.subdata(in:cursor..<cursor+length)
        }
        func integer(_ size: Int = 4) throws -> Int {
            guard cursor >= 0, cursor <= data.count-size else { throw bad }
            var v = 0
            for j in 0..<size { v |= Int(data[cursor+j]) << (j*8) }
            cursor += size
            return v
        }
        func variable() throws -> Int {
            var v = 0
            for j in 0..<5 {
                let byte = try integer(1)
                v |= (byte & 127) << (j*7)
                if byte >= 128 { return v }
            }
            throw bad
        }
        let objectCount = try integer(), objects = try integer()
        let keyCount = try integer(), keys = try integer()
        let valueCount = try integer(), values = try integer()
        let classCount = try integer(), classes = try integer()
        guard objectCount <= 32000, keyCount <= 8192, valueCount <= 160000, classCount <= 4096 else { throw bad }
        func names(_ offset: Int, _ count: Int, extra: Bool) throws -> [String] {
            cursor = offset
            return try (0..<count).map { _ in
                let length = try variable()
                guard length <= 1024 else { throw bad }
                if extra { _ = try take(variable()*4) }
                return String(decoding:try take(length).prefix { $0 != 0 },as:UTF8.self)
            }
        }
        let types = try names(classes,classCount,extra:true)
        let fields = try names(keys,keyCount,extra:false)
        cursor = values
        var items = [(String,Value)]()
        for _ in 0..<valueCount {
            let key = try variable(), tag = try integer(1)
            guard fields.indices.contains(key) else { throw bad }
            let value: Value
            switch tag {
            case 0...3: value = .number(Double(try integer(1<<tag)))
            case 4,5: value = .number(tag == 4 ? 1 : 0)
            case 6: value = .number(Double(Float(bitPattern:UInt32(try integer()))))
            case 7: value = .number(Double(bitPattern:UInt64(bitPattern:Int64(try integer(8)))))
            case 8: value = .data(try take(variable()))
            case 9: value = .none
            case 10:
                let index = try integer()
                guard index < objectCount else { throw bad }
                value = .ref(index)
            default: throw bad
            }
            items.append((fields[key],value))
        }
        cursor = objects
        var entries = [Record](), budget = 300000
        for _ in 0..<objectCount {
            let type = try variable(), first = try variable(), count = try variable()
            guard types.indices.contains(type), first+count <= items.count, count <= budget else { throw bad }
            budget -= count
            entries.append(Record(type:types[type],fields:items[first..<first+count]))
        }
        records = entries
    }
}
