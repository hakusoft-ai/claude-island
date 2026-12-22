import AppKit
import SwiftUI
import TokenMonitorServices

/// "Claude Island 0.2.0 is available" strip above the popover footer (mockup `updates.html` `.upd`).
struct UpdateRow: View {
    let title: String
    let subtitle: String
    let whatsNew: () -> Void
    var button: (title: String, run: () -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.signal).frame(width: 7, height: 7).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                HStack(spacing: 0) {
                    Text("\(subtitle) · ").foregroundStyle(Theme.ink3)
                    Button("What's new", action: whatsNew).buttonStyle(.plain).foregroundStyle(Theme.signal)
                }
                .font(Theme.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let button { Button(button.title, action: button.run).buttonStyle(GhostButtonStyle(tint: Theme.signal)) }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.signal.opacity(0.10)))
        .padding(.horizontal, 12).padding(.top, 10)
        .accessibilityElement(children: .contain)
    }
}

/// The popover's update rows: found or downloaded (with a button), or the one-time "Updated to" note.
struct UpdateRows: View {
    let updates: UpdateController

    var body: some View {
        if let row = UpdateCopy.popoverRow(phase: updates.phase, current: updates.current) {
            UpdateRow(title: row.title, subtitle: row.subtitle, whatsNew: whatsNew,
                      button: UpdateCopy.popoverRowButton(phase: updates.phase).map { ($0, act) })
        } else if let version = updates.justUpdated {
            let row = UpdateCopy.updatedRow(version: version)
            UpdateRow(title: row.title, subtitle: row.subtitle,
                      whatsNew: { NSWorkspace.shared.open(UpdateCopy.releaseNotesURL(version: version)) })
        }
    }

    private func act() {
        if case .ready = updates.phase { updates.restartNow() } else { updates.showUpdate() }
    }

    private func whatsNew() {
        if case .ready(let version) = updates.phase { NSWorkspace.shared.open(UpdateCopy.releaseNotesURL(version: version)) }
        else { updates.showUpdate() }
    }
}
