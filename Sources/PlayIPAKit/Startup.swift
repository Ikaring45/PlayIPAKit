import Foundation

extension UIKitGuest {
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
