import Foundation

struct GuestNavigation {
    static let routedSelectors:Set<String> = [
        "initWithRootViewController:", "navigationController", "topViewController", "visibleViewController",
        "pushViewController:animated:", "popViewControllerAnimated:",
        "presentViewController:animated:completion:", "dismissViewControllerAnimated:completion:",
        "isBeingPresented", "isBeingDismissed", "presentedViewController", "presentingViewController"
    ]
    var completions = [(controller:Int,appearing:Bool,block:Int)]()
    var barProxies = [String:Int]()
    var stacks = [Int:[Int]]()
    var parents = [Int:Int]()
    var containers = [Int:Int]()
    var contained = [Int:[Int]]()
    var moving = Set<Int>()
    var modals = [Int:Int]()
    var presenters = [Int:Int]()
    var presenting = Set<Int>(), dismissing = Set<Int>()
    var loaded = Set<Int>()
    var loading = Set<Int>()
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
            guard receiver != target, target != 0, presenters[target] == nil, modals[receiver] == nil else { throw Stop("画面を重複して表示できません") }
            modals[receiver] = target
            presenters[target] = receiver
            dismissing.remove(target)
            presenting.insert(target)
            return 0
        case "dismissViewControllerAnimated:completion:":
            let presenter = modals[receiver] == nil ? presenters[receiver] : receiver
            var currentPresenter = presenter
            while let id = currentPresenter, let old = modals.removeValue(forKey:id) {
                currentPresenter = old
                presenters.removeValue(forKey:old)
                if presenting.remove(old) == nil { dismissing.insert(old) }
            }
            return 0
        case "isBeingPresented": return presenting.contains(receiver) ? 1 : 0
        case "isBeingDismissed": return dismissing.contains(receiver) ? 1 : 0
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
    func routeNavigation(_ id:Int,_ selector:String,_ arg:Int) throws -> Bool {
        let present = selector == "presentViewController:animated:completion:"
        let dismiss = selector == "dismissViewControllerAnimated:completion:"
        let affected = present ? arg : (dismiss ? (navigation.modals[id] ?? (navigation.presenters[id] != nil ? id : 0)) : 0)
        guard let value = try navigation.route(id,selector,arg) else { return false }
        if affected != 0 {
            let handler = cpu.x[present ? 4 : 3]
            if handler != 0 {
                guard navigation.completions.count < 64 else { throw Stop("画面遷移の完了処理上限") }
                let (_,copy) = try copyGuestBlock(handler)
                navigation.completions.append((affected,present,copy))
            }
        }
        switch selector {
        case "initWithRootViewController:", "pushViewController:animated:", "popViewControllerAnimated:":
            invalidateEmbeddedNavigation(id)
        default: break
        }
        cpu.x[0] = value
        return true
    }

    // A controller's first view access may occur before it is in a window.
    // Preserve the active guest stack while running the overridden methods.
    func inheritsSuffix(_ kind:String,_ suffix:String) throws -> Bool {
        var name = kind
        for _ in 0..<64 {
            if name.hasSuffix(suffix) { return true }
            guard let cls = classIDs[name], classes[cls] != nil else { return false }
            name = type(try image.load(cls &+ 8))
        }
        throw Stop("クラス継承の上限")
    }

    // Installing a root controller need not force its view to load. Size
    // the view in window-local coordinates once both ends are available.
    func fitRootView(_ controller:Int) throws {
        guard let window = attributes[controller]?["rootWindow"],
              attributes[window]?["setRootViewController:"] == controller,
              let view = attributes[controller]?["view"], view != 0, view != window else { return }
        let bounds = viewFrames[window] ?? [0,0,390,844]
        let rect = [0.0,0.0,bounds[2],bounds[3]]
        guard viewFrames[view] != rect else { return }
        var remaining = 4096
        try applyFrame(view,type(view),rect,0,&remaining)
    }

    func loadControllerView(_ id:Int) throws -> Int {
        if navigation.loaded.contains(id), let view = attributes[id]?["view"] { return view }
        if navigation.loading.contains(id) {
            guard let view = attributes[id]?["view"] else { throw Stop("loadView がビュー設定前に再入しました") }
            return view
        }
        navigation.loading.insert(id)
        defer { navigation.loading.remove(id) }
        let cls = classIDs[type(id)]
        if attributes[id]?["view"] == nil {
            if let cls, let entry = try inheritedMethod(cls,"loadView",isClass:false) {
                _ = try runBlockHelper(entry,id,registerSelector("loadView"))
            } else {
                attributes[id,default:[:]]["view"] = try make("UIView")
            }
        }
        guard attributes[id]?["view"] != nil else { throw Stop("loadView がビューを設定しませんでした") }
        try fitRootView(id)
        if let cls, let entry = try inheritedMethod(cls,"viewDidLoad",isClass:false) {
            _ = try runBlockHelper(entry,id,registerSelector("viewDidLoad"))
        }
        guard let view = attributes[id]?["view"] else { throw Stop("viewDidLoad の後にビューがありません") }
        attributes[view,default:[:]]["controllerResponder"] = id
        navigation.loaded.insert(id)
        invalidateEmbeddedNavigation(id)
        return view
    }

    // A controller in a visible embedded stack can present over the window.
    // A detached or hidden containment tree must never cover the actual root.
    func presentationFront(_ root:Int) throws -> (controller:Int,depth:Int) {
        var state = navigation
        var front = try state.front(root), depth = state.depth
        var visited = Set<Int>()
        while !state.modals.isEmpty, let base = attributes[front]?["view"] {
            guard visited.insert(front).inserted, visited.count <= 64 else { throw Stop("画面の循環参照") }
            var candidate:Int?
            for owner in state.modals.keys.sorted() {
                guard var view = attributes[owner]?["view"] else { continue }
                for _ in 0..<128 {
                    if attributes[view]?["setHidden:"] == 1 { break }
                    if view == base { candidate = state.modals[owner]; break }
                    guard let parent = attributes[view]?["superview"], parent != 0 else { break }
                    view = parent
                }
                if candidate != nil { break }
            }
            guard let modal = candidate else { break }
            front = try state.front(modal)
            depth += 1 + state.depth
        }
        return (front,depth)
    }

    private func finishPresentation(_ next:Int) throws {
        var index = 0
        while index < navigation.completions.count {
            let item = navigation.completions[index]
            var current = next
            for _ in 0..<64 {
                if current == item.controller { break }
                guard let parent = navigation.parents[current] else { break }
                current = parent
            }
            let cancelled = item.appearing && navigation.presenters[item.controller] == nil
            let ready = item.appearing ? current == item.controller : navigation.presenters[item.controller] == nil
            if !ready && !cancelled { index += 1; continue }
            if ready { try enqueueAnimationCompletion(item.block) }
            navigation.completions.remove(at:index)
            try releaseCopiedBlock(item.block)
        }
    }

    func updateController() throws {
        guard let root = attributes[visible]?["setRootViewController:"] else { throw Stop("ルートビューがありません（\(cpu.steps) ステップ、ウィンドウ \(objects.values.filter { $0.hasSuffix("Window") }.count)、ルート設定 \(attributes.values.filter { $0["setRootViewController:"] != nil }.count)）") }
        for _ in 0..<16 {
            let (next,depth) = try presentationFront(root)
            navigation.depth = depth
            let previous = navigation.current
            let arriving = navigation.presenting, leaving = navigation.dismissing
            // Retire only transitions that were pending before this pass.
            // A lifecycle callback can start another presentation.
            defer {
                navigation.presenting.subtract(arriving)
                navigation.dismissing.subtract(leaving)
            }
            if previous == next {
                try loadEmbeddedTops(in:next)
                if try presentationFront(root).controller == next { try finishPresentation(next); return }
                continue
            }
            if previous != 0 { try invoke(previous,"viewWillDisappear:",1,optional:true) }
            let shown = try loadControllerView(next)
            if next != root, attributes[shown]?["superview"] == nil {
                let bounds = viewFrames[visible] ?? [0,0,390,844]
                var remaining = 4096
                try applyFrame(shown,type(shown),[0,0,bounds[2],bounds[3]],0,&remaining)
            }
            navigation.current = next
            try invoke(next,"viewWillAppear:",1,optional:true)
            try loadEmbeddedTops(in:next)
            if previous != 0 { try invoke(previous,"viewDidDisappear:",1,optional:true) }
            try invoke(next,"viewDidAppear:",1,optional:true)
        }
        throw Stop("画面遷移が連続しています")
    }
}

extension UIKitGuest {
    // Bar items are session objects. Storing a title view does not attach it
    // to the controller content, which has a separate view hierarchy.
    func navigationMessage(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UINavigationController" {
            switch selector {
            case "initWithNavigationBarClass:toolbarClass:":
                navigation.stacks[id] = []
                invalidateEmbeddedNavigation(id)
                attributes[id,default:[:]]["navigationBarClass"] = arg
                attributes[id,default:[:]]["toolbarClass"] = cpu.x[3]
                cpu.x[0] = id
            case "navigationBar", "toolbar", "interactivePopGestureRecognizer":
                if let current = attributes[id]?[selector] { cpu.x[0] = current; return true }
                let cls = attributes[id]?[selector+"Class"] ?? 0
                let base = selector == "navigationBar" ? "UINavigationBar" :
                    selector == "toolbar" ? "UIToolbar" : "UIScreenEdgePanGestureRecognizer"
                let ref = try navigationComponent(cls,base:base)
                attributes[id,default:[:]][selector] = ref
                if base == "UINavigationBar" { attributes[ref,default:[:]]["delegate"] = id }
                cpu.x[0] = ref
            case "setNavigationBarHidden:", "setNavigationBarHidden:animated:",
                 "setToolbarHidden:", "setToolbarHidden:animated:":
                let key = selector.hasPrefix("setNavigation") ? "isNavigationBarHidden" : "isToolbarHidden"
                attributes[id,default:[:]][key] = arg & 1
            case "isNavigationBarHidden", "isToolbarHidden":
                cpu.x[0] = attributes[id]?[selector] ?? (selector == "isToolbarHidden" ? 1 : 0)
            case "setDelegate:": attributes[id,default:[:]]["delegate"] = arg
            case "delegate": cpu.x[0] = attributes[id]?["delegate"] ?? 0
            case "viewControllers":
                let list = try make("NSArray")
                collection.arrays[list] = navigation.stacks[id] ?? []
                cpu.x[0] = list
            case "setViewControllers:", "setViewControllers:animated:":
                guard let items = collection.arrays[arg], items.count <= 64, Set(items).count == items.count,
                      items.allSatisfy({ $0 != id && $0 != 0 && navigation.containers[$0] == nil &&
                          (navigation.parents[$0] == nil || navigation.parents[$0] == id) }) else {
                    throw Stop("ナビゲーションの画面構成が不正です")
                }
                for previous in navigation.stacks[id] ?? [] { navigation.parents[previous] = nil }
                for ref in items { navigation.parents[ref] = id }
                navigation.stacks[id] = items
                invalidateEmbeddedNavigation(id)
            default: return try controllerMessage(selector,id,kind,arg)
            }
            return true
        }
        if kind == "UINavigationBar" || kind == "UIToolbar" || kind == "UIScreenEdgePanGestureRecognizer" {
            // Resolve bar defaults in the current guest. Per-instance values
            // (including explicit nil) take precedence over the class proxy.
            if selector == "appearance", kind != "UIScreenEdgePanGestureRecognizer" {
                if let proxy = navigation.barProxies[kind] { cpu.x[0] = proxy }
                else {
                    let proxy = try make(kind)
                    navigation.barProxies[kind] = proxy
                    cpu.x[0] = proxy
                }
                return true
            }
            func barValue(_ key:String) -> Int? {
                if let own = attributes[id]?[key] { return own }
                guard key != "delegate", key != "setItems:", let proxy = navigation.barProxies[kind],
                      proxy != id else { return nil }
                return attributes[proxy]?[key]
            }
            switch selector {
            case "delegate", "isEnabled", "isTranslucent", "barStyle", "prefersLargeTitles":
                cpu.x[0] = barValue(selector) ?? (["isEnabled","isTranslucent"].contains(selector) ? 1 : 0)
            case "setDelegate:","setEnabled:","setTranslucent:","setBarStyle:","setPrefersLargeTitles:":
                let key = ["setDelegate:":"delegate","setEnabled:":"isEnabled","setTranslucent:":"isTranslucent",
                           "setBarStyle:":"barStyle","setPrefersLargeTitles:":"prefersLargeTitles"]
                attributes[id,default:[:]][key[selector]!] = arg
            case "initWithFrame:":
                try storeViewFrame(id,kind:kind)
                cpu.x[0] = id
            case "setBarTintColor:", "setTintColor:", "setShadowImage:", "setTitleTextAttributes:",
                 "setStandardAppearance:", "setScrollEdgeAppearance:", "setCompactAppearance:":
                attributes[id,default:[:]][selector] = arg
            case "barTintColor", "tintColor", "shadowImage", "titleTextAttributes",
                 "standardAppearance", "scrollEdgeAppearance", "compactAppearance":
                let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
                cpu.x[0] = barValue(key) ?? 0
            case "setBackgroundImage:forBarPosition:barMetrics:", "setBackgroundImage:forToolbarPosition:barMetrics:":
                let key = "barImage"+String(cpu.x[4])+(cpu.x[3] == 0 ? "" : "/"+String(cpu.x[3]))
                attributes[id,default:[:]][key] = arg == 0 ? nil : arg
            case "backgroundImageForBarPosition:barMetrics:", "backgroundImageForToolbarPosition:barMetrics:":
                let base = "barImage"+String(cpu.x[3])
                cpu.x[0] = barValue(base+"/"+String(arg)) ?? barValue(base) ?? 0
            case "setBackIndicatorImage:", "setBackIndicatorTransitionMaskImage:", "setLargeTitleTextAttributes:",
                 "setCompactScrollEdgeAppearance:", "setItems:", "setItems:animated:":
                let key = selector == "setItems:animated:" ? "setItems:" : selector
                attributes[id,default:[:]][key] = arg
            case "backIndicatorImage","backIndicatorTransitionMaskImage","largeTitleTextAttributes",
                 "compactScrollEdgeAppearance","items":
                let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
                cpu.x[0] = barValue(key) ?? 0
            case "setBackgroundImage:forBarMetrics:":
                attributes[id,default:[:]]["barImage"+String(cpu.x[3])] = arg
            case "backgroundImageForBarMetrics:":
                cpu.x[0] = barValue("barImage"+String(arg)) ?? 0
            default:
                return kind == "UIScreenEdgePanGestureRecognizer" ? false : try foundation(selector,id,"UIView",arg)
            }
            return true
        }
        return try controllerMessage(selector,id,kind,arg)
    }

    // Container ownership and view attachment are distinct. Adding a child
    // alone does not make its view visible or push it onto a navigation stack.
    private func notifyParentMove(_ child:Int,_ selector:String,_ newParent:Int) throws {
        guard let cls = classIDs[type(child)],
              let imp = try inheritedMethod(cls,selector,isClass:false) else { return }
        try runBlockHelper(imp,child,registerSelector(selector),newParent)
    }

    private func containment(_ selector:String,_ id:Int,_ child:Int) throws -> Bool {
        switch selector {
        case "addChildViewController:":
            guard child != 0, objects[child] != nil,
                  navigation.containers[child] == nil, navigation.parents[child] == nil,
                  (navigation.contained[id]?.count ?? 0) < 128 else {
                throw Stop("子画面の親または登録数が不正です")
            }
            var cursor = id
            for _ in 0..<64 {
                guard cursor != child else { throw Stop("子画面の循環参照") }
                cursor = navigation.containers[cursor] ?? navigation.parents[cursor] ?? 0
                if cursor == 0 { break }
            }
            guard cursor == 0, navigation.moving.insert(child).inserted else { throw Stop("子画面の追加が再入しました") }
            defer { navigation.moving.remove(child) }
            try notifyParentMove(child,"willMoveToParentViewController:",id)
            navigation.containers[child] = id
            navigation.contained[id,default:[]].append(child)
        case "removeFromParentViewController":
            if let parent = navigation.containers.removeValue(forKey:id) {
                navigation.contained[parent]?.removeAll { $0 == id }
                try notifyParentMove(id,"didMoveToParentViewController:",0)
            }
        case "parentViewController":
            cpu.x[0] = navigation.containers[id] ?? navigation.parents[id] ?? 0
        case "childViewControllers":
            let list = try make("NSArray")
            collection.arrays[list] = (navigation.stacks[id] ?? []) + (navigation.contained[id] ?? [])
            cpu.x[0] = list
        case "willMoveToParentViewController:", "didMoveToParentViewController:":
            attributes[id,default:[:]][selector] = child
        case "isMovingToParentViewController": cpu.x[0] = navigation.moving.contains(id) ? 1 : 0
        default: return false
        }
        return true
    }

    private func controllerMessage(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind.hasSuffix("Controller") {
            if try containment(selector,id,arg) { return true }
            switch selector {
            case "setNeedsStatusBarAppearanceUpdate", "setNeedsUpdateOfHomeIndicatorAutoHidden",
                 "setNeedsUpdateOfScreenEdgesDeferringSystemGestures":
                // System chrome stays outside the guest canvas. Invalidate
                // the loaded controller's layout without changing host UI.
                if let view = attributes[id]?["view"] { attributes[view,default:[:]]["layoutDirty"] = 1 }
                cpu.x[0] = 0
                return true
            case "prefersStatusBarHidden","prefersHomeIndicatorAutoHidden","preferredStatusBarStyle",
                 "preferredStatusBarUpdateAnimation","preferredScreenEdgesDeferringSystemGestures",
                 "childViewControllerForStatusBarStyle","childViewControllerForStatusBarHidden":
                cpu.x[0] = 0
                return true
            default: break
            }
        }
        let item = kind == "UINavigationItem", bar = kind == "UIBarButtonItem"
        func navigationItem() throws -> Int {
            if let current = attributes[id]?["navigationItem"] { return current }
            let result = try make("UINavigationItem")
            attributes[id,default:[:]]["navigationItem"] = result
            attributes[result] = ["title":attributes[id]?["title"] ?? 0]
            return result
        }
        switch selector {
        case "initWithTitle:" where item, "setTitle:":
            attributes[id,default:[:]]["title"] = arg
            if let entry = attributes[id]?["navigationItem"] { attributes[entry,default:[:]]["title"] = arg }
            if selector.hasPrefix("init") { cpu.x[0] = id }
        case "title": cpu.x[0] = attributes[id]?["title"] ?? 0
        case "navigationItem" where !bar && !item: cpu.x[0] = try navigationItem()
        case "loadViewIfNeeded": _ = try loadControllerView(id)
        case "viewIfLoaded": cpu.x[0] = attributes[id]?["view"] ?? 0
        case "isViewLoaded": cpu.x[0] = (attributes[id]?["view"] ?? 0) == 0 ? 0 : 1
        case "setView:":
            if let old = attributes[id]?["view"], attributes[old]?["controllerResponder"] == id {
                attributes[old]?["controllerResponder"] = nil
            }
            attributes[id,default:[:]]["view"] = arg == 0 ? nil : arg
            if arg != 0 { attributes[arg,default:[:]]["controllerResponder"] = id }
            invalidateEmbeddedNavigation(id)
            if arg == 0 { navigation.loaded.remove(id) }
            else { try fitRootView(id) }
        case "setEdgesForExtendedLayout:": attributes[id,default:[:]]["edgesForExtendedLayout"] = arg & 15
        case "edgesForExtendedLayout": cpu.x[0] = attributes[id]?["edgesForExtendedLayout"] ?? 15
        case "isModalInPresentation": cpu.x[0] = attributes[id]?["setModalInPresentation:"] ?? 0
        case "setModalInPresentation:", "setExtendedLayoutIncludesOpaqueBars:", "setAutomaticallyAdjustsScrollViewInsets:",
             "setHidesBottomBarWhenPushed:", "setDefinesPresentationContext:", "setProvidesPresentationContextTransitionStyle:",
             "setHidesBackButton:", "setHidesBackButton:animated:", "setLeftItemsSupplementBackButton:":
            let key = String(selector.prefix(while:{ $0 != ":" })) + ":"
            attributes[id,default:[:]][key] = arg & 1
        case "extendedLayoutIncludesOpaqueBars","automaticallyAdjustsScrollViewInsets","hidesBottomBarWhenPushed",
             "definesPresentationContext","providesPresentationContextTransitionStyle","hidesBackButton","leftItemsSupplementBackButton":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            cpu.x[0] = attributes[id]?[key] ?? (selector == "automaticallyAdjustsScrollViewInsets" ? 1 : 0)
        case "setTitleView:", "setLeftBarButtonItem:", "setRightBarButtonItem:", "setBackBarButtonItem:",
             "setRightBarButtonItems:", "setLeftBarButtonItems:", "setPrompt:", "setLargeTitleDisplayMode:",
             "setModalPresentationStyle:", "setModalTransitionStyle:", "setTransitioningDelegate:",
             "setRestorationIdentifier:", "setSearchController:":
            attributes[id,default:[:]][selector] = arg
        case "titleView","leftBarButtonItem","rightBarButtonItem","backBarButtonItem","rightBarButtonItems",
             "leftBarButtonItems","prompt","largeTitleDisplayMode","modalPresentationStyle","modalTransitionStyle",
             "transitioningDelegate","restorationIdentifier","searchController":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            cpu.x[0] = attributes[id]?[key] ?? (selector == "modalPresentationStyle" ? -2 : 0)
        default: return false
        }
        return true
    }
}
