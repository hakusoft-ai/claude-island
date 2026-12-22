import SwiftUI
import TokenMonitorServices

struct AppearancePane: View {
    @Bindable var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Appearance")
            HStack(spacing: 20) {
                ForEach(Preferences.Appearance.allCases, id: \.self) { mode in
                    let selected = preferences.appearance == mode
                    Button { preferences.appearance = mode } label: {
                        VStack(spacing: 10) {
                            AppearanceSwatch(mode: mode)
                                .frame(height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .padding(4)
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .stroke(selected ? Theme.plot : .clear, lineWidth: 2.5))
                            Text(mode.rawValue.capitalized).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(selected ? Theme.signal : Theme.ink2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 16)
            .settingsAnchor("Appearance")

            SettingsGroup(name: "Popover") {
                SettingRow(title: "Meter style", anchor: "Popover style") {
                    SegmentedControl(selection: $preferences.popoverStyle,
                                     options: [(.pace, "Pace"), (.bars, "Bars"), (.rings, "Rings")], label: "Meter style")
                }
                SettingRow(title: "Show", caption: "The pace chart always plots usage.", anchor: "Show used or remaining") {
                    SegmentedControl(selection: $preferences.showRemaining,
                                     options: [(false, "Used"), (true, "Remaining")], label: "Show usage")
                }
            }
            SettingsGroup(name: "Desktop") {
                SwitchRow(title: "Show Dynamic Island", caption: "Keep usage and reset times at the top of the screen.",
                          isOn: $preferences.showIsland)
                SettingRow(title: "Menu bar readout") {
                    Picker("Menu bar readout", selection: $preferences.menuBarStyle) {
                        ForEach(DisplayPane.styleTitles, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden().frame(width: 156)
                }
            }
        }
    }
}

private struct AppearanceSwatch: View {
    let mode: Preferences.Appearance

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for dark in [false, true] {
                if mode != .system && dark != (mode == .dark) { continue }
                var layer = context
                if mode == .system {
                    layer.clip(to: Path(CGRect(x: dark ? w / 2 : 0, y: 0, width: w / 2, height: h)))
                }
                func ink(_ light: UInt32, _ night: UInt32) -> Color {
                    Color(nsColor: NSColor(hex: dark ? night : light))
                }
                let sky = Gradient(colors: [ink(0x96C5D7, 0x121D43), ink(0xFFCE97, 0x9F7996), ink(0x54989F, 0x314878)])
                layer.fill(Path(CGRect(origin: .zero, size: size)),
                           with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                layer.fill(Path(ellipseIn: CGRect(x: w * 0.2, y: h * 0.21, width: 26, height: 26)),
                           with: .color(ink(0xFFFBD9, 0xFFFFEC)))
                var ridge = Path()
                ridge.addLines([(0.0, 0.38), (0.27, 0.69), (0.44, 0.53), (0.58, 0.60), (1, 0.24), (1, 0.76), (0, 0.76)]
                    .map { CGPoint(x: w * $0.0, y: h * $0.1) })
                layer.fill(ridge, with: .color(ink(0x24586A, 0x182749)))
                let box = CGRect(x: w * (mode == .system ? 0.22 : 0.47), y: h * 0.16,
                                 width: w * (mode == .system ? 0.56 : 0.44), height: h * 0.69)
                layer.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(ink(0xFFFFFF, 0x162233).opacity(0.96)))
                for i in 0..<3 {
                    let line = CGRect(x: box.minX + 8, y: box.minY + 14 + CGFloat(i) * 14,
                                      width: (box.width - 16) * (i == 0 ? 0.65 : 1), height: i == 0 ? 6 : 3)
                    layer.fill(Path(line), with: .color(i == 0 ? ink(0x19978D, 0x57DBC3) : Color.gray.opacity(0.6)))
                }
            }
        }.accessibilityHidden(true)
    }
}
