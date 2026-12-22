import Foundation
import Testing
@testable import TokenMonitorCore

/// Round 4 (A concern 1): hostile-but-valid settings files round-trip byte for byte; anything the
/// scanner cannot prove is refused (nil), so the installer never writes.
@Suite("JSONSpanEditor stress")
struct JSONSpanEditorStressTests {
    static let wrapper = #"{"type": "command", "command": "'/x/statusline-feed.sh'"}"#

    @Test(arguments: [
        #"{"a": "quote \" and backslash \\", "statusLine": {"type": "command", "command": "echo \"}\" \\\\"}}"#,
        "{\r\n  \"model\": \"opus\",\r\n  \"statusLine\": {\"type\": \"command\", \"command\": \"x\"}\r\n}\r\n",
        #"{"hooks": {"a": [1, {"b": "}]"}], "c": {"d": {"e": "{"}}}, "statusLine": {"type": "command", "command": "y"}}"#,
        #"{"statusLine":{"type":"command","command":"z"}}"#,
        "{\"model\": \"opus\", \"statusLine\": {\"type\": \"command\", \"command\": \"no newline at end\"}}",
        #"{"unicode": "é ✓ 🙂", "statusLine": {"type": "command", "command": "w"}}"#,
    ])
    func replaceAndRestoreIsByteExact(_ original: String) throws {
        let previous = try #require(JSONSpanEditor.valueText(ofKey: "statusLine", in: original))
        let installed = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: original))
        #expect(JSONSpanEditor.valueText(ofKey: "statusLine", in: installed.text) == Self.wrapper)
        let restored = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: previous, in: installed.text))
        #expect(Data(restored.text.utf8) == Data(original.utf8))
    }

    @Test(arguments: ["{}", "{ }", "{\n}\n", #"{"model": "opus"}"#, "{\"model\": \"opus\"}\r\n"])
    func insertAndRemoveIsByteExact(_ original: String) throws {
        let installed = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: original))
        let fragment = try #require(installed.inserted)
        #expect((try? JSONSerialization.jsonObject(with: Data(installed.text.utf8))) != nil)
        #expect(installed.text.replacingOccurrences(of: fragment, with: "") == original)
    }

    @Test(arguments: [
        "\u{FEFF}{\"statusLine\": 1}",                         // BOM: refused, not guessed
        #"{"statusLine": 1, "statusLine": 2}"#,                // duplicate top-level key
        #"{"a": 1} {"b": 2}"#,                                 // trailing content
        #"{"a": tru}"#,                                        // invalid scalar
        #"{"a": "unterminated}"#,
        #"{"a": [1, 2}"#,
        "[]", "", "null",
    ])
    func unprovableTextIsRefused(_ text: String) {
        #expect(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: text) == nil)
    }

    @Test func invalidReplacementValueIsRefused() {
        #expect(JSONSpanEditor.settingValue(ofKey: "statusLine", to: "{broken", in: #"{"statusLine": 1}"#) == nil)
    }
}
