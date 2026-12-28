import Foundation

extension UIKitGuest {
    // Build a bounded value tree before replacing an in-memory guest file.
    // Never give a guest pathname or a guest object to a host file writer.
    func writeGuestPlist(_ root:Int,to path:String?) -> Bool {
        guard let path, path.hasPrefix("/App/"), !path.hasSuffix("/"), path.utf8.count <= 4096,
              !path.utf8.contains(0), !path.split(separator:"/").contains(".."),
              !collection.directories.contains(path),
              collection.directories.contains((path as NSString).deletingLastPathComponent) else { return false }
        let limit = min(4 << 20,cpu.remainingTransfer)
        var budget = limit, nodes = 16384, active = Set<Int>()
        func value(_ ref:Int,_ depth:Int) throws -> Any {
            guard depth <= 20, nodes > 0, budget >= 1, active.insert(ref).inserted else {
                throw Stop("プロパティリストの階層、参照または容量が不正です")
            }
            nodes -= 1
            budget -= 1
            defer { active.remove(ref) }
            switch type(ref) {
            case "NSString","NSMutableString":
                let string = try text(ref)
                guard string.utf8.count <= budget else { throw Stop("文字列の容量超過") }
                budget -= string.utf8.count
                return string
            case "NSNumber":
                if let number = collection.floating[ref] { return NSNumber(value:number) }
                guard let number = try numberValue(ref) else { break }
                if attributes[ref]?["boolean"] == 1 || image.imports[ref] == "___kCFBooleanTrue" ||
                    image.imports[ref] == "___kCFBooleanFalse" { return NSNumber(value:number != 0) }
                if collection.numberTypes[ref] == 81 { return NSNumber(value:UInt(bitPattern:number)) }
                return NSNumber(value:number)
            case "NSDate":
                if let time = collection.dates[ref], time.isFinite { return Date(timeIntervalSinceReferenceDate:time) }
            case "NSData","NSMutableData":
                if let data = collection.data[ref], data.count <= budget {
                    budget -= data.count
                    return data
                }
            case "NSArray","NSMutableArray":
                let refs = collection.arrays[ref] ?? []
                guard refs.count <= min(4096,nodes) else { break }
                return try refs.map { try value($0,depth+1) }
            case "NSDictionary","NSMutableDictionary":
                let entries = collection.dictionaries[ref] ?? [:]
                guard entries.count <= min(4096,nodes) else { break }
                var result = [String:Any]()
                for (key,child) in entries {
                    guard key.first == "s", key.utf8.count <= budget else { throw Stop("辞書キーが不正です") }
                    budget -= key.utf8.count
                    result[String(key.dropFirst())] = try value(child,depth+1)
                }
                return result
            default: break
            }
            throw Stop("プロパティリストの値が不正です")
        }
        guard let tree = try? value(root,0),
              let data = try? PropertyListSerialization.data(fromPropertyList:tree,format:.binary,options:0),
              data.count <= limit, collection.storeFile(data,at:path) else { return false }
        cpu.remainingTransfer -= data.count
        return true
    }
}
