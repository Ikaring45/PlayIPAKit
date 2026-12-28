import Foundation

// Only integer guest references live in these tables. Contexts do not
// share managed object identities. Values cross a store boundary as data.
final class GuestManagedData {
    struct Store {
        let path:String
        let coordinator:Int
        let readOnly:Bool
    }
    final class Context {
        var members = Set<Int>()
        var byRow = [Int:Int]()
    }
    final class Record {
        let entity:String
        let context:Int
        // Zero until insertion is saved. Root contexts use positive SQLite IDs.
        // Child contexts use a negative parent object reference, even before
        // the parent has assigned a permanent ID.
        var row:Int
        var values = [String:Int]()
        var original = [String:Int]()
        // Keep the exact bytes from the last root fetch or successful save.
        // Re-encoding a dictionary need not reproduce the same plist bytes.
        var storedPayload:Data?
        var deleted = false
        var changed:Bool { row == 0 || deleted || original != values }
        init(_ entity:String,_ context:Int,row:Int = 0) {
            self.entity = entity
            self.context = context
            self.row = row
        }
    }
    struct Request {
        var name = ""
        var predicate = 0, descriptors = 0, limit = 0, offset = 0, batch = 0
    }
    enum Value:Codable {
        case integer(Int), real(Double), string(String), blob(Data), date(Double), uuid(UUID)
    }
    var stores = [Int:Store]()
    var coordinators = [Int:Int]()
    var contexts = [Int:Context]()
    var records = [Int:Record]()
    var requests = [Int:Request]()
    var schemas = [Int:[String:GuestModel.Entity]]()
    var descriptions = [Int:[String:Int]]()
    var names = [Int:String]()
}

extension UIKitGuest {
    func modelText(_ value:String) throws -> Int {
        let ref = try make("NSString")
        stringValues[ref] = value
        return ref
    }

    func modelList(_ values:[Int],kind:String = "NSArray") throws -> Int {
        guard values.count <= 4096, collection.entries <= cpu.objectLimit*8 - values.count else {
            throw Stop("Core Data コレクションの上限")
        }
        collection.entries += values.count
        let list = try make(kind)
        collection.arrays[list] = values
        return list
    }

    func modelFailure(_ slot:Int,_ code:Int,returning:Int = 0) throws {
        if slot != 0 {
            let error = try make("NSError")
            attributes[error] = ["code":code,"domain":try modelText("NSCocoaErrorDomain")]
            try cpu.write(slot,error,8)
        }
        cpu.x[0] = returning
    }

    private func attachStore(_ coordinator:Int,_ typeRef:Int) throws {
        let url = cpu.x[4], options = cpu.x[5], slot = cpu.x[6]
        guard try text(typeRef) == "SQLite", cpu.x[3] == 0,
              let model = attributes[coordinator]?["managedObjectModel"], let source = collection.models[model],
              let path = collection.filePaths[url], path.hasPrefix("/App/"), path.utf8.count <= 4096,
              !path.contains("\0"), !path.contains("\\"), !path.split(separator:"/").contains(".."),
              managed.coordinators[coordinator] == nil, collection.files[path] == nil else {
            try modelFailure(slot,134080)
            return
        }
        if type(options) == "NSConstantDictionary" { _ = try foundation("count",options,"NSConstantDictionary",0) }
        let settings = collection.dictionaries[options] ?? [:]
        let readOnly = try numberValue(settings["sNSReadOnlyPersistentStoreOption"] ?? 0) == 1
        // Never pass guest PRAGMA strings or filesystem options to native SQLite.
        // An incompatible model is rejected even when automatic migration was requested.
        do {
            if managed.schemas[model] == nil { managed.schemas[model] = try source.schema() }
            try sql.attachModel(path,hashes:source.hashes,readOnly:readOnly)
        } catch {
            try modelFailure(slot,134080)
            return
        }
        let ref = try make("NSPersistentStore")
        managed.stores[ref] = .init(path:path,coordinator:coordinator,readOnly:readOnly)
        managed.coordinators[coordinator] = ref
        attributes[ref] = ["URL":url,"type":typeRef,"options":options,"identifier":try modelText(UUID().uuidString)]
        cpu.x[0] = ref
    }

    func managedStore(_ context:Int) throws -> GuestManagedData.Store {
        var current = context
        for _ in 0..<32 {
            if let coordinator = attributes[current]?["persistentStoreCoordinator"],
               let store = managed.coordinators[coordinator], let found = managed.stores[store] { return found }
            guard let next = attributes[current]?["parentContext"] else { break }
            current = next
        }
        throw Stop("コンテキストにストアがありません")
    }

    func managedSchema(_ context:Int) throws -> (Int,[String:GuestModel.Entity]) {
        let coordinator = try managedStore(context).coordinator
        guard let model = attributes[coordinator]?["managedObjectModel"], let schema = managed.schemas[model] else {
            throw Stop("コンテキストにモデルがありません")
        }
        return (model,schema)
    }

    func managedDescription(_ entity:String,context:Int) throws -> Int {
        let (model,schema) = try managedSchema(context)
        guard let definition = schema[entity] else { return 0 }
        if let ref = managed.descriptions[model]?[entity] { return ref }
        let ref = try make("NSEntityDescription")
        managed.names[ref] = entity
        attributes[ref] = ["name":try modelText(entity),"managedObjectClassName":try modelText(definition.className),
                           "managedObjectModel":model]
        managed.descriptions[model,default:[:]][entity] = ref
        return ref
    }

    func registerRecord(_ entity:String,_ context:Int,row:Int = 0,ref:Int? = nil) throws -> Int {
        guard let state = managed.contexts[context], state.members.count < 4096,
              let definition = try managedSchema(context).1[entity] else { throw Stop("未登録のエンティティまたは件数超過") }
        let kind = classIDs[definition.className] == nil ? "NSManagedObject" : definition.className
        let object = try ref ?? make(kind)
        guard managed.records[object] == nil else { throw Stop("オブジェクトの重複登録") }
        managed.records[object] = .init(entity,context,row:row)
        state.members.insert(object)
        if row != 0 { state.byRow[row] = object }
        return object
    }

    func managedMessage(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        switch kind {
        case "NSPersistentStoreCoordinator":
            switch selector {
            case "addPersistentStoreWithType:configuration:URL:options:error:": try attachStore(id,arg)
            case "persistentStores":
                guard attributes[id]?["managedObjectModel"] != nil else { return false }
                cpu.x[0] = try modelList(managed.coordinators[id].map { [$0] } ?? [])
            case "persistentStoreForURL:":
                let store = managed.coordinators[id] ?? 0
                cpu.x[0] = managed.stores[store]?.path == collection.filePaths[arg] ? store : 0
            case "URLForPersistentStore:":
                cpu.x[0] = managed.coordinators[id] == arg ? (attributes[arg]?["URL"] ?? 0) : 0
            case "removePersistentStore:error:":
                guard managed.coordinators[id] == arg else { try modelFailure(second,134060); return true }
                for (key,state) in managed.contexts where (try? managedStore(key).coordinator) == id {
                    for ref in state.members { managed.records[ref] = nil }
                    state.members.removeAll()
                    state.byRow.removeAll()
                }
                managed.coordinators[id] = nil
                managed.stores[arg] = nil
                cpu.x[0] = 1
            case "performBlock:","performBlockAndWait:": try performModelBlock(id,arg,sync:selector.hasSuffix("AndWait:"))
            default: return false
            }
        case "NSPersistentStore":
            guard let store = managed.stores[id] else { return false }
            switch selector {
            case "type","URL","identifier","options","configurationName": cpu.x[0] = attributes[id]?[selector] ?? 0
            case "isReadOnly": cpu.x[0] = store.readOnly ? 1 : 0
            case "persistentStoreCoordinator": cpu.x[0] = store.coordinator
            default: return false
            }
        case "NSManagedObjectContext": return try contextMessage(selector,id,arg)
        case "NSFetchRequest": return try fetchMessage(selector,id,arg)
        case "NSEntityDescription":
            switch selector {
            case "entityForName:inManagedObjectContext:": cpu.x[0] = try managedDescription(text(arg),context:second)
            case "insertNewObjectForEntityForName:inManagedObjectContext:": cpu.x[0] = try registerRecord(text(arg),second)
            case "name","managedObjectClassName","managedObjectModel": cpu.x[0] = attributes[id]?[selector] ?? 0
            default: return false
            }
        case "NSManagedObject":
            if selector == "initWithEntity:insertIntoManagedObjectContext:", let name = managed.names[arg] {
                cpu.x[0] = try registerRecord(name,second,ref:id)
            } else { return try recordMessage(selector,id,arg) }
        default: return false
        }
        return true
    }
}
