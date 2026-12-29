import Foundation

extension UIKitGuest {
    // One bounded horizontal or vertical chain. Parse and validate the entire
    // format before publishing any constraints to the guest.
    func visualConstraints(_ format:String,options:Int,metrics:Int,views:Int) throws -> Int {
        let invalid = Stop("未対応または不正な Visual Format")
        guard format.utf8.count <= 4096, options & ~0x7fe == 0,
              let items = collection.dictionaries[views] else { throw invalid }
        let values = collection.dictionaries[metrics] ?? [:]
        var rest = format.filter { !$0.isWhitespace }[...]
        func take(_ text:String) -> Bool {
            guard rest.hasPrefix(text) else { return false }
            rest.removeFirst(text.count)
            return true
        }
        func until(_ separator:Character) throws -> Substring {
            guard let end = rest.firstIndex(of:separator), end != rest.startIndex else { throw invalid }
            let value = rest[..<end]
            rest = rest[rest.index(after:end)...]
            return value
        }
        let vertical = take("V:")
        if !vertical { _ = take("H:") }
        let leading = vertical ? 3 : 5, trailing = vertical ? 4 : 6, size = vertical ? 8 : 7
        typealias Predicate = (value:Double,relation:Int,priority:Float)
        func predicate(_ input:Substring) throws -> Predicate {
            var token = input
            var relation = 0
            if token.hasPrefix("<=") { relation = -1; token.removeFirst(2) }
            else if token.hasPrefix(">=") { relation = 1; token.removeFirst(2) }
            else if token.hasPrefix("==") { token.removeFirst(2) }
            var priority:Float = 1000
            if let at = token.firstIndex(of:"@") {
                guard let n = Float(token[token.index(after:at)...]), n > 0, n <= 1000 else { throw invalid }
                priority = n
                token = token[..<at]
            }
            let value:Double
            if let literal = Double(token) { value = literal }
            else if let ref = values["s"+token] {
                if let scalar = collection.floating[ref] { value = scalar }
                else if let integer = try numberValue(ref) { value = Double(integer) }
                else { throw invalid }
            } else { throw invalid }
            guard abs(value) < 100000 else { throw invalid }
            return (value,relation,priority)
        }
        var rules = [(ConstraintLayout.Rule,Float)]()
        func append(_ id:Int,_ attribute:Int,_ other:Int?,_ edge:Int,_ condition:Predicate) {
            rules.append((.init(first:id,attribute:attribute,second:other,other:edge,
                                constant:condition.value,relation:condition.relation),condition.priority))
        }
        let anchored = take("|")
        var first:Int?, previous:Int?, parent:Int?
        while !rest.isEmpty {
            var gap:Predicate = (0,0,1000)
            if take("-") {
                guard previous != nil || anchored else { throw invalid }
                if take("(") {
                    gap = try predicate(until(")"))
                    guard take("-") else { throw invalid }
                } else if rest.first == "[" || rest.first == "|" { gap.value = 8 }
                else { gap = try predicate(until("-")) }
            }
            if take("|") {
                guard let previous, let parent, rest.isEmpty else { throw invalid }
                append(previous,trailing,parent,trailing,(-gap.value,-gap.relation,gap.priority))
                break
            }
            guard take("[") else { throw invalid }
            let spec = try until("]")
            let name = spec.prefix(while:{ $0 != "(" })
            guard !name.isEmpty, let view = items["s"+name], objects[view] != nil,
                  let owner = attributes[view]?["superview"], owner != 0,
                  parent == nil || parent == owner else { throw invalid }
            parent = owner
            if let previous { append(view,leading,previous,trailing,gap) }
            else if anchored { append(view,leading,owner,leading,gap) }
            if let first {
                for edge in 1...10 where options & (1 << edge) != 0 {
                    append(view,edge,first,edge,(0,0,1000))
                }
            } else { first = view }
            if name.count < spec.count {
                guard spec.last == ")" else { throw invalid }
                let conditions = spec.dropFirst(name.count+1).dropLast().split(separator:",",omittingEmptySubsequences:false)
                for condition in conditions { append(view,size,nil,0,try predicate(condition)) }
            }
            previous = view
            guard rules.count <= 512 else { throw invalid }
        }
        guard first != nil, rules.count <= 512, constraints.rules.count + rules.count <= 4096 else { throw invalid }
        let list = try make("NSArray")
        var refs = [Int]()
        for (rule,priority) in rules {
            let item = try make("NSLayoutConstraint")
            constraints.rules[item] = rule
            if priority != 1000 { constraints.priorities[item] = priority }
            refs.append(item)
        }
        collection.arrays[list] = refs
        return list
    }
}
