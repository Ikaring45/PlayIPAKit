import Foundation

extension UIKitGuest {
    // Repeating groups with one item share the collection view's cell
    // lifecycle and reuse pool. Resolve fractional sizes at layout time.
    func compositionalItemSize(_ layout:Int,width:Double,height:Double) throws -> (width:Double,height:Double)? {
        guard let section = attributes[layout]?["compositionSection"] else { return nil }
        guard let group = attributes[section]?["group"], let item = attributes[group]?["item"] else {
            throw Stop("コレクションのグループが不正です")
        }
        func size(_ element:Int,_ w:Double,_ h:Double) throws -> (Double,Double) {
            func resolve(_ key:String) throws -> Double {
                guard let size = attributes[element]?["layoutSize"], let ref = attributes[size]?[key],
                      let fields = attributes[ref], let bits = fields["dimension"], let unit = fields["unit"] else {
                    throw Stop("コレクションの寸法がありません")
                }
                let value = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
                let result = value * (unit == 0 ? w : (unit == 1 ? h : 1))
                guard result.isFinite, result >= 0, result <= 100_000 else { throw Stop("コレクションの寸法が不正です") }
                return result
            }
            return try (resolve("widthDimension"),resolve("heightDimension"))
        }
        let groupSize = try size(group,width,height)
        return try size(item,groupSize.0,groupSize.1)
    }

    func compositionalLayoutMessage(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let second = cpu.x[3]
        switch (kind,selector) {
        case ("NSCollectionLayoutDimension",_):
            let constructors = ["fractionalWidthDimension:","fractionalHeightDimension:","absoluteDimension:","estimatedDimension:"]
            if let unit = constructors.firstIndex(of:selector) {
                let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard value.isFinite, value > 0 else { throw Stop("コレクションの寸法が不正です") }
                let dimension = try make(kind)
                attributes[dimension] = ["dimension":cpu.fp[0],"unit":unit]
                cpu.x[0] = dimension
            } else if selector == "dimension", let bits = attributes[id]?["dimension"] {
                cpu.fp[0] = bits
                cpu.fpHigh[0] = 0
            } else if let unit = ["isFractionalWidth","isFractionalHeight","isAbsolute","isEstimated"].firstIndex(of:selector) {
                cpu.x[0] = attributes[id]?["unit"] == unit ? 1 : 0
            } else { return false }
        case ("NSCollectionLayoutSize","sizeWithWidthDimension:heightDimension:"):
            guard attributes[arg]?["unit"] != nil, attributes[second]?["unit"] != nil,
                  type(arg) == "NSCollectionLayoutDimension", type(second) == type(arg) else {
                throw Stop("コレクションのサイズが不正です")
            }
            let size = try make(kind)
            attributes[size] = ["widthDimension":arg,"heightDimension":second]
            cpu.x[0] = size
        case ("NSCollectionLayoutSize","widthDimension"), ("NSCollectionLayoutSize","heightDimension"),
             ("NSCollectionLayoutGroup","layoutSize"), ("NSCollectionLayoutItem","layoutSize"),
             ("NSCollectionLayoutSection","group"):
            cpu.x[0] = attributes[id]?[selector] ?? 0
        case ("NSCollectionLayoutItem","itemWithLayoutSize:"):
            guard type(arg) == "NSCollectionLayoutSize" else { throw Stop("項目サイズが不正です") }
            let item = try make(kind)
            attributes[item] = ["layoutSize":arg]
            cpu.x[0] = item
        case ("NSCollectionLayoutGroup","verticalGroupWithLayoutSize:subitems:"),
             ("NSCollectionLayoutGroup","horizontalGroupWithLayoutSize:subitems:"):
            guard type(arg) == "NSCollectionLayoutSize", let items = collection.arrays[second],
                  items.count == 1, let item = items.first, type(item) == "NSCollectionLayoutItem" else {
                throw Stop("単一項目のレイアウトグループにのみ対応しています")
            }
            let group = try make(kind)
            attributes[group] = ["layoutSize":arg,"item":item]
            cpu.x[0] = group
        case ("NSCollectionLayoutSection","sectionWithGroup:"):
            guard type(arg) == "NSCollectionLayoutGroup" else { throw Stop("グループが不正です") }
            let section = try make(kind)
            attributes[section] = ["group":arg]
            cpu.x[0] = section
        case ("UICollectionViewCompositionalLayout","initWithSection:"):
            guard type(arg) == "NSCollectionLayoutSection" else { throw Stop("セクションが不正です") }
            attributes[id,default:[:]]["compositionSection"] = arg
            cpu.x[0] = id
        default: return false
        }
        return true
    }
}
