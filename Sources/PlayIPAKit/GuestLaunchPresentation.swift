import Foundation

// A background operation can wait on several main-queue completions while
// the scene is entering the foreground. Present completed turns even if
// the queue does not become empty. A failed turn cannot publish a frame.
struct GuestLaunchPresentation {
    var active = false
    var presenting = false
    var lastStep: Int?
    var last: (window:Int, root:Int, view:Int, frame:Frame)?
}

extension UIKitGuest {
    func presentLaunchTurn() throws {
        guard launchUI.active, !launchUI.presenting, layingOut.isEmpty,
              pendingOutlets.isEmpty, layout == nil, navigation.current == 0,
              visible != 0, attributes[visible]?["setHidden:"] != 1,
              let root = attributes[visible]?["setRootViewController:"],
              navigation.modals[root] == nil, navigation.stacks[root] == nil,
              let view = attributes[root]?["view"], view != 0 else { return }
        // Coalesce bursts of main-queue callbacks in the same guest time slice.
        if let step = launchUI.lastStep, cpu.steps - step < 250_000 { return }
        guard hasLaunchContent(view) else { return }
        let window = visible
        launchUI.presenting = true
        defer { launchUI.presenting = false }
        launchUI.lastStep = cpu.steps
        let frame = try frameForView(view)
        let bounds = viewFrames[window] ?? [0,0,390,844]
        let viewport = [0.0,0.0,bounds[2],bounds[3]]
        guard let screen = frame.screen, screen.labels.contains(where:{ row in
            guard row.opacity > 0, row.hasVisibleArea,
                  !row.text.isEmpty || row.picture != nil || row.buttonBackground != nil ||
                    row.video != nil || row.vector != nil else { return false }
            let area = GuestLabel.intersection(viewport,row.visibleRect)
            return area[2] > 0 && area[3] > 0
        }) else { return }
        launchUI.last = (window,root,view,frame)
    }

    private func hasLaunchContent(_ root:Int) -> Bool {
        var stack = [root], remaining = 4096, layers = 8192
        while let view = stack.popLast(), remaining > 0 {
            remaining -= 1
            if attributes[view]?["setHidden:"] == 1 { continue }
            if view != root, let label = labels[view] {
                let state = attributes[view]?["controlState"] ?? 0
                if !label.text.isEmpty || attributes[view]?["image"] != nil || label.picture != nil ||
                    attributes[view]?["buttonBackground0"] != nil || attributes[view]?["buttonBackground"+String(state)] != nil ||
                    label.buttonBackground != nil || label.video != nil { return true }
            }
            if let layer = attributes[view]?["layer"], attributes[layer]?["player"] != nil ||
                (layerChildren[layer] ?? []).contains(where:{ attributes[$0]?["player"] != nil }) { return true }
            if !paths.elements.isEmpty, let backing = attributes[view]?["layer"] {
                var pending = [backing]
                while layers > 0, let layer = pending.popLast() {
                    layers -= 1
                    if attributes[layer]?["setHidden:"] == 1 { continue }
                    if let path = attributes[layer]?["path"], paths.elements[path]?.isEmpty == false { return true }
                    pending.append(contentsOf:layerChildren[layer] ?? [])
                }
            }
            stack.append(contentsOf:children[view] ?? [])
        }
        return false
    }

    func stoppedLaunchFrame(_ error:Stop) -> Frame? {
        guard let last = launchUI.last else { return nil }
        // A non-key window may have been shown just before a failing callback.
        // Until its root view is installed it has not presented any content.
        // Preserve only the already committed frame of the still-shown key window.
        if visible != last.window {
            guard visible != 0, guestKeyWindow == last.window,
                  shownGuestWindows.contains(last.window), shownGuestWindows.contains(visible),
                  let overlay = attributes[visible]?["setRootViewController:"],
                  (attributes[overlay]?["view"] ?? 0) == 0,
                  (children[visible] ?? []).isEmpty,
                  navigation.current == 0 || navigation.current == overlay || navigation.current == last.root
            else { return nil }
        } else if navigation.current != 0 && navigation.current != last.root { return nil }
        guard attributes[last.window]?["setHidden:"] != 1,
              attributes[last.window]?["setRootViewController:"] == last.root,
              attributes[last.root]?["view"] == last.view,
              navigation.modals[last.root] == nil, navigation.stacks[last.root] == nil else { return nil }
        return last.frame.frozen(after:error.localizedDescription)
    }
}
