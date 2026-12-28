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
        let expression = try text(format)
        guard expression.utf8.count <= 1024, let start = expression.firstIndex(where:{ "=<>!".contains($0) }) else {
            throw Stop("未対応の述語の形式")
        }
        let op = String(expression[start...].prefix(while:{ "=<>!".contains($0) }))
        let field = expression[..<start].trimmingCharacters(in:.whitespacesAndNewlines)
        let argument = expression[start...].dropFirst(op.count).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !field.isEmpty, !argument.isEmpty, ["=","==","!=","<>","<","<=",">",">="].contains(op) else {
            throw Stop("未対応の述語の形式")
        }
        var cursor = cpu.x[31]
        func next() throws -> Int {
            let item = try cpu.read(cursor,8)
            cursor &+= 8
            return item
        }
        var key:String?
        if field.uppercased() != "SELF" {
            let value:String
            if field == "%K" { value = try text(next()) }
            else {
                guard field.utf8.allSatisfy({ b in
                    b == 95 || b == 46 || (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b)
                }) else { throw Stop("未対応の述語キー") }
                value = field
            }
            guard (1...255).contains(value.utf8.count) else { throw Stop("未対応の述語キー") }
            let path = value.split(separator:".",omittingEmptySubsequences:false)
            guard path.count <= 8, path.allSatisfy({
                !$0.isEmpty && !$0.hasPrefix("@") && !$0.contains(":") && !$0.contains("\0")
            }) else { throw Stop("未対応の述語キー") }
            key = value
        }
        let ref:Int
        switch argument {
        case "%@": ref = try next()
        case "nil","NIL","NULL": ref = 0
        case "%d","%i","%ld","%lld","%u":
            let raw = try next()
            ref = try make("NSNumber")
            switch argument {
            case "%d","%i": collection.numbers[ref] = Int(Int32(truncatingIfNeeded:raw))
            case "%u": collection.numbers[ref] = raw & 0xffffffff
            default: collection.numbers[ref] = raw
            }
        default:
            let number:Int
            switch argument.uppercased() {
            case "YES","TRUE": number = 1
            case "NO","FALSE": number = 0
            default:
                guard let n = Int(argument) else { throw Stop("未対応の述語引数") }
                number = n
            }
            ref = try make("NSNumber")
            collection.numbers[ref] = number
        }
        return GuestComparison(key:key,operation:op,reference:ref)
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
        // NSNumber stores both a real value and an integer projection. Compare
        // the real first, keeping mixed comparisons exact even beyond 2^53.
        func realOrder(_ real:Double,_ integer:Int) -> Int {
            guard let whole = Int(exactly:real.rounded(.towardZero)) else { return real < 0 ? -1 : 1 }
            if whole != integer { return whole < integer ? -1 : 1 }
            if real.rounded(.towardZero) == real { return 0 }
            return real < 0 ? -1 : 1
        }
        let x = collection.floating[left], y = collection.floating[right]
        guard x?.isFinite != false, y?.isFinite != false else { throw Stop("比較する数値が不正です") }
        if let x, let y { return test(x,y) }
        if let x, let b = try numberValue(right) { return test(realOrder(x,b),0) }
        if let y, let a = try numberValue(left) { return test(0,realOrder(y,a)) }
        if let a = try numberValue(left), let b = try numberValue(right) { return test(a,b) }
        if type(left).hasSuffix("String"), type(right).hasSuffix("String") { return try test(text(left),text(right)) }
        if let a = collection.dates[left], let b = collection.dates[right] { return test(a,b) }
        if left == right { return test(left,right) }
        throw Stop("未対応の述語の比較型")
    }
}
