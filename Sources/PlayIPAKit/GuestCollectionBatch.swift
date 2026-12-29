import Foundation

extension UIKitGuest {
    // The updates block can send multiple insert messages. Record their
    // coordinates, never the guest's mutable array or index set itself.
    private func recordCollectionInsert(_ selector:String,_ view:Int,_ arg:Int) throws {
        if selector == "insertSections:" {
            guard ["NSIndexSet","NSMutableIndexSet"].contains(type(arg)) else {
                throw Stop("挿入するセクションには NSIndexSet が必要です")
            }
            let indexes = collection.indexSets[arg] ?? IndexSet()
            guard indexes.count <= 64 else { throw Stop("セクション数の上限") }
            for section in indexes {
                let key = "batch:section:\(section)"
                guard (0..<64).contains(section), attributes[view]?[key] == nil else {
                    throw Stop("挿入セクションの重複または範囲外")
                }
                attributes[view]?[key] = 1
                attributes[view]?["batch:sections",default:0] += 1
            }
            return
        }
        let kind = type(arg)
        guard selector == "insertItemsAtIndexPaths:", ["NSArray","NSMutableArray","NSConstantArray"].contains(kind) else {
            throw Stop("挿入する項目にはインデックスパスの配列が必要です")
        }
        if kind == "NSConstantArray" { _ = try foundation("count",arg,kind,0) }
        let paths = collection.arrays[arg] ?? []
        guard paths.count <= 4096-(attributes[view]?["batch:items"] ?? 0) else {
            throw Stop("コレクションの項目数の上限")
        }
        for path in paths {
            guard type(path) == "NSIndexPath", let s = attributes[path]?["section"], (0..<64).contains(s),
                  let i = attributes[path]?["item"], (0..<4096).contains(i),
                  attributes[view]?["batch:path:\(s):\(i)"] == nil else {
                throw Stop("挿入項目の重複または範囲外")
            }
            attributes[view]?["batch:path:\(s):\(i)"] = 1
            attributes[view]?["batch:items",default:0] += 1
            attributes[view]?["batch:count:\(s)",default:0] += 1
            let high = max(i,attributes[view]?["batch:last:\(s)"] ?? 0)
            attributes[view]?["batch:last:\(s)"] = high
        }
    }

    // Validate all final counts before creating even the first cell. A newly
    // inserted section includes its contents. Previously empty sections must
    // account for every item with a distinct insert in the final coordinate space.
    private func committedCollectionCounts(_ view:Int,_ source:Int) throws -> [Int] {
        let added = attributes[view]?["batch:sections"] ?? 0
        let previous = attributes[view]?["sections"] ?? (added == 0 ? 1 : 0)
        var sections = 1
        if let method = try collectionCallback(source,view,"numberOfSectionsInCollectionView:") {
            sections = try runBlockHelper(method.entry,method.receiver,method.selector,view)
        }
        guard (0...64).contains(sections), previous+added == sections else {
            throw Stop("挿入後のセクション数が一致しません")
        }
        for s in sections..<64 {
            guard attributes[view]?["batch:section:\(s)"] == nil, attributes[view]?["batch:count:\(s)"] == nil else {
                throw Stop("挿入先のセクションが存在しません")
            }
        }
        guard let count = try collectionCallback(source,view,"collectionView:numberOfItemsInSection:") else {
            throw Stop("データソースに項目数の取得メソッドがありません")
        }
        var result = [Int](), remaining = 4096
        for s in 0..<sections {
            let n = try runBlockHelper(count.entry,count.receiver,count.selector,view,s)
            guard (0...remaining).contains(n), (attributes[view]?["batch:last:\(s)"] ?? -1) < n,
                  attributes[view]?["batch:section:\(s)"] != nil || (attributes[view]?["batch:count:\(s)"] ?? 0) == n else {
                throw Stop("挿入後の項目数またはインデックスパスが一致しません")
            }
            result.append(n)
            remaining -= n
        }
        return result
    }

    func collectionBatchMessage(_ selector:String,_ view:Int,_ arg:Int) throws {
        let batch = selector == "performBatchUpdates:completion:"
        if let phase = attributes[view]?["batch:phase"] {
            guard phase == 1, !batch else { throw Stop("コレクション一括更新の再入") }
            try recordCollectionInsert(selector,view,arg)
            cpu.x[0] = 0
            return
        }
        let before = attributes[view] ?? [:], sections = before["sections"] ?? 0
        let layoutOnly = batch && arg == 0
        guard before["reloading"] == nil, (0...64).contains(sections),
              layoutOnly || ((0..<sections).allSatisfy({ (before["items\($0)"] ?? 0) == 0 }) &&
                  !(children[view] ?? []).contains(where:{ attributes[$0]?["cellPath"] != nil })) else {
            throw Stop("空のコレクションへの初回挿入のみ対応しています")
        }
        guard let source = before["dataSource"], classIDs[type(source)] != nil,
              let layout = before["collectionViewLayout"], try inheritsSuffix(type(layout),"CollectionViewFlowLayout"),
              (attributes[layout]?["scrollDirection"] ?? 0) == 0 else {
            throw Stop("ゲストのデータソースと縦方向の Flow Layout が必要です")
        }
        func checkBindings() throws {
            guard attributes[view]?["dataSource"] == source, attributes[view]?["collectionViewLayout"] == layout,
                  attributes[view]?["delegate"] == before["delegate"], (attributes[layout]?["scrollDirection"] ?? 0) == 0 else {
                throw Stop("一括更新中にデータソース、デリゲートまたはレイアウトが変更されました")
            }
        }
        let completion = batch ? cpu.x[3] : 0
        attributes[view]?["batch:phase"] = 1
        attributes[view]?["reloading"] = 1
        defer {
            attributes[view]?["reloading"] = nil
            for key in attributes[view]?.keys.filter({ $0.hasPrefix("batch:") }) ?? [] { attributes[view]?[key] = nil }
        }
        if layoutOnly {
            // A nil updates block can request layout after a cell changes size.
            // Keep the live cells and their committed counts for the next pass.
            requestViewLayout(view)
        } else if batch {
            try runBlockHelper(cpu.read(arg &+ 16,8),arg,0)
        } else {
            try recordCollectionInsert(selector,view,arg)
        }
        attributes[view]?["batch:phase"] = 2
        try checkBindings()
        if attributes[view]?["batch:sections"] != nil || attributes[view]?["batch:items"] != nil {
            let counts = try committedCollectionCounts(view,source)
            try checkBindings()
            attributes[view]?["sections"] = counts.count
            for (s,n) in counts.enumerated() { attributes[view]?["items\(s)"] = n }
            attributes[view]?["pendingInitialReload"] = nil
            attributes[view]?["reloading"] = nil
            do {
                if let frame = viewFrames[view], frame[2] > 0, frame[3] > 0, try collectionVisibleBounds(view) != nil {
                    attributes[view]?["batchAwaitingDisplay"] = nil
                    try reloadGuestCells(view,usingCachedCounts:true)
                    try checkBindings()
                } else {
                    attributes[view]?["batchAwaitingDisplay"] = 1
                    attributes[view]?["pendingVisibleReload"] = source
                    attributes[view]?["layoutDirty"] = 1
                }
            } catch {
                for cell in children[view] ?? [] where attributes[cell]?["cellPath"] != nil {
                    detachView(cell)
                    attributes[cell]?["cellPath"] = nil
                }
                for key in ["sections","contentSize0","contentSize1","batchAwaitingDisplay","pendingInitialReload","pendingVisibleReload"] {
                    attributes[view]?[key] = before[key]
                }
                for s in counts.indices { attributes[view]?["items\(s)"] = before["items\(s)"] }
                throw error
            }
        }
        if completion != 0 { try runBlockHelper(cpu.read(completion &+ 16,8),completion,1) }
        cpu.x[0] = 0
    }
}
