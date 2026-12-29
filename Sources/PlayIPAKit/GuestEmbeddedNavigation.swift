import Foundation

extension UIKitGuest {
    // Track only hosts that belong to a navigation stack. Ordinary controller
    // containment never implies that a child view should be installed.
    func invalidateEmbeddedNavigation(_ controller:Int) {
        if navigation.stacks[controller] != nil || attributes[controller]?["embeddedHost"] != nil {
            markEmbeddedHost(controller)
        }
        if let parent = navigation.parents[controller], parent != controller {
            markEmbeddedHost(parent)
        }
    }

    private func markEmbeddedHost(_ owner:Int) {
        let host = attributes[owner]?["view"] ?? 0
        if let old = attributes[owner]?["embeddedHost"], old != host,
           attributes[old]?["embeddedOwner"] == owner {
            clearEmbeddedContent(old)
            attributes[old]?["embeddedOwner"] = nil
        }
        attributes[owner,default:[:]]["embeddedHost"] = host == 0 ? nil : host
        guard host != 0 else { return }
        attributes[host,default:[:]]["embeddedOwner"] = owner
        attributes[host]?["layoutDirty"] = 1
    }

    private func clearEmbeddedContent(_ host:Int) {
        if let view = attributes[host]?.removeValue(forKey:"embeddedContent"),
           attributes[view]?["superview"] == host {
            detachView(view)
        }
    }

    private func isNavigationContainer(_ controller:Int) throws -> Bool {
        var name = type(controller)
        for _ in 0..<64 {
            if name == "UINavigationController" { return true }
            guard let cls = classIDs[name], classes[cls] != nil else { return false }
            name = type(try image.load(cls &+ 8))
        }
        throw Stop("ナビゲーションのクラス継承上限")
    }

    // Enter a controller only at an appearance boundary. A navigation host
    // may have been loaded before its owner installed the first stack.
    func loadEmbeddedTops(in root:Int) throws {
        guard let view = attributes[root]?["view"], !navigation.stacks.isEmpty else { return }
        var pending = [view], seen = Set<Int>()
        while let host = pending.popLast() {
            guard seen.insert(host).inserted else { continue }
            guard seen.count <= 4096 else { throw Stop("埋め込み画面の探索上限") }
            if attributes[host]?["setHidden:"] == 1 { continue }
            if host != view, let owner = attributes[host]?["embeddedOwner"],
               attributes[owner]?["view"] == host, try isNavigationContainer(owner),
               let top = navigation.stacks[owner]?.last, navigation.parents[top] == owner,
               top != owner, top != root, !navigation.loading.contains(top) {
                _ = try loadControllerView(top)
                try layoutEmbeddedNavigation(host)
            }
            pending.append(contentsOf:(children[host] ?? []).reversed())
        }
    }

    // Only compose existing views. A launch layout may run under a suspended
    // guest callback, so never enter -loadView or send appearance messages here.
    func layoutEmbeddedNavigation(_ host:Int) throws {
        guard let owner = attributes[host]?["embeddedOwner"],
              attributes[owner]?["view"] == host, try isNavigationContainer(owner) else { return }
        guard attributes[owner]?["rootWindow"] == nil,
              attributes[visible]?["setRootViewController:"] != owner,
              let top = navigation.stacks[owner]?.last, top != owner,
              navigation.parents[top] == owner,
              let content = attributes[top]?["view"], content != 0, content != host else {
            clearEmbeddedContent(host)
            return
        }
        if let previous = attributes[host]?["embeddedContent"], previous != content {
            clearEmbeddedContent(host)
        }
        guard attributes[host]?["superview"] != nil, !navigation.loading.contains(owner),
              !navigation.loading.contains(top), let bounds = viewFrames[host],
              bounds[2] > 0, bounds[3] > 0 else { return }
        if let parent = attributes[content]?["superview"] {
            // Never take ownership of content installed by a guest controller.
            guard parent == host, attributes[host]?["embeddedContent"] == content else { return }
        } else {
            // Preserve overlays already installed by the guest.
            try reorderView("insertSubview:atIndex:",parent:host,child:content,relative:0)
            attributes[host]?["embeddedContent"] = content
        }
        let frame = [0.0,0.0,bounds[2],bounds[3]]
        if viewFrames[content] != frame {
            var remaining = 4096
            try applyFrame(content,type(content),frame,0,&remaining)
        }
    }
}
