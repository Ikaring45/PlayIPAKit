import Foundation
import GuestSQLiteC
#if canImport(SQLite3)
import SQLite3
#endif

// Guest handles are small regions in the interpreter heap. No native pointer
// crosses the boundary. A guest path is only a key in this session's map.
final class GuestSQLite {
    private final class Database {
        let db:OpaquePointer
        let policy:UnsafeMutableRawPointer
        var busyBlock = 0
        var modelHashes:[String:Data]?
        var checkModel = false
        let name:String?
        init?(_ name:String? = nil) {
            self.name = name
            var handle:OpaquePointer?
            // Only host-generated identifiers reach SQLite. The MEMORY flag
            // keeps the database in memory even when URI handling is disabled.
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_MEMORY
            let path = name.map { "file:" + $0 + "?mode=memory&cache=shared" } ?? ":memory:"
            let rc = sqlite3_open_v2(path,&handle,
                                     flags | (name == nil ? SQLITE_OPEN_PRIVATECACHE : SQLITE_OPEN_SHAREDCACHE | SQLITE_OPEN_URI),nil)
            guard rc == SQLITE_OK, let handle, let policy = pg_guard_create(handle) else {
                sqlite3_close(handle)
                return nil
            }
            self.db = handle
            self.policy = policy
        }
        deinit {
            sqlite3_close(db)
            pg_guard_free(policy)
        }
    }
    private struct Statement {
        let owner:Int
        let pointer:OpaquePointer
        var row = false
    }
    // Some system SQLite builds omit shared-cache support. Probe real
    // visibility before allowing independent handles for one logical name.
    static let sharesNamedMemory:Bool = {
        let name = "playipa-" + UUID().uuidString
        guard let first = Database(name), let second = Database(name) else { return false }
        guard sqlite3_exec(first.db,"CREATE TABLE probe(n INTEGER)",nil,nil,nil) == SQLITE_OK else { return false }
        return sqlite3_exec(second.db,"SELECT n FROM probe",nil,nil,nil) == SQLITE_OK
    }()
    private var databases = [Int:Database]()
    private var named = [String:Database]()
    private var statements = [Int:Statement]()
    private var closing = Set<Int>()
    private var errors = Set<Int>()
    private var version = 0
    private var remainingCalls = 100_000
    private var modelTransfer = 32 << 20

    deinit {
        for s in statements.values { sqlite3_finalize(s.pointer) }
    }

    private func bytes(_ cpu:GuestCPU,_ address:Int,count:Int = -1,limit:Int = 262144) throws -> [UInt8] {
        let maximum = min(cpu.remainingTransfer,limit)
        guard address != 0, count <= maximum, count >= -1 else { throw Stop("SQLite 入力の上限またはアドレス不正") }
        var data = [UInt8]()
        if count >= 0 { data.reserveCapacity(count) }
        for i in 0..<(count < 0 ? maximum + 1 : count) {
            let c = try cpu.read(address &+ i,1)
            if count < 0 && c == 0 { break }
            guard i < maximum else { throw Stop("SQLite 文字列上限") }
            data.append(UInt8(c))
        }
        cpu.remainingTransfer -= data.count
        return data
    }

    private func output(_ cpu:GuestCPU,_ source:UnsafeRawPointer?,count:Int) throws -> Int {
        guard let source else { return 0 }
        guard (0...min(cpu.remainingTransfer,1<<20)).contains(count) else { throw Stop("SQLite 出力上限") }
        cpu.remainingTransfer -= count
        let dest = try cpu.reserve(count+1)
        for i in 0..<count { try cpu.write(dest+i,Int(source.load(fromByteOffset:i,as:UInt8.self)),1) }
        try cpu.write(dest+count,0,1)
        return dest
    }

    private func cString(_ cpu:GuestCPU,_ source:UnsafePointer<CChar>?) throws -> Int {
        guard let source else { return 0 }
        return try output(cpu,source,count:strlen(source))
    }

    func contains(_ path:String) -> Bool { named[path] != nil }
    var virtualPaths:[String] { Array(named.keys) }

    private func open(_ cpu:GuestCPU,_ path:String,slot:Int,flags:Int32) throws -> Int32 {
        try cpu.write(slot,0,8)
        guard databases.count < 16 else { return SQLITE_FULL }
        let memory = path == ":memory:" || path.isEmpty || flags & SQLITE_OPEN_MEMORY != 0
        guard memory || (path.hasPrefix("/App/") && !path.split(separator:"/").contains("..")) else {
            return SQLITE_CANTOPEN
        }
        guard flags & SQLITE_OPEN_READWRITE != 0 else { return SQLITE_CANTOPEN }
        let db:Database
        if !memory, let saved = named[path] {
            saved.checkModel = true
            if databases.values.contains(where:{ $0 === saved }) {
                guard Self.sharesNamedMemory, let name = saved.name else { return SQLITE_BUSY }
                guard let connection = Database(name) else { return SQLITE_CANTOPEN }
                db = connection
            } else { db = saved }
        } else {
            guard memory || flags & SQLITE_OPEN_CREATE != 0 else { return SQLITE_CANTOPEN }
            guard memory || named.count < 12 else { return SQLITE_FULL }
            let name = memory ? nil : "playipa-" + UUID().uuidString
            guard let fresh = Database(name) else { return SQLITE_CANTOPEN }
            db = fresh
            if !memory { named[path] = fresh }
        }
        let id = try cpu.reserve(16)
        databases[id] = db
        try cpu.write(slot,id,8)
        return SQLITE_OK
    }

    private func finishClose(_ id:Int) {
        guard let db = databases.removeValue(forKey:id) else { return }
        closing.remove(id)
        db.busyBlock = 0
        if sqlite3_get_autocommit(db.db) == 0 {
            pg_guard_reset(db.policy)
            sqlite3_exec(db.db,"ROLLBACK",nil,nil,nil)
        }
    }

    private func prepare(_ cpu:GuestCPU,_ db:Database,_ v3:Bool) throws -> Int32 {
        let x = cpu.x, slot = x[v3 ? 4 : 3], tail = x[v3 ? 5 : 4]
        try cpu.write(slot,0,8)
        if tail != 0 { try cpu.write(tail,x[1],8) }
        guard statements.count < 256 else { return SQLITE_FULL }
        let length = Int(Int32(truncatingIfNeeded:x[2]))
        var sql = try bytes(cpu,x[1],count:max(-1,length))
        sql.append(0)
        var stmt:OpaquePointer?
        var consumed = 0
        let rc = sql.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) -> Int32 in
            let start = buffer.bindMemory(to:CChar.self).baseAddress!
            var end:UnsafePointer<CChar>?
            let size = Int32(buffer.count-1)
            let status = v3 ?
                sqlite3_prepare_v3(db.db,start,size,UInt32(truncatingIfNeeded:x[3]),&stmt,&end) :
                sqlite3_prepare_v2(db.db,start,size,&stmt,&end)
            if let end { consumed = start.distance(to:end) }
            return status
        }
        defer { if let stmt { sqlite3_finalize(stmt) } }
        if tail != 0 { try cpu.write(tail,x[1] &+ consumed,8) }
        if rc == SQLITE_OK, let pointer = stmt {
            let key = try cpu.reserve(16)
            try cpu.write(slot,key,8)
            statements[key] = Statement(owner:x[0],pointer:pointer)
            stmt = nil
        }
        return rc
    }

    func call(_ op:String,_ cpu:GuestCPU) throws {
        guard remainingCalls > 0 else { throw Stop("SQLite 呼び出し上限") }
        remainingCalls -= 1
        let x = cpu.x, id = x[0]
        func result(_ code:Int32) { cpu.x[0] = Int(UInt32(bitPattern:code)) }
        switch op {
        case "open","open_v2":
            if op == "open_v2", x[3] != 0 {
                try cpu.write(x[1],0,8)
                result(SQLITE_CANTOPEN)
                return
            }
            let name = try bytes(cpu,id,limit:4096)
            guard let path = String(bytes:name,encoding:.utf8) else {
                try cpu.write(x[1],0,8)
                result(SQLITE_CANTOPEN)
                return
            }
            let flags = op == "open" ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : Int32(truncatingIfNeeded:x[2])
            result(try open(cpu,path,slot:x[1],flags:flags))
        case "errcode" where id == 0, "extended_errcode" where id == 0:
            // SQLite defines diagnostics for a null connection after an
            // unsuccessful open. Keep rejecting unknown non-zero handles.
            result(SQLITE_NOMEM)
        case "errmsg" where id == 0:
            cpu.x[0] = try cString(cpu,sqlite3_errstr(SQLITE_NOMEM))
        case "libversion_number": result(sqlite3_libversion_number())
        case "libversion":
            if version == 0 { version = try cString(cpu,sqlite3_libversion()) }
            cpu.x[0] = version
        case "threadsafe": result(sqlite3_threadsafe())
        case "errstr": cpu.x[0] = try cString(cpu,sqlite3_errstr(Int32(truncatingIfNeeded:id)))
        case "free":
            if id != 0 {
                guard errors.remove(id) != nil else { throw Stop("SQLite 解放対象が不正です") }
                try cpu.release(id)
            }
        case "close", "close_v2":
            guard id != 0 else { result(SQLITE_OK); return }
            guard databases[id] != nil, !closing.contains(id) else { result(SQLITE_MISUSE); return }
            if statements.values.contains(where:{ $0.owner == id }) {
                if op == "close" { result(SQLITE_BUSY); return }
                closing.insert(id)
            } else { finishClose(id) }
            result(SQLITE_OK)
        case "finalize":
            guard id != 0 else { result(SQLITE_OK); return }
            guard let statement = statements.removeValue(forKey:id) else { result(SQLITE_MISUSE); return }
            result(sqlite3_finalize(statement.pointer))
            if closing.contains(statement.owner), !statements.values.contains(where:{ $0.owner == statement.owner }) {
                finishClose(statement.owner)
            }
        default:
            if let db = databases[id], !closing.contains(id) {
                pg_guard_reset(db.policy)
                switch op {
                case "prepare_v2","prepare_v3": result(try prepare(cpu,db,op == "prepare_v3"))
                case "exec":
                    guard x[2] == 0 else { throw Stop("SQLite 行コールバックは未対応です") }
                    var sql = try bytes(cpu,x[1])
                    sql.append(0)
                    var message:UnsafeMutablePointer<CChar>?
                    defer { sqlite3_free(message) }
                    let rc = sql.withUnsafeBytes { (b:UnsafeRawBufferPointer) in
                        sqlite3_exec(db.db,b.bindMemory(to:CChar.self).baseAddress,nil,nil,&message)
                    }
                    if x[4] != 0 {
                        let ref = try cString(cpu,message)
                        if ref != 0 { errors.insert(ref) }
                        try cpu.write(x[4],ref,8)
                    }
                    result(rc)
                case "errcode": result(sqlite3_errcode(db.db))
                case "extended_errcode": result(sqlite3_extended_errcode(db.db))
                case "errmsg": cpu.x[0] = try cString(cpu,sqlite3_errmsg(db.db))
                case "changes": result(sqlite3_changes(db.db))
                case "total_changes": result(sqlite3_total_changes(db.db))
                case "last_insert_rowid": cpu.x[0] = Int(sqlite3_last_insert_rowid(db.db))
                case "get_autocommit": result(sqlite3_get_autocommit(db.db))
                case "interrupt": sqlite3_interrupt(db.db)
                case "next_stmt":
                    let ids = statements.keys.filter { statements[$0]?.owner == id }.sorted(by:>)
                    guard x[1] == 0 || ids.contains(x[1]) else { cpu.x[0] = 0; return }
                    cpu.x[0] = ids.first { x[1] == 0 || $0 < x[1] } ?? 0
                case "busy_timeout":
                    db.busyBlock = 0
                    result(sqlite3_busy_timeout(db.db,min(100,max(0,Int32(truncatingIfNeeded:x[1])))))
                case "busy_handler":
                    // Do not install guest addresses in host SQLite.
                    db.busyBlock = x[1]
                    result(sqlite3_busy_handler(db.db,nil,nil))
                default: throw Stop("未対応の SQLite 関数 _sqlite3_" + op)
                }
            } else if let item = statements[id], let db = databases[item.owner] {
                pg_guard_reset(db.policy)
                try statementCall(op,cpu,item)
            } else { throw Stop("無効な SQLite 参照 _sqlite3_" + op) }
        }
    }

    private func statementCall(_ op:String,_ cpu:GuestCPU,_ item:Statement) throws {
        let x = cpu.x, st = item.pointer, index = Int32(truncatingIfNeeded:x[1])
        func result(_ code:Int32) { cpu.x[0] = Int(UInt32(bitPattern:code)) }
        switch op {
        case "step":
            let rc = sqlite3_step(st)
            statements[x[0]]?.row = rc == SQLITE_ROW
            result(rc)
        case "reset":
            statements[x[0]]?.row = false
            result(sqlite3_reset(st))
        case "clear_bindings": result(sqlite3_clear_bindings(st))
        case "bind_parameter_count": result(sqlite3_bind_parameter_count(st))
        case "bind_parameter_index":
            let name = String(decoding:try bytes(cpu,x[1],limit:4096),as:UTF8.self)
            result(sqlite3_bind_parameter_index(st,name))
        case "bind_null": result(sqlite3_bind_null(st,index))
        case "bind_int": result(sqlite3_bind_int(st,index,Int32(truncatingIfNeeded:x[2])))
        case "bind_int64": result(sqlite3_bind_int64(st,index,Int64(x[2])))
        case "bind_double": result(sqlite3_bind_double(st,index,Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))))
        case "bind_text","bind_blob","bind_blob64":
            guard x[2] != 0 else { result(sqlite3_bind_null(st,index)); return }
            guard x[4] == 0 || x[4] == -1 else { throw Stop("SQLite 解放コールバックは未対応です") }
            let n = op == "bind_blob64" ? x[3] : Int(Int32(truncatingIfNeeded:x[3]))
            guard n >= 0 || op == "bind_text" else { result(SQLITE_TOOBIG); return }
            var data = try bytes(cpu,x[2],count:max(n,-1),limit:1<<20)
            data.append(0)
            result(data.withUnsafeBytes { (b:UnsafeRawBufferPointer) in
                let size = Int32(b.count-1)
                if op == "bind_text" { return pg_bind_text(st,index,b.bindMemory(to:CChar.self).baseAddress,size) }
                return pg_bind_blob(st,index,b.baseAddress,size)
            })
        case "column_count": result(sqlite3_column_count(st))
        case "data_count": result(sqlite3_data_count(st))
        case "db_handle": cpu.x[0] = item.owner
        case "column_name","column_type","column_bytes","column_text","column_blob",
             "column_int","column_int64","column_double":
            guard index >= 0, index < sqlite3_column_count(st), item.row || op == "column_name" else {
                throw Stop("SQLite の行または列の範囲外です")
            }
            switch op {
            case "column_name": cpu.x[0] = try cString(cpu,sqlite3_column_name(st,index))
            case "column_type": result(sqlite3_column_type(st,index))
            case "column_bytes": result(sqlite3_column_bytes(st,index))
            case "column_int": result(sqlite3_column_int(st,index))
            case "column_int64": cpu.x[0] = Int(sqlite3_column_int64(st,index))
            case "column_double": cpu.fp[0] = Int(truncatingIfNeeded:sqlite3_column_double(st,index).bitPattern)
            default:
                let ptr:UnsafeRawPointer?
                if op == "column_text" { ptr = sqlite3_column_text(st,index).map { UnsafeRawPointer($0) } }
                else { ptr = sqlite3_column_blob(st,index) }
                cpu.x[0] = try output(cpu,ptr,count:Int(sqlite3_column_bytes(st,index)))
            }
        default: throw Stop("未対応の SQLite ステートメント関数 _sqlite3_" + op)
        }
    }
}

// The guest model layer serializes its records. SQLite stores the resulting
// bytes verbatim. No entity name, attribute, or guest path becomes SQL.
extension GuestSQLite {
    struct ModelRow {
        let id:Int
        let entity:String
        let payload:Data
    }

    private static let modelTable = "CREATE TABLE PlayIPAModel(entity TEXT PRIMARY KEY NOT NULL, versionHash BLOB NOT NULL)"
    private static let rowTable = "CREATE TABLE PlayIPARows(id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL, payload BLOB NOT NULL)"
    private enum ModelParameter {
        case id(Int), text(String), blob(Data)
    }

    private func modelCharge(_ bytes:Int) throws {
        guard (0...modelTransfer).contains(bytes) else { throw Stop("モデルの SQLite 転送上限") }
        modelTransfer -= bytes
    }

    private func modelSQL(_ db:Database,_ sql:String,_ parameters:[ModelParameter] = [],
                          row:((OpaquePointer) throws -> Void)? = nil) throws {
        var pointer:OpaquePointer?
        guard sqlite3_prepare_v2(db.db,sql,-1,&pointer,nil) == SQLITE_OK, let statement = pointer else {
            throw Stop("モデルの SQLite 文を準備できません")
        }
        defer { sqlite3_finalize(statement) }
        for (i,parameter) in parameters.enumerated() {
            let slot = Int32(i+1), status:Int32
            switch parameter {
            case .id(let value):
                status = sqlite3_bind_int64(statement,slot,Int64(value))
            case .text(let value):
                let size = value.utf8.count
                try modelCharge(size)
                status = value.withCString { pg_bind_text(statement,slot,$0,Int32(size)) }
            case .blob(let value):
                try modelCharge(value.count)
                status = value.withUnsafeBytes { (b:UnsafeRawBufferPointer) in
                    pg_bind_blob(statement,slot,b.baseAddress,Int32(b.count))
                }
            }
            guard status == SQLITE_OK else { throw Stop("モデルの SQLite 値を設定できません") }
        }
        while true {
            guard remainingCalls > 0 else { throw Stop("SQLite 呼び出し上限") }
            remainingCalls -= 1
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW, let row else { throw Stop("モデルの SQLite 操作に失敗しました") }
            try row(statement)
        }
    }

    private func modelTransaction(_ db:Database,_ body:() throws -> Void) throws {
        // A prior raw guest connection may have turned journaling off.
        try modelSQL(db,"PRAGMA main.journal_mode=MEMORY") { _ in }
        try modelSQL(db,"BEGIN IMMEDIATE")
        do {
            try body()
            try modelSQL(db,"COMMIT")
        } catch {
            if sqlite3_get_autocommit(db.db) == 0 {
                pg_guard_reset(db.policy)
                sqlite3_exec(db.db,"ROLLBACK",nil,nil,nil)
            }
            throw error
        }
    }

    private func modelDatabase(_ path:String,create:Bool = false) throws -> Database {
        guard path.hasPrefix("/App/"), path.utf8.count <= 4096, !path.hasSuffix("/"),
              !path.contains("\0"), !path.contains("\\"), !path.contains("//"),
              !path.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." }) else {
            throw Stop("モデルの保存先が不正です")
        }
        guard let db = named[path] else {
            guard create, named.count < 12, let fresh = Database("playipa-" + UUID().uuidString) else {
                throw Stop("モデルの保存先を開けません")
            }
            return fresh
        }
        // Secondary shared-cache handles have the same private name, but
        // different Database identities. Include handles pending close_v2.
        guard !databases.values.contains(where:{ $0.name == db.name }),
              sqlite3_get_autocommit(db.db) != 0 else { throw Stop("モデルの保存先は使用中です") }
        pg_guard_reset(db.policy)
        if db.checkModel || db.modelHashes == nil {
            // Reject foreign schemas, triggers and shadowing temporary tables
            // before using a database that raw guest SQL has accessed.
            var expected:Set<String> = db.modelHashes == nil ? [] : [Self.modelTable,Self.rowTable]
            try modelSQL(db,"SELECT sql FROM main.sqlite_master WHERE name NOT GLOB 'sqlite_*' UNION ALL SELECT sql FROM sqlite_temp_master") { s in
                guard sqlite3_column_type(s,0) == SQLITE_TEXT, sqlite3_column_bytes(s,0) <= 512,
                      let text = sqlite3_column_text(s,0), expected.remove(String(cString:text)) != nil else {
                    throw Stop("モデルの SQLite スキーマが異なります")
                }
            }
            guard expected.isEmpty else { throw Stop("モデルの SQLite テーブルがありません") }
            if var hashes = db.modelHashes {
                try modelSQL(db,"SELECT entity,versionHash FROM main.PlayIPAModel") { s in
                    guard sqlite3_column_type(s,0) == SQLITE_TEXT, sqlite3_column_bytes(s,0) <= 512,
                          let name = sqlite3_column_text(s,0), let hash = hashes.removeValue(forKey:String(cString:name)),
                          sqlite3_column_type(s,1) == SQLITE_BLOB, sqlite3_column_bytes(s,1) == 32,
                          let bytes = sqlite3_column_blob(s,1), hash == Data(bytes:bytes,count:32) else {
                        throw Stop("モデルのバージョンが異なります")
                    }
                }
                guard hashes.isEmpty else { throw Stop("モデルの定義が不足しています") }
            }
            db.checkModel = false
        }
        return db
    }

    func attachModel(_ path:String,hashes:[String:Data],readOnly:Bool) throws {
        guard (1...512).contains(hashes.count),
              hashes.allSatisfy({ !$0.key.isEmpty && $0.key.utf8.count <= 512 && !$0.key.contains("\0") && $0.value.count == 32 }) else {
            throw Stop("モデルの定義が不正です")
        }
        let db = try modelDatabase(path,create:!readOnly)
        if let existing = db.modelHashes {
            guard existing == hashes else { throw Stop("モデルのバージョンが異なります") }
            return
        }
        guard !readOnly else { throw Stop("読み取り専用の保存先を初期化できません") }
        try modelTransaction(db) {
            try modelSQL(db,Self.modelTable)
            try modelSQL(db,Self.rowTable)
            for (name,hash) in hashes {
                try modelSQL(db,"INSERT INTO main.PlayIPAModel(entity,versionHash) VALUES(?1,?2)",[.text(name),.blob(hash)])
            }
        }
        db.modelHashes = hashes
        named[path] = db
    }

    func readModel(_ path:String,entity:String) throws -> [ModelRow] {
        let db = try modelDatabase(path)
        guard entity.utf8.count <= 512, db.modelHashes?[entity] != nil else { throw Stop("未登録のエンティティ") }
        var rows = [ModelRow](), remaining = 4 << 20
        try modelSQL(db,"SELECT id,payload FROM main.PlayIPARows WHERE entity=?1 ORDER BY id",[.text(entity)]) { s in
            let id = Int(sqlite3_column_int64(s,0)), size = Int(sqlite3_column_bytes(s,1))
            guard id > 0, rows.count < 4096, sqlite3_column_type(s,1) == SQLITE_BLOB,
                  (1...524288).contains(size), size <= remaining, let bytes = sqlite3_column_blob(s,1) else {
                throw Stop("モデルの行が不正または上限を超えています")
            }
            try self.modelCharge(size)
            remaining -= size
            rows.append(ModelRow(id:id,entity:entity,payload:Data(bytes:bytes,count:size)))
        }
        return rows
    }

    func saveModel(_ path:String,rows:[ModelRow],deleted:[Int],originals:[Int:ModelRow]? = nil) throws -> [Int] {
        let db = try modelDatabase(path)
        guard let hashes = db.modelHashes, rows.count <= 4096, deleted.count <= 4096-rows.count,
              deleted.allSatisfy({ $0 > 0 }), Set(deleted).count == deleted.count else {
            throw Stop("モデルの保存件数または削除対象が不正です")
        }
        var seen = Set(deleted), remaining = 4 << 20
        for row in rows {
            guard row.entity.utf8.count <= 512, hashes[row.entity] != nil,
                  row.id == 0 || (row.id > 0 && seen.insert(row.id).inserted),
                  (1...524288).contains(row.payload.count), row.payload.count <= remaining else {
                throw Stop("モデルの保存データが不正です")
            }
            remaining -= row.payload.count
        }
        var ids = rows.map { $0.id }
        try modelTransaction(db) {
            // BEGIN IMMEDIATE keeps these snapshots valid until COMMIT.
            // Only managed contexts supply them. Never refresh an existing
            // object's snapshot on refetch while its local edits are pending.
            if let originals {
                for id in seen {
                    guard let old = originals[id], old.id == id, old.entity.utf8.count <= 512,
                          hashes[old.entity] != nil, (1...524288).contains(old.payload.count) else {
                        throw Stop("保存済みの行情報が不正です")
                    }
                    var matches = false
                    try modelSQL(db,"SELECT 1 FROM main.PlayIPARows WHERE id=?1 AND entity=?2 AND payload=?3",
                                 [.id(id),.text(old.entity),.blob(old.payload)]) { _ in matches = true }
                    guard matches else { throw Stop("別のコンテキストで行が変更されました") }
                }
            }
            for id in deleted {
                try modelSQL(db,"DELETE FROM main.PlayIPARows WHERE id=?1",[.id(id)])
                guard sqlite3_changes(db.db) == 1 else { throw Stop("モデルの削除対象がありません") }
            }
            // Updates cannot refer to a new ID allocated later in this batch.
            for row in rows where row.id > 0 {
                try modelSQL(db,"UPDATE main.PlayIPARows SET payload=?1 WHERE id=?2 AND entity=?3",
                             [.blob(row.payload),.id(row.id),.text(row.entity)])
                guard sqlite3_changes(db.db) == 1 else { throw Stop("モデルの更新対象がありません") }
            }
            for (i,row) in rows.enumerated() where row.id == 0 {
                try modelSQL(db,"INSERT INTO main.PlayIPARows(entity,payload) VALUES(?1,?2)",[.text(row.entity),.blob(row.payload)])
                ids[i] = Int(sqlite3_last_insert_rowid(db.db))
                guard ids[i] > 0 else { throw Stop("モデルの識別子を割り当てられません") }
            }
            try modelSQL(db,"SELECT count(*),sum(length(payload)) FROM main.PlayIPARows") { s in
                guard sqlite3_column_int64(s,0) <= 4096, sqlite3_column_int64(s,1) <= 4 << 20 else {
                    throw Stop("モデルの SQLite 保存上限")
                }
            }
        }
        return ids
    }
}
