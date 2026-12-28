import Foundation

// Programmatic constraints use the same bounded equality solver as
// storyboards. Rules are grouped by their owning view, in installation order.
struct GuestConstraints {
    var rules = [Int:ConstraintLayout.Rule]()
    var owner = [Int:Int]()
    var groups = [Int:[Int]]()
    var priorities = [Int:Float]()
}

extension UIKitGuest {
    func constraintMessage(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        func scalar(_ i:Int) -> Double { Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[i])) }
        func result(_ value:Double) {
            cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[0] = 0
        }
        switch selector {
        case "constraintWithItem:attribute:relatedBy:toItem:attribute:multiplier:constant:":
            let attr = cpu.x[3], second = cpu.x[5], other = cpu.x[6]
            guard constraints.rules.count < 4096, objects[arg] != nil,
                  (1...10).contains(attr), cpu.x[4] == 0,
                  second == 0 ? (other == 0 && (attr == 7 || attr == 8)) :
                      (objects[second] != nil && (1...10).contains(other)),
                  scalar(0).isFinite, abs(scalar(0)) <= 10000,
                  scalar(1).isFinite, abs(scalar(1)) < 100000 else { throw Stop("未対応の Auto Layout 制約") }
            let item = try make("NSLayoutConstraint")
            constraints.rules[item] = .init(first:arg,attribute:attr,second:second == 0 ? nil : second,
                                             other:other,multiplier:scalar(0),constant:scalar(1))
            cpu.x[0] = item
        case "activateConstraints:","deactivateConstraints:":
            try installConstraints(arg,owner:nil,array:true,active:selector == "activateConstraints:")
        default:
            guard var rule = constraints.rules[id] else { return false }
            switch selector {
            case "firstItem": cpu.x[0] = rule.first
            case "firstAttribute": cpu.x[0] = rule.attribute
            case "secondItem": cpu.x[0] = rule.second ?? 0
            case "secondAttribute": cpu.x[0] = rule.other
            case "relation": cpu.x[0] = 0
            case "multiplier": result(rule.multiplier)
            case "constant": result(rule.constant)
            case "isActive": cpu.x[0] = constraints.owner[id] == nil ? 0 : 1
            case "setActive:": try installConstraints(id,owner:nil,array:false,active:arg & 1 != 0)
            case "priority":
                cpu.fp[0] = Int((constraints.priorities[id] ?? 1000).bitPattern)
                cpu.fpHigh[0] = 0
            case "setPriority:","setConstant:":
                if selector == "setPriority:" {
                    let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                    guard value > 0 && value <= 1000 else { throw Stop("制約優先度が不正です") }
                    constraints.priorities[id] = value
                } else {
                    guard abs(scalar(0)) < 100000 else { throw Stop("制約の定数が不正です") }
                    rule.constant = scalar(0)
                    constraints.rules[id] = rule
                }
                if let owner = constraints.owner[id] { attributes[owner,default:[:]]["layoutDirty"] = 1 }
            default: return false
            }
        }
        return true
    }

    func installConstraints(_ arg:Int,owner:Int?,array:Bool,active:Bool) throws {
        var items = [arg]
        if array {
            let kind = type(arg)
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(kind) else { throw Stop("制約配列が不正です") }
            if kind == "NSConstantArray" { _ = try foundation("count",arg,kind,0) }
            items = collection.arrays[arg] ?? []
        }
        guard items.count <= 512 else { throw Stop("制約の件数上限") }
        var changes = [(Int,Int)](), seen = Set<Int>()
        var counts = [Int:Int]()
        for item in items where seen.insert(item).inserted {
            guard let rule = constraints.rules[item] else { throw Stop("未登録の制約") }
            if let found = constraints.owner[item] {
                guard owner == nil || owner == found else { throw Stop("制約の所有者が異なります") }
                if !active { changes.append((item,found)) }
            } else if active {
                let parent = attributes[rule.first]?["superview"]
                let root = owner ?? (rule.second.flatMap { attributes[$0]?["superview"] == rule.first ? rule.first : nil } ?? parent)
                guard let root, rule.first == root || parent == root,
                      rule.second == nil || rule.second == root || attributes[rule.second ?? 0]?["superview"] == root,
                      rule.first != root || rule.second != nil else { throw Stop("共通の親を持つ直下のビューにだけ制約を追加できます") }
                counts[root,default:constraints.groups[root]?.count ?? 0] += 1
                guard counts[root,default:0] <= 512 else { throw Stop("制約の件数上限") }
                changes.append((item,root))
            }
        }
        for (item,root) in changes {
            constraints.owner[item] = active ? root : nil
            if active { constraints.groups[root,default:[]].append(item) }
            else { constraints.groups[root]?.removeAll { $0 == item } }
            attributes[root,default:[:]]["layoutDirty"] = 1
        }
    }

    func solveGuestConstraints(_ root:Int) throws {
        guard let group = constraints.groups[root], !group.isEmpty else { return }
        let bounds = viewFrames[root] ?? labels[root]?.rect ?? [0,0,390,844]
        let rules = group.compactMap { id in
            (constraints.priorities[id] ?? 1000) == 1000 ? constraints.rules[id] : nil
        }
        guard !rules.isEmpty else { return }
        var members = Set<Int>()
        for rule in rules {
            members.insert(rule.first)
            if let second = rule.second { members.insert(second) }
        }
        let views = (children[root] ?? []).filter { members.contains($0) }
        let frames = views.map { viewFrames[$0] ?? [0.0,0,0,0] }
        let solver = ConstraintLayout(root:root,children:views,rules:rules)
        let result = try solver.solve(width:bounds[2],height:bounds[3],frames:frames)
        var remaining = 4096
        for (id,rect) in zip(views,result) where viewFrames[id] != rect {
            try applyFrame(id,type(id),rect,0,&remaining)
        }
    }
}
