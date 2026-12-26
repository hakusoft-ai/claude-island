import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Everything a settings pane can act on. Built once by the composition root.
struct SettingsContext {
    let env: AppEnvironment
    let preferences: Preferences
    let actions: PopoverActions
    var updates: UpdateController?
    var configDir = ""
    var demoHistoryEmpty = false
    var demoFocusLive = false          // live-feed-* demo renders: show only the live group (the page scrolls)
}

/// 820×600 window, sidebar with search, ten sections (Step 6, P50, P111). Search is a filter
/// over `SettingsRegistry` and nothing more.
/// The section and search text of one Settings window, shared with its controller so a second
/// request (the popover's gear) can move an already-open window to the requested section (D-34).
@MainActor @Observable
final class SettingsNavigation {
    var section: SettingsSection
    var query: String
    init(section: SettingsSection, query: String) { self.section = section; self.query = query }
}

struct SettingsRootView: View {
    let context: SettingsContext
    @Bindable var navigation: SettingsNavigation
    /// The row a search result pointed at: scrolled to, washed for 1.5 s, then cleared (D-67).
    @State private var focusKey: String?
    @State private var focusTask: Task<Void, Never>?

    init(context: SettingsContext, section: SettingsSection, query: String) {
        self.init(context: context, navigation: SettingsNavigation(section: section, query: query))
    }

    init(context: SettingsContext, navigation: SettingsNavigation) {
        self.context = context
        self.navigation = navigation
    }

    private var section: SettingsSection {
        get { navigation.section }
        nonmutating set { navigation.section = newValue }
    }

    private var query: String {
        get { navigation.query }
        nonmutating set { navigation.query = newValue }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 216)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    pane.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(EdgeInsets(top: 22, leading: 28, bottom: 28, trailing: 28))
                        .environment(\.settingsFocus, focusKey)
                }
                .id(section)
                .onChange(of: focusKey) { _, key in
                    guard let key else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))     // let the new pane lay out first
                        proxy.scrollTo(key, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 820, height: 600)
        .background(Theme.surface)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            searchField.padding(.bottom, 10)
            if query.isEmpty {
                ForEach(SettingsSection.allCases, id: \.self) { item in
                    Button { section = item } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbol).font(.system(size: 12.5)).frame(width: 16)
                                .foregroundStyle(section == item ? Theme.surface : Theme.ink3)
                            Text(item.title).font(.system(size: 13)).foregroundStyle(section == item ? Theme.surface : Theme.ink2)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 9).padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 7).fill(section == item ? Theme.signal : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == item ? .isSelected : [])
                }
            } else {
                ScrollView { VStack(alignment: .leading, spacing: 2) { searchResults } }
            }
            Spacer()
            if query.isEmpty {
                Button { section = .account } label: {
                    HStack(spacing: 10) {
                        AppMark(size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppIdentity.name).font(.system(size: 13, weight: .semibold))
                            Text(context.env.store.snapshot?.plan?.label ?? "Account").font(Theme.caption).foregroundStyle(Theme.ink3)
                        }
                    }
                    .padding(8)
                }.buttonStyle(.plain).help("Account")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .background(Theme.surface2)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.ink3)
            TextField("Search settings", text: $navigation.query).textFieldStyle(.plain).font(.system(size: 12.5))
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
    }

    @ViewBuilder private var searchResults: some View {
        let results = SettingsRegistry.search(query)
        if results.isEmpty {
            Text("No settings match “\(query)”").font(Theme.caption).foregroundStyle(Theme.ink3).padding(.horizontal, 8)
        }
        ForEach(results) { result in
            Button { reveal(result) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.title).lineLimit(2).foregroundStyle(Theme.ink)
                    Text(result.section.title).font(Theme.caption).foregroundStyle(Theme.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func reveal(_ result: SettingDescriptor) {
        section = result.section
        query = ""
        focusTask?.cancel()
        focusKey = nil                                                    // re-arms the change when the same row is picked twice
        focusTask = Task { @MainActor in
            await Task.yield()
            focusKey = result.title
            try? await Task.sleep(for: .milliseconds(1_500))
            if !Task.isCancelled { focusKey = nil }
        }
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case .appearance: AppearancePane(preferences: context.preferences)
        case .general: GeneralPane(context: context, preferences: context.preferences)
        case .account: AccountPane(context: context)
        case .refresh: RefreshPane(context: context, preferences: context.preferences)
        case .display: DisplayPane(preferences: context.preferences, windows: context.env.store.snapshot?.windows ?? [])
        case .alerts: AlertsPane(preferences: context.preferences, windows: context.env.store.snapshot?.windows ?? [],
                                 codexWindows: context.env.codex.reading?.alertWindows.map { ($0.id, $0.label) } ?? AlertsPane.defaultCodexWindows)
        case .apiKeys: APIKeysPane(context: context, preferences: context.preferences)
        case .history: HistoryPane(context: context, preferences: context.preferences)
        case .advanced: AdvancedPane(context: context, preferences: context.preferences)
        case .about: AboutPane()
        }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    let navigation: SettingsNavigation

    init(context: SettingsContext, section: SettingsSection, query: String) {
        navigation = SettingsNavigation(section: section, query: query)
        let root = SettingsRootView(context: context, navigation: navigation)
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = "Claude Island Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// D-34: a second request moves the open window to the requested section.
    func show(section: SettingsSection, query: String) {
        navigation.section = section
        navigation.query = query
    }

    /// Opens the window: just left of the popover when there is one (top edges aligned), otherwise
    /// centred. Placed AFTER the window is on screen, so its real size is known, and clamped to the
    /// visible frame of the popover's own screen (D-32).
    func present(besidePopover popover: NSRect?) {
        guard let window else { return }
        // The hosting controller only grows the window to the root view's 820×600 after a layout pass, so
        // a placement computed before that clamps a tiny window and the real one spills off-screen (D-32).
        window.setContentSize(Self.contentSize)
        showWindow(nil)
        place(window, besidePopover: popover)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.place(window, besidePopover: popover)   // again once SwiftUI has settled the size
        }
    }

    static let contentSize = NSSize(width: 820, height: 600)

    private func place(_ window: NSWindow, besidePopover popover: NSRect?) {
        let screen = popover.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } }
            ?? window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: Self.contentSize)).size
        window.setFrameOrigin(SettingsPlacement.origin(window: size, popover: popover, visible: visible))
    }
}
