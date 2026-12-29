import Foundation

extension UIKitGuest {
    // Positions and ranges belong to one editable document. Their offsets
    // count UTF-16 code units, including when the guest uses a search field.
    private func inputPosition(_ owner:Int,_ offset:Int) throws -> Int {
        let position = try make("UITextPosition")
        attributes[position] = ["textOwner":owner,"utf16Offset":offset]
        return position
    }

    private func inputRange(_ owner:Int,_ a:Int,_ b:Int) throws -> Int {
        let range = try make("UITextRange")
        attributes[range] = ["textOwner":owner,"start":min(a,b),"end":max(a,b)]
        return range
    }

    func textRangeCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UITextPosition" || kind == "UITextRange" {
            guard let fields = attributes[object], let owner = fields["textOwner"] else { return false }
            if selector == "copy" || selector == "copyWithZone:" { cpu.x[0] = object; return true }
            guard kind == "UITextRange", let first = fields["start"], let last = fields["end"] else { return false }
            let length = inputString(owner).utf16.count
            let lower = min(first,length), upper = min(last,length)
            switch selector {
            case "start","end":
                cpu.x[0] = try inputPosition(owner,selector == "start" ? lower : upper)
            case "isEmpty": cpu.x[0] = lower == upper ? 1 : 0
            default: return false
            }
            return true
        }
        guard kind == "UITextField" || kind == "UISearchTextField" || kind == "UISearchBar",
              objects[object] != nil else { return false }
        let owner = inputOwner(object)
        let value = inputString(owner), length = value.utf16.count
        // A position saved before a shorter text assignment can no longer
        // address the removed suffix. Never reuse it for a different field.
        func clipped(_ n:Int) -> Int { min(length,max(0,n)) }
        func position(_ id:Int) throws -> Int {
            guard objects[id] == "UITextPosition", let fields = attributes[id],
                  fields["textOwner"] == owner, let offset = fields["utf16Offset"] else {
                throw Stop("入力欄の文字位置が不正です")
            }
            return clipped(offset)
        }
        func range(_ id:Int) throws -> Range<Int> {
            guard objects[id] == "UITextRange", let fields = attributes[id],
                  fields["textOwner"] == owner, let a = fields["start"], let b = fields["end"], a <= b else {
                throw Stop("入力欄の選択範囲が不正です")
            }
            return clipped(a)..<clipped(b)
        }
        switch selector {
        case "beginningOfDocument","endOfDocument":
            cpu.x[0] = try inputPosition(owner,selector == "beginningOfDocument" ? 0 : length)
        case "positionFromPosition:offset:":
            let start = try position(arg), delta = cpu.x[3]
            guard delta >= -start, delta <= length-start else { cpu.x[0] = 0; return true }
            cpu.x[0] = try inputPosition(owner,start+delta)
        case "offsetFromPosition:toPosition:","comparePosition:toPosition:":
            let a = try position(arg), b = try position(cpu.x[3])
            cpu.x[0] = selector == "comparePosition:toPosition:" ? (a-b).signum() : b-a
        case "textRangeFromPosition:toPosition:":
            cpu.x[0] = try inputRange(owner,position(arg),position(cpu.x[3]))
        case "selectedTextRange":
            let a = clipped(attributes[owner]?["selectionStart"] ?? length)
            let b = clipped(attributes[owner]?["selectionEnd"] ?? length)
            cpu.x[0] = try inputRange(owner,a,b)
        case "setSelectedTextRange:":
            let selection = try arg == 0 ? length..<length : range(arg)
            attributes[owner,default:[:]]["selectionStart"] = selection.lowerBound
            attributes[owner,default:[:]]["selectionEnd"] = selection.upperBound
            cpu.x[0] = 0
        case "textInRange:":
            let selection = try range(arg)
            let units = value.utf16.dropFirst(selection.lowerBound).prefix(selection.count)
            if let first = units.first, let last = units.last,
               (0xdc00...0xdfff).contains(first) || (0xd800...0xdbff).contains(last) {
                cpu.x[0] = 0
            } else { cpu.x[0] = try modelText(String(decoding:units,as:UTF16.self)) }
        default: return false
        }
        return true
    }
}
