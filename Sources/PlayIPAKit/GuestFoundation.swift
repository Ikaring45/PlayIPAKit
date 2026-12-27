import Foundation

extension UIKitGuest {
    // Values and object references stay in the guest. Numeric keys use value equality.
    struct Collections {
        var characterSets = [Int:CharacterSet]()
        var dates = [Int:Double]()
        var numbers = [Int:Int]()
        var arrays = [Int:[Int]]()
        var dictionaries = [Int:[String:Int]]()
        var center = 0
        var observers = [(target:Int,action:Int,name:String?,sender:Int)]()
        var urlCache = 0
        var entries = 0, defaults = 0
    }

    func foundation(_ selector:String, _ object:Int, _ kind:String, _ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        func numberValue(_ id:Int) throws -> Int? {
            if let number = collection.numbers[id] { return number }
            guard let section = image.sections["__objc_intobj"], id >= section.address,
                  id <= section.address + section.size - 24, (id-section.address)%24 == 0 else { return nil }
            return try image.load(id+16)
        }
        func key(_ id:Int) throws -> String {
            if let number = try numberValue(id) { return "n" + String(number) }
            return "s" + (try text(id))
        }
        func charge(_ n:Int) throws {
            guard (0...4096).contains(n), collection.entries + n <= 65536 else {
                throw Stop("コレクションの容量超過")
            }
            collection.entries += n
        }
        func property(_ value:Any?,_ depth:Int = 0) throws -> Int {
            guard let value else { return 0 }
            guard depth <= 20 else { throw Stop("Info.plist の階層上限") }
            if let s = value as? String {
                let id = try make("NSString")
                stringValues[id] = s
                return id
            }
            if let number = value as? NSNumber {
                let id = try make("NSNumber")
                collection.numbers[id] = number.intValue
                return id
            }
            if let array = value as? [Any] {
                try charge(array.count)
                let id = try make("NSArray")
                let list = try array.map { try property($0,depth+1) }
                collection.arrays[id] = list
                return id
            }
            if let dict = value as? [String:Any] {
                try charge(dict.count)
                let id = try make("NSDictionary")
                for (name,item) in dict {
                    let ref = try property(item,depth+1)
                    collection.dictionaries[id,default:[:]]["s"+name] = ref
                }
                return id
            }
            throw Stop("未対応の Info.plist 値")
        }
        switch (kind,selector) {
        case ("NSMapTable","mapTableWithKeyOptions:valueOptions:"),
             ("NSMapTable","weakToStrongObjectsMapTable"), ("NSMapTable","strongToWeakObjectsMapTable"):
            let ref = try make(kind)
            if selector == "mapTableWithKeyOptions:valueOptions:" { attributes[ref] = ["keys":arg,"values":second] }
            cpu.x[0] = ref
        case ("NSMapTable","setObject:forKey:"):
            try charge(1)
            collection.dictionaries[object,default:[:]][String(second)] = arg
        case ("NSMapTable","objectForKey:"):
            cpu.x[0] = collection.dictionaries[object]?[String(arg)] ?? 0
        case ("NSMapTable","removeObjectForKey:"):
            collection.dictionaries[object]?.removeValue(forKey:String(arg))
        case ("NSMapTable","count"): cpu.x[0] = collection.dictionaries[object]?.count ?? 0
        case ("NSURLCache","initWithMemoryCapacity:diskCapacity:diskPath:"),
             ("NSURLCache","initWithMemoryCapacity:diskCapacity:directoryURL:"):
            // Keep configuration guest-local. The guest has no host URL session.
            attributes[object] = ["memoryCapacity":arg,"diskCapacity":second]
            cpu.x[0] = object
        case ("NSURLCache","sharedURLCache"):
            if collection.urlCache == 0 { collection.urlCache = try make(kind) }
            cpu.x[0] = collection.urlCache
        case ("NSURLCache","setSharedURLCache:"): collection.urlCache = arg
        case ("NSURLCache","memoryCapacity"), ("NSURLCache","diskCapacity"):
            cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSURLCache","setMemoryCapacity:"): attributes[object,default:[:]]["memoryCapacity"] = arg
        case ("NSURLCache","setDiskCapacity:"): attributes[object,default:[:]]["diskCapacity"] = arg
        case ("NSBundle","mainBundle"):
            if mainBundle == 0 { mainBundle = try make(kind) }
            cpu.x[0] = mainBundle
        case ("NSBundle","bundleIdentifier"): cpu.x[0] = try property(info["CFBundleIdentifier"])
        case ("NSBundle","objectForInfoDictionaryKey:"): cpu.x[0] = try property(info[text(arg)])
        case ("NSBundle","infoDictionary"):
            if infoDictionary == 0 { infoDictionary = try property(info) }
            cpu.x[0] = infoDictionary
        case ("NSNull","null"):
            if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
            cpu.x[0] = ui.nullObject
        case ("NSNull","copy"), ("NSNull","copyWithZone:"), ("NSString","copyWithZone:"), ("NSString","copy"), ("NSNumber","copyWithZone:"), ("NSNumber","copy"),
             ("NSArray","copyWithZone:"), ("NSArray","copy"), ("NSDictionary","copyWithZone:"), ("NSDictionary","copy"):
            cpu.x[0] = object
        case ("NSString","initWithBytesNoCopy:length:encoding:freeWhenDone:"),
             ("NSString","initWithBytes:length:encoding:"):
            guard (0...65536).contains(second) else { throw Stop("NSString の長さ上限") }
            let encoding:String.Encoding
            switch cpu.x[4] {
            case 1: encoding = .ascii
            case 4: encoding = .utf8
            case 10,0x94000100: encoding = .utf16LittleEndian
            case 0x90000100: encoding = .utf16BigEndian
            default: throw Stop("未対応の NSString エンコーディング")
            }
            let bytes = try (0..<second).map { UInt8(try cpu.read(arg &+ $0,1)) }
            guard let value = String(bytes:bytes,encoding:encoding) else { cpu.x[0] = 0; return true }
            stringValues[object] = value
            cpu.x[0] = object
        case ("NSString","initWithCString:encoding:"), ("NSString","stringWithCString:encoding:"), ("NSString","stringWithUTF8String:"), ("NSString","initWithUTF8String:"):
            var data = [UInt8]()
            for i in 0...8192 {
                let byte = try cpu.read(arg &+ i,1)
                if byte == 0 { break }
                guard i < 8192 else { throw Stop("UTF-8 文字列上限") }
                data.append(UInt8(byte))
            }
            let encoding = selector.hasSuffix("CString:encoding:") ? second : 4
            guard encoding == 1 || encoding == 4 else { throw Stop("文字コードが未対応です") }
            guard let value = String(bytes:data,encoding:encoding == 1 ? .ascii : .utf8) else { cpu.x[0] = 0; return true }
            let id = try selector.hasPrefix("initWith") ? object : make(kind)
            stringValues[id] = value
            cpu.x[0] = id
        case ("NSString","UTF8String"):
            let bytes = Array(try text(object).utf8)
            let address = try cpu.reserve(bytes.count+1)
            for (i,b) in bytes.enumerated() { try cpu.write(address+i,Int(b),1) }
            cpu.x[0] = address
        case ("NSString","initWithFormat:arguments:"), ("NSString","stringWithFormat:"):
            let format = try text(arg)
            var slot = selector == "stringWithFormat:" ? cpu.x[31] : second
            var value = "", chars = format.makeIterator()
            while let ch = chars.next() {
                if ch != "%" { value.append(ch); continue }
                var code = chars.next()
                if code == "%" { value.append("%"); continue }
                let pad = code == "0" ? "0" : " "
                var width = 0
                while let digit = code?.wholeNumberValue {
                    width = width*10 + digit
                    guard width <= 512 else { throw Stop("書式幅の上限") }
                    code = chars.next()
                }
                var wide = false
                while code == "l" || code == "z" { wide = true; code = chars.next() }
                let raw = try cpu.read(slot,8)
                slot &+= 8
                let u = UInt(bitPattern:raw) & (wide ? UInt.max : 0xffffffff)
                switch code {
                case "d","i","u","x","X":
                    let number:String
                    if code == "u" { number = String(u) }
                    else if code == "x" || code == "X" { number = String(u,radix:16,uppercase:code == "X") }
                    else { number = wide ? String(raw) : String(Int32(truncatingIfNeeded:raw)) }
                    let padding = String(repeating:pad,count:max(0,width-number.count))
                    if pad == "0", number.hasPrefix("-") { value += "-" + padding + number.dropFirst() }
                    else { value += padding + number }
                case "@":
                    if raw == 0 { value += "(null)" }
                    else if type(raw) == "NSString" { value += try text(raw) }
                    else if let number = collection.numbers[raw] { value += String(number) }
                    else { throw Stop("未対応の書式オブジェクト") }
                default: throw Stop("未対応の NSString 書式")
                }
                guard value.utf8.count <= 65536 else { throw Stop("文字列上限") }
            }
            let id = try selector == "stringWithFormat:" ? make(kind) : object
            stringValues[id] = value
            cpu.x[0] = id
        case ("NSString","hasPrefix:"): cpu.x[0] = try text(object).hasPrefix(text(arg)) ? 1 : 0
        case ("NSString","hasSuffix:"): cpu.x[0] = try text(object).hasSuffix(text(arg)) ? 1 : 0
        case ("NSString","containsString:"): cpu.x[0] = try text(object).contains(text(arg)) ? 1 : 0
        case ("NSString","stringByAppendingString:"):
            let value = try text(object) + text(arg)
            guard value.utf8.count < 65536 else { throw Stop("文字列上限") }
            let result = try make("NSString")
            stringValues[result] = value
            cpu.x[0] = result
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
        case ("NSLock","lock"), ("NSLock","tryLock"), ("NSLock","unlock"),
             ("NSRecursiveLock","lock"), ("NSRecursiveLock","tryLock"), ("NSRecursiveLock","unlock"):
            let depth = recursiveLocks[object] ?? 0
            if selector == "unlock" {
                guard depth > 0 else { throw Stop("未取得の NSLock") }
                recursiveLocks[object] = depth-1
            } else if depth > 0 && kind == "NSLock" {
                guard selector == "tryLock" else { throw Stop("NSLock の再入") }
                cpu.x[0] = 0
            } else {
                recursiveLocks[object] = depth+1
                if selector == "tryLock" { cpu.x[0] = 1 }
            }
        case ("NSLocale","preferredLanguages"):
            cpu.x[0] = try property(Locale.preferredLanguages)
        case ("NSLocale","currentLocale"),("NSLocale","autoupdatingCurrentLocale"):
            let locale = try make("NSLocale")
            attributes[locale] = ["localeIdentifier":try property(Locale.current.identifier)]
            cpu.x[0] = locale
        case ("NSLocale","localeIdentifier"):
            cpu.x[0] = attributes[object]?["localeIdentifier"] ?? 0
        case ("NSNotificationCenter","defaultCenter"):
            if collection.center == 0 { collection.center = try make(kind) }
            cpu.x[0] = collection.center
        case ("NSNotificationCenter","addObserver:selector:name:object:"):
            guard object == collection.center, collection.observers.count < 4096 else { throw Stop("通知登録上限") }
            let name = try cpu.x[4] == 0 ? nil : (image.imports[cpu.x[4]] ?? text(cpu.x[4]))
            collection.observers.append((arg,second,name,cpu.x[5]))
        case ("NSNotificationCenter","addObserverForName:object:queue:usingBlock:"):
            guard object == collection.center, collection.observers.count < 4096 else { throw Stop("通知登録上限") }
            let name = try arg == 0 ? nil : (image.imports[arg] ?? text(arg))
            let (entry,copy) = try copyGuestBlock(cpu.x[5])
            let token = try make("NSObject")
            attributes[token] = ["block":copy,"queue":cpu.x[4]]
            collection.observers.append((token,entry,name,second))
            cpu.x[0] = token
        case ("NSNotificationCenter","removeObserver:"):
            if let copy = attributes[arg]?["block"], collection.observers.contains(where:{ $0.target == arg }) {
                try cpu.release(copy)
                attributes[arg] = nil
            }
            collection.observers.removeAll { $0.target == arg }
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
        case ("NSSet","initWithObjects:"), ("NSSet","setWithObjects:"),
             ("NSArray","initWithObjects:"), ("NSArray","arrayWithObjects:"):
            var refs = [Int](), seen = Set<Int>()
            var index = 0, item = arg
            while item != 0 {
                try charge(1)
                if kind != "NSSet" || seen.insert(item).inserted { refs.append(item) }
                item = try cpu.read(cpu.x[31] &+ (8*index),8)
                index += 1
            }
            let id = try selector == "initWithObjects:" ? object : make(kind)
            collection.arrays[id] = refs
            cpu.x[0] = id
        case ("NSSet","setWithObject:"), ("NSArray","arrayWithObject:"):
            guard arg != 0 else { throw Stop("空のコレクション要素") }
            try charge(1)
            let id = try make(kind)
            collection.arrays[id] = [arg]
            cpu.x[0] = id
        case ("NSMutableOrderedSet","orderedSet"), ("NSOrderedSet","orderedSet"),
             ("NSMutableOrderedSet","orderedSetWithCapacity:"):
            cpu.x[0] = try make(kind)
            collection.arrays[cpu.x[0]] = []
        case ("NSMutableOrderedSet","count"), ("NSOrderedSet","count"):
            cpu.x[0] = collection.arrays[object]?.count ?? 0
        case ("NSMutableOrderedSet","objectAtIndex:"), ("NSOrderedSet","objectAtIndex:"),
             ("NSMutableOrderedSet","objectAtIndexedSubscript:"), ("NSOrderedSet","objectAtIndexedSubscript:"):
            guard let items = collection.arrays[object], items.indices.contains(arg) else { throw Stop("コレクションの範囲外") }
            cpu.x[0] = items[arg]
        case ("NSMutableSet","set"), ("NSSet","set"): cpu.x[0] = try make(kind)
        case ("NSMutableOrderedSet","addObject:"), ("NSMutableOrderedSet","removeObject:"),
             ("NSMutableOrderedSet","containsObject:"), ("NSOrderedSet","containsObject:"),
             ("NSMutableSet","addObject:"), ("NSMutableSet","removeObject:"),
             ("NSMutableSet","containsObject:"), ("NSSet","containsObject:"):
            let index = try collection.arrays[object,default:[]].firstIndex { value in
                if value == arg { return true }
                if type(value) == "NSString", type(arg) == "NSString" { return try text(value) == text(arg) }
                if let number = collection.numbers[value] { return number == collection.numbers[arg] }
                return false
            }
            if selector == "addObject:", index == nil {
                try charge(1)
                collection.arrays[object,default:[]].append(arg)
            } else if selector == "removeObject:", let index {
                collection.arrays[object]?.remove(at:index)
            } else if selector == "containsObject:" { cpu.x[0] = index == nil ? 0 : 1 }
        case ("NSMutableOrderedSet","array"), ("NSOrderedSet","array"),
             ("NSMutableSet","allObjects"), ("NSSet","allObjects"):
            cpu.x[0] = try make("NSArray")
            collection.arrays[cpu.x[0]] = collection.arrays[object]
        case ("NSMutableCharacterSet","alphanumericCharacterSet"), ("NSCharacterSet","alphanumericCharacterSet"):
            let id = try make(kind)
            collection.characterSets[id] = .alphanumerics
            cpu.x[0] = id
        case ("NSCharacterSet","mutableCopy"), ("NSMutableCharacterSet","mutableCopy"),
             ("NSCharacterSet","copy"), ("NSMutableCharacterSet","copy"):
            let id = try make(selector == "copy" ? "NSCharacterSet" : "NSMutableCharacterSet")
            collection.characterSets[id] = collection.characterSets[object]
            cpu.x[0] = id
        case ("NSMutableCharacterSet","addCharactersInString:"):
            let string = try text(arg)
            collection.characterSets[object,default:CharacterSet()].insert(charactersIn:string)
        case ("NSCharacterSet","invertedSet"), ("NSMutableCharacterSet","invertedSet"):
            let id = try make("NSCharacterSet")
            collection.characterSets[id] = collection.characterSets[object,default:CharacterSet()].inverted
            cpu.x[0] = id
        case ("NSString","rangeOfCharacterFromSet:"):
            guard let set = collection.characterSets[arg] else { throw Stop("文字集合がありません") }
            let range = try (text(object) as NSString).rangeOfCharacter(from:set)
            cpu.x[0] = range.location
            cpu.x[1] = range.length
        case ("NSString","stringByTrimmingCharactersInSet:"):
            guard let set = collection.characterSets[arg] else { throw Stop("文字集合がありません") }
            let id = try make(kind)
            stringValues[id] = try text(object).trimmingCharacters(in:set)
            cpu.x[0] = id
        case ("NSDate","date"), ("NSDate","dateWithTimeIntervalSince1970:"),
             ("NSDate","dateWithTimeIntervalSinceReferenceDate:"), ("NSDate","dateWithTimeIntervalSinceNow:"):
            let time = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            let date = try make(kind)
            let now = Date().timeIntervalSinceReferenceDate
            switch selector {
            case "date": collection.dates[date] = now
            case "dateWithTimeIntervalSince1970:": collection.dates[date] = time-Date.timeIntervalBetween1970AndReferenceDate
            case "dateWithTimeIntervalSinceNow:": collection.dates[date] = now+time
            default: collection.dates[date] = time
            }
            cpu.x[0] = date
        case ("NSDate","timeIntervalSinceReferenceDate"), ("NSDate","timeIntervalSince1970"),
             ("NSDate","timeIntervalSinceDate:"), ("NSDate","timeIntervalSinceNow"):
            var time = collection.dates[object] ?? Date().timeIntervalSinceReferenceDate
            if selector == "timeIntervalSince1970" { time += Date.timeIntervalBetween1970AndReferenceDate }
            if selector == "timeIntervalSinceNow" { time -= Date().timeIntervalSinceReferenceDate }
            if selector == "timeIntervalSinceDate:" {
                guard let other = collection.dates[arg] else { throw Stop("日付がありません") }
                time -= other
            }
            cpu.fp[0] = Int(truncatingIfNeeded:time.bitPattern)
        case ("NSThread","currentThread"), ("NSThread","mainThread"):
            let main = selector == "mainThread" || !inBackgroundBlock
            if threads[main] == nil { threads[main] = try make(kind) }
            cpu.x[0] = threads[main] ?? 0
        case ("NSThread","isMainThread"):
            cpu.x[0] = (threads[true] == object || (objects[object] == nil && !inBackgroundBlock)) ? 1 : 0
        case ("NSThread","name"): cpu.x[0] = attributes[object]?["name"] ?? 0
        case ("NSThread","setName:"): attributes[object,default:[:]]["name"] = arg
        case ("NSThread","threadDictionary"):
            if attributes[object]?["threadDictionary"] == nil {
                attributes[object,default:[:]]["threadDictionary"] = try make("NSMutableDictionary")
            }
            cpu.x[0] = attributes[object]?["threadDictionary"] ?? 0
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
            guard let value = try numberValue(object) else { return false }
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
        case ("NSMutableSet","countByEnumeratingWithState:objects:count:"), ("NSSet","countByEnumeratingWithState:objects:count:"), ("NSMutableArray","countByEnumeratingWithState:objects:count:"),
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
        case ("NSSet","anyObject"), ("NSArray","firstObject"), ("NSMutableArray","firstObject"):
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
        case ("NSMutableSet","count"), ("NSSet","count"), ("NSArray","count"), ("NSMutableArray","count"):
            cpu.x[0] = collection.arrays[object]?.count ?? 0
        case ("NSArray","objectAtIndex:"), ("NSMutableArray","objectAtIndex:"),
             ("NSArray","objectAtIndexedSubscript:"), ("NSMutableArray","objectAtIndexedSubscript:"):
            guard let array = collection.arrays[object], array.indices.contains(arg) else { throw Stop("配列の範囲外") }
            cpu.x[0] = array[arg]
        case ("NSDictionary","initWithDictionary:"), ("NSMutableDictionary","initWithDictionary:"),
             ("NSDictionary","dictionaryWithDictionary:"), ("NSMutableDictionary","dictionaryWithDictionary:"),
             ("NSDictionary","mutableCopy"), ("NSMutableDictionary","mutableCopy"), ("NSMutableDictionary","copy"):
            let copy = selector == "mutableCopy" || selector == "copy"
            let values = collection.dictionaries[copy ? object : arg] ?? [:]
            try charge(values.count)
            let destination = copy ? (selector == "copy" ? "NSDictionary" : "NSMutableDictionary") : kind
            let id = try selector == "initWithDictionary:" ? object : make(destination)
            collection.dictionaries[id] = values
            cpu.x[0] = id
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
