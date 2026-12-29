import Foundation

extension UIKitGuest {
    // Enumerate removals from high to low and then insertions from low to
    // high so applying the changes never shifts an unprocessed position.
    func arrayDifference(from before:[Int],to after:[Int],options:Int,
                         equal:(Int,Int) throws -> Bool) throws -> Int {
        guard options & ~7 == 0, before.count <= 4096, after.count <= 4096 else {
            throw Stop("配列の差分計算の上限または未対応のオプション")
        }
        typealias Edit = (remove:Bool,index:Int,value:Int)
        var edits = [Edit]()
        if before.isEmpty {
            edits = after.indices.map { (false,$0,after[$0]) }
        } else if after.isEmpty {
            edits = before.indices.reversed().map { (true,$0,before[$0]) }
        } else {
            guard before.count + after.count <= 1024 else { throw Stop("配列の差分計算の上限") }
            var failure:Error?
            let delta = after.difference(from:before) { old,new in
                guard failure == nil else { return false }
                do { return try equal(old,new) }
                catch { failure = error; return false }
            }
            if let failure { throw failure }
            for change in delta {
                switch change {
                case let .remove(i,value,_): edits.append((true,i,value))
                case let .insert(i,value,_): edits.append((false,i,value))
                }
            }
        }
        guard collection.entries + 2*edits.count <= cpu.objectLimit*8,
              objects.count + edits.count + 3 <= cpu.handleLimit else { throw Stop("配列の差分の件数上限") }
        var associations = [Int:Int]()
        if options & 4 != 0, !before.isEmpty, !after.isEmpty {
            // Only unambiguous delete/insert pairs are moves.
            let removed = edits.indices.filter { edits[$0].remove }
            let inserted = edits.indices.filter { !edits[$0].remove }
            var counts = [Int:Int](), matches = [Int:Int]()
            for i in removed {
                for j in inserted where try equal(edits[i].value,edits[j].value) {
                    counts[i,default:0] += 1
                    counts[j,default:0] += 1
                    matches[i] = j
                }
            }
            for (i,j) in matches where counts[i] == 1 && counts[j] == 1 {
                associations[i] = edits[j].index
                associations[j] = edits[i].index
            }
        }
        let delta = try make("NSOrderedCollectionDifference")
        let insertions = try make("NSArray"), removals = try make("NSArray")
        var changes = [Int](), added = [Int](), deleted = [Int]()
        for (i,edit) in edits.enumerated() {
            let ref = try make("NSOrderedCollectionChange")
            let omit = options & (edit.remove ? 2 : 1) != 0
            attributes[ref] = ["object":omit ? 0 : edit.value, "index":edit.index,
                               "changeType":edit.remove ? 1 : 0,"associatedIndex":associations[i] ?? Int.max]
            if edit.remove { deleted.append(ref) } else { added.append(ref) }
            changes.append(ref)
        }
        attributes[delta] = ["hasChanges":changes.isEmpty ? 0 : 1,"insertions":insertions,"removals":removals]
        collection.arrays[insertions] = added
        collection.arrays[removals] = deleted.reversed()
        collection.arrays[delta] = changes
        collection.entries += changes.count*2
        return delta
    }
}
