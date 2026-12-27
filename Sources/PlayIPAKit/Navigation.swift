import Foundation

struct GuestNavigation {
    var stacks = [Int:[Int]]()
    var parents = [Int:Int]()
    var modals = [Int:Int]()
    var presenters = [Int:Int]()
    var loaded = Set<Int>()
    var current = 0
    var depth = 0

    mutating func route(_ receiver:Int, _ selector:String, _ target:Int) throws -> Int? {
        switch selector {
        case "initWithRootViewController:":
            stacks[receiver] = [target]
            parents[target] = receiver
            return receiver
        case "navigationController": return parents[receiver] ?? 0
        case "topViewController", "visibleViewController": return stacks[receiver]?.last ?? 0
        case "pushViewController:animated:":
            guard let stack = stacks[receiver], !stack.contains(target), stack.count < 64 else {
                throw Stop("ナビゲーションの階層が不正です")
            }
            stacks[receiver]?.append(target)
            parents[target] = receiver
            return 0
        case "popViewControllerAnimated:":
            guard (stacks[receiver]?.count ?? 0) > 1, let popped = stacks[receiver]?.popLast() else { return 0 }
            parents.removeValue(forKey:popped)
            return popped
        case "presentViewController:animated:completion:":
            guard receiver != target, modals[receiver] == nil else { throw Stop("画面を重複して表示できません") }
            modals[receiver] = target
            presenters[target] = receiver
            return 0
        case "dismissViewControllerAnimated:completion:":
            let presenter = modals[receiver] == nil ? presenters[receiver] : receiver
            if let presenter, let old = modals.removeValue(forKey:presenter) { presenters.removeValue(forKey:old) }
            return 0
        case "presentedViewController": return modals[receiver] ?? 0
        case "presentingViewController": return presenters[receiver] ?? 0
        default: return nil
        }
    }

    mutating func front(_ root:Int) throws -> Int {
        var controller = root
        var visited = Set<Int>()
        depth = 0
        while let next = modals[controller] ?? stacks[controller]?.last {
            guard visited.insert(controller).inserted, visited.count < 64 else { throw Stop("画面の循環参照") }
            depth += modals[controller] != nil ? 1 : max(0,(stacks[controller]?.count ?? 1)-1)
            controller = next
        }
        return controller
    }
}

extension UIKitGuest {
    func updateController() throws {
        guard let root = attributes[visible]?["setRootViewController:"] else { throw Stop("ルートビューがありません（\(cpu.steps) ステップ、ウィンドウ \(objects.values.filter { $0.hasSuffix("Window") }.count)、ルート設定 \(attributes.values.filter { $0["setRootViewController:"] != nil }.count)）") }
        for _ in 0..<16 {
            let next = try navigation.front(root)
            let previous = navigation.current
            if previous == next { return }
            if previous != 0 { try invoke(previous,"viewWillDisappear:",1,optional:true) }
            if navigation.loaded.insert(next).inserted {
                if attributes[next]?["view"] == nil { attributes[next,default:[:]]["view"] = try make("UIView") }
                try invoke(next,"viewDidLoad",0,optional:true)
            }
            navigation.current = next
            try invoke(next,"viewWillAppear:",1,optional:true)
            if previous != 0 { try invoke(previous,"viewDidDisappear:",1,optional:true) }
            try invoke(next,"viewDidAppear:",1,optional:true)
        }
        throw Stop("画面遷移が連続しています")
    }
}
