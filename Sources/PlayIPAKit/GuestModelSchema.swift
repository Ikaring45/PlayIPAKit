import Foundation

extension GuestModel {
    struct Field {
        let type:Int
        let optional:Bool
    }

    struct Entity {
        let className:String
        let fields:[String:Field]
    }

    func schema() throws -> [String:Entity] {
        let archive = try ModelArchive(bytes)
        let model = try archive.record(archive.root)
        let entities = try archive.entries(model["NSEntities"],limit:hashes.count)
        guard entities.count == hashes.count else { throw Stop("モデルのエンティティ数が一致しません") }
        var result = [String:Entity]()
        var remaining = 65536
        for (name,record) in entities {
            guard hashes[name] != nil, result[name] == nil,
                  try archive.name(record["NSEntityName"]) == name else {
                throw Stop("モデルのエンティティ名が一致しません")
            }
            var className = "NSManagedObject"
            if let ref = record["NSClassNameForEntity"], ref as? Int != 0 {
                className = try archive.name(ref)
            }
            var fields = [String:Field]()
            if let properties = record["NSProperties"], properties as? Int != 0 {
                let entries = try archive.entries(properties,limit:remaining)
                remaining -= entries.count
                for (key,property) in entries {
                    guard fields[key] == nil, try archive.name(property["NSPropertyName"]) == key else {
                        throw Stop("モデルのプロパティ名が一致しません")
                    }
                    fields[key] = try archive.field(property)
                }
            }
            result[name] = Entity(className:className,fields:fields)
        }
        return result
    }
}

// Resolve only fixed paths through the archived dictionaries. In particular,
// never instantiate an archived class or follow inverse relationships.
private struct ModelArchive {
    typealias Record = [String:Any]
    let root:Int
    let objects:[Any]

    init(_ bytes:Data) throws {
        let plist = try Self.integerReferences(bytes)
        guard let archive = try PropertyListSerialization.propertyList(from:plist,format:nil) as? Record,
              archive["$archiver"] as? String == "NSKeyedArchiver",
              let top = archive["$top"] as? Record, let root = top["root"] as? Int,
              let objects = archive["$objects"] as? [Any], (1...65536).contains(objects.count),
              objects[0] as? String == "$null" else { throw Stop("モデルのアーカイブ形式が不正です") }
        self.root = root
        self.objects = objects
    }

    private func object(_ ref:Any?) throws -> Any {
        guard let index = ref as? Int, index > 0, index < objects.count else {
            throw Stop("モデルの参照が範囲外です")
        }
        return objects[index]
    }

    func record(_ ref:Any?) throws -> Record {
        guard let item = try object(ref) as? Record else { throw Stop("モデルの辞書が不正です") }
        return item
    }

    func name(_ ref:Any?) throws -> String {
        guard let name = try object(ref) as? String, !name.isEmpty,
              name.utf8.count <= 512, !name.contains("\0") else { throw Stop("モデルの名前が不正です") }
        return name
    }

    func entries(_ ref:Any?,limit:Int) throws -> [(String,Record)] {
        let dictionary = try record(ref)
        guard let keys = dictionary["NS.keys"] as? [Any], keys.count <= limit,
              let values = dictionary["NS.objects"] as? [Any], values.count == keys.count else {
            throw Stop("モデルの辞書の要素数が不正です")
        }
        return try zip(keys,values).map { key,value in (try name(key),try record(value)) }
    }

    func field(_ property:Record) throws -> GuestModel.Field {
        var relation = property["NSDestinationEntity"] != nil
        if let ref = property["$class"] {
            let descriptor = try record(ref)
            if descriptor["$classname"] as? String == "NSRelationshipDescription" { relation = true }
        }
        let raw = property["NSAttributeType"] as? Int ?? 0
        let type:Int
        switch raw {
        case 100,200,300,400,500,600,700,800,900,1000,1100,1200,1800,2000,2100: type = raw
        default: type = 0
        }
        return GuestModel.Field(type:relation ? -1 : type,optional:property["NSIsOptional"] as? Bool ?? false)
    }

    // Binary plist UID values lack a portable public Swift accessor. In a
    // private copy, change only object-table UID tags to equal-width integer
    // tags. Embedded bytes in strings and binary data are never scanned.
    private static func integerReferences(_ bytes:Data) throws -> Data {
        let invalid = Stop("モデルのバイナリプロパティリストが不正です")
        guard (40...2<<20).contains(bytes.count), bytes.starts(with:"bplist00".utf8) else { throw invalid }
        var data = [UInt8](bytes)
        let trailer = data.count-32
        func number(_ start:Int,_ width:Int) throws -> Int {
            guard (1...8).contains(width), start >= 0, start <= data.count-width else { throw invalid }
            var value:UInt64 = 0
            for i in start..<(start+width) { value = (value << 8) | UInt64(data[i]) }
            guard let n = Int(exactly:value) else { throw invalid }
            return n
        }
        let width = Int(data[trailer+6])
        let count = try number(trailer+8,8), table = try number(trailer+24,8)
        guard (1...8).contains(width), (1...8).contains(data[trailer+7]),
              table >= 8, table <= trailer, count > 0, count <= (trailer-table)/width,
              try number(trailer+16,8) < count else { throw invalid }
        for i in 0..<count {
            let offset = try number(table+i*width,width)
            guard offset >= 8, offset < table else { throw invalid }
            let marker = data[offset]
            guard marker >> 4 == 8 else { continue }
            let size = Int(marker & 15)+1
            guard [1,2,4,8].contains(size), offset+size < table,
                  try number(offset+1,size) < 65536 else { throw invalid }
            data[offset] = 0x10 | UInt8(size.trailingZeroBitCount)
        }
        return Data(data)
    }
}
