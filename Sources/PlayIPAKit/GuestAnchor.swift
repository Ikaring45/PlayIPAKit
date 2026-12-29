import Foundation

extension UIKitGuest {
    static let anchorAttributes = [
        "leftAnchor":1,"rightAnchor":2,"topAnchor":3,"bottomAnchor":4,
        "leadingAnchor":5,"trailingAnchor":6,"widthAnchor":7,"heightAnchor":8,
        "centerXAnchor":9,"centerYAnchor":10
    ]

    func viewAnchor(_ id:Int,_ name:String,_ index:Int) throws {
        if let existing = attributes[id]?[name] { cpu.x[0] = existing; return }
        let kind:String
        switch index {
        case 7,8: kind = "NSLayoutDimension"
        case 3,4,10: kind = "NSLayoutYAxisAnchor"
        default: kind = "NSLayoutXAxisAnchor"
        }
        let anchor = try make(kind)
        attributes[anchor] = ["anchorView":id,"anchorIndex":index]
        attributes[id,default:[:]][name] = anchor
        cpu.x[0] = anchor
    }

    func anchorCall(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        guard let first = attributes[id]?["anchorView"], let index = attributes[id]?["anchorIndex"] else { return false }
        func scalar(_ i:Int) -> Double { Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[i])) }
        var multiplier = 1.0, constant = 0.0
        var second:Int?, other = 0
        switch selector {
        case "constraintEqualToConstant:" where kind == "NSLayoutDimension":
            constant = scalar(0)
        case "constraintEqualToAnchor:", "constraintEqualToAnchor:constant:",
             "constraintEqualToAnchor:multiplier:", "constraintEqualToAnchor:multiplier:constant:":
            guard type(arg) == kind, let view = attributes[arg]?["anchorView"],
                  let attr = attributes[arg]?["anchorIndex"] else { throw Stop("制約の軸が一致しません") }
            second = view
            other = attr
            if selector.contains("multiplier:") {
                guard kind == "NSLayoutDimension" else { throw Stop("サイズ以外の倍率指定") }
                multiplier = scalar(0)
                if selector.hasSuffix("constant:") { constant = scalar(1) }
            } else if selector.hasSuffix("constant:") { constant = scalar(0) }
        default: return false
        }
        guard constraints.rules.count < 4096, abs(constant) < 100000, abs(multiplier) <= 10000 else {
            throw Stop("不正なアンカー制約")
        }
        let ref = try make("NSLayoutConstraint")
        constraints.rules[ref] = .init(first:first,attribute:index,second:second,other:other,
                                        multiplier:multiplier,constant:constant)
        cpu.x[0] = ref
        return true
    }
}
