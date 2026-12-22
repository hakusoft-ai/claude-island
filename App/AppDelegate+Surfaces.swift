import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// The seam for the DynamicNotchKit fallback if the 3-day / 600-line box is exceeded (Step 7).
@MainActor protocol NotchPresenter: AnyObject {
    func start()
    func update()
    func forceDemo(variant: String)
}

/// Windows and panels the composition root opens. Step 4 ships this file with empty bodies;
/// Steps 5, 6 and 7 each replace one body, so the app builds after every step.
extension AppDelegate {
    func makeNotch(_ env: AppEnvironment) -> NotchPresenter? {
        let controller = NotchController(store: env.store, monitor: env.liveMonitor, preferences: preferences, now: env.now, credits: env.credits, codex: env.codex) { [weak self] in self?.statusItem?.show() }
        controller.onExpandedChange = { [weak self] open in self?.updates?.surface(.notch, open: open) }
        // D-24: the island's own buttons (Sign in, Install, Reconnect, Re-authenticate) run the same actions as the popover.
        let actions = makeActions(env)
        controller.onAction = { action in
            switch action {
            case .install: actions.install()
            case .locate: actions.locate()
            case .signIn: actions.signIn()
            case .reconnect: actions.reconnect()
            case .tryAgain: actions.tryAgain()
            case .relaunch: actions.relaunch()
            case .copyDiagnostics: actions.copyDiagnostics()
            case .dismiss: actions.dismissNotice()
            }
        }
        return controller
    }

    func showOnboarding(_ env: AppEnvironment, demoState: SignInFlow.State? = nil) {
        // D-35: one Sign in window; a second request brings the open one forward.
        if demoState == nil, let open = onboardingWindow, open.window?.isVisible == true {
            open.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        if demoState == nil { signIn?.reset() }   // D-09: a new sign-in never opens on the last result
        let view = OnboardingView(
            store: env.store, flow: signIn, claudePath: env.claudePath, actions: makeActions(env), demoState: demoState
        ) { [weak self] in
            self?.onboardingWindow?.close()
            env.scheduler.start()
        }
        onboardingWindow = OnboardingWindowController(root: view)
        onboardingWindow?.window?.appearance = preferences.appearance.override
        onboardingWindow?.present()
        if demoState == nil, let window = onboardingWindow?.window {
            updates?.surface(.signIn, open: true)
            Task { @MainActor [weak self] in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: window) { break }
                self?.updates?.surface(.signIn, open: false)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSettings(_ env: AppEnvironment, section: SettingsSection, query: String, demoHistoryEmpty: Bool = false) {
        let configDir = env.configDir.isEmpty
            ? IdentityParser.configDir(env: ProcessInfo.processInfo.environment, home: NSHomeDirectory()) : env.configDir
        let context = SettingsContext(env: env, preferences: preferences, actions: makeActions(env),
                                      updates: updates, configDir: configDir, demoHistoryEmpty: demoHistoryEmpty)
        let popoverFrame = statusItem?.pinForSettings()    // D-33: the popover stays up while Settings is open
        if let open = settingsWindow, open.window?.isVisible == true {
            open.show(section: section, query: query)    // D-34: reuse the open window, on the requested section
            open.window?.makeKeyAndOrderFront(nil)
        } else {
            let controller = SettingsWindowController(context: context, section: section, query: query)
            settingsWindow = controller
            controller.window?.delegate = self
            controller.window?.appearance = preferences.appearance.override
            controller.present(besidePopover: popoverFrame)
        }
        updates?.surface(.settings, open: true)
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == settingsWindow?.window else { return }
        statusItem?.endSettingsPin()
        updates?.surface(.settings, open: false)
    }
}
