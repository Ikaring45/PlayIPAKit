import Foundation

extension UIKitGuest {
    private func acceptsGuestTap(_ id:Int,on view:Int) throws -> Bool {
        guard let fields = attributes[id], fields["gestureView"] == view,
              fields["setEnabled:"] != 0,
              (fields["setNumberOfTapsRequired:"] ?? 1) == 1,
              (fields["setNumberOfTouchesRequired:"] ?? 1) == 1,
              gestureTargets[id]?.contains(where:{ $0.target != 0 }) == true else { return false }
        return try inheritsSuffix(type(id),"UITapGestureRecognizer")
    }

    func guestTapRegion(_ id:Int,view:Int,root:Int,rect:[Double],clip:[Double],
                        axHidden:Bool) throws -> GuestLabel? {
        guard try acceptsGuestTap(id,on:view) else { return nil }
        var region = GuestLabel()
        region.button = id
        region.rect = rect
        region.clipRect = clip
        if let label = attributes[view]?["setAccessibilityLabel:"], label != 0 {
            region.accessibilityLabel = try text(label)
        }
        region.accessibilityHidden = axHidden || attributes[view]?["setIsAccessibilityElement:"] == 0
        // The display sends an activation ID. Use the center of the visible
        // portion, never a point hidden behind a clip or outside the window.
        let area = region.visibleRect
        attributes[id]?["tapRoot"] = root
        for i in 0...1 {
            let coordinate = area[i]+area[i+2]*0.5
            attributes[id]?["tapPoint"+String(i)] = Int(truncatingIfNeeded:coordinate.bitPattern)
        }
        return region
    }

    func guestTapLocation(_ id:Int,in view:Int) throws {
        let fields = attributes[id] ?? [:]
        var mapped:LayerPlacement = (0,0,1,1)
        if view != 0, view != visible, let root = fields["tapRoot"] {
            var path = [Int](), item = view
            while item != 0 && item != visible {
                guard path.count <= 64 else { throw Stop("タップ位置のビュー階層が不正です") }
                path.append(item)
                if item == root { break }
                item = attributes[item]?["superview"] ?? 0
            }
            // Invert the same placements used to create the visible region.
            for node in path.reversed() {
                let rect = viewFrames[node] ?? labels[node]?.rect ?? [0,0,390,844]
                let layer = attributes[node]?["layer"]
                mapped = try displayPlacement(mapped,layer:layer,x:node == root ? 0 : rect[0],
                                              y:node == root ? 0 : rect[1],width:rect[2],height:rect[3])
                if node != view {
                    mapped = try displayPlacement(mapped,layer:layer,x:0,y:0,
                                                  width:rect[2],height:rect[3],sublayers:true)
                }
            }
        }
        for i in 0...1 {
            let bits = fields["tapPoint"+String(i)] ?? 0
            let point = Double(bitPattern:UInt64(truncatingIfNeeded:bits))
            let origin = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[view]?["bounds"+String(i)] ?? 0))
            let scale = i == 0 ? mapped.sx : mapped.sy
            let offset = i == 0 ? mapped.x : mapped.y
            let value = scale > 0 ? (point-offset)/scale + origin : 0
            guard value.isFinite else { throw Stop("タップ位置が不正です") }
            cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[i] = 0
        }
    }

    // The caller validates the current display tree first. A delegate veto
    // consumes this activation without dispatching a different control.
    func sendGuestTap(_ id:Int) throws -> Bool {
        guard let view = attributes[id]?["gestureView"], attributes[id]?["tapRoot"] != nil,
              try acceptsGuestTap(id,on:view) else { return false }
        if let delegate = attributes[id]?["delegate"], delegate != 0 {
            let touch = try make("UITouch")
            for key in ["gestureView","tapRoot","tapPoint0","tapPoint1"] {
                attributes[touch,default:[:]][key] = attributes[id]?[key]
            }
            defer { attributes[touch]?["phase"] = 3 }
            if let allowed = try invoke(delegate,"gestureRecognizer:shouldReceiveTouch:",id,
                                        optional:true,second:touch), allowed & 1 == 0 { return true }
            if let allowed = try invoke(delegate,"gestureRecognizerShouldBegin:",id,optional:true),
               allowed & 1 == 0 { return true }
        }
        guard try acceptsGuestTap(id,on:view) else { return true }
        attributes[id]?["tapState"] = 3 // UIGestureRecognizerStateRecognized
        defer { attributes[id]?["tapState"] = nil }
        for binding in gestureTargets[id] ?? [] where binding.target != 0 {
            let arg = binding.action.hasSuffix(":") ? id : 0
            try invoke(binding.target,binding.action,arg)
        }
        return true
    }
}
