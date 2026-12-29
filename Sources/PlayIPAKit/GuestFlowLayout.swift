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
        case "collectionViewContentSize" where !setting:
            let view = attributes[layout]?["collectionView"] ?? 0
            for i in 0..<2 {
                cpu.fp[i] = attributes[view]?["contentSize"+String(i)] ?? 0
                cpu.fpHigh[i] = 0
            }
            return true
        case "layoutAttributesForItemAtIndexPath:" where !setting:
            let view = attributes[layout]?["collectionView"] ?? 0
            cpu.x[0] = try itemLayoutAttributes(view,arg)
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

    func scrollMessage(_ selector:String,_ view:Int,_ arg:Int) throws -> Bool {
        if selector == "setDelegate:" {
            attributes[view,default:[:]]["delegate"] = arg == 0 ? nil : arg
            return true
        }
        if selector == "delegate" {
            cpu.x[0] = attributes[view]?["delegate"] ?? 0
            return true
        }
        if selector == "setContentOffset:animated:" {
            return try scrollMessage("setContentOffset:",view,arg)
        }
        if selector == "panGestureRecognizer" {
            if let pan = attributes[view]?[selector] { cpu.x[0] = pan; return true }
            let pan = try make("UIPanGestureRecognizer")
            try setGesture(pan,on:view,adding:true)
            attributes[view,default:[:]][selector] = pan
            cpu.x[0] = pan
            return true
        }
        let setting = selector.hasPrefix("set") && selector.hasSuffix(":")
        let field = setting ? selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast() : selector
        let initial:Int
        switch field {
        case "isDragging","isTracking","isDecelerating","isZooming":
            guard !setting else { return false }
            cpu.x[0] = 0
            return true
        case "decelerationRate":
            if setting {
                let rate = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard rate.isFinite, (0...1).contains(rate) else { throw Stop("スクロール減速率が不正です") }
                attributes[view,default:[:]][field] = cpu.fp[0]
            } else {
                cpu.fp[0] = attributes[view]?[field] ?? Int(0.998.bitPattern)
                cpu.fpHigh[0] = 0
            }
            return true
        case "isDirectionalLockEnabled":
            cpu.x[0] = attributes[view]?["directionalLockEnabled"] ?? 0
            return true
        case "isScrollEnabled": cpu.x[0] = attributes[view]?["scrollEnabled"] ?? 1; return true
        case "isPagingEnabled": cpu.x[0] = attributes[view]?["pagingEnabled"] ?? 0; return true
        case "scrollEnabled","bounces","showsHorizontalScrollIndicator","showsVerticalScrollIndicator",
             "scrollsToTop","canCancelContentTouches","delaysContentTouches": initial = 1
        case "pagingEnabled","directionalLockEnabled","alwaysBounceHorizontal","alwaysBounceVertical",
             "contentInsetAdjustmentBehavior","keyboardDismissMode","indicatorStyle": initial = 0
        case "contentInset","scrollIndicatorInsets","verticalScrollIndicatorInsets","horizontalScrollIndicatorInsets",
             "contentOffset","contentSize":
            let n = field.hasSuffix("Inset") || field.hasSuffix("Insets") ? 4 : 2
            if setting {
                let valid = cpu.fp.prefix(n).allSatisfy { Double(bitPattern:UInt64(bitPattern:Int64($0))).isFinite }
                guard valid else { throw Stop("スクロール領域が不正です") }
                if field == "contentOffset", let layout = attributes[view]?["collectionViewLayout"],
                   attributes[layout]?["compositionSection"] != nil,
                   (0..<n).contains(where:{ (attributes[view]?[field+String($0)] ?? 0) != cpu.fp[$0] }) {
                    requestCompositionReload(view)
                }
                for i in 0..<n { attributes[view,default:[:]][field+String(i)] = cpu.fp[i] }
                attributes[view,default:[:]]["layoutDirty"] = 1
            } else {
                for i in 0..<n {
                    cpu.fp[i] = attributes[view]?[field+String(i)] ?? 0
                    cpu.fpHigh[i] = 0
                }
            }
            return true
        default: return false
        }
        if setting { attributes[view,default:[:]][field] = arg }
        else { cpu.x[0] = attributes[view]?[field] ?? initial }
        return true
    }

    func collectionViewMessage(_ selector:String,_ view:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "backgroundView":
            cpu.x[0] = attributes[view]?["backgroundView"] ?? 0
        case "setBackgroundView:":
            let previous = attributes[view]?["backgroundView"]
            if arg != 0 {
                guard objects[arg] != nil else { throw Stop("背景ビューが不正です") }
                try reorderView("insertSubview:atIndex:",parent:view,child:arg,relative:0)
                let frame = viewFrames[view] ?? [0,0,0,0]
                viewFrames[arg] = [0,0,frame[2],frame[3]]
                attributes[arg,default:[:]]["autoresizingMask"] = 18
                attributes[arg]?["layoutDirty"] = 1
            }
            if let previous, previous != arg, attributes[previous]?["superview"] == view { detachView(previous) }
            attributes[view,default:[:]]["backgroundView"] = arg == 0 ? nil : arg
        case "willMoveToWindow:", "didMoveToWindow": break
        case "performBatchUpdates:completion:", "insertSections:", "insertItemsAtIndexPaths:":
            try collectionBatchMessage(selector,view,arg)
        case "reloadData", "dequeueReusableCellWithReuseIdentifier:forIndexPath:",
             "layoutAttributesForItemAtIndexPath:", "cellForItemAtIndexPath:", "indexPathForCell:", "visibleCells", "indexPathsForVisibleItems",
             "numberOfSections", "numberOfItemsInSection:":
            if selector == "reloadData" { attributes[view]?["batchAwaitingDisplay"] = nil }
            try collectionCellsMessage(selector,view,arg)
        case "initWithFrame:collectionViewLayout:", "setCollectionViewLayout:":
            guard objects[arg] != nil, arg != view,
                  try attributes[arg]?["compositionSection"] != nil || inheritsSuffix(type(arg),"CollectionViewFlowLayout") || inheritsSuffix(type(arg),"CollectionViewLayout"),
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
        case "setPrefetchingEnabled:", "setAllowsSelection:", "setAllowsMultipleSelection:", "setDragInteractionEnabled:":
            let field = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
            attributes[view,default:[:]][field] = arg & 255 == 0 ? 0 : 1
        case "isPrefetchingEnabled": cpu.x[0] = attributes[view]?["prefetchingEnabled"] ?? 1
        case "allowsSelection","dragInteractionEnabled": cpu.x[0] = attributes[view]?[selector] ?? 1
        case "allowsMultipleSelection": cpu.x[0] = attributes[view]?[selector] ?? 0
        case "registerClass:forCellWithReuseIdentifier:", "registerClass:forSupplementaryViewOfKind:withReuseIdentifier:":
            let cell = selector.hasPrefix("registerClass:forCell")
            let name = try text(cpu.x[cell ? 3 : 4])
            let kind = cell ? "" : try text(cpu.x[3])
            guard !name.isEmpty, !kind.isEmpty || cell, name.utf8.count <= 512, kind.utf8.count <= 512,
                  arg == 0 || classes[arg] != nil || image.imports[arg]?.hasPrefix("_OBJC_CLASS_$_") == true else {
                throw Stop("再利用ビューの登録が不正です")
            }
            let key = "reuse:\(kind.utf8.count):" + kind + name
            guard arg == 0 || attributes[view]?[key] != nil || (attributes[view]?.count ?? 0) < 1024 else {
                throw Stop("再利用ビューの登録上限")
            }
            attributes[view,default:[:]][key] = arg == 0 ? nil : arg
        case "setDataSource:", "setPrefetchDataSource:", "setDragDelegate:", "setDropDelegate:":
            let key = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
            if key == "dataSource", (attributes[view]?[key] ?? 0) != arg {
                // A new source will be queried during the first visible layout,
                // after the guest has had a chance to register its cell types.
                attributes[view,default:[:]]["emptyInitialSource"] = nil
                attributes[view,default:[:]]["pendingInitialReload"] = arg == 0 ? nil : arg
                attributes[view]?["pendingVisibleReload"] = nil
                attributes[view]?["batchAwaitingDisplay"] = nil
                attributes[view]?["layoutDirty"] = 1
            }
            attributes[view,default:[:]][key] = arg == 0 ? nil : arg
        case "collectionViewLayout", "dataSource", "prefetchDataSource", "dragDelegate", "dropDelegate":
            cpu.x[0] = attributes[view]?[selector] ?? 0
        default: return false
        }
        return true
    }

    private func requestCompositionReload(_ view:Int) {
        guard let source = attributes[view]?["dataSource"], attributes[view]?["reloading"] == nil,
              attributes[view]?["pendingInitialReload"] == nil, (attributes[view]?["sections"] ?? 0) > 0 else { return }
        attributes[view]?["pendingVisibleReload"] = source
    }

    private func invalidateFlowLayout(_ layout:Int) {
        if let view = attributes[layout]?["collectionView"] {
            if attributes[layout]?["compositionSection"] != nil { requestCompositionReload(view) }
            attributes[view,default:[:]]["layoutDirty"] = 1
        }
    }
}
