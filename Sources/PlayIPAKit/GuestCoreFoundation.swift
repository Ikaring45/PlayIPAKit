import Foundation

// A fixed namespace for already interpreted Core Foundation functions. Handles,
// function addresses and constant storage exist only in guest memory.
struct GuestCoreFoundation {
    var handle = 0, opens = 0
    var addresses = [String:Int]()
    var threadFunctions = [String:Int]()
    static let names:Set<String> = [
        "CFDataCreateCopy","CFDataCreateMutableCopy",
        "CFDataCreateMutable","CFDataAppendBytes","CFDataGetBytePtr","CFDataGetMutableBytePtr",
        "CFDataGetLength","CFDataSetLength","CFDataIncreaseLength","CFDataGetBytes",
        "CFRelease","CFRetain","CFDataCreate","CFDataCreateWithBytesNoCopy",
        "CFPropertyListCreateWithData","CFPropertyListCreateFromXMLData",
        "CFDictionaryGetValue","CFDictionaryGetValueIfPresent","CFDictionaryGetCount",
        "CFStringCreateWithCString","CFStringCreateWithCStringNoCopy","CFStringCreateWithBytes","CFStringCreateWithBytesNoCopy",
        "CFStringGetLength","CFStringGetBytes","CFStringGetCString","CFStringGetCStringPtr","CFStringGetMaximumSizeForEncoding",
        "CFGetTypeID","CFStringGetTypeID","CFDictionaryGetTypeID","CFDataGetTypeID"
    ]
}

extension UIKitGuest {
    func virtualCore(_ symbol:String) throws {
        let x = cpu.x
        switch symbol {
        case "_dlopen":
            guard x[0] != 0, try runtimeName(x[0]) == "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation",
                  x[1] & 0xffffffff & ~15 == 0 else { throw Stop("未対応のゲストライブラリ") }
            if virtualCF.handle == 0 { virtualCF.handle = try make("Guest.CoreFoundation") }
            virtualCF.opens += 1
            cpu.x[0] = virtualCF.handle
        case "_dlclose","_dlsym":
            // Darwin RTLD_DEFAULT searches the guest, never the host process.
            let searchDefault = symbol == "_dlsym" && x[0] == -2
            guard searchDefault || (x[0] == virtualCF.handle && virtualCF.opens > 0) else {
                throw Stop("無効なゲストライブラリ参照")
            }
            if symbol == "_dlclose" { virtualCF.opens -= 1; cpu.x[0] = 0; return }
            let name = try runtimeName(x[1])
            if searchDefault, name == "pthread_setname_np" || name == "pthread_getname_np" {
                if let entry = virtualCF.threadFunctions[name] { cpu.x[0] = entry; return }
                let entry = try cpu.reserve(8)
                image.imports[entry] = "_" + name
                virtualCF.threadFunctions[name] = entry
                cpu.x[0] = entry
                return
            }
            if searchDefault, !GuestCoreFoundation.names.contains(name),
               name != "kCFAllocatorDefault", name != "kCFAllocatorNull" {
                cpu.x[0] = 0
                return
            }
            if let old = virtualCF.addresses[name] { cpu.x[0] = old; return }
            let slot = try cpu.reserve(8)
            if GuestCoreFoundation.names.contains(name) { image.imports[slot] = "_" + name }
            else if ["kCFAllocatorDefault","kCFAllocatorNull"].contains(name) {
                let allocator = try name == "kCFAllocatorDefault" ? 0 : make("CFAllocatorNull")
                try cpu.write(slot,allocator,8)
            } else { throw Stop("未対応の Core Foundation 関数または定数") }
            virtualCF.addresses[name] = slot
            cpu.x[0] = slot
        case "_CFDataCreateCopy","_CFDataCreateMutableCopy":
            let mutable = symbol == "_CFDataCreateMutableCopy"
            let source = mutable ? x[2] : x[1], capacity = mutable ? x[1] : 0
            let kind = type(source)
            guard x[0] == 0, (0...1048576).contains(capacity),
                  kind == "NSData" || kind == "NSMutableData",
                  var value = collection.data[source], value.count <= 1048576,
                  capacity == 0 || value.count <= capacity else {
                throw Stop("CFData のコピー元、容量またはアロケータが不正です")
            }
            // A borrowed mutable buffer may have been edited by guest stores.
            // Snapshot those bytes without sharing its guest-memory address.
            if kind == "NSMutableData", let base = attributes[source]?["bytes"] {
                guard value.count <= cpu.remainingTransfer else { throw Stop("CFData の転送上限") }
                cpu.remainingTransfer -= value.count
                for i in value.indices { value[i] = UInt8(try cpu.read(base &+ i,1)) }
            }
            let copy = try make(mutable ? "NSMutableData" : "NSData")
            collection.data[copy] = value
            if mutable { attributes[copy,default:[:]]["dataCapacity"] = capacity }
            cpu.x[0] = copy
        case "_CFDataCreateMutable":
            guard x[0] == 0, (0...1048576).contains(x[1]) else {
                throw Stop("CFMutableData の容量またはアロケータが未対応です")
            }
            let ref = try make("NSMutableData")
            collection.data[ref] = Data()
            attributes[ref,default:[:]]["dataCapacity"] = x[1]
            cpu.x[0] = ref
        case "_CFDataGetBytePtr","_CFDataGetLength","_CFDataGetBytes","_CFDataGetMutableBytePtr",
             "_CFDataAppendBytes","_CFDataSetLength","_CFDataIncreaseLength":
            let ref = x[0], kind = type(ref)
            guard kind == "NSData" || kind == "NSMutableData", let data = collection.data[ref] else {
                throw Stop("不明な CFData")
            }
            if symbol == "_CFDataGetLength" { cpu.x[0] = data.count; return }
            if symbol == "_CFDataGetBytes" {
                let start = x[1], count = x[2], target = x[3]
                guard (0...data.count).contains(start), (0...(data.count-start)).contains(count),
                      count <= cpu.remainingTransfer, count == 0 || target != 0 else {
                    throw Stop("CFData の取得範囲が不正です")
                }
                cpu.remainingTransfer -= count
                let buffer = attributes[ref]?["bytes"]
                for i in 0..<count {
                    let value = try buffer.map { try cpu.read($0 &+ start &+ i,1) } ?? Int(data[start+i])
                    try cpu.write(target &+ i,value,1)
                }
                return
            }
            guard symbol == "_CFDataGetBytePtr" || kind == "NSMutableData" else { throw Stop("変更できない CFData") }
            let selector:String
            if symbol == "_CFDataGetBytePtr" || symbol == "_CFDataGetMutableBytePtr" {
                selector = symbol == "_CFDataGetBytePtr" ? "bytes" : "mutableBytes"
            } else {
                let cap = attributes[ref]?["dataCapacity"] ?? 0
                let maximum = cap == 0 ? 1048576 : cap
                let append = symbol == "_CFDataAppendBytes"
                let length = append ? x[2] : x[1]
                let prefix = symbol == "_CFDataSetLength" ? 0 : data.count
                guard length >= 0, length <= maximum-prefix, !append || length == 0 || x[1] != 0 else {
                    throw Stop("CFMutableData の容量超過または不正な引数")
                }
                selector = append ? "appendBytes:length:" : (prefix == 0 ? "setLength:" : "increaseLengthBy:")
            }
            // NSMutableData uses the same bytes and invalidates borrowed
            // pointers on resize. Only the argument registers differ.
            defer { cpu.x[3] = x[3] }
            cpu.x[3] = x[2]
            guard try foundation(selector,ref,kind,x[1]) else { throw Stop("未対応の CFData 操作") }
        case "_CFDataCreate","_CFDataCreateWithBytesNoCopy":
            guard x[0] == 0, (0...1048576).contains(x[2]), x[2] <= cpu.remainingTransfer else {
                throw Stop("CFData のサイズまたはアロケータが未対応です")
            }
            cpu.remainingTransfer -= x[2]
            let ref = try make("NSData")
            collection.data[ref] = try Data((0..<x[2]).map { UInt8(try cpu.read(x[1] &+ $0,1)) })
            cpu.x[0] = ref
        case "_CFPropertyListCreateWithData","_CFPropertyListCreateFromXMLData":
            guard x[0] == 0, x[2] == 0, let bytes = collection.data[x[1]],
                  bytes.count <= min(cpu.remainingTransfer,65536) else { throw Stop("未対応のプロパティリスト設定") }
            cpu.remainingTransfer -= bytes.count
            var format = PropertyListSerialization.PropertyListFormat.xml
            guard let object = try? PropertyListSerialization.propertyList(from:bytes,options:[],format:&format),
                  let fields = object as? [String:String], fields.count <= 256 else {
                throw Stop("文字列の辞書以外のプロパティリストは未対応です")
            }
            guard collection.entries+fields.count <= cpu.objectLimit*8 else { throw Stop("プロパティリストの上限") }
            collection.entries += fields.count
            let dictionary = try make("NSDictionary")
            collection.dictionaries[dictionary] = [:]
            for (name,value) in fields {
                let key = try make("NSString"), ref = try make("NSString")
                stringValues[key] = name
                stringValues[ref] = value
                originalKeys[dictionary,default:[:]]["s"+name] = key
                collection.dictionaries[dictionary,default:[:]]["s"+name] = ref
            }
            if symbol == "_CFPropertyListCreateWithData" && x[3] != 0 {
                try cpu.write(x[3],Int(format.rawValue),8)
            }
            cpu.x[0] = dictionary
        case "_CFStringGetTypeID": cpu.x[0] = 1
        case "_CFDictionaryGetTypeID": cpu.x[0] = 2
        case "_CFDataGetTypeID": cpu.x[0] = 3
        case "_CFGetTypeID":
            switch type(x[0]) {
            case "NSString","NSMutableString": cpu.x[0] = 1
            case "NSDictionary","NSMutableDictionary","NSConstantDictionary": cpu.x[0] = 2
            case "NSData","NSMutableData": cpu.x[0] = 3
            default: throw Stop("未対応の Core Foundation 型")
            }
        default: throw Stop("未対応の Core Foundation 呼び出し")
        }
    }
}
