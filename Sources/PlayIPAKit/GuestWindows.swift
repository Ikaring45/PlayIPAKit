import Foundation

// A window can cover the key window without taking keyboard focus. Keep
// both orders so dismissing an overlay exposes the previous guest window.
struct GuestWindows {
    var shown = [Int]()
    var keys = [Int]()
}

extension UIKitGuest {
    func isGuestWindow(_ id:Int) throws -> Bool {
        guard var name = objects[id] else { return false }
        for _ in 0..<64 {
            if name == "UIWindow" { return true }
            guard let cls = classIDs[name], classes[cls] != nil else { return false }
            name = type(try image.load(cls &+ 8))
        }
        throw Stop("ウィンドウのクラス継承上限")
    }

    // A storyboard can install its first window before any window message.
    var shownGuestWindows:[Int] {
        guestWindows.shown.isEmpty && visible != 0 ? [visible] : guestWindows.shown
    }

    var guestKeyWindow:Int {
        guestWindows.shown.isEmpty ? visible : (guestWindows.keys.last ?? 0)
    }

    private func rememberInstalledWindow() {
        if guestWindows.shown.isEmpty, visible != 0 {
            guestWindows.shown.append(visible)
            guestWindows.keys.append(visible)
        }
    }

    func refreshGuestWindows() {
        guard !guestWindows.shown.isEmpty else { return }
        var best = 0, level = -Double.infinity
        for window in guestWindows.shown {
            let alpha = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[window]?["alpha"] ?? Int(1.0.bitPattern)))
            if alpha <= 0 { continue }
            let bits = attributes[window]?["windowLevel"] ?? 0
            let next = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
            if next >= level { best = window; level = next }
        }
        visible = best != 0 ? best : (guestWindows.shown.last ?? 0)
    }

    func showGuestWindow(_ id:Int,makeKey:Bool) throws {
        rememberInstalledWindow()
        if makeKey || !guestWindows.shown.contains(id) {
            guard guestWindows.shown.count < 256 || guestWindows.shown.contains(id) else {
                throw Stop("表示中のウィンドウ数の上限")
            }
            guestWindows.shown.removeAll { $0 == id }
            guestWindows.shown.append(id)
        }
        if makeKey {
            guestWindows.keys.removeAll { $0 == id }
            guestWindows.keys.append(id)
        }
        attributes[id,default:[:]]["setHidden:"] = 0
        refreshGuestWindows()
    }

    func setGuestHidden(_ id:Int,_ value:Int) throws {
        let hidden = value & 1
        guard try isGuestWindow(id) else {
            attributes[id,default:[:]]["setHidden:"] = hidden
            return
        }
        if hidden == 0 { try showGuestWindow(id,makeKey:false); return }
        rememberInstalledWindow()
        attributes[id,default:[:]]["setHidden:"] = 1
        guestWindows.shown.removeAll { $0 == id }
        guestWindows.keys.removeAll { $0 == id }
        if guestWindows.shown.isEmpty { visible = 0 }
        else { refreshGuestWindows() }
    }

    // Views underneath a temporary window still belong to their own window.
    func coveredGuestWindow(forRootView view:Int) -> Int? {
        for window in guestWindows.shown.reversed() where window != visible {
            guard let owner = attributes[window]?["setRootViewController:"],
                  attributes[owner]?["view"] == view,
                  (attributes[owner]?["rootWindow"] ?? window) == window else { continue }
            return window
        }
        return nil
    }
}
