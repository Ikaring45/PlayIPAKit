import Foundation

extension UIKitGuest {
    func activityIndicator(_ selector:String,_ id:Int,_ arg:Int) throws -> Bool {
        switch selector {
        case "init", "initWithActivityIndicatorStyle:", "setActivityIndicatorViewStyle:":
            let style = selector == "init" ? 100 : arg
            attributes[id,default:[:]]["indicatorStyle"] = style
            let extent = style == 0 || style == 101 ? 37 : 20
            if selector != "setActivityIndicatorViewStyle:" || viewFrames[id] == nil {
                viewFrames[id] = [0,0,Double(extent),Double(extent)]
            }
            if selector != "setActivityIndicatorViewStyle:" { try setGuestHidden(id,1) }
            return true
        case "activityIndicatorViewStyle": cpu.x[0] = attributes[id]?["indicatorStyle"] ?? 100; return true
        case "setHidesWhenStopped:":
            attributes[id,default:[:]]["hidesWhenStopped"] = arg & 1
            if attributes[id]?["animating"] != 1 { try setGuestHidden(id,arg) }
            return true
        case "hidesWhenStopped": cpu.x[0] = attributes[id]?["hidesWhenStopped"] ?? 1; return true
        case "isAnimating": cpu.x[0] = attributes[id]?["animating"] ?? 0; return true
        case "startAnimating","stopAnimating":
            let running = selector == "startAnimating"
            attributes[id,default:[:]]["animating"] = running ? 1 : 0
            try setGuestHidden(id,running ? 0 : attributes[id]?["hidesWhenStopped"] ?? 1)
            return true
        case "setColor:": attributes[id,default:[:]]["indicatorColor"] = arg; return true
        case "color": cpu.x[0] = attributes[id]?["indicatorColor"] ?? 0; return true
        default: return false
        }
    }
}
