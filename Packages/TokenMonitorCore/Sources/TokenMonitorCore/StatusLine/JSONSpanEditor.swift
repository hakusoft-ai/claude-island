import Foundation

/// Edits ONE top-level member of a JSON object as text, leaving every other byte untouched.
/// That is what lets the status-line feed uninstall restore `~/.claude/settings.json` exactly.
public enum JSONSpanEditor {
    public struct Member: Equatable, Sendable {
        public let key: String
        public let memberStart: Int   // UTF-8 offset of the key's opening quote
        public let valueRange: Range<Int>
    }

    /// Members of the top-level object, or nil when the text is not exactly one valid JSON object
    /// (strict `JSONSerialization` check as well as the scan), when anything but whitespace follows
    /// it, or when a top-level key repeats (which copy Claude Code honours is not ours to guess).
    /// nil means "refuse": callers never write.
    public static func members(of text: String) -> [Member]? {
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any] else { return nil }
        var scanner = Scanner(bytes: Array(text.utf8))
        guard let list = scanner.topLevelMembers() else { return nil }
        scanner.skipSpace()
        guard scanner.index == scanner.bytes.count, Set(list.map(\.key)).count == list.count else { return nil }
        return list
    }

    public static func valueText(ofKey key: String, in text: String) -> String? {
        guard let member = members(of: text)?.first(where: { $0.key == key }) else { return nil }
        return slice(text, member.valueRange)
    }

    /// Replaces the value if the key exists; otherwise inserts `"key": value` as the first member.
    /// Returns the new text and the exact inserted fragment (nil when replaced in place).
    public static func settingValue(ofKey key: String, to value: String, in text: String) -> (text: String, inserted: String?)? {
        guard let list = members(of: text) else { return nil }
        let bytes = Array(text.utf8)
        if let member = list.first(where: { $0.key == key }) {
            let out = bytes[..<member.valueRange.lowerBound] + Array(value.utf8) + bytes[member.valueRange.upperBound...]
            return validated(String(decoding: out, as: UTF8.self), inserted: nil)
        }
        guard let open = bytes.firstIndex(of: UInt8(ascii: "{")) else { return nil }
        let fragment = "\n  \"\(key)\": \(value)" + (list.isEmpty ? "\n" : ",")
        let out = bytes[...open] + Array(fragment.utf8) + bytes[(open + 1)...]
        return validated(String(decoding: out, as: UTF8.self), inserted: fragment)
    }

    /// Removes the member and its separating comma, leaving every other byte as it was.
    /// nil when the text is not a valid object, the key is absent, or the result would not be valid.
    public static func removingMember(ofKey key: String, in text: String) -> String? {
        guard let list = members(of: text), let index = list.firstIndex(where: { $0.key == key }) else { return nil }
        let bytes = Array(text.utf8)
        let member = list[index]
        let range: Range<Int>
        if index + 1 < list.count {
            range = member.memberStart..<list[index + 1].memberStart
        } else if index > 0 {
            range = list[index - 1].valueRange.upperBound..<member.valueRange.upperBound
        } else {
            range = member.memberStart..<member.valueRange.upperBound
        }
        let out = String(decoding: bytes[..<range.lowerBound] + bytes[range.upperBound...], as: UTF8.self)
        return members(of: out) == nil ? nil : out
    }

    /// The edit must itself be a valid object with the same keys; otherwise refuse.
    static func validated(_ text: String, inserted: String?) -> (text: String, inserted: String?)? {
        members(of: text) == nil ? nil : (text, inserted)
    }

    static func slice(_ text: String, _ range: Range<Int>) -> String {
        String(decoding: Array(text.utf8)[range], as: UTF8.self)
    }

    struct Scanner {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func topLevelMembers() -> [Member]? {
            skipSpace()
            guard take(UInt8(ascii: "{")) else { return nil }
            var result: [Member] = []
            skipSpace()
            if take(UInt8(ascii: "}")) { return result }
            while index < bytes.count {
                skipSpace()
                let start = index
                guard let key = readString() else { return nil }
                skipSpace()
                guard take(UInt8(ascii: ":")) else { return nil }
                skipSpace()
                let valueStart = index
                guard skipValue() else { return nil }
                result.append(Member(key: key, memberStart: start, valueRange: valueStart..<index))
                skipSpace()
                if take(UInt8(ascii: ",")) { continue }
                return take(UInt8(ascii: "}")) ? result : nil
            }
            return nil
        }

        mutating func skipSpace() {
            while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
        }

        mutating func take(_ byte: UInt8) -> Bool {
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }

        mutating func readString() -> String? {
            let start = index
            guard skipString() else { return nil }
            let raw = Data(bytes[start..<index])
            return (try? JSONSerialization.jsonObject(with: raw, options: .fragmentsAllowed)) as? String
        }

        mutating func skipString() -> Bool {
            guard take(UInt8(ascii: "\"")) else { return false }
            while index < bytes.count {
                let byte = bytes[index]
                index += byte == UInt8(ascii: "\\") ? 2 : 1
                if byte == UInt8(ascii: "\"") { return true }
            }
            return false
        }

        mutating func skipValue() -> Bool {
            guard index < bytes.count else { return false }
            switch bytes[index] {
            case UInt8(ascii: "\""):
                return skipString()
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                return skipContainer()
            default:
                let stops: Set<UInt8> = [44, 125, 93, 9, 10, 13, 32]  // , } ] whitespace
                let start = index
                while index < bytes.count, !stops.contains(bytes[index]) { index += 1 }
                return index > start
            }
        }

        mutating func skipContainer() -> Bool {
            var depth = 0
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\""):
                    guard skipString() else { return false }
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { index += 1; return true }
                default:
                    break
                }
                index += 1
            }
            return false
        }
    }
}
