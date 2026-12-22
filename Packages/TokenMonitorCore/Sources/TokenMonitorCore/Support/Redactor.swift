import Foundation

/// Applied to every debug-log line, diagnostics report and saved response body.
public enum Redactor {
    static let patterns: [(String, String)] = [
        (#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer <redacted>"),
        (#"sk-ant-[A-Za-z0-9_-]+"#, "sk-ant-<redacted>"),
        (#"(?i)"(access_?token|refresh_?token|accessToken|refreshToken)"\s*:\s*"[^"]*""#, "\"$1\":\"<redacted>\""),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
        (#"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#, "<uuid>"),
    ]

    public static func redact(_ text: String) -> String {
        patterns.reduce(text) { partial, rule in
            partial.replacingOccurrences(of: rule.0, with: rule.1, options: .regularExpression)
        }
    }
}
