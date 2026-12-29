import Foundation
import Dispatch
import ZIPFoundation

struct Item: Identifiable, Codable, Sendable {
    let id: UUID
    let name, version, bundle, executable: String
    let date: Date
}

// Guest callbacks can reenter the interpreter and need more stack than a
// concurrency pool thread provides. Each call hands off its input exclusively
// until the worker publishes the result and signals the waiting caller.
final class GuestWorker: @unchecked Sendable {
    private let ready = DispatchSemaphore(value:0)
    private let work:() throws -> Frame
    private var output:Result<Frame,Error>?
    private init(_ work:@escaping () throws -> Frame) { self.work = work }

    static func run<Input>(_ input:Input, _ operation:@escaping @Sendable (Input) throws -> Frame) throws -> Frame {
        let job = GuestWorker { try operation(input) }
        let worker = Thread {
            job.output = Result { try job.work() }
            job.ready.signal()
        }
        worker.name = "PlayIPAKit.Guest"
        worker.stackSize = 8 << 20
        worker.start()
        job.ready.wait()
        guard let output = job.output else { throw Stop("実行結果を取得できません") }
        return try output.get()
    }
}

struct Library: Sendable {
    let root: URL
    init(root: URL) { self.root = root }
    private var fm: FileManager { .default }
    func list() throws -> [Item] {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .map { try JSONDecoder().decode(Item.self, from: Data(contentsOf: $0.appendingPathComponent("item.json"))) }
            .sorted { $0.date > $1.date }
    }
    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString) }
    func remove(_ item: Item) throws { try fm.removeItem(at: folder(item.id)) }
    private func read(_ archive: Archive, _ path: String, limit: Int) throws -> Data {
        guard let entry = archive[path], entry.type == .file, entry.uncompressedSize <= UInt64(limit)
        else { throw Stop("ファイルが見つからないか、上限を超えています。\(path)") }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        let crc = try archive.extract(entry) { chunk in
            guard chunk.count <= limit - data.count else { throw Stop("展開サイズ超過") }
            data.append(chunk)
        }
        guard crc == entry.checksum, UInt64(data.count) == entry.uncompressedSize else { throw Stop("IPAが破損しています") }
        return data
    }
    func add(_ url: URL) throws -> Item {
        guard url.pathExtension.lowercased() == "ipa" else { throw Stop(".ipaを選んでください") }
        let id = UUID()
        let temp = root.appendingPathComponent("." + id.uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent("app.ipa")
        try fm.copyItem(at: url, to: copy)
        let item = try inspect(copy, id: id)
        try JSONEncoder().encode(item).write(to: temp.appendingPathComponent("item.json"))
        try fm.moveItem(at: temp, to: folder(id))
        return item
    }
    private func inspect(_ copy: URL, id: UUID) throws -> Item {
        let archive = try Archive(url: copy, accessMode: .read)
        guard let path = archive.first(where: {
            let parts = $0.path.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        })?.path else { throw Stop("Payload内にアプリがありません") }
        let data = try read(archive, path, limit: 4 << 20)
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any],
              let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty, !executable.contains("/"),
              let bundle = info["CFBundleIdentifier"] as? String else { throw Stop("Info.plistが不正です") }
        let file = String(path.dropLast(10)) + executable
        guard archive[file]?.type == .file else { throw Stop("実行ファイルがありません") }
        let item = Item(id: id, name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? executable,
                        version: info["CFBundleShortVersionString"] as? String ?? "–", bundle: bundle, executable: file, date: Date())
        return item
    }
    func run(_ item: Item, input: UInt32, allowedHosts:Set<String> = [], allowPOST:Bool = false) throws -> Frame {
        try GuestWorker.run(item) { try self.start($0,input:input,allowedHosts:allowedHosts,allowPOST:allowPOST) }
    }
    private func start(_ item: Item, input: UInt32, allowedHosts:Set<String>, allowPOST:Bool) throws -> Frame {
        let archive = try Archive(url: folder(item.id).appendingPathComponent("app.ipa"), accessMode: .read)
        guard let slash = item.executable.lastIndex(of:"/") else { throw Stop("実行ファイル名が不正です") }
        let folder = String(item.executable[...slash])
        let plist = try read(archive,folder+"Info.plist",limit:4<<20)
        let info = try PropertyListSerialization.propertyList(from:plist,format:nil) as? [String:Any]
        var localized:[String:Any]?
        var languages = Array(Locale.preferredLanguages.prefix(8))
        if let language = info?["CFBundleDevelopmentRegion"] as? String { languages.append(language) }
        languages += ["Base","en"]
        var tried = Set<String>()
        for language in languages {
            let parts = language.split(separator:"-")
            for candidate in [language,parts.first.map(String.init) ?? language] where tried.insert(candidate).inserted {
                guard !candidate.contains("/"), candidate.utf8.count <= 64 else { continue }
                let path = folder + candidate + ".lproj/InfoPlist.strings"
                guard archive[path] != nil else { continue }
                let bytes = try read(archive,path,limit:1<<20)
                localized = try? PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:Any]
                if localized != nil { break }
            }
            if localized != nil { break }
        }
        var storyboard: Storyboard?
        let manifest = info?["UIApplicationSceneManifest"] as? [String:Any]
        let settings = manifest?["UISceneConfigurations"] as? [String:[[String:Any]]]
        let scene = settings?["UIWindowSceneSessionRoleApplication"]?.first
        let sceneDelegate = scene?["UISceneDelegateClassName"] as? String
        if let name = (scene?["UISceneStoryboardFile"] ?? info?["UIMainStoryboardFile"]) as? String {
            let dirs = ["Base.lproj/","","en.lproj/","ja.lproj/"].map { folder + $0 + name + ".storyboardc/" }
            guard let dir = dirs.first(where:{ archive[$0+"Info.plist"] != nil }) else { throw Stop("Storyboard がありません") }
            storyboard = try Storyboard { file in
                guard !file.contains("/") else { throw Stop("NIB 名が不正です") }
                return try read(archive,dir+file,limit:8<<20)
            }
        }
        let bundles = try Self.resources(archive,folder:folder,languages:languages)
        return try Interpreter.run(read(archive,item.executable,limit:256<<20),input:input,storyboard:storyboard,sceneDelegate:sceneDelegate,info:info ?? [:],bundles:bundles,localized:localized,allowedHosts:allowedHosts,allowPOST:allowPOST) { relative in
            let path = folder+"Frameworks/"+relative
            guard archive[path] != nil else { return nil }
            return try read(archive,path,limit:64<<20)
        }
    }

    // Load metadata and strings, plus a separate bounded set of top-level MP4
    // files. Never materialize guest-controlled paths on the host.
    static func resources(_ archive:Archive,folder:String,languages:[String]) throws -> [String:Data] {
        var choices = [String:Int]()
        for tag in languages.prefix(12) {
            for name in [tag,String(tag.prefix { $0 != "-" })] where !name.isEmpty && name.utf8.count <= 64 {
                let key = name.lowercased()+".lproj"
                if choices[key] == nil { choices[key] = choices.count }
            }
        }
        var result = [String:Data](), selected = [String:Int]()
        var budget = 8 << 20
        var movies = 16 << 20, movieCount = 0
        var modelBudget = 8 << 20, modelFiles = 0
        var pngBudget = 8 << 20, images = 0
        var jsonBudget = 4 << 20, jsonFiles = 0
        var catalogBudget = 32 << 20, catalogs = 0
        for entry in archive where entry.type == .file && entry.path.hasPrefix(folder) {
            let movie = entry.path.suffix(4).lowercased() == ".mp4"
            let png = entry.path.suffix(4).lowercased() == ".png"
            let json = entry.path.suffix(5).lowercased() == ".json"
            let catalog = entry.path.hasSuffix("/Assets.car")
            let model = entry.path.hasSuffix(".mom") || entry.path.hasSuffix(".momd/VersionInfo.plist")
            guard png || json || movie || catalog || model || entry.path.hasSuffix(".strings") || entry.path.hasSuffix(".bundle/Info.plist") else { continue }
            let relative = entry.path.dropFirst(folder.count)
            guard relative.utf8.count <= 512, !relative.contains("\\") else { continue }
            var parts = relative.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
            guard parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }) else { continue }
            let bundle = parts.first?.hasSuffix(".bundle") == true ? parts.removeFirst() : ""
            let key:String, rank:Int, limit:Int
            if model {
                guard bundle.isEmpty, parts.count == 2, parts[0].hasSuffix(".momd"), modelFiles < 256,
                      parts.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= 255 }) else { continue }
                key = "/" + parts.joined(separator:"/")
                rank = 0
                limit = min(parts[1] == "VersionInfo.plist" ? 524288 : 2 << 20,modelBudget)
            } else if catalog {
                guard parts == ["Assets.car"], catalogs < 64, entry.uncompressedSize >= 32 else { continue }
                key = bundle+"/Assets.car"
                rank = 0
                limit = min(24 << 20,catalogBudget)
            } else if png || json {
                // Keep the bundle boundary and subdirectory in the key. A
                // framework or localized resource is a different namespace.
                guard (1...9).contains(parts.count),
                      json ? jsonFiles < 256 : (images < 512 && entry.uncompressedSize >= 33),
                      bundle.utf8.count <= 255, !bundle.contains("\0"),
                      parts.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= 255 }),
                      parts.dropLast().allSatisfy({ component in
                          let name = component.lowercased()
                          return !["frameworks","plugins","extensions","watch","appclips"].contains(name)
                              && ![".framework",".appex",".bundle",".lproj",".app",".xpc"].contains(where:name.hasSuffix)
                      }) else { continue }
                key = bundle+"/"+parts.joined(separator:"/")
                rank = 0
                limit = json ? min(1 << 20,jsonBudget) : min(4 << 20,pngBudget)
            } else if movie {
                guard bundle.isEmpty, parts.count == 1, movieCount < 8, !parts[0].contains("\0"),
                      parts[0].utf8.count <= 255, entry.uncompressedSize > 0 else { continue }
                key = "/"+parts[0]
                rank = 0
                limit = movies
            } else if parts == ["Info.plist"] && !bundle.isEmpty {
                key = bundle
                rank = 0
                limit = 65536
            } else {
                guard parts.count == 2, let preference = choices[parts[0].lowercased()],
                      parts[1].hasSuffix(".strings") else { continue }
                key = bundle+"/"+parts[1]
                rank = preference
                limit = 1 << 20
            }
            if let old = selected[key], old <= rank { continue }
            guard result.count < 2048, entry.uncompressedSize <= UInt64(movie || png || json || catalog || model ? limit : min(limit,budget)) else { continue }
            var bytes = Data()
            let crc = try archive.extract(entry) { data in
                guard data.count <= Int(entry.uncompressedSize)-bytes.count else { throw Stop("バンドル情報の展開サイズ超過") }
                bytes.append(data)
            }
            guard crc == entry.checksum, bytes.count == Int(entry.uncompressedSize) else {
                throw Stop("バンドル情報が破損しています")
            }
            if model { modelBudget -= bytes.count; modelFiles += 1 }
            else if catalog { catalogBudget -= bytes.count; catalogs += 1 }
            else if json { jsonBudget -= bytes.count; jsonFiles += 1 }
            else if png { pngBudget -= bytes.count; images += 1 }
            else if movie { movies -= bytes.count; movieCount += 1 }
            else { budget -= bytes.count }
            result[key] = bytes
            selected[key] = rank
        }
        return result
    }
}
