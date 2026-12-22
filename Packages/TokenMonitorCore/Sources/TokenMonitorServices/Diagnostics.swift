import Foundation
import TokenMonitorCore

/// "Copy diagnostics": a redacted report for a bug report. Tokens, emails and account UUIDs are
/// stripped by `Redactor`; the response body is included redacted and truncated.
public enum Diagnostics {
    public static func report(
        version: String, phase: UsagePhase, snapshot: UsageSnapshot?, lastBody: Data?, log: [RequestRecord], now: Date
    ) -> String {
        var lines = [
            "Claude Island \(version)",
            "Generated: \(now.formatted(.iso8601))",
            "Phase: \(phase)",
            "Windows: \(snapshot?.windows.map { "\($0.id)=\($0.usedPercent)" }.joined(separator: " ") ?? "none")",
            "Warnings: \(snapshot?.schemaWarnings.joined(separator: "; ") ?? "none")",
            "Requests (last 10):",
        ]
        lines += log.suffix(10).map { record in
            "  \(record.at.formatted(.iso8601)) \(record.trigger.rawValue) \(record.status.map(String.init) ?? "-") retry-after=\(record.retryAfter ?? "-") \(record.outcome ?? "")"
        }
        if let lastBody {
            lines.append("Last response (redacted, first 2 KB):")
            lines.append(String(decoding: lastBody.prefix(2048), as: UTF8.self))
        }
        return Redactor.redact(lines.joined(separator: "\n"))
    }
}
