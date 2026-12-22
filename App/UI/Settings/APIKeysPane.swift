import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Settings > API keys (mockups/api-key-monitor.html, section 4): the switches, one connection per provider with the steps
/// for making the right key, the period and a budget per key.
struct APIKeysPane: View {
    let context: SettingsContext
    @Bindable var preferences: Preferences

    private var models: [(APIKeyProvider, APIKeysModel)] { [(.anthropic, context.env.apiKeys), (.openai, context.env.openAIKeys)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "API keys")
            SettingsGroup {
                SwitchRow(title: "Show API key spend", caption: APIKeysSettingsCopy.showSpendCaption, isOn: $preferences.apiKeysEnabled)
                if preferences.apiKeysEnabled {
                    SwitchRow(title: APIKeysSettingsCopy.visibleTitle, caption: APIKeysSettingsCopy.visibleCaption,
                              isOn: $preferences.apiKeysVisibleInPopover)
                    SettingRow(title: "Period", caption: "Budgets reset at the start of each period.") {
                        Picker("Period", selection: $preferences.apiKeyPeriod) {
                            ForEach(APIKeyPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().frame(width: 150)
                    }
                    SwitchRow(title: "Show inactive keys", caption: "Archived, expired and turned-off keys.",
                              isOn: $preferences.apiKeysShowInactive)
                }
            }
            if preferences.apiKeysEnabled {
                ForEach(models, id: \.0) { provider, model in
                    ConnectionGroup(provider: provider, model: model)
                }
                note("Monthly budget per Anthropic key. Leave a key without one to show what it has spent. OpenAI keys use the limit set in OpenAI.")
                budgets
            } else {
                note(APIKeysSettingsCopy.offNote)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.caption).foregroundStyle(Theme.ink3).padding(.horizontal, 2).padding(.top, 8)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: budgets

    @ViewBuilder private var budgets: some View {
        let loaded = models.filter { $0.1.report != nil }
        SettingsGroup(name: "Budgets") {
            if loaded.isEmpty {
                SettingRow(title: "Your keys appear here",
                           caption: models.contains { $0.1.hasKey } ? "They load with the first update." : "Connect Anthropic or OpenAI above to list them.") { EmptyView() }
            }
            ForEach(loaded, id: \.0) { provider, model in
                ProviderHeading(provider: provider)
                ForEach(Self.ordered(model.report?.keys ?? [])) { key in
                    BudgetRow(key: key, cents: Binding(
                        get: { preferences.apiKeyBudgets[key.id] },
                        set: { cents in
                            var next = preferences.apiKeyBudgets
                            next[key.id] = cents                       // nil removes the budget
                            preferences.apiKeyBudgets = next
                        }))
                }
            }
        }
    }

    private static func ordered(_ keys: [APIKeyInfo]) -> [APIKeyInfo] {
        keys.sorted { a, b in
            a.status.isActive != b.status.isActive ? a.status.isActive : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

/// "● ANTHROPIC" inside a list: a small provider heading.
private struct ProviderHeading: View {
    let provider: APIKeyProvider

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(provider == .anthropic ? Theme.claudeService : Theme.codexService).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(provider.name.uppercased()).font(Theme.mono(9.5)).tracking(1).foregroundStyle(Theme.ink3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface2.opacity(0.5))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// One provider's connection: the key (or the field for it) and the steps for making it.
private struct ConnectionGroup: View {
    let provider: APIKeyProvider
    let model: APIKeysModel
    @State private var draft = ""
    @State private var checking = false
    @State private var failure: AdminAPIError?

    var body: some View {
        SettingsGroup(name: provider.name, anchor: provider == .anthropic ? "Anthropic connection" : "OpenAI connection",
                      dot: provider == .anthropic ? Theme.claudeService : Theme.codexService) {
            connectionRow
            SettingsBlock {
                VStack(alignment: .leading, spacing: 4) {
                    if provider == .anthropic { Text("How to make this key").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink) }
                    ForEach(Array(APIKeysSettingsCopy.steps(provider).enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). ").foregroundStyle(Theme.ink3) + Self.styled(step)
                    }
                }
                .font(.system(size: 11.5)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Organization" in the Anthropic scope step is bold, as in the mockup.
    private static func styled(_ step: String) -> Text {
        guard let range = step.range(of: "Organization (") else { return Text(step) }
        let head = String(step[..<range.lowerBound]), tail = String(step[range.lowerBound...]).replacingOccurrences(of: "Organization", with: "")
        return Text(head) + Text("Organization").bold() + Text(tail)
    }

    @ViewBuilder private var connectionRow: some View {
        if let masked = model.maskedKey {
            let rejected = model.state == .rejected
            SettingRow(title: "Connection",
                       caption: rejected ? AdminAPIError.rejected.message(for: provider)
                                         : APIKeysSettingsCopy.connected(keys: model.report?.keys.count),
                       captionColour: rejected ? Theme.crit : Theme.ok) {
                HStack(spacing: 10) {
                    Text(masked).font(Theme.mono(11.5)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface2))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.lineStrong, lineWidth: 1))
                    if rejected { openButton }
                    Button("Remove") { model.removeKey() }.buttonStyle(GhostButtonStyle())
                }
            }
        } else {
            SettingRow(title: "Connection", caption: checking ? "Checking…" : (failure?.message(for: provider) ?? "Not connected"),
                       captionColour: failure == nil || checking ? Theme.ink3 : Theme.crit) {
                HStack(spacing: 10) {
                    SecureField(APIKeysSettingsCopy.placeholder(provider), text: $draft).textFieldStyle(.roundedBorder).frame(width: 190)
                        .onSubmit(save).disabled(checking)
                    if failure == .rejected, !checking { openButton }
                    Button("Save", action: save).buttonStyle(GhostButtonStyle())
                        .disabled(checking || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var openButton: some View {
        Button(APIKeysSettingsCopy.openButton(provider)) { NSWorkspace.shared.open(APIKeysSettingsCopy.openURL(provider)) }
            .buttonStyle(GhostButtonStyle())
    }

    private func save() {
        guard !checking, !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        checking = true
        failure = nil
        let key = draft
        Task {
            let result = await model.connect(key)
            checking = false
            switch result {
            case .success: draft = ""
            case .failure(.failed(let error)): failure = error
            case .failure(.cancelled): failure = nil
            }
        }
    }
}

/// One key and its budget field: empty means no budget; "300", "300.00" and "$300" mean $300. An OpenAI key with its own
/// limit shows that limit, read-only, instead.
private struct BudgetRow: View {
    let key: APIKeyInfo
    @Binding var cents: Int?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SettingRow(title: key.name, caption: caption, anchor: "") {
            if let limit = key.limit {
                Text(APIKeysSettingsCopy.ownLimit(limit.thresholdMinor)).font(Theme.mono(11.5)).foregroundStyle(Theme.ink3)
            } else {
                TextField("No budget", text: $text).textFieldStyle(.roundedBorder).font(Theme.mono(11.5))
                    .multilineTextAlignment(.trailing).frame(width: 110).focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                    .accessibilityLabel("Monthly budget for \(key.name)")
            }
        }
        .onAppear { text = cents.map(APIKeyBudget.text(cents:)) ?? "" }
    }

    private var caption: String {
        [key.hint, key.workspaceName].compactMap { $0 }.joined(separator: " · ") + (key.status.isActive ? "" : " · inactive")
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { cents = nil; text = ""; return }
        if let parsed = APIKeyBudget.parse(trimmed) { cents = parsed; text = APIKeyBudget.text(cents: parsed) } else {
            text = cents.map(APIKeyBudget.text(cents:)) ?? ""      // not an amount: put back what is stored
        }
    }
}
