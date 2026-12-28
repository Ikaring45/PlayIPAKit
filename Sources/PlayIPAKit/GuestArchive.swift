import Foundation

// NSData carries only an opaque handle. Both the snapshots and the map that
// recognizes handles belong to one interpreter and expire with it.
final class GuestArchives {
    fileprivate enum Value {
        case absent, null
        case string(String,String), bytes(String,Data), date(Double)
        case number(Int,Double?,UInt8?)
        case list(String,[Value]), dictionary(String,[String:Value])
        case custom(String,[String:Value])
    }

    fileprivate final class Scope {
        let output:Int
        let nested:Bool
        var fields:[String:Value]
        init(output:Int = 0,fields:[String:Value] = [:],nested:Bool = false) {
            self.output = output
            self.fields = fields
            self.nested = nested
        }
    }

    fileprivate var active = [Int:Scope]()
    fileprivate var saved = [Data:[String:Value]]()
    fileprivate var secure = Set<Int>()
    fileprivate enum EncodingFailure: Error { case unsupportedClass }
    fileprivate var depth = 0
    private var remaining = 32768, byteBudget = 4 << 20
    fileprivate func charge(_ bytes:Int = 0) throws {
        guard remaining > 0, bytes <= byteBudget, depth < 16 else { throw Stop("アーカイブの容量または階層上限") }
        remaining -= 1
        byteBudget -= bytes
    }
}

extension UIKitGuest {
    private typealias ArchiveValue = GuestArchives.Value

    // Keep the coder's identity during callbacks, with a fresh key space for
    // each guest object. No class names or methods come from external bytes.
    private func archiveCallback(_ coder:Int,_ target:Int,_ selector:String,
                                 _ fields:[String:ArchiveValue]) throws -> (Int,[String:ArchiveValue]) {
        guard let parent = archives.active[coder], let cls = classIDs[type(target)],
              let entry = try inheritedMethod(cls,selector,isClass:false) else {
            throw Stop("ゲストの符号化メソッドがありません " + selector)
        }
        let child = GuestArchives.Scope(output:parent.output,fields:fields,nested:true)
        archives.active[coder] = child
        defer { archives.active[coder] = parent }
        let value = try runBlockHelper(entry,target,registerSelector(selector),coder)
        return (value,child.fields)
    }

    private func archiveValue(_ id:Int,_ coder:Int) throws -> ArchiveValue {
        try archives.charge()
        if id == 0 { return .absent }
        archives.depth += 1
        defer { archives.depth -= 1 }
        var kind = type(id)
        if kind == "NSConstantArray" || kind == "NSConstantDictionary" {
            _ = try foundation("count",id,kind,0)
            kind = kind == "NSConstantArray" ? "NSArray" : "NSDictionary"
        }
        switch kind {
        case "NSNull": return .null
        case "NSString","NSMutableString":
            let s = try text(id)
            try archives.charge(s.utf8.count)
            return .string(kind,s)
        case "NSData","NSMutableData":
            guard let bytes = collection.data[id] else { throw Stop("未初期化のデータです") }
            try archives.charge(bytes.count)
            return .bytes(kind,bytes)
        case "NSDate":
            guard let date = collection.dates[id] else { throw Stop("未初期化の日付です") }
            return .date(date)
        case "NSNumber":
            return .number(try numberValue(id) ?? 0,collection.floating[id],collection.numberTypes[id])
        case "NSArray","NSMutableArray","NSSet","NSMutableSet":
            let refs = collection.arrays[id] ?? []
            guard refs.count <= 4096 else { throw Stop("アーカイブの要素数上限") }
            return .list(kind,try refs.map { try archiveValue($0,coder) })
        case "NSDictionary","NSMutableDictionary":
            let source = collection.dictionaries[id] ?? [:]
            guard source.count <= 4096 else { throw Stop("アーカイブの要素数上限") }
            var values = [String:ArchiveValue]()
            for (key,ref) in source {
                guard key.hasPrefix("s") || key.hasPrefix("n") else { throw Stop("未対応の辞書キー") }
                try archives.charge(key.utf8.count)
                values[key] = try archiveValue(ref,coder)
            }
            return .dictionary(kind,values)
        default:
            guard objects[id] != nil else { throw Stop("不明なゲストオブジェクト") }
            if archives.secure.contains(coder) {
                let name = "supportsSecureCoding"
                guard let cls = classIDs[kind], let entry = try inheritedMethod(cls,name,isClass:true),
                      try runBlockHelper(entry,cls,registerSelector(name)) & 0xff != 0 else {
                    throw GuestArchives.EncodingFailure.unsupportedClass
                }
            }
            return .custom(kind,try archiveCallback(coder,id,"encodeWithCoder:",[:]).1)
        }
    }

    private func restoreValue(_ value:ArchiveValue,_ coder:Int) throws -> Int {
        try archives.charge()
        archives.depth += 1
        defer { archives.depth -= 1 }
        let ref:Int
        switch value {
        case .absent: return 0
        case .null:
            _ = try foundation("null",0,"NSNull",0)
            return cpu.x[0]
        case let .string(kind,s):
            ref = try make(kind)
            stringValues[ref] = s
        case let .bytes(kind,bytes):
            ref = try make(kind)
            collection.data[ref] = bytes
        case let .date(date):
            ref = try make("NSDate")
            collection.dates[ref] = date
        case let .number(n,real,code):
            ref = try make("NSNumber")
            collection.numbers[ref] = n
            collection.floating[ref] = real
            collection.numberTypes[ref] = code
        case let .list(kind,values):
            ref = try make(kind)
            let items = try values.map { try restoreValue($0,coder) }
            collection.arrays[ref] = items
        case let .dictionary(kind,values):
            ref = try make(kind)
            let items = try values.mapValues { try restoreValue($0,coder) }
            collection.dictionaries[ref] = items
        case let .custom(kind,fields):
            ref = try make(kind)
            return try archiveCallback(coder,ref,"initWithCoder:",fields).0
        }
        return ref
    }

    func archiveCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let writing = kind == "NSKeyedArchiver"
        switch (writing,selector) {
        case (true,"archivedDataWithRootObject:"), (true,"archivedDataWithRootObject:requiringSecureCoding:error:"),
             (false,"unarchiveObjectWithData:"):
            if !writing && (arg == 0 || collection.data[arg]?.isEmpty == true) {
                cpu.x[0] = 0
                return true
            }
            let coder = try make(kind), root = try make("NSString")
            stringValues[root] = "root"
            let saved = cpu.x[3]
            let modern = writing && selector.hasSuffix("requiringSecureCoding:error:")
            let errorOut = modern ? cpu.x[4] : 0
            if modern && saved & 0xff != 0 { archives.secure.insert(coder) }
            defer {
                archives.secure.remove(coder)
                cpu.x[3] = saved
                archives.active[coder] = nil
            }
            if writing {
                let data = try make("NSMutableData")
                collection.data[data] = Data()
                _ = try archiveCall("initForWritingWithMutableData:",coder,kind,data)
                cpu.x[3] = root
                do {
                    _ = try archiveCall("encodeObject:forKey:",coder,kind,arg)
                } catch GuestArchives.EncodingFailure.unsupportedClass {
                    if errorOut != 0 {
                        let domain = try make("NSString"), error = try make("NSError")
                        stringValues[domain] = "NSCocoaErrorDomain"
                        attributes[error] = ["code":4866,"domain":domain]
                        try cpu.write(errorOut,error,8)
                    }
                    cpu.x[0] = 0
                    return true
                }
                _ = try archiveCall("finishEncoding",coder,kind,0)
                let copy = try make("NSData")
                collection.data[copy] = collection.data[data]
                cpu.x[0] = copy
            } else {
                _ = try archiveCall("initForReadingWithData:",coder,kind,arg)
                _ = try archiveCall("decodeObjectForKey:",coder,kind,root)
                let value = cpu.x[0]
                _ = try archiveCall("finishDecoding",coder,kind,0)
                cpu.x[0] = value
            }
            return true
        case (true,"initForWritingWithMutableData:"):
            guard type(arg) == "NSMutableData", archives.active[object] == nil else {
                throw Stop("書き込み先の可変データが必要です")
            }
            archives.active[object] = GuestArchives.Scope(output:arg)
            cpu.x[0] = object
            return true
        case (false,"initForReadingWithData:"):
            guard archives.active[object] == nil else { throw Stop("デコーダーは使用中です") }
            if arg == 0 || collection.data[arg]?.isEmpty == true { cpu.x[0] = 0; return true }
            guard let data = collection.data[arg], data.count == 36, let fields = archives.saved[data] else {
                throw Stop("このゲストで作成されたアーカイブではありません")
            }
            archives.active[object] = GuestArchives.Scope(fields:fields)
            cpu.x[0] = object
            return true
        case (_,"allowsKeyedCoding"): cpu.x[0] = 1; return true
        case (_,"requiresSecureCoding"): cpu.x[0] = archives.secure.contains(object) ? 1 : 0; return true
        default: break
        }
        guard let scope = archives.active[object], writing == (scope.output != 0) else { return false }
        func key(_ ref:Int) throws -> String {
            if image.imports[ref] == "_NSKeyedArchiveRootObjectKey" { return "root" }
            let name = try text(ref)
            guard ref != 0, name.utf8.count <= 1024 else { throw Stop("アーカイブのキーが不正です") }
            return name
        }
        switch (writing,selector) {
        case (true,"finishEncoding"), (false,"finishDecoding"):
            guard !scope.nested else { throw Stop("符号化メソッド内で終了できません") }
            if writing {
                guard archives.saved.count < 1024 else { throw Stop("アーカイブの件数上限") }
                let handle = Data(UUID().uuidString.utf8)
                archives.saved[handle] = scope.fields
                collection.data[scope.output] = handle
                attributes[scope.output]?["bytes"] = nil
            }
            archives.active[object] = nil
        case (true,"encodeObject:forKey:"),(true,"encodeBool:forKey:"),(true,"encodeInteger:forKey:"),
             (true,"encodeInt:forKey:"),(true,"encodeInt32:forKey:"),(true,"encodeInt64:forKey:"),
             (true,"encodeFloat:forKey:"),(true,"encodeDouble:forKey:"):
            let float = selector == "encodeFloat:forKey:", double = selector == "encodeDouble:forKey:"
            let name = try key(float || double ? arg : cpu.x[3])
            try archives.charge(name.utf8.count)
            let value:ArchiveValue
            if selector == "encodeObject:forKey:" { value = try archiveValue(arg,object) }
            else if float || double {
                let real = float ? Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))) :
                                   Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                value = .number(Int(exactly:real) ?? 0,real,float ? 102 : 100)
            } else {
                let narrow = selector == "encodeInt:forKey:" || selector == "encodeInt32:forKey:"
                let n = narrow ? Int(Int32(truncatingIfNeeded:arg)) : arg
                value = .number(selector == "encodeBool:forKey:" ? arg & 1 : n,nil,nil)
            }
            scope.fields[name] = value
        case (false,"containsValueForKey:"):
            cpu.x[0] = try scope.fields[key(arg)] == nil ? 0 : 1
        case (false,"decodeObjectForKey:"):
            let value = try scope.fields[key(arg)] ?? .absent
            cpu.x[0] = try restoreValue(value,object)
        case (false,"decodeBoolForKey:"),(false,"decodeIntegerForKey:"),(false,"decodeIntForKey:"),
             (false,"decodeInt32ForKey:"),(false,"decodeInt64ForKey:"),(false,"decodeDoubleForKey:"),
             (false,"decodeFloatForKey:"):
            let value = try scope.fields[key(arg)] ?? .number(0,nil,nil)
            guard case let .number(n,real,_) = value else { throw Stop("アーカイブの数値型が不正です") }
            switch selector {
            case "decodeBoolForKey:": cpu.x[0] = n == 0 ? 0 : 1
            case "decodeIntForKey:","decodeInt32ForKey:": cpu.x[0] = n & 0xffffffff
            case "decodeFloatForKey:": cpu.fp[0] = Int(Float(real ?? Double(n)).bitPattern)
            case "decodeDoubleForKey:": cpu.fp[0] = Int(truncatingIfNeeded:(real ?? Double(n)).bitPattern)
            default: cpu.x[0] = n
            }
        default: return false
        }
        return true
    }
}
