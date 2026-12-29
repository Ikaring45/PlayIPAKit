import Foundation

extension UIKitGuest {
    // Some custom toolbars use a plain, unsized UIView as a container.
    // If the guest left every item at zero and declared intrinsic sizes
    // that fill the strip, center the group without stretching the items.
    // Explicit frames, masks, constraints and hidden items take precedence.
    func layoutIntrinsicStrip(_ bar:Int) throws {
        guard let frame = viewFrames[bar], frame[2] > 0, frame[3] > 0,
              max(frame[2],frame[3]) >= min(frame[2],frame[3])*2,
              (constraints.groups[bar] ?? []).isEmpty, layout == nil else { return }
        let axis = frame[2] > frame[3] ? 0 : 1
        for container in children[bar] ?? [] {
            guard type(container) == "UIView", attributes[container]?["setHidden:"] != 1,
                  viewFrames[container] == nil, (attributes[container]?["autoresizingMask"] ?? 0) == 0,
                  (constraints.groups[container] ?? []).isEmpty,
                  let children = self.children[container], (2...32).contains(children.count) else { continue }
            let items = children.filter { attributes[$0]?["setHidden:"] != 1 }
            guard items.count > 1, let first = items.first, let cls = classIDs[type(first)],
                  items.allSatisfy({ type($0) == type(first) && viewFrames[$0] == [0,0,0,0] &&
                      (attributes[$0]?["autoresizingMask"] ?? 0) == 0 && (constraints.groups[$0] ?? []).isEmpty })
            else { continue }
            let cmd = cpu.x[1]
            defer { cpu.x[1] = cmd }
            guard let entry = try inheritedMethod(cls,"intrinsicContentSize",isClass:false) else { continue }
            let selector = try registerSelector("intrinsicContentSize")
            var sizes = [[Double]]()
            for item in items {
                try runBlockHelper(entry,item,selector,captureSize:{ sizes.append([$0,$1]) })
            }
            guard self.children[container] == children, viewFrames[container] == nil,
                  attributes[container]?["superview"] == bar, viewFrames[bar] == frame,
                  items.allSatisfy({ viewFrames[$0] == [0,0,0,0] && attributes[$0]?["setHidden:"] != 1 }),
                  let rects = Self.intrinsicStripFrames(sizes,extent:Array(frame.suffix(2)),axis:axis) else { continue }
            var remaining = 4096
            try applyFrame(container,"UIView",[0,0,frame[2],frame[3]],0,&remaining)
            for (item,rect) in zip(items,rects) {
                try applyFrame(item,type(item),rect,0,&remaining)
            }
        }
    }

    static func intrinsicStripFrames(_ sizes:[[Double]],extent:[Double],axis:Int) -> [[Double]]? {
        guard sizes.count >= 2, extent.count == 2, axis == 0 || axis == 1,
              extent.allSatisfy({ $0.isFinite && $0 > 0 }),
              sizes.allSatisfy({ $0.count == 2 && $0[0] > 0 && $0[1] > 0 &&
                                  $0[0] <= extent[0] && $0[1] <= extent[1] }) else { return nil }
        let length = sizes.reduce(0.0) { $0+$1[axis] }
        // Allow at most one point of rounding loss per item.
        guard length <= extent[axis], extent[axis]-length <= Double(sizes.count) else { return nil }
        var start = (extent[axis]-length)/2
        return sizes.map { size in
            let cross = (extent[1-axis]-size[1-axis])/2
            defer { start += size[axis] }
            return (axis == 0 ? [start,cross] : [cross,start]) + size
        }
    }
}
