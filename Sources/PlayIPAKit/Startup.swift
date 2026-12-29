import Foundation

extension UIKitGuest {
    // +initialize runs synchronously on first use. Reentrant sends to the
    // same class must see the in-progress state and preserve the outer call.
    func initializeClass(_ cls:Int) throws {
        guard let name = classes[cls], !initializedClasses.contains(cls) else { return }
        guard initializationDepth < 32 else { throw Stop("クラス初期化の深さ上限") }
        initializationDepth += 1
        defer { initializationDepth -= 1 }
        let parent = try image.load(cls+8)
        if classes[parent] != nil { try initializeClass(parent) }
        guard initializedClasses.insert(cls).inserted else { return }
        let saved = cpu.x, lo = cpu.fp, hi = cpu.fpHigh
        let pc = cpu.pc, next = cpu.continuation
        let flags = (cpu.negative,cpu.zero,cpu.carry,cpu.overflow)
        defer {
            cpu.x = saved; cpu.fp = lo; cpu.fpHigh = hi
            cpu.pc = pc; cpu.continuation = next
            (cpu.negative,cpu.zero,cpu.carry,cpu.overflow) = flags
        }
        var receiver = cls
        while let owner = classes[receiver] {
            var entry:Int?
            for list in (categories["+" + owner] ?? []).reversed() {
                entry = try lookupMethod(list,"initialize")
                if entry != nil { break }
            }
            if entry == nil { entry = try method(image.load(receiver),"initialize") }
            if let entry {
                cpu.x[0] = cls
                if selectors[cpu.x[1]] != "initialize" { cpu.x[1] = try registerSelector("initialize") }
                cpu.continuation = nil
                do { try cpu.execute(entry,call:dispatch) }
                catch { throw Stop("+[\(name) initialize] " + error.localizedDescription) }
                return
            }
            receiver = try image.load(receiver+8)
        }
    }

    func resolveInstance(_ cls:Int,_ selector:String) throws -> Int? {
        let key = String(cls) + ":" + selector
        guard resolving.count < 16, resolving.insert(key).inserted else { throw Stop("メソッド解決の再帰") }
        defer { resolving.remove(key) }
        let saved = cpu.x, lo = cpu.fp, hi = cpu.fpHigh
        let pc = cpu.pc, next = cpu.continuation
        let flags = (cpu.negative,cpu.zero,cpu.carry,cpu.overflow)
        defer {
            cpu.x = saved; cpu.fp = lo; cpu.fpHigh = hi
            cpu.pc = pc; cpu.continuation = next
            (cpu.negative,cpu.zero,cpu.carry,cpu.overflow) = flags
        }
        var parent = cls
        for _ in 0..<64 {
            guard classes[parent] != nil else { break }
            if let entry = try method(image.load(parent),"resolveInstanceMethod:") {
                var sel = saved[1]
                if (try? image.cString(sel)) != selector {
                    guard let section = image.sections["__objc_methname"] else { return nil }
                    let offset = try image.offset(section.address)
                    guard section.size <= image.bytes.count-offset,
                          let range = image.bytes.range(of:Data((selector+"\0").utf8),in:offset..<(offset+section.size)) else { return nil }
                    sel = section.address + (range.lowerBound-offset)
                }
                cpu.x[0] = cls
                cpu.x[2] = sel
                cpu.continuation = nil
                do { try cpu.execute(entry,call:dispatch) }
                catch { throw Stop("resolveInstanceMethod: " + selector + "・" + error.localizedDescription) }
                return addedMethods[type(cls)]?[selector]
            }
            parent = try image.load(parent+8)
        }
        return nil
    }

    func runInitializers() throws {
        let registers = cpu.x
        cpu.startup = true
        defer {
            cpu.startup = false
            cpu.startupSteps = cpu.steps
            cpu.x = registers
        }
        func start(_ entry:Int,_ owner:Int,_ stage:String) throws {
            let selector = cpu.x[1]
            cpu.x = registers
            if owner != 0 {
                cpu.x[0] = owner
                cpu.x[1] = selector
            } else {
                cpu.x[2] = argv + 16
                cpu.x[3] = argv + 16
                cpu.x[4] = 0
            }
            do { try cpu.execute(entry,call:dispatch) }
            catch { throw Stop("\(stage)・\(cpu.steps) ステップ\n" + error.localizedDescription) }
        }
        if let section = image.sections["__objc_catlist"] {
            guard section.size <= 32768*8 else { throw Stop("カテゴリ数超過") }
            for i in 0..<(section.size/8) {
                let item = try image.load(section.address + 8*i)
                let owner = try image.load(item &+ 8)
                let classMethods = try image.load(item &+ 24)
                if classMethods != 0 && type(owner) != "?" { categories["+" + type(owner),default:[]].append(classMethods) }
                let methods = try image.load(item &+ 16)
                if methods != 0 && type(owner) != "?" { categories[type(owner),default:[]].append(methods) }
            }
        }
        for key in ["__objc_nlclslist","__objc_nlcatlist","__init_offsets","__mod_init_func"] {
            guard let section = image.sections[key] else { continue }
            let width = key == "__init_offsets" ? 4 : 8
            guard section.size % width == 0, section.size / width <= 32768 else {
                throw Stop("初期化テーブル不正")
            }
            for i in 0..<(section.size/width) {
                let item = try image.load(section.address + i*width,width)
                let stage = "\(key) \(i+1)/\(section.size/width)"
                switch key {
                case "__objc_nlclslist":
                    if let entry = try method(image.load(item),"load") {
                        try start(entry,item,stage + " " + type(item))
                    }
                case "__objc_nlcatlist":
                    let owner = try image.load(item &+ 8)
                    if let entry = try lookupMethod(image.load(item &+ 24),"load") {
                        try start(entry,owner,stage + " " + type(owner))
                    }
                default:
                    try start(width == 4 ? image.base &+ item : item,0,stage)
                }
            }
        }
    }
}
