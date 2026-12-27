import Foundation

extension UIKitGuest {
    struct GuestObservation {
        struct Entry {
            let id:Int, observer:Int, key:String, string:Int, options:Int, context:Int
            var setter:String { "set" + key.prefix(1).uppercased() + key.dropFirst() + ":" }
        }
        struct Pending {
            let subject:Int, key:String, ids:[Int], old:Int?
        }
        var entries = [Int:[Entry]]()
        var pending = [Pending]()
        var next = 1
        var count = 0
    }

    static let observationCalls:Set<String> = [
        "addObserver:forKeyPath:options:context:", "removeObserver:forKeyPath:context:",
        "removeObserver:forKeyPath:", "willChangeValueForKey:", "didChangeValueForKey:"
    ]
    static let changeKeys = [
        "_NSKeyValueChangeKindKey":"kind", "_NSKeyValueChangeOldKey":"old",
        "_NSKeyValueChangeNewKey":"new", "_NSKeyValueChangeNotificationIsPriorKey":"notificationIsPrior"
    ]

    private func observationValue(_ subject:Int,_ key:String) throws -> Int {
        let value = try objectProperty(subject,key:key)
        if value != 0 { return value }
        if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
        return ui.nullObject
    }

    private func notifySetting(_ entry:GuestObservation.Entry,_ subject:Int,
                               old:Int? = nil, new:Int? = nil, prior:Bool = false) throws {
        let name = "observeValueForKeyPath:ofObject:change:context:"
        let cmd = cpu.x[1], context = cpu.x[5]
        defer { cpu.x[1] = cmd; cpu.x[5] = context }
        guard let cls = classIDs[type(entry.observer)],
              let method = try inheritedMethod(cls,name,isClass:classes[entry.observer] != nil) else {
            throw Stop("KVO の通知先がありません")
        }
        let one = try make("NSNumber"), change = try make("NSDictionary")
        collection.numbers[one] = 1
        var dict = ["skind":one]
        if prior { dict["snotificationIsPrior"] = one }
        if entry.options & 2 != 0 { dict["sold"] = old }
        if !prior && entry.options & 1 != 0 { dict["snew"] = new }
        collection.dictionaries[change] = dict
        cpu.x[5] = entry.context
        try runBlockHelper(method,entry.observer,registerSelector(name),entry.string,subject,change)
    }

    func observationCall(_ selector:String,_ subject:Int,_ arg:Int) throws {
        let path = selector.hasPrefix("will") || selector.hasPrefix("did") ? arg : cpu.x[3]
        let key = try text(path)
        guard (1...255).contains(key.utf8.count), !key.contains("."), !key.contains(":"),
              !key.hasPrefix("@"), !key.contains("\0") else { throw Stop("未対応の KVO キーパス") }
        switch selector {
        case "addObserver:forKeyPath:options:context:":
            let options = cpu.x[4]
            guard arg != 0, (0...15).contains(options), observation.count < 1024 else {
                throw Stop("KVO の登録上限または未対応のオプション")
            }
            let entry = GuestObservation.Entry(id:observation.next,observer:arg,key:key,string:path,
                                               options:options,context:cpu.x[5])
            observation.next += 1
            observation.count += 1
            observation.entries[subject,default:[]].append(entry)
            if options & 4 != 0 {
                let value = try options & 1 == 0 ? nil : observationValue(subject,key)
                try notifySetting(entry,subject,new:value)
            }
        case "removeObserver:forKeyPath:", "removeObserver:forKeyPath:context:":
            guard let index = observation.entries[subject]?.lastIndex(where:{
                $0.observer == arg && $0.key == key && (selector == "removeObserver:forKeyPath:" || $0.context == cpu.x[4])
            }) else { throw Stop("KVO の登録が見つかりません") }
            observation.entries[subject]?.remove(at:index)
            observation.count -= 1
            if observation.entries[subject]?.isEmpty == true { observation.entries[subject] = nil }
        case "willChangeValueForKey:": try beginSetting(subject,key)
        default: try endSetting(subject,key)
        }
    }

    private func beginSetting(_ subject:Int,_ key:String) throws {
        let list = (observation.entries[subject] ?? []).filter { $0.key == key }
        if list.isEmpty { return }
        guard observation.pending.count < 32 else { throw Stop("KVO の再帰上限") }
        let value = try list.contains(where:{ $0.options & 2 != 0 }) ? observationValue(subject,key) : nil
        observation.pending.append(.init(subject:subject,key:key,ids:list.map { $0.id },old:value))
        for entry in list where entry.options & 8 != 0 {
            if observation.entries[subject]?.contains(where:{ $0.id == entry.id }) == true {
                try notifySetting(entry,subject,old:value,prior:true)
            }
        }
    }

    private func endSetting(_ subject:Int,_ key:String) throws {
        guard let i = observation.pending.lastIndex(where:{ $0.subject == subject && $0.key == key }) else { return }
        let pending = observation.pending.remove(at:i)
        let ids = Set(pending.ids)
        let list = (observation.entries[subject] ?? []).filter { ids.contains($0.id) }
        let value = try list.contains(where:{ $0.options & 1 != 0 }) ? observationValue(subject,key) : nil
        for entry in list.reversed() {
            if observation.entries[subject]?.contains(where:{ $0.id == entry.id }) == true {
                try notifySetting(entry,subject,old:pending.old,new:value)
            }
        }
    }

    // Intercept only conventional one-argument setters on observed guest objects.
    func observedSetter(_ subject:Int,_ selector:String,_ method:Int,_ arg:Int) throws -> Bool {
        guard let entry = observation.entries[subject]?.first(where:{ $0.setter == selector }) else { return false }
        let cmd = cpu.x[1]
        try beginSetting(subject,entry.key)
        try runBlockHelper(method,subject,cmd,arg)
        try endSetting(subject,entry.key)
        return true
    }
}
