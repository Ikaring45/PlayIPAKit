import Foundation

extension UIKitGuest {
    static let layoutSelectors:Set<String> = [
        "setContentHuggingPriority:forAxis:","contentHuggingPriorityForAxis:",
        "setContentCompressionResistancePriority:forAxis:","contentCompressionResistancePriorityForAxis:",
        "transform","setTransform:","contentScaleFactor","setContentScaleFactor:",
        "leftAnchor","rightAnchor","topAnchor","bottomAnchor","leadingAnchor","trailingAnchor",
        "widthAnchor","heightAnchor","centerXAnchor","centerYAnchor",
        "willMoveToWindow:","didMoveToWindow","setNeedsDisplay","setNeedsDisplayInRect:",
        "setNeedsLayout","needsLayout","layoutIfNeeded","layoutSubviews","layoutSublayers",
        "alpha","setAlpha:","setExclusiveTouch:","isExclusiveTouch","setMultipleTouchEnabled:","isMultipleTouchEnabled",
        "setOpaque:","isOpaque","setTranslatesAutoresizingMaskIntoConstraints:","translatesAutoresizingMaskIntoConstraints",
        "setContentMode:","contentMode","setTag:","tag","setTintAdjustmentMode:","tintAdjustmentMode",
        "setAccessibilityAttributedLabel:","accessibilityAttributedLabel",
        "setAccessibilityAttributedHint:","accessibilityAttributedHint",
        "setAccessibilityAttributedValue:","accessibilityAttributedValue",
        "setAccessibilityLanguage:","accessibilityLanguage",
        "setAccessibilityPath:","accessibilityPath",
        "setAccessibilityCustomActions:","accessibilityCustomActions",
        "setAccessibilityElements:","accessibilityElements",
        "setAccessibilityNavigationStyle:","accessibilityNavigationStyle",
        "setAccessibilityHeaderElements:","accessibilityHeaderElements",
        "setAccessibilityUserInputLabels:","accessibilityUserInputLabels",
        "setAccessibilityAttributedUserInputLabels:","accessibilityAttributedUserInputLabels",
        "setAccessibilityContainerType:","accessibilityContainerType",
        "setAccessibilityTextualContext:","accessibilityTextualContext",
        "setShouldGroupAccessibilityChildren:","shouldGroupAccessibilityChildren",
        "setAccessibilityFrame:","accessibilityFrame","setAccessibilityActivationPoint:","accessibilityActivationPoint",
        "setAccessibilityFrameInContainerSpace:","accessibilityFrameInContainerSpace",
        "setAccessibilityIdentifier:","accessibilityIdentifier","setAccessibilityLabel:","accessibilityLabel",
        "setAccessibilityElementsHidden:","accessibilityElementsHidden","setAccessibilityViewIsModal:","accessibilityViewIsModal",
        "setAccessibilityIgnoresInvertColors:","accessibilityIgnoresInvertColors",
        "setAccessibilityHint:","accessibilityHint","setAccessibilityValue:","accessibilityValue",
        "setIsAccessibilityElement:","isAccessibilityElement","setAccessibilityTraits:","accessibilityTraits",
        "setNeedsUpdateConstraints","needsUpdateConstraints","updateConstraintsIfNeeded","updateConstraints",
        "invalidateIntrinsicContentSize","addConstraint:","addConstraints:","removeConstraint:","removeConstraints:","constraints",
        "subviews","bringSubviewToFront:","sendSubviewToBack:","insertSubview:atIndex:",
        "insertSubview:aboveSubview:","insertSubview:belowSubview:"
    ]

    func layoutMessage(_ selector:String,_ id:Int,_ kind:String,_ arg:Int) throws -> Bool {
        let layer = kind == "CALayer" || kind == "CAShapeLayer"
        guard layer || ["UIView","UIButton","UIControl","UILabel","UIScrollView","UIImageView","UIWindow",
                        "UICollectionView","UITableView","UICollectionViewCell","UITableViewCell"].contains(kind) else { return false }
        if !layer, let attr = Self.anchorAttributes[selector] {
            try viewAnchor(id,selector,attr)
            return true
        }
        switch selector {
        case "setContentHuggingPriority:forAxis:","contentHuggingPriorityForAxis:",
             "setContentCompressionResistancePriority:forAxis:","contentCompressionResistancePriorityForAxis:":
            guard !layer else { return false }
            guard arg == 0 || arg == 1 else { throw Stop("レイアウト軸の範囲外") }
            let hugging = selector.contains("Hugging")
            let key = (hugging ? "hugging." : "resistance.") + String(arg)
            if selector.hasPrefix("set") {
                let value = Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))
                guard value.isFinite, (0...1000).contains(value) else { throw Stop("レイアウト優先度の範囲外") }
                attributes[id,default:[:]][key] = Int(value.bitPattern)
                if let parent = attributes[id]?["superview"] { requestViewLayout(parent) }
            } else {
                cpu.fp[0] = attributes[id]?[key] ?? Int(Float(hugging ? 250 : 750).bitPattern)
                cpu.fpHigh[0] = 0
            }
        case "addConstraint:","addConstraints:","removeConstraint:","removeConstraints:":
            guard !layer else { return false }
            if arg == 0 && selector == "removeConstraints:" { return true }
            try installConstraints(arg,owner:id,array:selector.hasSuffix("s:"),active:selector.hasPrefix("add"))
        case "constraints" where !layer:
            let list = try make("NSArray")
            collection.arrays[list] = constraints.groups[id] ?? []
            cpu.x[0] = list
        case "transform" where !layer, "setTransform:" where !layer:
            let target = try backingLayer(id)
            try layerTransform(selector == "transform" ? "affineTransform" : "setAffineTransform:",target,arg)
        case "contentScaleFactor" where !layer:
            cpu.fp[0] = attributes[id]?["contentScaleFactor"] ?? Int(3.0.bitPattern)
            cpu.fpHigh[0] = 0
        case "setContentScaleFactor:" where !layer:
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite, value >= 0 else { throw Stop("不正なビューの表示倍率") }
            attributes[id,default:[:]]["contentScaleFactor"] = value == 0 ? nil : cpu.fp[0]
        case "setAlpha:" where !layer:
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("不正なビューの透明度") }
            attributes[id,default:[:]]["alpha"] = Int(min(1,max(0,value)).bitPattern)
            if guestWindows.shown.contains(id) { refreshGuestWindows() }
        case "alpha" where !layer:
            cpu.fp[0] = attributes[id]?["alpha"] ?? Int(1.0.bitPattern)
            cpu.fpHigh[0] = 0
        // The host already dispatches taps serially. Retain each view's
        // own preferences without manufacturing simultaneous touches.
        case "setExclusiveTouch:", "setMultipleTouchEnabled:", "setOpaque:",
             "setTranslatesAutoresizingMaskIntoConstraints:", "setIsAccessibilityElement:", "setAccessibilityElementsHidden:",
             "setAccessibilityIgnoresInvertColors:","setAccessibilityViewIsModal:":
            attributes[id,default:[:]][selector] = arg & 1
        case "isExclusiveTouch": cpu.x[0] = attributes[id]?["setExclusiveTouch:"] ?? 0
        case "isMultipleTouchEnabled": cpu.x[0] = attributes[id]?["setMultipleTouchEnabled:"] ?? 0
        case "isOpaque": cpu.x[0] = attributes[id]?["setOpaque:"] ?? (layer ? 0 : 1)
        case "translatesAutoresizingMaskIntoConstraints":
            cpu.x[0] = attributes[id]?["setTranslatesAutoresizingMaskIntoConstraints:"] ?? 1
        case "isAccessibilityElement":
            cpu.x[0] = attributes[id]?["setIsAccessibilityElement:"] ?? (["UIButton","UILabel"].contains(kind) ? 1 : 0)
        case "setAccessibilityFrame:", "setAccessibilityFrameInContainerSpace:", "setAccessibilityActivationPoint:":
            let count = selector == "setAccessibilityActivationPoint:" ? 2 : 4
            for i in 0..<count { attributes[id,default:[:]][selector+String(i)] = cpu.fp[i] }
        case "accessibilityFrame", "accessibilityFrameInContainerSpace", "accessibilityActivationPoint":
            let key = "setA" + selector.dropFirst() + ":"
            let count = selector == "accessibilityActivationPoint" ? 2 : 4
            for i in 0..<count {
                cpu.fp[i] = attributes[id]?[key+String(i)] ?? 0
                cpu.fpHigh[i] = 0
            }
        case "setShouldGroupAccessibilityChildren:": attributes[id,default:[:]][selector] = arg & 1
        case "setAccessibilityAttributedLabel:", "setAccessibilityAttributedHint:", "setAccessibilityAttributedValue:":
            // Retain the guest's attribute runs separately from the plain value.
            // These fields describe accessibility and never create visual rows.
            attributes[id,default:[:]][selector] = arg
            let plain = selector.replacingOccurrences(of:"Attributed",with:"")
            let ref = try arg == 0 ? 0 : make("NSString")
            if ref != 0 { stringValues[ref] = try text(arg) }
            attributes[id,default:[:]][plain] = ref
        case "setAccessibilityLabel:", "setAccessibilityHint:", "setAccessibilityValue:":
            attributes[id,default:[:]][selector] = arg
            let other = selector.replacingOccurrences(of:"Accessibility",with:"AccessibilityAttributed")
            attributes[id,default:[:]][other] = nil
        case "setContentMode:", "setTag:", "setTintAdjustmentMode:", "setAccessibilityIdentifier:",
             "setAccessibilityTraits:",
             "setAccessibilityLanguage:",
             "setAccessibilityPath:",
             "setAccessibilityCustomActions:",
             "setAccessibilityElements:",
             "setAccessibilityNavigationStyle:",
             "setAccessibilityHeaderElements:",
             "setAccessibilityUserInputLabels:",
             "setAccessibilityAttributedUserInputLabels:",
             "setAccessibilityContainerType:",
             "setAccessibilityTextualContext:":
            attributes[id,default:[:]][selector] = arg
        case "shouldGroupAccessibilityChildren",
             "accessibilityAttributedLabel",
             "accessibilityAttributedHint",
             "accessibilityAttributedValue",
             "accessibilityLanguage",
             "accessibilityPath",
             "accessibilityCustomActions",
             "accessibilityElements",
             "accessibilityNavigationStyle",
             "accessibilityHeaderElements",
             "accessibilityUserInputLabels",
             "accessibilityAttributedUserInputLabels",
             "accessibilityContainerType",
             "accessibilityTextualContext",
             "contentMode","tag","tintAdjustmentMode","accessibilityIdentifier","accessibilityLabel","accessibilityTraits",
             "accessibilityElementsHidden","accessibilityHint","accessibilityValue","accessibilityIgnoresInvertColors","accessibilityViewIsModal":
            let key = "set" + selector.prefix(1).uppercased() + selector.dropFirst() + ":"
            cpu.x[0] = attributes[id]?[key] ?? 0
        case "willMoveToWindow:" where !layer, "didMoveToWindow" where !layer:
            // The window transition is tracked by updateCollectionWindow.
            break
        case "setNeedsDisplay" where !layer, "setNeedsDisplayInRect:" where !layer:
            let target = try backingLayer(id)
            if let cls = classIDs[type(target)], let entry = try inheritedMethod(cls,"setNeedsDisplay",isClass:false) {
                try runBlockHelper(entry,target,registerSelector("setNeedsDisplay"))
            } else {
                _ = try layerAnimationCall("setNeedsDisplay",target,0)
            }
        case "setNeedsLayout": requestViewLayout(id)
        case "needsLayout" where layer: cpu.x[0] = attributes[id]?["layoutDirty"] ?? 0
        case "layoutIfNeeded": try performLayout(id,layer:layer)
        case "invalidateIntrinsicContentSize" where !layer:
            // A size change also affects constraints installed on ancestors.
            // Defer the callbacks to the next normal layout pass.
            var target = id
            var path = Set<Int>()
            while target != 0 {
                guard path.count < 128, path.insert(target).inserted else { throw Stop("ビュー階層が不正です") }
                attributes[target,default:[:]]["constraintsDirty"] = 1
                requestViewLayout(target)
                target = attributes[target]?["superview"] ?? 0
            }
        case "setNeedsUpdateConstraints" where !layer:
            attributes[id,default:[:]]["constraintsDirty"] = 1
            requestViewLayout(id)
        case "needsUpdateConstraints" where !layer: cpu.x[0] = attributes[id]?["constraintsDirty"] ?? 0
        case "updateConstraintsIfNeeded" where !layer: try performLayout(id,constraintsOnly:true)
        case "updateConstraints" where !layer: attributes[id]?["constraintsDirty"] = 0
        case "layoutSubviews" where !layer, "layoutSublayers" where layer: break
        case "subviews" where !layer:
            let list = try make("NSArray")
            collection.arrays[list] = children[id] ?? []
            cpu.x[0] = list
        case "bringSubviewToFront:","sendSubviewToBack:","insertSubview:atIndex:",
             "insertSubview:aboveSubview:","insertSubview:belowSubview:":
            guard !layer else { return false }
            try reorderView(selector,parent:id,child:arg,relative:cpu.x[3])
        default: return false
        }
        return true
    }

    // Consume a request once. New requests from a callback belong to the next pass.
    func performLayout(_ root:Int,layer:Bool = false,constraintsOnly:Bool = false) throws {
        var remaining = 8192
        func callback(_ id:Int,_ selector:String) throws {
            guard let cls = classIDs[type(id)] else { return }
            let cmd = cpu.x[1]
            defer { cpu.x[1] = cmd }
            if let entry = try inheritedMethod(cls,selector,isClass:false) {
                try runBlockHelper(entry,id,registerSelector(selector))
            }
        }
        func visit(_ id:Int,_ isLayer:Bool,_ depth:Int,_ insideCell:Bool = false) throws {
            guard depth <= 128, remaining > 0 else { throw Stop("レイアウトの上限") }
            guard layingOut.insert(id).inserted else { return }
            defer { layingOut.remove(id) }
            remaining -= 1
            let inCell = !isLayer && (insideCell || attributes[id]?["cellPath"] != nil)
            if !isLayer && !constraintsOnly { try updateCollectionWindow(id,inCell:inCell) }
            if !isLayer && attributes[id]?["constraintsDirty"] == 1 {
                attributes[id]?["constraintsDirty"] = 0
                try callback(id,"updateConstraints")
            }
            if !isLayer && !constraintsOnly { try layoutEmbeddedNavigation(id) }
            if !constraintsOnly && attributes[id]?["layoutDirty"] == 1 {
                attributes[id]?["layoutDirty"] = 0
                // Only a loaded controller's own view brackets a layout pass.
                // Nested layoutIfNeeded calls use the same reentrancy guard.
                let owner = isLayer ? nil : attributes[id]?["controllerResponder"]
                let controller = owner.flatMap { navigation.loaded.contains($0) && attributes[$0]?["view"] == id ? $0 : nil }
                if let controller { try callback(controller,"viewWillLayoutSubviews") }
                if !isLayer { try solveGuestConstraints(id) }
                try callback(id,isLayer ? "layoutSublayers" : "layoutSubviews")
                if !isLayer, let source = attributes[id]?["emptyInitialSource"],
                   attributes[id]?["dataSource"] == source, attributes[id]?["sections"] == 0,
                   attributes[id]?["reloading"] == nil, attributes[id]?["pendingInitialReload"] == nil,
                   try collectionIsOnScreen(id) {
                    let saved = cpu.x[1]
                    defer { cpu.x[1] = saved }
                    try reloadGuestCells(id)
                }
                if !isLayer { try layoutIntrinsicStrip(id) }
                if let controller, attributes[controller]?["view"] == id {
                    try callback(controller,"viewDidLayoutSubviews")
                }
            }
            if !isLayer, !constraintsOnly, attributes[id]?["pendingInitialReload"] != nil {
                try loadInitialGuestCells(id)
            }
            if !isLayer, !constraintsOnly, let source = attributes[id]?["pendingVisibleReload"],
               let frame = viewFrames[id], frame[2] > 0, frame[3] > 0, attributes[id]?["reloading"] == nil,
               try attributes[id]?["batchAwaitingDisplay"] == nil || collectionVisibleBounds(id) != nil {
                attributes[id]?["batchAwaitingDisplay"] = nil
                attributes[id]?["pendingVisibleReload"] = nil
                if attributes[id]?["dataSource"] == source {
                    let cmd = cpu.x[1]
                    defer { cpu.x[1] = cmd }
                    try reloadGuestCells(id,usingCachedCounts:true)
                }
            }
            if !isLayer, let backing = attributes[id]?["layer"], !constraintsOnly {
                try visit(backing,true,depth+1)
            }
            let items = isLayer ? layerChildren[id] : children[id]
            for child in items ?? [] { try visit(child,isLayer,depth+1,inCell) }
        }
        try visit(root,layer,0)
    }
}
