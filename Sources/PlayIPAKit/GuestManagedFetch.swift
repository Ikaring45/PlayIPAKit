import Foundation

extension UIKitGuest {
    func fetchMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        if selector == "fetchRequestWithEntityName:" || selector == "initWithEntityName:" || selector == "init" {
            let ref = try selector == "fetchRequestWithEntityName:" ? make("NSFetchRequest") : id
            managed.requests[ref] = .init(name:selector == "init" ? "" : try text(arg))
            cpu.x[0] = ref
            return true
        }
        guard var request = managed.requests[id] else { return false }
        switch selector {
        case "setEntity:":
            guard let name = managed.names[arg] else { throw Stop("フェッチ対象が不正です") }
            request.name = name
            attributes[id,default:[:]]["entity"] = arg
        case "entity": cpu.x[0] = attributes[id]?["entity"] ?? 0
        case "entityName": cpu.x[0] = try modelText(request.name)
        case "setPredicate:": request.predicate = arg
        case "predicate": cpu.x[0] = request.predicate
        case "setSortDescriptors:": request.descriptors = arg
        case "sortDescriptors": cpu.x[0] = request.descriptors
        case "setFetchLimit:","setFetchOffset:","setFetchBatchSize:":
            guard arg >= 0 else { throw Stop("フェッチ範囲が不正です") }
            if selector == "setFetchLimit:" { request.limit = arg }
            if selector == "setFetchOffset:" { request.offset = arg }
            if selector == "setFetchBatchSize:" { request.batch = arg }
        case "fetchLimit": cpu.x[0] = request.limit
        case "fetchOffset": cpu.x[0] = request.offset
        case "fetchBatchSize": cpu.x[0] = request.batch
        case "copy","copyWithZone:":
            let copy = try make("NSFetchRequest")
            managed.requests[copy] = request
            attributes[copy] = attributes[id]
            cpu.x[0] = copy
        default: return false
        }
        managed.requests[id] = request
        return true
    }

    private func restoreField(_ value:GuestManagedData.Value) throws -> Int {
        let ref:Int
        switch value {
        case .string(let string): return try modelText(string)
        case .integer(let n):
            ref = try make("NSNumber")
            collection.numbers[ref] = n
        case .real(let x):
            guard x.isFinite else { throw Stop("モデルの数値が不正です") }
            ref = try make("NSNumber")
            collection.floating[ref] = x
            collection.numbers[ref] = Int(exactly:x.rounded(.towardZero)) ?? 0
            collection.numberTypes[ref] = 100
        case .date(let date):
            ref = try make("NSDate")
            collection.dates[ref] = date
        case .blob(let data):
            guard data.count <= cpu.remainingTransfer else { throw Stop("モデルのバイナリ転送量上限") }
            cpu.remainingTransfer -= data.count
            ref = try make("NSData")
            collection.data[ref] = data
        case .uuid(let uuid):
            ref = try make("NSUUID")
            collection.uuids[ref] = uuid
        }
        return ref
    }

    func fetchManaged(_ id:Int,_ state:GuestManagedData.Context,_ request:GuestManagedData.Request) throws -> [Int] {
        let name = request.name
        guard let entity = try managedSchema(id).1[name] else { throw Stop("未登録のフェッチ対象です") }
        var results = [Int]()
        if let parent = attributes[id]?["parentContext"], let source = managed.contexts[parent] {
            let peers = try fetchManaged(parent,source,.init(name:name))
            for peer in peers {
                if let ref = state.byRow[-peer] {
                    if managed.records[ref]?.deleted == false { results.append(ref) }
                } else if let values = managed.records[peer]?.values {
                    let ref = try registerRecord(name,id,row:-peer)
                    managed.records[ref]?.values = values
                    managed.records[ref]?.original = values
                    results.append(ref)
                }
            }
        } else {
            results = try readManagedRows(id,state,name,entity)
        }
        for ref in state.members.sorted() {
            if let record = managed.records[ref], record.entity == name, record.row == 0, !record.deleted {
                results.append(ref)
            }
        }
        return try applyRequest(request,entity,results)
    }

    private func readManagedRows(_ id:Int,_ state:GuestManagedData.Context,_ name:String,_ entity:GuestModel.Entity) throws -> [Int] {
        let store = try managedStore(id)
        let rows = try sql.readModel(store.path,entity:name)
        var results = [Int]()
        for row in rows {
            if let ref = state.byRow[row.id] {
                if managed.records[ref]?.deleted == false { results.append(ref) }
                continue
            }
            let fields = try PropertyListDecoder().decode([String:GuestManagedData.Value].self,from:row.payload)
            guard fields.count <= entity.fields.count, fields.keys.allSatisfy({ entity.fields[$0] != nil }) else {
                throw Stop("保存された属性がモデルと一致しません")
            }
            let values = try fields.mapValues(restoreField)
            let ref = try registerRecord(name,id,row:row.id)
            managed.records[ref]?.values = values
            managed.records[ref]?.original = values
            managed.records[ref]?.storedPayload = row.payload
            results.append(ref)
        }
        return results
    }

    private func applyRequest(_ request:GuestManagedData.Request,_ entity:GuestModel.Entity,_ source:[Int]) throws -> [Int] {
        var results = source
        if request.predicate != 0 {
            guard let comparison = collection.predicates[request.predicate] else { throw Stop("未対応のフェッチ条件") }
            results = try results.filter { try compareGuest($0,comparison) }
        }
        if request.descriptors != 0 {
            guard let descriptors = collection.arrays[request.descriptors], descriptors.count <= 8 else {
                throw Stop("並べ替え条件が不正です")
            }
            for ref in descriptors.reversed() {
                guard let key = attributes[ref]?["key"], let ascending = attributes[ref]?["ascending"] else {
                    throw Stop("未対応の並べ替え条件")
                }
                let field = try text(key)
                guard entity.fields[field] != nil else { throw Stop("未登録の並べ替え属性") }
                results = try results.sorted { a,b in
                    let x = managed.records[a]?.values[field] ?? 0
                    let y = managed.records[b]?.values[field] ?? 0
                    if x == 0 || y == 0 { return ascending != 0 ? x < y : x > y }
                    return try compareGuest(x,.init(key:nil,operation:ascending != 0 ? "<" : ">",reference:y))
                }
            }
        }
        return Array(results.dropFirst(request.offset).prefix(request.limit == 0 ? results.count : request.limit))
    }
}
