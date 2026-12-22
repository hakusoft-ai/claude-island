import AppKit
import Charts
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Step 9 (P57, §7.2 row 25): per-window chart with reset boundaries, export CSV, clear.
struct HistoryPane: View {
    let context: SettingsContext
    @Bindable var preferences: Preferences
    @State private var windowId = ""
    @State private var samples: [HistorySample] = []
    @State private var readFailed = false
    @State private var exportError: String?
    @State private var clearError: String?
    @State private var confirmClear = false

    private var account: String? { context.env.store.snapshot?.accountId }
    private var windows: [UsageWindow] { context.env.store.snapshot?.windows ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "History", lede: "Each update adds one point per window, kept on this Mac only.")
            SettingsGroup(name: "Usage over time") {
                SettingRow(title: "Window", caption: nil) {
                    Picker("Window", selection: $windowId) { ForEach(windows) { Text($0.label).tag($0.id) } }.labelsHidden().frame(width: 180)
                }
                SettingsBlock { chart }
            }
            SettingsGroup(name: "Storage") {
                // Turning it off stops recording only; what is stored still shows and exports (D-70).
                SwitchRow(title: "Keep history", caption: SettingsCopy.keepHistoryCaption(keep: preferences.keepHistory, stored: samples.count),
                          isOn: $preferences.keepHistory)
                SettingRow(title: "Export CSV", caption: exportError ?? "One row per sample, per window.",
                           captionColour: exportError == nil ? Theme.ink3 : Theme.crit) {
                    Button("Export…", action: export).buttonStyle(GhostButtonStyle()).disabled(account == nil)
                }
                SettingRow(title: "Clear history", caption: clearError ?? "Removes stored samples for this account.",
                           captionColour: clearError == nil ? Theme.ink3 : Theme.crit) {
                    Button("Clear…") { confirmClear = true }.buttonStyle(GhostButtonStyle(tint: Theme.crit)).disabled(account == nil)
                }
            }
        }
        .onAppear(perform: load)
        .confirmationDialog("Clear all history for this account?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                if let account {
                    do {
                        try context.env.history.clear(accountId: account)
                        try context.env.creditHistory.clear(accountId: account)
                        context.env.credits.clear()
                        clearError = nil
                    } catch {
                        clearError = SettingsCopy.clearFailure(error)
                    }
                }
                load()
            }
        }
    }

    @ViewBuilder private var chart: some View {
        let shown = samples.filter { $0.windowId == windowId }
        if readFailed {
            let panel = SettingsCopy.historyPanel(for: .failure(CocoaError(.fileReadUnknown)))
            if case .unreadable(let title, let detail) = panel {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(Theme.label).foregroundStyle(Theme.ink)
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.ink2)
                    if let account {
                        Button("Show file in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([context.env.history.fileURL(account)])
                        }
                        .buttonStyle(GhostButtonStyle())
                    }
                }
            }
        } else if shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("History starts with your first update").font(Theme.label).foregroundStyle(Theme.ink)
                Text("Each update adds one point per window. Nothing is sent anywhere.").font(Theme.caption).foregroundStyle(Theme.ink2)
            }
        } else {
            Chart {
                ForEach(shown, id: \.ts) {
                    LineMark(x: .value("Time", $0.ts), y: .value("Used", min($0.usedPercent, 110))).foregroundStyle(Theme.series(for: windowId))
                }
                ForEach(Array(Set(shown.compactMap(\.resetsAt))).sorted(), id: \.self) { reset in
                    RuleMark(x: .value("Reset", reset)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Theme.ink4)
                }
                RuleMark(y: .value("Limit", 100)).foregroundStyle(Theme.crit.opacity(0.5))
            }
            .chartYScale(domain: 0...110)
            .frame(height: 220)
        }
    }

    private func load() {
        if windowId.isEmpty { windowId = windows.first?.id ?? "" }
        guard !context.demoHistoryEmpty, let account else { samples = []; readFailed = false; return }
        switch SettingsCopy.historyPanel(for: context.env.history.loadResult(accountId: account)) {
        case .samples(let loaded): samples = loaded; readFailed = false
        case .empty: samples = []; readFailed = false
        case .unreadable: samples = []; readFailed = true
        }
    }

    private func export() {
        guard let account else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "claude-usage-history.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try context.env.history.exportCSV(accountId: account).write(to: url, atomically: true, encoding: .utf8)
            exportError = nil
        } catch {
            exportError = SettingsCopy.exportFailure(fileName: url.lastPathComponent, error: error)
        }
    }
}
