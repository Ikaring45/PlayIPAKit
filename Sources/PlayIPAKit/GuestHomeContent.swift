import Foundation

/// A signed-out home tab can contain a search entry and a feed prompt.
/// Only read those renderers. Other sections may contain actual video rows.
struct GuestHomeContent: Equatable, Sendable {
    let searchPrompt:String
    let heading:String
    let message:String

    static func parse(_ data:Data) -> GuestHomeContent? {
        guard !data.isEmpty, data.count <= 2 * 1024 * 1024 else { return nil }
        do {
            let root = Message(bytes:Array(data)[...])
            let tab = try root.single([9,58173949,1,58174010])
            guard try tab.text([11]) == "FEwhat_to_watch" else { return nil }
            let sections = try tab.single([4,49399797]).values(1)
            guard sections.count == 2 else { return nil }
            let element = [50195462,1,153515154,172660663,1,168777401,5]
            let search = try sections[0].single(element + [413471385,1,451459602])
            let prompt = try sections[1].single(element + [364429200,2])
            return try GuestHomeContent(searchPrompt:search.text([2]), heading:prompt.text([4,1]),
                                        message:prompt.text([5,1]))
        } catch { return nil }
    }

    private enum Invalid:Error { case wire }

    // Each lookup scans the entire enclosing message, even after a match.
    // Paths are fixed by the caller. No recursive traversal of unknown data.
    private struct Message {
        let bytes:ArraySlice<UInt8>

        func values(_ field:Int) throws -> [Message] {
            var rest = bytes
            func varint() throws -> UInt64 {
                var n:UInt64 = 0
                for shift in stride(from:0,through:63,by:7) {
                    guard let b = rest.popFirst(), shift < 63 || b <= 1 else { throw Invalid.wire }
                    n |= UInt64(b & 127) << shift
                    if b < 128 {
                        guard shift == 0 || b != 0 else { throw Invalid.wire }
                        return n
                    }
                }
                throw Invalid.wire
            }

            var matches = [Message](), count = 0
            while !rest.isEmpty {
                count += 1
                guard count <= 512 else { throw Invalid.wire }
                let key = try varint()
                guard key >= 8, key <= UInt32.max else { throw Invalid.wire }
                let wire = key & 7, wanted = Int(key >> 3) == field
                guard !wanted || wire == 2 else { throw Invalid.wire }
                let length:Int
                switch wire {
                case 0: _ = try varint(); continue
                case 1: length = 8
                case 2:
                    guard let n = Int(exactly:try varint()) else { throw Invalid.wire }
                    length = n
                case 5: length = 4
                default: throw Invalid.wire
                }
                guard length <= rest.count else { throw Invalid.wire }
                if wanted {
                    guard matches.count < 2 else { throw Invalid.wire }
                    matches.append(Message(bytes:rest.prefix(length)))
                }
                rest = rest.dropFirst(length)
            }
            return matches
        }

        func single(_ path:[Int]) throws -> Message {
            var value = self
            for field in path {
                let matches = try value.values(field)
                guard matches.count == 1 else { throw Invalid.wire }
                value = matches[0]
            }
            return value
        }

        func text(_ path:[Int]) throws -> String {
            let raw = try single(path).bytes
            guard (1...2048).contains(raw.count), let value = String(bytes:raw,encoding:.utf8),
                  !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !value.unicodeScalars.contains(where:{ $0.value < 32 && $0.value != 10 }) else {
                throw Invalid.wire
            }
            return value
        }
    }
}
