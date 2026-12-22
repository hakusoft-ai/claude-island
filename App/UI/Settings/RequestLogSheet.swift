import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct RequestLogSheet: View {
    let log: [RequestRecord]
    let close: () -> Void
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Request log").font(.headline)
            if log.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(SettingsCopy.noRequestsTitle).font(Theme.label).foregroundStyle(Theme.ink)
                    Text(SettingsCopy.noRequestsDetail).font(Theme.caption).foregroundStyle(Theme.ink2)
                }
                .frame(width: 560, height: 320, alignment: .center)
            } else {
                // Rows are keyed by position: `at` is stored to the second, so two requests in one second share it (D-72).
                List(Array(log.reversed().enumerated()), id: \.offset) { _, record in
                    Text("\(record.at.formatted(date: .abbreviated, time: .shortened))  \(record.trigger.rawValue)  \(record.status.map(String.init) ?? "–")  \(record.retryAfter.map { "Retry-After \($0)" } ?? "")")
                        .font(Theme.mono(11))
                }
                .frame(width: 560, height: 320)
            }
            if let exportError { Text(exportError).font(Theme.caption).foregroundStyle(Theme.crit) }
            HStack {
                Button("Export CSV…", action: export).disabled(log.isEmpty)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "claude-token-monitor-requests.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try RequestLogCSV.make(log).write(to: url, atomically: true, encoding: .utf8)
            exportError = nil
        } catch {
            exportError = SettingsCopy.exportFailure(fileName: url.lastPathComponent, error: error)
        }
    }
}
