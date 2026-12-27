import Foundation

extension UIKitGuest {
    // Values and object references stay in the guest. Numeric keys use value equality.
    struct Collections {
        var numbers = [Int:Int]()
        var arrays = [Int:[Int]]()
        var dictionaries = [Int:[String:Int]]()
        var entries = 0, defaults = 0
    }

    func foundation(_ selector:String, _ object:Int, _ kind:String, _ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        func key(_ id:Int) throws -> String {
            if let number = collection.numbers[id] { return "n" + String(number) }
            return "s" + (try text(id))
        }
        func charge(_ n:Int) throws {
            guard (0...4096).contains(n), collection.entries + n <= 65536 else {
                throw Stop("コレクションの容量超過")
            }
            collection.entries += n
        }
        switch (kind,selector) {
        case ("NSString","copyWithZone:"), ("NSString","copy"), ("NSNumber","copyWithZone:"), ("NSNumber","copy"),
             ("NSArray","copyWithZone:"), ("NSArray","copy"), ("NSDictionary","copyWithZone:"), ("NSDictionary","copy"):
            cpu.x[0] = object
        case ("NSString","length"): cpu.x[0] = try text(object).utf16.count
        case ("NSString","isEqualToString:"), ("NSString","isEqual:"):
            cpu.x[0] = try arg != 0 && text(object) == text(arg) ? 1 : 0
        case ("NSUserDefaults","standardUserDefaults"):
            if collection.defaults == 0 { collection.defaults = try make(kind) }
            cpu.x[0] = collection.defaults
        case ("NSUserDefaults","objectForKey:"), ("NSUserDefaults","stringForKey:"),
             ("NSUserDefaults","integerForKey:"), ("NSUserDefaults","boolForKey:"),
             ("NSUserDefaults","arrayForKey:"), ("NSUserDefaults","dictionaryForKey:"):
            let stored = try collection.dictionaries[object]?[key(arg)] ?? 0
            switch selector {
            case "integerForKey:": cpu.x[0] = collection.numbers[stored] ?? 0
            case "boolForKey:": cpu.x[0] = (collection.numbers[stored] ?? 0) == 0 ? 0 : 1
            case "arrayForKey:": cpu.x[0] = type(stored).hasSuffix("Array") ? stored : 0
            case "dictionaryForKey:": cpu.x[0] = type(stored).hasSuffix("Dictionary") ? stored : 0
            case "stringForKey:": cpu.x[0] = type(stored) == "NSString" ? stored : 0
            default: cpu.x[0] = stored
            }
        case ("NSUserDefaults","setInteger:forKey:"), ("NSUserDefaults","setBool:forKey:"):
            let number = try make("NSNumber")
            collection.numbers[number] = selector == "setBool:forKey:" ? arg & 1 : arg
            let k = try key(second)
            collection.dictionaries[object,default:[:]][k] = number
        case ("NSUserDefaults","removeObjectForKey:"):
            let k = try key(arg)
            collection.dictionaries[object]?.removeValue(forKey:k)
        case ("UNUserNotificationCenter","currentNotificationCenter"):
            if notificationCenter == 0 { notificationCenter = try make(kind) }
            cpu.x[0] = notificationCenter
        case ("UNUserNotificationCenter","setDelegate:"):
            attributes[object,default:[:]]["delegate"] = arg
        case ("UIApplication","delegate"), ("UIWindowScene","delegate"), ("UNUserNotificationCenter","delegate"):
            cpu.x[0] = attributes[object]?["delegate"] ?? 0
        case ("UIApplication","applicationState"), ("UIWindowScene","activationState"):
            cpu.x[0] = applicationState
        case ("UIApplication","keyWindow"): cpu.x[0] = visible
        case ("UIApplication","sharedApplication"): cpu.x[0] = application
        case ("UISceneConnectionOptions","URLContexts"), ("UISceneConnectionOptions","userActivities"):
            // The library launches from its own list, with no URL or activity.
            cpu.x[0] = try make("NSSet")
        case ("UISceneConnectionOptions","shortcutItem"), ("UISceneConnectionOptions","sourceApplication"),
             ("UISceneConnectionOptions","notificationResponse"), ("UISceneConnectionOptions","handoffUserActivityType"):
            cpu.x[0] = 0
        case ("NSSet","count"), ("NSSet","anyObject"), ("NSSet","countByEnumeratingWithState:objects:count:"):
            guard objects[object] == "NSSet" else { return false }
            cpu.x[0] = 0
        case ("NSSet","allObjects"):
            guard objects[object] == "NSSet" else { return false }
            cpu.x[0] = try make("NSArray")
        case ("NSProcessInfo","processInfo"):
            if processInfo == 0 { processInfo = try make(kind) }
            cpu.x[0] = processInfo
        case ("NSProcessInfo","environment"): cpu.x[0] = try make("NSDictionary")
        case ("NSProcessInfo","arguments"):
            let list = try make("NSArray")
            collection.arrays[list] = [try make("app")]
            cpu.x[0] = list
        case ("NSProcessInfo","processName"): cpu.x[0] = try make("app")
        case ("NSProcessInfo","systemUptime"):
            cpu.fp[0] = Int(truncatingIfNeeded:ProcessInfo.processInfo.systemUptime.bitPattern)
        case ("NSNumber","numberWithInt:"), ("NSNumber","numberWithUnsignedInt:"),
             ("NSNumber","numberWithBool:"), ("NSNumber","numberWithInteger:"),
             ("NSNumber","numberWithUnsignedInteger:"), ("NSNumber","numberWithLongLong:"),
             ("NSNumber","numberWithUnsignedLongLong:"):
            let value = try make("NSNumber")
            switch selector {
            case "numberWithBool:": collection.numbers[value] = arg & 1
            case "numberWithInt:": collection.numbers[value] = Int(Int32(truncatingIfNeeded:arg))
            case "numberWithUnsignedInt:": collection.numbers[value] = arg & 0xffffffff
            default: collection.numbers[value] = arg
            }
            cpu.x[0] = value
        case ("NSNumber","intValue"), ("NSNumber","unsignedIntValue"), ("NSNumber","boolValue"),
             ("NSNumber","integerValue"), ("NSNumber","unsignedIntegerValue"),
             ("NSNumber","longLongValue"), ("NSNumber","unsignedLongLongValue"):
            guard let value = collection.numbers[object] else { return false }
            switch selector {
            case "boolValue": cpu.x[0] = value == 0 ? 0 : 1
            case "intValue","unsignedIntValue": cpu.x[0] = value & 0xffffffff
            default: cpu.x[0] = value
            }
        case ("NSArray","arrayWithObjects:count:"), ("NSMutableArray","arrayWithObjects:count:"):
            try charge(second)
            let id = try make(kind)
            collection.arrays[id] = try (0..<second).map { try cpu.read(arg &+ ($0*8),8) }
            cpu.x[0] = id
        case ("NSArray","array"), ("NSMutableArray","array"), ("NSMutableArray","arrayWithCapacity:"),
             ("NSDictionary","dictionary"), ("NSMutableDictionary","dictionary"), ("NSMutableDictionary","dictionaryWithCapacity:"):
            cpu.x[0] = try make(kind)
        case ("NSMutableArray","countByEnumeratingWithState:objects:count:"),
             ("NSArray","countByEnumeratingWithState:objects:count:"):
            let items = collection.arrays[object] ?? []
            let start = try cpu.read(arg,8)
            guard (0...items.count).contains(start), cpu.x[4] >= 0 else { throw Stop("不正な列挙状態") }
            let count = min(cpu.x[4],items.count-start)
            for i in 0..<count { try cpu.write(second &+ (8*i),items[start+i],8) }
            try cpu.write(arg,start+count,8)
            try cpu.write(arg &+ 8,second,8)
            try cpu.write(arg &+ 16,object &+ 128,8)
            cpu.x[0] = count
        case ("NSArray","firstObject"), ("NSMutableArray","firstObject"):
            cpu.x[0] = collection.arrays[object]?.first ?? 0
        case ("NSArray","lastObject"), ("NSMutableArray","lastObject"):
            cpu.x[0] = collection.arrays[object]?.last ?? 0
        case ("NSMutableArray","removeAllObjects"):
            collection.arrays[object] = []
            try cpu.write(object &+ 128,0,8)
        case ("NSMutableArray","addObject:"):
            try charge(1)
            collection.arrays[object,default:[]].append(arg)
            try cpu.write(object &+ 128,collection.arrays[object]?.count ?? 0,8)
        case ("NSArray","count"), ("NSMutableArray","count"):
            cpu.x[0] = collection.arrays[object]?.count ?? 0
        case ("NSArray","objectAtIndex:"), ("NSMutableArray","objectAtIndex:"),
             ("NSArray","objectAtIndexedSubscript:"), ("NSMutableArray","objectAtIndexedSubscript:"):
            guard let array = collection.arrays[object], array.indices.contains(arg) else { throw Stop("配列の範囲外") }
            cpu.x[0] = array[arg]
        case ("NSDictionary","dictionaryWithObjects:forKeys:count:"), ("NSMutableDictionary","dictionaryWithObjects:forKeys:count:"):
            let count = cpu.x[4]
            try charge(count)
            let id = try make(kind)
            for i in 0..<count {
                let k = try key(cpu.read(second &+ (i*8),8))
                collection.dictionaries[id,default:[:]][k] = try cpu.read(arg &+ (i*8),8)
            }
            cpu.x[0] = id
        case ("NSUserDefaults","setObject:forKey:"), ("NSMutableDictionary","setObject:forKey:"), ("NSMutableDictionary","setObject:forKeyedSubscript:"):
            try charge(1)
            let k = try key(second)
            collection.dictionaries[object,default:[:]][k] = arg == 0 ? nil : arg
        case ("NSDictionary","count"), ("NSMutableDictionary","count"):
            cpu.x[0] = collection.dictionaries[object]?.count ?? 0
        case ("NSDictionary","objectForKey:"), ("NSMutableDictionary","objectForKey:"),
             ("NSDictionary","objectForKeyedSubscript:"), ("NSMutableDictionary","objectForKeyedSubscript:"):
            cpu.x[0] = try collection.dictionaries[object]?[key(arg)] ?? 0
        default: return false
        }
        return true
    }
}
