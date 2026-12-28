import Foundation

// Read only the metadata of a versioned model. Never instantiate classes
// named in a guest archive or pass guest URLs to the host's Core Data stack.
struct GuestModel {
    let version:String
    let bytes:Data
    let hashes:[String:Data]

    init?(_ directory:String,resources:[String:Data]) {
        guard directory.hasSuffix(".momd"), directory.utf8.count <= 255,
              !directory.contains("/"), !directory.contains("\\"), !directory.contains("\0") else { return nil }
        let prefix = "/" + directory + "/"
        guard let index = resources[prefix+"VersionInfo.plist"], index.count <= 524288,
              let info = (try? PropertyListSerialization.propertyList(from:index,format:nil)) as? [String:Any],
              let current = info["NSManagedObjectModel_CurrentVersionName"] as? String,
              !current.isEmpty, current.utf8.count <= 251, !current.contains("/"),
              !current.contains("\\"), !current.contains("\0"),
              let versions = info["NSManagedObjectModel_VersionHashes"] as? [String:Any],
              let entities = versions[current] as? [String:Data], (1...512).contains(entities.count),
              entities.allSatisfy({ !$0.key.isEmpty && $0.key.utf8.count <= 512 && $0.value.count == 32 }),
              let model = resources[prefix+current+".mom"], model.count <= 2 << 20,
              let archive = (try? PropertyListSerialization.propertyList(from:model,format:nil)) as? [String:Any],
              archive["$archiver"] as? String == "NSKeyedArchiver",
              let top = archive["$top"] as? [String:Any], top["root"] != nil,
              let objects = archive["$objects"] as? [Any], objects.count <= 65536 else { return nil }
        var names = Set<String>(), classes = Set<String>()
        var hasModel = false, entityCount = 0
        for item in objects {
            if let name = item as? String { names.insert(name) }
            guard let record = item as? [String:Any] else { continue }
            if let name = record["$classname"] as? String { classes.insert(name) }
            if record["NSEntities"] != nil { hasModel = true }
            if record["NSEntityName"] != nil { entityCount += 1 }
        }
        guard hasModel, classes.contains("NSManagedObjectModel"), classes.contains("NSEntityDescription"),
              entityCount == entities.count, entities.keys.allSatisfy({ names.contains($0) }) else { return nil }
        version = current
        bytes = model
        hashes = entities
    }
}
