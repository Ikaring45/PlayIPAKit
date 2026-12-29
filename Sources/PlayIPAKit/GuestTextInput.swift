import Foundation

enum GuestTextEdit: Sendable {
    case insert(String), replace(String), deleteBackward, submit, resign
}

struct GuestTextInput {
    struct Target {
        let receiver:Int, selector:String
        var events:Int
    }
    var firstResponder = 0
    var targets = [Int:[Target]]()
    var changingFocus = false
    var editing = false
}

extension UIKitGuest {
    // The search bar and its searchTextField share one value and one focus.
    private func inputOwner(_ id:Int) -> Int { attributes[id]?["inputBar"] ?? id }
    private func inputString(_ owner:Int,_ key:String = "text") -> String {
        stringValues[attributes[owner]?[key] ?? 0] ?? ""
    }
    private func inputDisplayString(_ owner:Int) -> String {
        let value = inputString(owner)
        return attributes[owner]?["secureTextEntry"] == 1 ? String(repeating:"•",count:value.count) : value
    }

    var guestTextInputSecure:Bool {
        attributes[textInput.firstResponder]?["secureTextEntry"] == 1
    }

    func guestTextInputValue() -> String? {
        textInput.firstResponder == 0 ? nil : inputDisplayString(textInput.firstResponder)
    }

    private func updateInputLabel(_ owner:Int) throws {
        let value = inputDisplayString(owner)
        var label = labels[owner] ?? GuestLabel()
        label.rect = viewFrames[owner] ?? [0,0,0,0]
        label.button = owner
        label.text = value.isEmpty ? inputString(owner,"placeholder") : value
        let color = attributes[owner]?["textColor"] ?? 0
        label.color = try value.isEmpty ? "grayColor" : (color == 0 ? "blackColor" : displayColor(color))
        labels[owner] = label
    }

    // Use a nested guest invocation so a delegate can synchronously read the
    // field or resign it while the original Objective-C message is executing.
    @discardableResult
    private func inputCallback(_ target:Int,_ selector:String,_ sender:Int,
                               _ second:Int = 0,_ third:Int = 0,_ fourth:Int = 0) throws -> Int? {
        guard target != 0, let cls = classIDs[type(target)] else { return nil }
        let cmd = cpu.x[1], x5 = cpu.x[5]
        defer { cpu.x[1] = cmd; cpu.x[5] = x5 }
        guard let entry = try inheritedMethod(cls,selector,isClass:false) else { return nil }
        cpu.x[5] = fourth
        return try runBlockHelper(entry,target,registerSelector(selector),sender,second,third)
    }

    private func inputEvents(_ field:Int,_ mask:Int) throws {
        for target in textInput.targets[field] ?? [] where target.events & mask != 0 {
            try inputCallback(target.receiver,target.selector,field)
        }
    }

    private func transitionInput(_ owner:Int,begin:Bool,force:Bool = false) throws -> Bool {
        let bar = attributes[owner]?["inputKind"] == 2
        let delegate = attributes[owner]?["inputDelegate"] ?? 0
        let prefix = bar ? "searchBarText" : "textField"
        let event = begin ? "BeginEditing:" : "EndEditing:"
        if !force, let result = try inputCallback(delegate,prefix+"Should"+event,owner), result & 255 == 0 {
            return false
        }
        textInput.firstResponder = begin ? owner : 0
        if try begin || bar || inputCallback(delegate,"textFieldDidEndEditing:reason:",owner,0) == nil {
            try inputCallback(delegate,prefix+"Did"+event,owner)
        }
        try inputEvents(attributes[owner]?["searchTextField"] ?? owner,begin ? 1 << 16 : 1 << 18)
        return true
    }

    private func resignInput(_ owner:Int,force:Bool = false) throws -> Bool {
        guard owner != 0, owner == textInput.firstResponder, !textInput.changingFocus else { return false }
        textInput.changingFocus = true
        defer { textInput.changingFocus = false }
        return try transitionInput(owner,begin:false,force:force)
    }

    func focusGuestTextInput(_ id:Int) throws -> Bool {
        let owner = inputOwner(id)
        if attributes[owner]?["inputKind"] == nil {
            guard let kind = objects[owner], ["UITextField","UISearchTextField","UISearchBar"].contains(kind) else { return false }
            attributes[owner,default:[:]]["inputKind"] = kind == "UISearchBar" ? 2 : 1
        }
        guard (attributes[owner]?["controlState"] ?? 0) & 2 == 0, attributes[owner]?["interaction"] != 0,
              attributes[owner]?["setHidden:"] != 1 else { return false }
        if textInput.firstResponder == owner { return true }
        guard !textInput.changingFocus else { return false }
        textInput.changingFocus = true
        defer { textInput.changingFocus = false }
        if textInput.firstResponder != 0 {
            guard try transitionInput(textInput.firstResponder,begin:false) else { return false }
        }
        try updateInputLabel(owner)
        return try transitionInput(owner,begin:true)
    }

    @discardableResult
    func editGuestTextInput(_ operation:GuestTextEdit) throws -> Bool {
        let owner = textInput.firstResponder
        guard owner != 0 else { return false }
        if case .resign = operation { return try resignInput(owner) }
        guard !textInput.editing, (attributes[owner]?["controlState"] ?? 0) & 2 == 0 else { return false }
        textInput.editing = true
        defer { textInput.editing = false }
        let bar = attributes[owner]?["inputKind"] == 2
        let delegate = attributes[owner]?["inputDelegate"] ?? 0
        let field = attributes[owner]?["searchTextField"] ?? owner
        let old = inputString(owner)
        let value:String
        switch operation {
        case .replace(let replacement):
            guard !guestTextInputSecure else { return false }
            value = replacement
        case .insert(let suffix): value = old + suffix
        case .deleteBackward:
            guard !old.isEmpty else { return false }
            value = String(old.dropLast())
        case .submit:
            if bar {
                try inputCallback(delegate,"searchBarSearchButtonClicked:",owner)
                return true
            }
            if let ok = try inputCallback(delegate,"textFieldShouldReturn:",owner), ok & 255 == 0 { return false }
            try inputEvents(field,1 << 19)
            if textInput.firstResponder == owner { return try resignInput(owner) }
            return true
        case .resign: return false
        }
        guard value.utf16.count <= 8192, !value.contains(where:{ $0.isNewline }) else { return false }
        if value == old { return true }
        // Compute a contiguous replacement on character boundaries. The two
        // NSRange words in the delegate call count UTF-16 code units.
        let prefix = zip(old,value).prefix { $0.0 == $0.1 }.count
        let a = old.dropFirst(prefix), b = value.dropFirst(prefix)
        let suffix = zip(a.reversed(),b.reversed()).prefix { $0.0 == $0.1 }.count
        let replacement = try modelText(String(b.dropLast(suffix)))
        let selector = bar ? "searchBar:shouldChangeTextInRange:replacementText:" :
                             "textField:shouldChangeCharactersInRange:replacementString:"
        if let ok = try inputCallback(delegate,selector,owner,old.prefix(prefix).utf16.count,
                                      a.dropLast(suffix).utf16.count,replacement), ok & 255 == 0 { return false }
        guard owner == textInput.firstResponder, old == inputString(owner) else { return false }
        let string = try modelText(value)
        attributes[owner]?["text"] = string
        attributes[owner]?["attributedText"] = nil
        try updateInputLabel(owner)
        if bar { try inputCallback(delegate,"searchBar:textDidChange:",owner,string) }
        try inputEvents(field,1 << 17)
        return true
    }

    func textInputCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if selector == "endEditing:", textInput.firstResponder != 0, kind.hasPrefix("UI") {
            let owner = textInput.firstResponder
            var view = owner
            for _ in 0..<64 {
                if view == inputOwner(object) {
                    cpu.x[0] = try resignInput(owner,force:arg & 255 != 0) ? 1 : 0
                    return true
                }
                guard let parent = attributes[view]?["superview"] else { break }
                view = parent
            }
            cpu.x[0] = 0
            return true
        }
        guard kind == "UITextField" || kind == "UISearchTextField" || kind == "UISearchBar",
              objects[object] != nil else { return false }
        let owner = inputOwner(object)
        if attributes[owner]?["inputKind"] == nil {
            attributes[owner,default:[:]]["inputKind"] = kind == "UISearchBar" ? 2 : 1
        }
        switch selector {
        case "init","initWithFrame:":
            if selector == "initWithFrame:" { try storeViewFrame(object,kind:kind) }
            try updateInputLabel(owner)
            cpu.x[0] = object
        case "searchTextField" where kind == "UISearchBar":
            if let field = attributes[owner]?["searchTextField"] { cpu.x[0] = field }
            else {
                let field = try make("UISearchTextField")
                attributes[field] = ["inputBar":owner]
                attributes[owner]?["searchTextField"] = field
                cpu.x[0] = field
            }
        case "setDelegate:": attributes[object,default:[:]]["inputDelegate"] = arg
        case "delegate": cpu.x[0] = attributes[object]?["inputDelegate"] ?? 0
        case "setText:","setPlaceholder:","setAttributedText:","setAttributedPlaceholder:":
            let key = selector.contains("Placeholder") ? "placeholder" : "text"
            let value = try text(arg)
            guard value.utf16.count <= 8192 else { throw Stop("入力文字数の上限") }
            attributes[owner]?[key] = arg == 0 ? nil : try modelText(value)
            let styled = key == "text" ? "attributedText" : "attributedPlaceholder"
            attributes[owner]?[styled] = selector.contains("Attributed") && arg != 0 ? arg : nil
            try updateInputLabel(owner)
        case "text","placeholder","attributedText","attributedPlaceholder": cpu.x[0] = attributes[owner]?[selector] ?? 0
        case "hasText": cpu.x[0] = inputString(owner).isEmpty ? 0 : 1
        case "setSecureTextEntry:":
            attributes[owner]?["secureTextEntry"] = arg & 1
            try updateInputLabel(owner)
        case "isSecureTextEntry": cpu.x[0] = attributes[owner]?["secureTextEntry"] ?? 0
        case "setFont:","font","setTextColor:","textColor","setTextAlignment:","textAlignment":
            let handled = try foundation(selector,owner,"UILabel",arg)
            if selector == "setTextColor:" { try updateInputLabel(owner) }
            return handled
        case "isFirstResponder","isEditing": cpu.x[0] = textInput.firstResponder == owner ? 1 : 0
        case "canBecomeFirstResponder": cpu.x[0] = (attributes[owner]?["controlState"] ?? 0) & 2 == 0 ? 1 : 0
        case "canResignFirstResponder": cpu.x[0] = 1
        case "becomeFirstResponder": cpu.x[0] = try focusGuestTextInput(object) ? 1 : 0
        case "resignFirstResponder": cpu.x[0] = try resignInput(owner) ? 1 : 0
        case "insertText:","deleteBackward":
            guard textInput.firstResponder == owner else { cpu.x[0] = 0; return true }
            if selector == "deleteBackward" { try editGuestTextInput(.deleteBackward) }
            else {
                let value = try text(arg)
                try editGuestTextInput(value == "\n" || value == "\r" ? .submit : .insert(value))
            }
            cpu.x[0] = 0
        case "addTarget:action:forControlEvents:","removeTarget:action:forControlEvents:":
            let mask = cpu.x[4] & 0xf0000
            guard mask != 0 else { return false }
            let action = try cpu.x[3] == 0 ? nil : selectorName(cpu.x[3])
            var targets = textInput.targets[object] ?? []
            if selector.hasPrefix("remove") {
                for i in targets.indices where (arg == 0 || targets[i].receiver == arg) &&
                    (action == nil || targets[i].selector == action) { targets[i].events &= ~mask }
                targets.removeAll { $0.events == 0 }
            } else if let action {
                if let i = targets.firstIndex(where:{ $0.receiver == arg && $0.selector == action }) {
                    targets[i].events |= mask
                } else {
                    guard targets.count < 128 else { throw Stop("編集イベント登録数の上限") }
                    targets.append(.init(receiver:arg,selector:action,events:mask))
                }
            }
            textInput.targets[object] = targets
        case "sendActionsForControlEvents:": try inputEvents(object,arg)
        default: return false
        }
        return true
    }
}
