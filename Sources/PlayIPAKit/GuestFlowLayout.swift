import Foundation

extension UIKitGuest {
    // Floating-point properties use ARM64 homogeneous aggregates. Keeping
    // separate guest bit patterns avoids depending on host UIKit or CGFloat.
    func flowLayoutMessage(_ selector:String,_ layout:Int,_ arg:Int) throws -> Bool {
        let setting = selector.hasPrefix("set") && selector.hasSuffix(":")
        let field = setting ? selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast() : selector
        let defaults:[Double]
        switch field {
        case "sectionInset": defaults = [0,0,0,0]
        case "itemSize": defaults = [50,50]
        case "estimatedItemSize","headerReferenceSize","footerReferenceSize": defaults = [0,0]
        case "minimumLineSpacing","minimumInteritemSpacing": defaults = [10]
        case "scrollDirection","sectionInsetReference","sectionHeadersPinToVisibleBounds","sectionFootersPinToVisibleBounds":
            if setting {
                let limit = field == "sectionInsetReference" ? 2 : 1
                guard (0...limit).contains(arg) else { throw Stop("Flow Layout の設定が不正です") }
                attributes[layout,default:[:]][field] = arg
                invalidateFlowLayout(layout)
            } else { cpu.x[0] = attributes[layout]?[field] ?? 0 }
            return true
        case "registerClass:forDecorationViewOfKind:":
            let name = try text(cpu.x[3])
            guard !name.isEmpty, name.utf8.count <= 512, arg == 0 || classes[arg] != nil ||
                  image.imports[arg]?.hasPrefix("_OBJC_CLASS_$_") == true else { throw Stop("装飾ビューの登録が不正です") }
            let key = "decoration:"+name
            if arg == 0 { attributes[layout]?[key] = nil }
            else {
                guard attributes[layout]?[key] != nil || (attributes[layout]?.count ?? 0) < 512 else {
                    throw Stop("装飾ビューの登録上限")
                }
                attributes[layout,default:[:]][key] = arg
            }
            invalidateFlowLayout(layout)
            return true
        case "collectionView" where !setting:
            cpu.x[0] = attributes[layout]?["collectionView"] ?? 0
            return true
        case "invalidateLayout" where !setting:
            invalidateFlowLayout(layout)
            return true
        default: return false
        }
        if setting {
            let values = cpu.fp.prefix(defaults.count).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            guard values.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("Flow Layout の寸法が不正です") }
            if values.count == 2, values.contains(where: { $0 < 0 }),
               !(field == "estimatedItemSize" && values == [-1,-1]) {
                throw Stop("Flow Layout のサイズが負です")
            }
            for i in defaults.indices { attributes[layout,default:[:]][field+String(i)] = cpu.fp[i] }
            invalidateFlowLayout(layout)
        } else {
            for i in defaults.indices {
                cpu.fp[i] = attributes[layout]?[field+String(i)] ?? Int(truncatingIfNeeded:defaults[i].bitPattern)
                cpu.fpHigh[i] = 0
            }
        }
        return true
    }

    func collectionViewMessage(_ selector:String,_ view:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "initWithFrame:collectionViewLayout:", "setCollectionViewLayout:":
            guard objects[arg] != nil, arg != view,
                  try inheritsSuffix(type(arg),"CollectionViewFlowLayout") || inheritsSuffix(type(arg),"CollectionViewLayout"),
                  attributes[arg]?["collectionView"] == nil || attributes[arg]?["collectionView"] == view else {
                throw Stop("コレクションビューのレイアウトが不正です")
            }
            if selector.hasPrefix("init") {
                try storeViewFrame(view,kind:"UICollectionView")
                cpu.x[0] = view
            }
            if let old = attributes[view]?["collectionViewLayout"] { attributes[old]?["collectionView"] = nil }
            attributes[view,default:[:]]["collectionViewLayout"] = arg
            attributes[arg,default:[:]]["collectionView"] = view
            invalidateFlowLayout(arg)
        case "setDelegate:", "setDataSource:", "setPrefetchDataSource:":
            let key = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
            attributes[view,default:[:]][key] = arg == 0 ? nil : arg
        case "collectionViewLayout", "delegate", "dataSource", "prefetchDataSource":
            cpu.x[0] = attributes[view]?[selector] ?? 0
        default: return false
        }
        return true
    }

    private func invalidateFlowLayout(_ layout:Int) {
        if let view = attributes[layout]?["collectionView"] {
            attributes[view,default:[:]]["layoutDirty"] = 1
        }
    }
}
