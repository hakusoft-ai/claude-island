import SwiftUI
import TokenMonitorCore

/// "How live should it feel?": five preset tiles (approved mockup, variant C). Redraw speed only;
/// the Anthropic cadence is separate. Dimmed and disabled while the live feed is off.
struct LiveSpeedPicker: View {
    @Binding var selection: LiveSpeed
    let enabled: Bool
    /// "every 60 min": the Anthropic cadence in effect (D-39).
    var cadence = "on your Refresh schedule"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("How live should it feel?").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                Text("Redraws only, from the free live feed. Anthropic is still checked \(cadence).")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 4)
            HStack(alignment: .top, spacing: 8) {
                ForEach(LiveSpeed.allCases, id: \.self) { speed in
                    LiveSpeedTile(speed: speed, selected: speed == selection) { selection = speed }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .opacity(enabled ? 1 : 0.45)
            .disabled(!enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .settingsAnchor("How live should it feel?")
    }
}

struct LiveSpeedTile: View {
    let speed: LiveSpeed
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                Text(speed.figure).font(Theme.mono(15, weight: .medium)).foregroundStyle(Theme.ink)
                Text(speed.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).padding(.top, 2)
                Text(speed.blurb).font(.system(size: 10.5)).foregroundStyle(Theme.ink3).lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                Spacer(minLength: 8)
                ActivityMeter(lit: speed.activityBars)
            }
            .padding(EdgeInsets(top: 10, leading: 10, bottom: 9, trailing: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.signal : Theme.line, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.signalWash : .clear, lineWidth: 6))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(speed.name), every \(speed.figure). \(speed.blurb)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Seven bars; the lit count is how often the app redraws.
struct ActivityMeter: View {
    let lit: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1).fill(Theme.signal)
                    .frame(height: index < lit ? 10 : 1.8)
                    .opacity(index < lit ? 0.85 : 0.15)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 10, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
