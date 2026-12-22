import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct DisplayPane: View {
    @Bindable var preferences: Preferences
    let windows: [UsageWindow]

    static let styleTitles: [(MenuBarStyle, String)] = [
        (.ring, "Live ring"), (.percent, "Percent"), (.bars, "Mini bars"), (.countdown, "Countdown"), (.icon, "Icon only"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Menu bar & island", lede: "The menu bar item, and the Dynamic Island that hugs the notch.")
            SettingsGroup(name: "Menu bar") {
                SettingRow(title: "Menu bar style") {
                    Picker("Menu bar style", selection: $preferences.menuBarStyle) {
                        ForEach(Self.styleTitles, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden().frame(width: 150)
                }
                let menuBar = SettingsCopy.windowChoice(stored: preferences.bindingWindow, windows: windows,
                                                        defaultCaption: SettingsCopy.menuBarWindowCaption)
                SettingRow(title: "Menu bar window", caption: menuBar.caption) {
                    windowPicker("Menu bar window", selection: Binding(get: { menuBar.selection }, set: { preferences.bindingWindow = $0 }))
                }
                SwitchRow(title: "Tint at thresholds", caption: "Colours the menu bar item amber and red near a limit.",
                          isOn: $preferences.tintAtThresholds)
            }
            SettingsGroup(name: "Dynamic Island") {
                SwitchRow(title: "Show Dynamic Island",
                          caption: "Sits around the notch. Hover to see the details; move away and it rolls back up. On a display without a notch it floats as a small pill at the top.",
                          isOn: $preferences.showIsland)
                let island = SettingsCopy.windowChoice(stored: preferences.islandWindow, windows: windows,
                                                       defaultCaption: SettingsCopy.islandMeterCaption)
                SettingRow(title: "Island meter", caption: island.caption) {
                    windowPicker("Island meter", selection: Binding(get: { island.selection }, set: { preferences.islandWindow = $0 }))
                }
                SwitchRow(title: "Hide over fullscreen apps", caption: "Keeps the island out of the way of video and presentations.",
                          isOn: $preferences.hideOverFullscreen)
                SwitchRow(title: "Expand on hover", caption: "Otherwise click to expand.", isOn: $preferences.expandOnHover)
                SwitchRow(title: "Pulse near limits",
                          caption: "A soft amber glow near a limit, red from 90%. Off automatically under Reduce Motion.",
                          isOn: $preferences.pulse)
            }
        }
    }

    /// Auto plus every window the account reports. A stored window that is no longer reported shows as Auto.
    private func windowPicker(_ name: String, selection: Binding<String?>) -> some View {
        Picker(name, selection: selection) {
            Text("Auto").tag(String?.none)
            ForEach(windows) { Text($0.label).tag(String?.some($0.id)) }
        }.labelsHidden().frame(width: 150)
    }
}
