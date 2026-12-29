import Foundation

extension UIKitGuest {
    struct LoopSource {
        var info:Int
        let order:Int, release:Int, schedule:Int, cancel:Int, perform:Int
        var registrations = [Int:Set<Int>]()
        var signalled = false
    }

    var mainSourceDue:Bool {
        guard let main = loops[1] else { return false }
        return loopSources.values.contains { $0.signalled && $0.registrations[main]?.isEmpty == false }
    }

    func runLoopSources() throws {
        guard let main = loops[1] else { return }
        let pending = loopSources.filter { $0.value.signalled && $0.value.registrations[main]?.isEmpty == false }
            .sorted { ($0.value.order,$0.key) < ($1.value.order,$1.key) }
        for (key,_) in pending {
            guard let source = loopSources[key], source.signalled, source.registrations[main]?.isEmpty == false else { continue }
            loopSources[key]?.signalled = false
            try runBlockHelper(source.perform,source.info,0)
        }
    }

    func sourceCall(_ symbol:String) throws -> Bool {
        let id = cpu.x[0], second = cpu.x[1], third = cpu.x[2]
        switch symbol {
        case "_CFRunLoopSourceCreate":
            guard third != 0, loopSources.count < 256, try cpu.read(third,8) == 0 else {
                throw Stop("未対応の RunLoop ソース形式または登録上限")
            }
            // CFRunLoopSourceContext version zero on arm64.
            func field(_ i:Int) throws -> Int { try cpu.read(third &+ 8*i,8) }
            let retain = try field(2), release = try field(3), schedule = try field(7)
            let cancel = try field(8), perform = try field(9)
            guard perform != 0, [retain,release,schedule,cancel,perform].allSatisfy({ $0 == 0 || image.containsInstruction($0) }) else {
                throw Stop("RunLoop ソースのコールバックが不正です")
            }
            let info = try field(1)
            let ref = try make("CFRunLoopSource")
            let saved = try retain == 0 ? info : runBlockHelper(retain,info,0)
            loopSources[ref] = LoopSource(info:saved,order:second,release:release,schedule:schedule,cancel:cancel,perform:perform)
            cpu.x[0] = ref
        case "_CFRunLoopAddSource","_CFRunLoopRemoveSource","_CFRunLoopContainsSource":
            guard loops.values.contains(id), third != 0 else { throw Stop("不明な RunLoop またはモード") }
            let found = loopSources[second]?.registrations[id]?.contains(third) == true
            if symbol == "_CFRunLoopContainsSource" { cpu.x[0] = found ? 1 : 0; return true }
            guard let source = loopSources[second] else { return true }
            if symbol == "_CFRunLoopAddSource" {
                if found { return true }
                guard source.registrations.count < 64, (source.registrations[id]?.count ?? 0) < 32 else {
                    throw Stop("RunLoop 登録上限")
                }
                loopSources[second]?.registrations[id,default:[]].insert(third)
                if source.schedule != 0 { try runBlockHelper(source.schedule,source.info,id,third) }
            } else if found {
                loopSources[second]?.registrations[id]?.remove(third)
                if source.cancel != 0 { try runBlockHelper(source.cancel,source.info,id,third) }
            }
        case "_CFRunLoopSourceSignal": loopSources[id]?.signalled = true
        case "_CFRunLoopSourceIsValid": cpu.x[0] = loopSources[id] != nil ? 1 : 0
        case "_CFRunLoopSourceGetOrder": cpu.x[0] = loopSources[id]?.order ?? 0
        case "_CFRunLoopSourceInvalidate":
            guard let source = loopSources.removeValue(forKey:id) else { return true }
            if source.cancel != 0 {
                for (loop,modes) in source.registrations {
                    for mode in modes { try runBlockHelper(source.cancel,source.info,loop,mode) }
                }
            }
            if source.release != 0 { try runBlockHelper(source.release,source.info,0) }
        case "_CFRunLoopWakeUp":
            // The interpreter polls mainSourceDue on each host turn.
            guard loops.values.contains(id) else { throw Stop("不明な RunLoop") }
        default: return false
        }
        return true
    }
}
