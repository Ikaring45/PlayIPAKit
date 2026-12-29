import Foundation

struct GuestAppearance {
    var proxies = [Int:Int]()
    var settings = [Int:[(name:String,value:Int)]]()
}

extension UIKitGuest {
    // Keep each class's appearance proxy separate from real instances.
    // Only one-argument object setters are supported here.
    func appearanceCall(_ selector:String,_ receiver:Int,_ argument:Int) throws -> Bool {
        if selector == "appearance", classes[receiver] != nil {
            if let existing = appearance.proxies[receiver] { cpu.x[0] = existing; return true }
            let proxy = try make("GuestAppearanceProxy")
            appearance.proxies[receiver] = proxy
            attributes[proxy,default:[:]]["appearanceClass"] = receiver
            cpu.x[0] = proxy
            return true
        }
        guard let cls = attributes[receiver]?["appearanceClass"],
              selector.hasPrefix("set"), selector.hasSuffix(":"),
              selector.filter({ $0 == ":" }).count == 1,
              argument == 0 || objects[argument] != nil,
              try inheritedMethod(cls,selector,isClass:false) != nil else { return false }
        var values = appearance.settings[cls] ?? []
        values.removeAll { $0.name == selector }
        guard values.count < 128 else { throw Stop("外観設定の上限") }
        values.append((selector,argument))
        appearance.settings[cls] = values
        cpu.x[0] = 0
        return true
    }

    func applyGuestAppearance(_ view:Int) throws {
        guard let cls = classIDs[type(view)], attributes[view]?["appearanceApplied"] == nil else { return }
        var current = cls, hierarchy = [Int]()
        while classes[current] != nil {
            guard hierarchy.count < 64 else { throw Stop("外観設定の継承上限") }
            hierarchy.append(current)
            current = try image.load(current &+ 8)
        }
        let settings = hierarchy.reversed().flatMap { appearance.settings[$0] ?? [] }
        guard !settings.isEmpty else { return }
        attributes[view,default:[:]]["appearanceApplied"] = 1
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        for (name,value) in settings {
            if let entry = try inheritedMethod(cls,name,isClass:false) {
                try runBlockHelper(entry,view,registerSelector(name),value)
            }
        }
    }
}
