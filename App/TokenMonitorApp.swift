import SwiftUI

/// Menu-bar-only app (LSUIElement). Everything is built by `AppDelegate`; the Settings scene is
/// hosted in our own window so it can carry the sidebar + search from the mockup.
@main
struct TokenMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // D-29: the app menu's Settings… (⌘,) opens the real Settings window, never an empty scene.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.openSettingsFromMenu() }.keyboardShortcut(",")
                }
            }
    }
}
