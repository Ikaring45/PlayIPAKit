import Foundation

extension UIKitGuest {
    private func collectionPath(_ section:Int,_ item:Int) throws -> Int {
        guard section >= 0, item >= 0 else { throw Stop("インデックスパスの範囲外") }
        let path = try make("NSIndexPath")
        attributes[path] = ["section":section,"item":item]
        return path
    }

    func collectionElementMessage(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "NSIndexPath" {
            switch selector {
            case "indexPathForItem:inSection:", "indexPathForRow:inSection:":
                cpu.x[0] = try collectionPath(cpu.x[3],arg)
            case "item", "row", "section", "length", "indexAtPosition:":
                guard let s = attributes[object]?["section"], let i = attributes[object]?["item"] else {
                    throw Stop("セクションと項目のインデックスパスが必要です")
                }
                if selector == "indexAtPosition:" {
                    guard arg == 0 || arg == 1 else { throw Stop("インデックスパスの範囲外") }
                    cpu.x[0] = arg == 0 ? s : i
                } else { cpu.x[0] = selector == "length" ? 2 : (selector == "section" ? s : i) }
            case "copy", "copyWithZone:": cpu.x[0] = object
            default: return false
            }
            return true
        }
        if kind == "UICollectionViewCell" {
            switch selector {
            case "isSelected","isHighlighted":
                cpu.x[0] = attributes[object]?[selector] ?? 0
                return true
            case "setSelected:","setHighlighted:":
                let key = selector == "setSelected:" ? "isSelected" : "isHighlighted"
                attributes[object,default:[:]][key] = arg & 1
                try updateSelectionBackground(object)
                return true
            case "backgroundView","selectedBackgroundView":
                cpu.x[0] = attributes[object]?[selector] ?? 0
                return true
            case "setBackgroundView:","setSelectedBackgroundView:":
                let key = selector == "setBackgroundView:" ? "backgroundView" : "selectedBackgroundView"
                let old = attributes[object]?[key]
                if arg != 0 {
                    let other = key == "backgroundView" ? "selectedBackgroundView" : "backgroundView"
                    guard objects[arg] != nil, arg != object, arg != attributes[object]?[other],
                          arg != attributes[object]?["contentView"] else { throw Stop("セルの背景が不正です") }
                    if key == "backgroundView" { try installCellBackground(arg,in:object,at:0) }
                }
                if let old, old != arg, attributes[old]?["superview"] == object { detachView(old) }
                attributes[object,default:[:]][key] = arg == 0 ? nil : arg
                try updateSelectionBackground(object)
                return true
            default: break
            }
        }
        switch selector {
        case "reuseIdentifier": cpu.x[0] = attributes[object]?["reuseIdentifier"] ?? 0
        case "contentView" where kind == "UICollectionViewCell":
            if let content = attributes[object]?["contentView"] { cpu.x[0] = content; return true }
            let content = try make("UIView")
            let frame = viewFrames[object] ?? [0,0,0,0]
            viewFrames[content] = [0,0,frame[2],frame[3]]
            attributes[content] = ["autoresizingMask":18,"layoutDirty":1]
            try attachView(content,to:object)
            attributes[object,default:[:]]["contentView"] = content
            cpu.x[0] = content
        default: return false
        }
        return true
    }

    private func installCellBackground(_ view:Int,in cell:Int,at position:Int) throws {
        try reorderView("insertSubview:atIndex:",parent:cell,child:view,relative:position)
        let frame = viewFrames[cell] ?? [0,0,0,0]
        viewFrames[view] = [0,0,frame[2],frame[3]]
        attributes[view,default:[:]]["autoresizingMask"] = 18
        attributes[view]?["layoutDirty"] = 1
    }

    private func updateSelectionBackground(_ cell:Int) throws {
        guard let bg = attributes[cell]?["selectedBackgroundView"] else { return }
        if attributes[cell]?["isSelected"] == 1 || attributes[cell]?["isHighlighted"] == 1 {
            let normal = attributes[cell]?["backgroundView"]
            let index = normal != nil && normal == children[cell]?.first ? 1 : 0
            try installCellBackground(bg,in:cell,at:index)
        } else if attributes[bg]?["superview"] == cell { detachView(bg) }
    }

    private func isGuestCell(_ object:Int) throws -> Bool {
        var cls = classIDs[type(object)] ?? object
        for _ in 0..<64 {
            if type(cls) == "UICollectionViewCell" { return true }
            guard classes[cls] != nil else { return false }
            cls = try image.load(cls &+ 8)
        }
        throw Stop("セルの継承上限")
    }

    private func dequeueGuestCell(_ view:Int,_ identifier:Int,_ path:Int) throws -> Int {
        let name = try text(identifier)
        guard let cls = attributes[view]?["reuse:0:"+name], try isGuestCell(cls),
              let pending = attributes[view]?["pendingPath"], type(path) == "NSIndexPath",
              attributes[path]?["section"] == attributes[pending]?["section"],
              attributes[path]?["item"] == attributes[pending]?["item"],
              let width = attributes[view]?["cellWidth"], let height = attributes[view]?["cellHeight"] else {
            throw Stop("セルの登録またはインデックスパスが一致しません")
        }
        // Allocate a fresh instance. Returning the previous cell would retain
        // stale subviews unless its reuse lifecycle was also dispatched.
        if classes[cls] != nil { try initializeClass(cls) }
        let cell = try make(type(cls))
        attributes[cell,default:[:]]["reuseIdentifier"] = identifier
        let fp = cpu.fp, high = cpu.fpHigh
        defer { cpu.fp = fp; cpu.fpHigh = high }
        for (i,bits) in [0,0,width,height].enumerated() { cpu.fp[i] = bits; cpu.fpHigh[i] = 0 }
        try storeViewFrame(cell,kind:"UICollectionViewCell")
        if let entry = try inheritedMethod(cls,"initWithFrame:",isClass:false) {
            guard try runBlockHelper(entry,cell,registerSelector("initWithFrame:")) == cell else {
                throw Stop("セルの初期化に失敗しました")
            }
        }
        return cell
    }

    // Layout attributes use content coordinates, even when the corresponding
    // cell is scrolled partly outside of the viewport.
    func itemLayoutAttributes(_ view:Int,_ path:Int) throws -> Int {
        guard let section = attributes[path]?["section"], let item = attributes[path]?["item"],
              (0..<64).contains(section), (0..<4096).contains(item),
              let rect = flowRects[view]?[section*4096+item] else { return 0 }
        let result = try make("UICollectionViewLayoutAttributes")
        attributes[result] = ["indexPath":path]
        viewFrames[result] = rect
        return result
    }

    func itemLayoutValue(_ object:Int,_ selector:String) -> Bool {
        guard let rect = viewFrames[object] else { return false }
        let values:[Double]
        switch selector {
        case "frame": values = rect
        case "bounds": values = [0,0,rect[2],rect[3]]
        case "size": values = [rect[2],rect[3]]
        case "center": values = [rect[0]+rect[2]/2,rect[1]+rect[3]/2]
        case "alpha": values = [1]
        case "indexPath": cpu.x[0] = attributes[object]?["indexPath"] ?? 0; return true
        case "isHidden","zIndex","representedElementCategory","representedElementKind": cpu.x[0] = 0; return true
        default: return false
        }
        for (i,value) in values.enumerated() {
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
        return true
    }

    func collectionCellsMessage(_ selector:String,_ view:Int,_ arg:Int) throws {
        switch selector {
        case "reloadData":
            try reloadGuestCells(view)
            cpu.x[0] = 0
        case "dequeueReusableCellWithReuseIdentifier:forIndexPath:":
            cpu.x[0] = try dequeueGuestCell(view,arg,cpu.x[3])
        case "numberOfSections": cpu.x[0] = attributes[view]?["sections"] ?? 0
        case "numberOfItemsInSection:":
            guard arg >= 0, arg < (attributes[view]?["sections"] ?? 0) else { throw Stop("セクションの範囲外") }
            cpu.x[0] = attributes[view]?["items"+String(arg)] ?? 0
        case "layoutAttributesForItemAtIndexPath:": cpu.x[0] = try itemLayoutAttributes(view,arg)
        case "indexPathForCell:":
            cpu.x[0] = attributes[arg]?["superview"] == view ? (attributes[arg]?["cellPath"] ?? 0) : 0
        case "cellForItemAtIndexPath:":
            guard let section = attributes[arg]?["section"], let item = attributes[arg]?["item"] else {
                throw Stop("セルのインデックスパスがありません")
            }
            cpu.x[0] = children[view]?.first { cell in
                guard let path = attributes[cell]?["cellPath"] else { return false }
                return attributes[path]?["section"] == section && attributes[path]?["item"] == item
            } ?? 0
        case "visibleCells", "indexPathsForVisibleItems":
            let refs = (children[view] ?? []).compactMap { cell -> Int? in
                guard let path = attributes[cell]?["cellPath"] else { return nil }
                return selector == "visibleCells" ? cell : path
            }
            guard collection.entries + refs.count <= cpu.objectLimit*8 else { throw Stop("セル一覧の上限") }
            let list = try make("NSArray")
            collection.entries += refs.count
            collection.arrays[list] = refs
            cpu.x[0] = list
        default: throw Stop("未対応のセル操作")
        }
    }

    // Query the guest only after the collection belongs to the front
    // controller's displayed tree. A positive frame in a detached page is
    // insufficient. Use the same placement and clipping rules as the renderer.
    func collectionIsOnScreen(_ view:Int) throws -> Bool {
        try collectionVisibleBounds(view) != nil
    }

    func collectionVisibleBounds(_ view:Int) throws -> [Double]? {
        guard visible != 0, attributes[visible]?["setHidden:"] != 1,
              let installed = attributes[visible]?["setRootViewController:"] else { return nil }
        guard let root = attributes[try presentationFront(installed).controller]?["view"] else { return nil }
        var path = [Int](), node = view
        while true {
            guard path.count < 65 else { throw Stop("コレクションのビュー階層上限") }
            let alpha = attributes[node]?["alpha"] ?? Int(1.0.bitPattern)
            guard attributes[node]?["setHidden:"] != 1,
                  Double(bitPattern:UInt64(truncatingIfNeeded:alpha)) > 0 else { return nil }
            path.append(node)
            if node == root { break }
            guard let parent = attributes[node]?["superview"] else { return nil }
            node = parent
        }
        let window = viewFrames[visible] ?? [0,0,390,844]
        var clip = [0.0,0.0,window[2],window[3]]
        var placement:LayerPlacement = (0,0,1,1)
        for item in path.reversed() {
            let frame = viewFrames[item] ?? [0,0,390,844], layer = attributes[item]?["layer"]
            let own = try displayPlacement(placement,layer:layer,x:item == root ? 0 : frame[0],
                                           y:item == root ? 0 : frame[1],width:frame[2],height:frame[3])
            if item == view || clipsChildren(item) {
                clip = GuestLabel.intersection(clip,[own.x,own.y,frame[2]*own.sx,frame[3]*own.sy])
                if clip[2] <= 0 || clip[3] <= 0 { return nil }
            }
            placement = try displayPlacement(own,layer:layer,x:0,y:0,width:frame[2],height:frame[3],sublayers:true)
        }
        guard placement.sx > 0, placement.sy > 0 else { return nil }
        return [(clip[0]-placement.x)/placement.sx,(clip[1]-placement.y)/placement.sy,
                clip[2]/placement.sx,clip[3]/placement.sy]
    }

    // A collection can be created and configured before its owning view
    // controller is attached to a window. Deliver its first window events
    // at attachment, before asking a data source to materialize cells.
    func updateCollectionWindow(_ view:Int,inCell:Bool = false) throws {
        guard inCell || attributes[view]?["collectionViewLayout"] != nil || attributes[view]?["collectionWindow"] != nil,
              let cls = classIDs[type(view)], attributes[view]?["movingWindow"] == nil else { return }
        let window = try windowForView(view)
        guard (attributes[view]?["collectionWindow"] ?? 0) != window else { return }
        attributes[view,default:[:]]["movingWindow"] = 1
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved; attributes[view]?["movingWindow"] = nil }
        func send(_ selector:String,_ arg:Int) throws {
            cpu.x[1] = 0
            guard let imp = try inheritedMethod(cls,selector,isClass:false) else { return }
            let cmd = cpu.x[1] != 0 ? cpu.x[1] : try registerSelector(selector)
            try runBlockHelper(imp,view,cmd,arg)
        }
        try send("willMoveToWindow:",window)
        guard try windowForView(view) == window else { return }
        attributes[view,default:[:]]["collectionWindow"] = window == 0 ? nil : window
        try send("didMoveToWindow",0)
    }

    typealias CollectionCallback = (receiver:Int,selector:Int,entry:Int)

    // Some data sources forward selected messages to an interceptor. Resolve
    // each callback independently and preserve the actual guest receiver.
    func collectionCallback(_ source:Int,_ view:Int,_ name:String) throws -> CollectionCallback? {
        let saved = cpu.x[1]
        defer { cpu.x[1] = saved }
        var receiver = source, visited = Set<Int>(), selector = 0
        for _ in 0..<8 {
            guard receiver != 0, objects[receiver] != nil, let cls = classIDs[type(receiver)] else { return nil }
            guard visited.insert(receiver).inserted else { throw Stop("データソースの転送先が循環しています") }
            cpu.x[1] = 0
            if let entry = try inheritedMethod(cls,name,isClass:false) {
                let cmd = cpu.x[1] == 0 ? try registerSelector(name) : cpu.x[1]
                return (receiver,cmd,entry)
            }
            let forwarding = "forwardingTargetForSelector:"
            guard let entry = try inheritedMethod(cls,forwarding,isClass:false) else { return nil }
            let cmd = cpu.x[1] == 0 ? try registerSelector(forwarding) : cpu.x[1]
            if selector == 0 {
                // Guest proxies may compare SEL by pointer identity. Prefer
                // the method-list selector of the collection's override.
                cpu.x[1] = 0
                if let viewClass = classIDs[type(view)] {
                    _ = try inheritedMethod(viewClass,name,isClass:false)
                }
                selector = cpu.x[1]
                if selector == 0 { selector = selectors.first(where:{ $0.value == name })?.key ?? 0 }
                if selector == 0 { selector = try registerSelector(name) }
            }
            let target = try runBlockHelper(entry,receiver,cmd,selector)
            guard target != receiver else { return nil }
            receiver = target
        }
        throw Stop("データソースの転送上限")
    }

    func supportsCollectionLayout(_ layout:Int) throws -> Bool {
        let direction = attributes[layout]?["scrollDirection"] ?? 0
        if attributes[layout]?["compositionSection"] != nil { return direction == 0 }
        guard direction == 0 || direction == 1 else { return false }
        return try inheritsSuffix(type(layout),"CollectionViewFlowLayout")
    }

    func loadInitialGuestCells(_ view:Int) throws {
        guard let source = attributes[view]?["pendingInitialReload"],
              attributes[view]?["dataSource"] == source, attributes[view]?["reloading"] == nil,
              let frame = viewFrames[view], frame[2] > 0, frame[3] > 0,
              classIDs[type(source)] != nil, let layout = attributes[view]?["collectionViewLayout"],
              try supportsCollectionLayout(layout), try collectionIsOnScreen(view) else { return }
        let cmd = cpu.x[1]
        defer { cpu.x[1] = cmd }
        // Some subclasses initialize an asynchronous backing store before
        // they ask UIKit for cells. Consume only the initial request, leaving
        // any subsequent data-source replacement queued by the override.
        cpu.x[1] = 0
        if let cls = classIDs[type(view)], let entry = try inheritedMethod(cls,"reloadData",isClass:false) {
            let selector = cpu.x[1] != 0 ? cpu.x[1] : try registerSelector("reloadData")
            attributes[view]?["pendingInitialReload"] = nil
            try runBlockHelper(entry,view,selector)
            // An override can call super while its data source is still
            // preparing the first snapshot. A subsequent layout invalidation
            // may be its first opportunity to expose the completed sections.
            if attributes[view]?["sections"] == 0, attributes[view]?["dataSource"] == source,
               attributes[view]?["pendingInitialReload"] == nil {
                attributes[view]?["emptyInitialSource"] = source
            }
            return
        }
        try reloadGuestCells(view,initial:true)
    }

    // Only visible cells are materialized, and all
    // titles, images and subviews must come from the guest's own callbacks.
    func reloadGuestCells(_ view:Int,usingCachedCounts:Bool = false,initial:Bool = false) throws {
        guard attributes[view]?["reloading"] == nil else { throw Stop("セル再読み込みの再入") }
        attributes[view,default:[:]]["emptyInitialSource"] = nil
        attributes[view,default:[:]]["reloading"] = 1
        defer {
            for key in ["reloading","pendingPath","cellWidth","cellHeight"] { attributes[view]?[key] = nil }
        }
        let countSelector = "collectionView:numberOfItemsInSection:"
        let cellSelector = "collectionView:cellForItemAtIndexPath:"
        var countMethod:CollectionCallback?, cellMethod:CollectionCallback?
        if initial {
            guard let source = attributes[view]?["pendingInitialReload"] else { return }
            countMethod = try collectionCallback(source,view,countSelector)
            cellMethod = try collectionCallback(source,view,cellSelector)
            guard countMethod != nil, cellMethod != nil, attributes[view]?["dataSource"] == source else { return }
        }
        attributes[view]?["pendingInitialReload"] = nil
        attributes[view]?["pendingVisibleReload"] = nil
        flowRects[view] = nil
        let oldCells = (children[view] ?? []).filter { attributes[$0]?["cellPath"] != nil }
        for cell in oldCells {
            detachView(cell)
            attributes[cell]?["cellPath"] = nil
        }
        if !usingCachedCounts { attributes[view]?["sections"] = 0 }
        attributes[view]?["contentSize0"] = 0
        attributes[view]?["contentSize1"] = 0
        guard let source = attributes[view]?["dataSource"] else { return }
        guard classIDs[type(source)] != nil else { throw Stop("コレクションのデータソースが未対応です") }
        guard let layout = attributes[view]?["collectionViewLayout"] else { throw Stop("コレクションのレイアウトがありません") }
        guard try supportsCollectionLayout(layout) else {
            throw Stop("未対応のコレクションレイアウト " + String(type(layout).prefix(120)))
        }
        let direction = attributes[layout]?["scrollDirection"] ?? 0
        let horizontal = direction == 1
        func number(_ ref:Int,_ key:String,_ fallback:Double = 0) -> Double {
            guard let bits = attributes[ref]?[key] else { return fallback }
            return Double(bitPattern:UInt64(truncatingIfNeeded:bits))
        }
        let frame = viewFrames[view] ?? [0,0,0,0]
        let compositional = attributes[layout]?["compositionSection"] != nil
        let hasBounds = frame[2] > 0 && frame[3] > 0
        let gap = compositional ? 0 : number(layout,"minimumInteritemSpacing0",10)
        let line = number(layout,"minimumLineSpacing0",compositional ? 0 : 10)
        let insets = (0..<4).map { number(layout,"sectionInset"+String($0)) }
        var defaultWidth = number(layout,"itemSize0",50), defaultHeight = number(layout,"itemSize1",50)
        if compositional && hasBounds {
            guard let size = try compositionalItemSize(layout,width:frame[2]-insets[1]-insets[3],
                                                      height:frame[3]-insets[0]-insets[2]),
                  size.width > 0, size.width < 100000, size.height > 0, size.height < 100000 else {
                throw Stop("構成レイアウトのセル寸法が不正です")
            }
            defaultWidth = size.width
            defaultHeight = size.height
        }
        let offsetX = number(view,"contentOffset0"), offsetY = number(view,"contentOffset1")
        guard defaultWidth > 0, defaultHeight > 0, line >= 0, gap >= 0, abs(offsetX) < 100000, abs(offsetY) < 100000 else {
            throw Stop("セルの寸法またはスクロール位置が不正です")
        }
        let sectionSelector = "numberOfSectionsInCollectionView:"
        var sections = 1
        if usingCachedCounts {
            sections = attributes[view]?["sections"] ?? 0
        } else if let method = try collectionCallback(source,view,sectionSelector) {
            sections = try runBlockHelper(method.entry,method.receiver,method.selector,view)
        }
        guard (0...64).contains(sections) else { throw Stop("セクション数の上限") }
        attributes[view]?["sections"] = sections
        if !usingCachedCounts, sections > 0, countMethod == nil {
            countMethod = try collectionCallback(source,view,countSelector)
        }
        let delegate = attributes[view]?["delegate"]
        let bounds = [0.0,0.0,frame[2],frame[3]]
        // Do not consult a delegate for display while the collection is
        // detached or hidden. A subsequent visible layout uses cached counts.
        let viewport = try delegate == nil ? bounds : collectionVisibleBounds(view)
        let canDisplay = hasBounds && viewport != nil
        var sizeMethod:CollectionCallback?, displayMethod:CollectionCallback?
        var checkedSize = false, checkedDisplay = false
        func checkBindings() throws {
            guard attributes[view]?["dataSource"] == source, attributes[view]?["delegate"] == delegate,
                  attributes[view]?["collectionViewLayout"] == layout,
                  (attributes[layout]?["scrollDirection"] ?? 0) == direction else {
                throw Stop("セル更新中にデータソース、デリゲートまたはレイアウトが変更されました")
            }
        }
        // Fill each row (or column) on the cross axis. Keep the original
        // item dimensions and UIKit offsets in physical x/y coordinates.
        let crossStart = insets[horizontal ? 0 : 1]
        let crossEnd = horizontal ? frame[3] - insets[2] : frame[2] - insets[3]
        var seen = Set<Int>(), remaining = 4096, total = 0, origin = 0.0
        for section in 0..<sections {
            let count:Int
            if usingCachedCounts {
                count = attributes[view]?["items"+String(section)] ?? 0
            } else if let method = countMethod {
                count = try runBlockHelper(method.entry,method.receiver,method.selector,view,section)
            } else {
                throw Stop("データソースに項目数の取得メソッドがありません")
            }
            guard count >= 0, count <= 4096-total else { throw Stop("コレクションの項目数の上限") }
            total += count
            attributes[view]?["items"+String(section)] = count
            // A single-item compositional group has known geometry even
            // before attachment. Flow delegate callbacks still need visibility.
            guard canDisplay || (compositional && hasBounds) else { continue }
            if !compositional, count > 0, let delegate, !checkedSize {
                checkedSize = true
                sizeMethod = try collectionCallback(delegate,view,"collectionView:layout:sizeForItemAtIndexPath:")
                try checkBindings()
            }
            var cross = crossStart, thickness = 0.0
            origin += insets[horizontal ? 1 : 0]
            for item in 0..<count {
                var width = defaultWidth, height = defaultHeight, path = 0
                if let method = sizeMethod {
                    path = try collectionPath(section,item)
                    try runBlockHelper(method.entry,method.receiver,method.selector,view,layout,path,
                                       captureSize:{ width = $0; height = $1 })
                    try checkBindings()
                    guard width > 0, width < 100000, height > 0, height < 100000 else {
                        throw Stop("デリゲートが不正なセル寸法を返しました")
                    }
                }
                // Each group occupies its own row, including narrow groups.
                let extent = horizontal ? height : width
                if item > 0 && (compositional || cross + extent > crossEnd) {
                    cross = crossStart
                    origin += thickness + line
                    thickness = 0
                }
                let x = horizontal ? origin : cross
                let y = horizontal ? cross : origin
                flowRects[view,default:[:]][section*4096+item] = [x,y,width,height]
                let rect = [x-offsetX,y-offsetY,width,height]
                cross += extent + gap
                thickness = max(thickness,horizontal ? width : height)
                guard let viewport else { continue }
                let clip = GuestLabel.intersection(rect,viewport)
                guard clip[2] > 0, clip[3] > 0 else { continue }
                if cellMethod == nil { cellMethod = try collectionCallback(source,view,cellSelector) }
                guard seen.count < 128, let method = cellMethod else {
                    throw Stop("セルの表示上限または生成メソッドがありません")
                }
                if path == 0 { path = try collectionPath(section,item) }
                attributes[view]?["cellWidth"] = Int(truncatingIfNeeded:width.bitPattern)
                attributes[view]?["cellHeight"] = Int(truncatingIfNeeded:height.bitPattern)
                attributes[view]?["pendingPath"] = path
                let cell = try runBlockHelper(method.entry,method.receiver,method.selector,view,path)
                attributes[view]?["pendingPath"] = nil
                try checkBindings()
                guard objects[cell] != nil, try isGuestCell(cell), seen.insert(cell).inserted else {
                    throw Stop("データソースが無効なセルまたは重複したセルを返しました")
                }
                try applyFrame(cell,"UICollectionViewCell",rect,0,&remaining)
                try attachView(cell,to:view)
                attributes[cell,default:[:]]["cellPath"] = path
                if let delegate, !checkedDisplay {
                    checkedDisplay = true
                    displayMethod = try collectionCallback(delegate,view,"collectionView:willDisplayCell:forItemAtIndexPath:")
                    try checkBindings()
                }
                if let method = displayMethod {
                    try runBlockHelper(method.entry,method.receiver,method.selector,view,cell,path)
                    try checkBindings()
                }
            }
            origin += thickness + insets[horizontal ? 3 : 2]
        }
        attributes[view]?["contentSize0"] = Int(truncatingIfNeeded:max(0,horizontal ? origin : frame[2]).bitPattern)
        attributes[view]?["contentSize1"] = Int(truncatingIfNeeded:max(0,horizontal ? frame[3] : origin).bitPattern)
        // A reload before Auto Layout still answers item counts immediately.
        // Materialize those items once the view gets its first usable bounds.
        if total > 0, !canDisplay {
            attributes[view]?["pendingVisibleReload"] = source
        }
    }
}
