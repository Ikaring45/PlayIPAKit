import Foundation

extension UIKitGuest {
    func performModelBlock(_ id:Int,_ block:Int,sync:Bool) throws {
        if sync {
            let entry = try cpu.read(block &+ 16,8)
            try runBlockHelper(entry,block,0)
        } else {
            let main = attributes[id]?["concurrencyType"] == 2
            try enqueueOperation(block,queue:main ? mainOperationQueue : id)
        }
    }

    func contextMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "init","initWithConcurrencyType:":
            let mode = selector == "init" ? 0 : arg
            guard (0...2).contains(mode), managed.contexts.count < 256 else { throw Stop("コンテキストの種類または件数上限") }
            managed.contexts[id] = .init()
            attributes[id,default:[:]]["concurrencyType"] = mode
            cpu.x[0] = id
            return true
        default: break
        }
        guard let state = managed.contexts[id] else { return false }
        switch selector {
        case "setPersistentStoreCoordinator:","setParentContext:":
            guard state.members.isEmpty else { throw Stop("使用中のストアは変更できません") }
            let parent = selector == "setParentContext:"
            if parent && arg != 0 {
                var current = arg, seen = Set([id])
                while current != 0 {
                    guard seen.insert(current).inserted, seen.count <= 32, managed.contexts[current] != nil else {
                        throw Stop("親コンテキストが不正です")
                    }
                    current = attributes[current]?["parentContext"] ?? 0
                }
            }
            attributes[id]?["persistentStoreCoordinator"] = parent || arg == 0 ? nil : arg
            attributes[id]?["parentContext"] = !parent || arg == 0 ? nil : arg
        case "concurrencyType","parentContext","persistentStoreCoordinator","undoManager","mergePolicy",
             "name","transactionAuthor","stalenessInterval","retainsRegisteredObjects","automaticallyMergesChangesFromParent":
            let value = attributes[id]?[selector] ?? 0
            if selector == "stalenessInterval" { cpu.fp[0] = value; cpu.fpHigh[0] = 0 }
            else { cpu.x[0] = value }
        case "setUndoManager:","setMergePolicy:","setTransactionAuthor:","setName:","setStalenessInterval:",
             "setRetainsRegisteredObjects:","setAutomaticallyMergesChangesFromParent:":
            let key = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
            attributes[id,default:[:]][key] = selector == "setStalenessInterval:" ? cpu.fp[0] : arg
        case "hasChanges":
            cpu.x[0] = state.members.contains { managed.records[$0]?.changed == true } ? 1 : 0
        case "registeredObjects","insertedObjects","updatedObjects","deletedObjects":
            let refs = state.members.filter { ref in
                guard let record = managed.records[ref] else { return false }
                switch selector {
                case "insertedObjects": return record.row == 0 && !record.deleted
                case "deletedObjects": return record.deleted
                case "updatedObjects": return record.row != 0 && record.changed && !record.deleted
                default: return true
                }
            }
            cpu.x[0] = try modelList(refs.sorted(),kind:"NSSet")
        case "deleteObject:":
            guard state.members.contains(arg) else { throw Stop("異なるコンテキストの削除です") }
            managed.records[arg]?.deleted = true
        case "reset","rollback":
            for ref in Array(state.members) {
                guard let record = managed.records[ref] else { continue }
                if selector == "reset" || record.row == 0 {
                    state.members.remove(ref)
                    state.byRow[record.row] = nil
                    managed.records[ref] = nil
                } else {
                    record.values = record.original
                    record.deleted = false
                }
            }
        case "performBlock:","performBlockAndWait:": try performModelBlock(id,arg,sync:selector.hasSuffix("AndWait:"))
        case "save:":
            do { try saveContext(id,state); cpu.x[0] = 1 }
            catch { try modelFailure(arg,134030) }
        case "executeFetchRequest:error:","countForFetchRequest:error:":
            let count = selector == "countForFetchRequest:error:"
            let errorSlot = cpu.x[3]
            guard let request = managed.requests[arg] else { try modelFailure(errorSlot,134060,returning:count ? Int.max : 0); return true }
            do {
                let result = try fetchManaged(id,state,request)
                cpu.x[0] = try count ? result.count : modelList(result)
            } catch { try modelFailure(errorSlot,134060,returning:count ? Int.max : 0) }
        default: return false
        }
        return true
    }

    func managedField(_ record:GuestManagedData.Record,_ name:String) throws -> Int {
        guard try managedSchema(record.context).1[record.entity]?.fields[name] != nil else {
            throw Stop("Core Data の属性が未定義です")
        }
        return record.values[name] ?? 0
    }

    func recordMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        guard let record = managed.records[id] else { return false }
        switch selector {
        case "entity": cpu.x[0] = try managedDescription(record.entity,context:record.context)
        case "managedObjectContext": cpu.x[0] = record.context
        case "isDeleted": cpu.x[0] = record.deleted ? 1 : 0
        case "isInserted": cpu.x[0] = record.row == 0 && !record.deleted ? 1 : 0
        case "isUpdated": cpu.x[0] = record.row != 0 && record.changed && !record.deleted ? 1 : 0
        case "hasChanges": cpu.x[0] = record.changed ? 1 : 0
        case "isFault": cpu.x[0] = 0
        case "valueForKey:","primitiveValueForKey:": cpu.x[0] = try managedField(record,text(arg))
        case "setValue:forKey:","setPrimitiveValue:forKey:":
            let name = try text(cpu.x[3])
            _ = try managedField(record,name)
            record.values[name] = arg == 0 ? nil : arg
        default:
            guard let fields = try managedSchema(record.context).1[record.entity]?.fields else { return false }
            if fields[selector] != nil { cpu.x[0] = record.values[selector] ?? 0 }
            else if selector.hasPrefix("set"), selector.hasSuffix(":"), selector.count > 4 {
                let key = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
                guard fields[key] != nil else { return false }
                record.values[key] = arg == 0 ? nil : arg
            } else { return false }
        }
        return true
    }

    private func persistedValue(_ ref:Int,_ typeCode:Int) throws -> GuestManagedData.Value {
        guard collection.floating[ref]?.isFinite != false else { throw Stop("モデルの数値が不正です") }
        switch typeCode {
        case 100,200,300,800:
            if let n = try numberValue(ref) {
                if typeCode == 100 && Int16(exactly:n) == nil || typeCode == 200 && Int32(exactly:n) == nil { break }
                return .integer(typeCode == 800 ? (n == 0 ? 0 : 1) : n)
            }
        case 400,500,600:
            if let n = collection.floating[ref] { return .real(n) }
            if let n = try numberValue(ref) { return .real(Double(n)) }
        case 700:
            if type(ref).hasSuffix("String") { return .string(try text(ref)) }
        case 900:
            if let date = collection.dates[ref] { return .date(date) }
        case 1000:
            if let data = collection.data[ref] { return .blob(data) }
        case 1100:
            if let uuid = collection.uuids[ref] { return .uuid(uuid) }
        default: break
        }
        throw Stop("Core Data の属性型が不一致または未対応です")
    }

    // Changes in a child are staged on separate parent objects. Resolve all
    // peers before mutating the parent so an allocation failure stays atomic.
    private func saveIntoParent(_ parent:Int,changed:[Int],state:GuestManagedData.Context) throws {
        guard let destination = managed.contexts[parent] else { throw Stop("親コンテキストがありません") }
        var peers = [Int:Int](), allocated = [Int]()
        do {
            for ref in changed {
                guard let record = managed.records[ref] else { throw Stop("管理対象がありません") }
                if record.row == 0 {
                    if !record.deleted {
                        let peer = try registerRecord(record.entity,parent)
                        allocated.append(peer)
                        peers[ref] = peer
                    }
                } else {
                    let peer = -record.row
                    guard destination.members.contains(peer), let target = managed.records[peer],
                          !target.deleted, target.values == record.original else { throw Stop("親の変更と競合しました") }
                    peers[ref] = peer
                }
            }
        } catch {
            for peer in allocated {
                destination.members.remove(peer)
                managed.records[peer] = nil
            }
            throw error
        }
        for ref in changed {
            guard let record = managed.records[ref] else { continue }
            if let peer = peers[ref], let target = managed.records[peer] {
                target.values = record.values
                target.deleted = record.deleted
                record.original = record.values
                record.row = -peer
            }
            if record.deleted {
                state.byRow[record.row] = nil
                state.members.remove(ref)
                managed.records[ref] = nil
            } else { state.byRow[record.row] = ref }
        }
    }

    private func saveContext(_ id:Int,_ state:GuestManagedData.Context) throws {
        let changed = state.members.sorted().filter { managed.records[$0]?.changed == true }
        guard !changed.isEmpty else { return }
        let store = try managedStore(id)
        guard !store.readOnly else { throw Stop("書き込みできないコンテキストです") }
        let schema = try managedSchema(id).1
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var rows = [GuestSQLite.ModelRow](), saved = [GuestManagedData.Record]()
        var originals = [Int:GuestSQLite.ModelRow]()
        var deleted = [Int](), size = 0
        for ref in changed {
            guard let record = managed.records[ref], let entity = schema[record.entity] else { throw Stop("エンティティが不正です") }
            if record.row > 0 {
                guard let payload = record.storedPayload else { throw Stop("保存済みの行情報がありません") }
                originals[record.row] = .init(id:record.row,entity:record.entity,payload:payload)
            }
            if record.deleted {
                if record.row != 0 { deleted.append(record.row) }
                continue
            }
            var fields = [String:GuestManagedData.Value]()
            var remaining = 524288
            for (key,field) in entity.fields {
                if let ref = record.values[key] {
                    let value = try persistedValue(ref,field.type)
                    remaining -= key.utf8.count + 8
                    switch value {
                    case .blob(let data): remaining -= data.count
                    case .string(let text): remaining -= text.utf8.count
                    default: break
                    }
                    guard remaining >= 0 else { throw Stop("モデルの保存サイズ上限") }
                    fields[key] = value
                } else if !field.optional { throw Stop("必須の属性がありません") }
            }
            let payload = try encoder.encode(fields)
            size += payload.count
            guard payload.count <= 524288, size <= 4 << 20 else { throw Stop("モデルの保存サイズ上限") }
            rows.append(.init(id:record.row,entity:record.entity,payload:payload))
            saved.append(record)
        }
        if let parent = attributes[id]?["parentContext"] {
            try saveIntoParent(parent,changed:changed,state:state)
            return
        }
        let ids = try sql.saveModel(store.path,rows:rows,deleted:deleted,originals:originals)
        for (i,record) in saved.enumerated() {
            record.row = ids[i]
            record.storedPayload = rows[i].payload
            record.original = record.values
        }
        for ref in changed {
            guard let record = managed.records[ref] else { continue }
            if record.deleted {
                state.byRow[record.row] = nil
                state.members.remove(ref)
                managed.records[ref] = nil
            } else { state.byRow[record.row] = ref }
        }
    }
}
