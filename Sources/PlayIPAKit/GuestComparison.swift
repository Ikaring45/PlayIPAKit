import Foundation

// Only a single comparison is parsed. Never evaluate guest expressions
// with a host NSPredicate or resolve a key against a host object.
struct GuestComparison {
    let key:String?
    let operation:String
    let reference:Int
}

extension UIKitGuest {
    func parseGuestPredicate(_ format:Int) throws -> GuestComparison {
        let words = try text(format).split(whereSeparator:{ $0.isWhitespace }).map(String.init)
        guard words.count == 3, ["%K","SELF"].contains(words[0]),
              ["=","==","!=","<>","<","<=",">",">="].contains(words[1]) else {
            throw Stop("未対応の述語の形式")
        }
        var cursor = cpu.x[31]
        func next() throws -> Int {
            let item = try cpu.read(cursor,8)
            cursor &+= 8
            return item
        }
        var key:String?
        if words[0] == "%K" {
            let value = try text(next())
            guard (1...255).contains(value.utf8.count) else { throw Stop("未対応の述語キー") }
            let path = value.split(separator:".",omittingEmptySubsequences:false)
            guard path.count <= 8, path.allSatisfy({
                !$0.isEmpty && !$0.hasPrefix("@") && !$0.contains(":") && !$0.contains("\0")
            }) else { throw Stop("未対応の述語キー") }
            key = value
        }
        let ref:Int
        switch words[2] {
        case "%@": ref = try next()
        case "nil","NIL","NULL": ref = 0
        case "%d","%i","%ld","%lld","%u":
            let raw = try next()
            ref = try make("NSNumber")
            switch words[2] {
            case "%d","%i": collection.numbers[ref] = Int(Int32(truncatingIfNeeded:raw))
            case "%u": collection.numbers[ref] = raw & 0xffffffff
            default: collection.numbers[ref] = raw
            }
        default: throw Stop("未対応の述語引数")
        }
        return GuestComparison(key:key,operation:words[1],reference:ref)
    }

    func compareGuest(_ item:Int,_ comparison:GuestComparison) throws -> Bool {
        let left:Int, right = comparison.reference
        if let key = comparison.key {
            var current = item
            for component in key.split(separator:".") {
                if current == 0 { break }
                if type(current).hasSuffix("Dictionary") {
                    current = collection.dictionaries[current]?["s"+component] ?? 0
                } else {
                    guard component.utf8.allSatisfy({
                        $0 == 95 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    }) else { throw Stop("未対応の述語プロパティ") }
                    current = try objectProperty(current,key:String(component))
                }
            }
            left = current
        } else { left = item }
        func test<T:Comparable>(_ a:T,_ b:T) -> Bool {
            switch comparison.operation {
            case "=","==": return a == b
            case "!=","<>": return a != b
            case "<": return a < b
            case ">": return a > b
            case "<=": return a <= b
            default: return a >= b
            }
        }
        if left == 0 || right == 0 {
            return ["=","==","!=","<>"].contains(comparison.operation) && test(left,right)
        }
        if let a = try numberValue(left), let b = try numberValue(right) { return test(a,b) }
        if type(left).hasSuffix("String"), type(right).hasSuffix("String") { return try test(text(left),text(right)) }
        if let a = collection.dates[left], let b = collection.dates[right] { return test(a,b) }
        if left == right { return test(left,right) }
        throw Stop("未対応の述語の比較型")
    }
}
