// C++ RTTI is interpreted entirely within one guest. All type and vtable
// metadata must be present in its Mach-O images. No host object is cast.
extension UIKitGuest {
    func dynamicGuestCast(_ sub:Int,_ source:Int,_ target:Int) throws -> Int {
        if sub == 0 { return 0 }
        func offset(_ address:Int,_ displacement:Int) throws -> Int {
            let (p,overflow) = address.addingReportingOverflow(displacement)
            guard !overflow, p > 0 else { throw Stop("C++ 型情報の参照先が不正です") }
            return p
        }
        let vtable = try cpu.read(sub,8)
        let top = try offset(sub,image.load(offset(vtable,-16)))
        let dynamicType = try image.load(offset(vtable,-8))
        guard source > 0, target > 0, dynamicType > 0 else { throw Stop("C++ 型情報がありません") }
        // A virtual base may be reachable via several paths. Count unique
        // subobjects by address and track public accessibility per path.
        var matches = Set<Int>(), publicTargets = Set<Int>(), allTargets = Set<Int>()
        var seenSource = false, publicSource = false
        var path = Set<Int>(), remaining = 512
        @discardableResult
        func walk(_ info:Int,_ address:Int,_ visible:Bool) throws -> Bool {
            guard remaining > 0, path.count < 64, path.insert(info).inserted else {
                throw Stop("C++ 継承関係の上限または循環参照")
            }
            remaining -= 1
            defer { path.remove(info) }
            let exact = info == source && address == sub
            if exact { seenSource = true; publicSource = publicSource || visible }
            var leadsToSource = exact
            let tag = try image.imports[info] ?? image.imports[image.load(info)] ?? ""
            switch tag {
            case "__ZTVN10__cxxabiv117__class_type_infoE":
                break
            case "__ZTVN10__cxxabiv120__si_class_type_infoE":
                let base = try image.load(offset(info,16))
                if try walk(base,address,visible) { leadsToSource = true }
            case "__ZTVN10__cxxabiv121__vmi_class_type_infoE":
                let count = try image.load(offset(info,20),4)
                guard count > 0, count <= remaining else { throw Stop("C++ 基底クラス数の上限") }
                for i in 0..<count {
                    let base = try image.load(offset(info,24+16*i))
                    let flags = try image.load(offset(info,32+16*i))
                    let access = flags & 2 != 0
                    var delta = flags >> 8
                    if flags & 1 != 0 {
                        let table = try cpu.read(address,8)
                        delta = try image.load(offset(table,delta))
                    }
                    if try walk(base,offset(address,delta),visible && access), access { leadsToSource = true }
                }
            default: throw Stop("未対応の C++ RTTI 形式")
            }
            if info == target {
                allTargets.insert(address)
                if visible { publicTargets.insert(address) }
                if leadsToSource { matches.insert(address) }
            }
            return leadsToSource
        }
        try walk(dynamicType,top,true)
        guard seenSource else { throw Stop("C++ 変換元の部分オブジェクトが見つかりません") }
        if matches.count == 1, let result = matches.first { return result }
        if publicSource, allTargets.count == 1, let result = publicTargets.first { return result }
        return 0
    }
}
