import SwiftUI

/// Back Tap & server: is everything working, who writes your replies, and the server details.
struct SetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = "system"

    enum ServerStatus: Equatable {
        case checking, notSet, ok(ms: Int), failed(String)
    }

    @State private var server: ServerStatus = .checking
    @State private var lastBackTap = SharedStore.shared.lastBackTap
    @State private var failing = SetupHealth.backTapFailing
    @State private var failedAt = SharedStore.shared.lastErrorAt
    @State private var keyboardSeen = SharedStore.shared.keyboardLastSeen
    @State private var hasError = SharedStore.shared.lastError != nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                healthCard
                SectionLabel("Who writes your replies").padding(.top, 4)
                EnginePicker()
                moreCard
                appearanceCard
                if !SharedStore.shared.isGroupAvailable {
                    Text("App Group isn't set up, so the keyboard can't see your replies. Check the App Groups capability in Xcode (see README).")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .card(padding: 14, radius: 16)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Back Tap & server")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    // MARK: Health

    private var headline: (title: String, ok: Bool) {
        switch server {
        case .notSet: return ("Connect your server", false)
        case .failed: return ("Can't reach your server", false)
        case .checking: return (failing ? "Last Back Tap failed" : "Checking…", !failing)
        case .ok: return failing ? ("Last Back Tap failed", false) : ("Everything's working", true)
        }
    }

    private var healthCard: some View {
        let head = headline
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: head.ok ? "checkmark" : "exclamationmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(head.ok ? Theme.good : Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(head.ok ? Theme.goodSoft : Theme.accentSoft)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(head.title)
                        .font(Theme.serif(.title3))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("setup.headline")
                    Text(lastBackTap.map { "Last Back Tap \($0.date.ago)" } ?? "No Back Tap yet")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.bottom, 10)

            statusRow("Server", ok: serverOK, value: serverValue)
            NavigationLink {
                if failing { ErrorLogView() } else { SetupGuideView() }
            } label: {
                statusRow("Back Tap", ok: lastBackTap != nil && !failing, value: backTapValue, chevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.backTap")
            NavigationLink {
                SetupGuideView()
            } label: {
                statusRow("Keyboard", ok: keyboardSeen != nil, value: keyboardSeen.map { "Used \($0.ago)" } ?? "Turn on", chevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.keyboard")
        }
        .card()
    }

    private var serverOK: Bool { if case .ok = server { return true } else { return false } }

    private var serverValue: String {
        switch server {
        case .checking: return "Checking…"
        case .notSet: return "Not set"
        case .ok(let ms): return "Connected · \(ms) ms"
        case .failed: return "Can't connect"
        }
    }

    private var backTapValue: String {
        if failing, let failedAt { return "Failed \(failedAt.ago)" }
        if let lastBackTap { return "Last run \(lastBackTap.date.ago)" }
        return "Not used yet"
    }

    private func statusRow(_ title: String, ok: Bool, value: String, chevron: Bool = false) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack(spacing: 10) {
                StatusDot(ok: ok)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text(value)
                    .font(.footnote.weight(ok ? .regular : .semibold))
                    .foregroundStyle(ok ? Theme.muted : Theme.accent)
                if chevron {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
            .frame(minHeight: 44)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: More

    private var moreCard: some View {
        VStack(spacing: 0) {
            NavigationLink { ErrorLogView() } label: {
                CardRow(title: "Error log") {
                    Text(hasError ? "1 error" : "None").font(.subheadline).foregroundStyle(hasError ? Theme.accent : Theme.muted)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.errors")
            RowDivider()
            NavigationLink { ServerSettingsView() } label: {
                CardRow(title: "Server address") {
                    Text(serverHost).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.server")
            RowDivider()
            NavigationLink { SetupGuideView() } label: {
                CardRow(title: "Setup guide", subtitle: "Keyboard, Shortcut, Back Tap") { EmptyView() }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.guide")
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    private var serverHost: String {
        let url = SharedStore.shared.serverURL
        guard !url.isEmpty else { return "Not set" }
        return URL(string: url)?.host ?? url
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Appearance").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Picker("Appearance", selection: $appearance) {
                Text("Match iPhone").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("appearance")
        }
        .card(padding: 14, radius: 18)
    }

    // MARK: Checks

    @MainActor private func refresh() async {
        BackTapLog.noteUnfinished()
        let store = SharedStore.shared
        lastBackTap = store.lastBackTap
        failing = SetupHealth.backTapFailing
        failedAt = store.lastErrorAt
        keyboardSeen = store.keyboardLastSeen
        hasError = store.lastError != nil
        guard store.isConfigured else {
            server = .notSet
            return
        }
        if case .ok = server {} else { server = .checking }
        let start = Date()
        do {
            _ = try await RizzAPI.persona() // needs the token too, so this checks both
            server = .ok(ms: Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            server = .failed(error.localizedDescription)
        }
    }
}

/// Free, Premium or Plus, as three radio cards.
struct EnginePicker: View {
    @State private var engine = SharedStore.shared.engine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            option(.free, "On your phone (Apple Intelligence). Private, simpler replies", "$0")
            option(.premium, "Claude Haiku. Fast, sharp, everyday", "<½¢ a set")
            option(.premiumPlus, "Claude Sonnet. Best with niche prompts and puns", "~5¢ a set")
            if engine == .free, let reason = OnDeviceAI.unavailableReason {
                Text(reason).font(.footnote).foregroundStyle(.orange)
            }
        }
        .onAppear { engine = SharedStore.shared.engine }
    }

    private func option(_ value: Engine, _ detail: String, _ price: String) -> some View {
        let on = engine == value
        return Button {
            engine = value
            SharedStore.shared.engine = value
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 6 : 2)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value.shortLabel).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(price).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 58)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("engine.\(value.rawValue)")
    }
}

/// Server address, app token and default tone.
struct ServerSettingsView: View {
    @State private var serverURL = SharedStore.shared.serverURL
    @State private var appToken = SharedStore.shared.appToken
    @State private var tone = SharedStore.shared.tone
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                TextField("https://rizzio-backend.up.railway.app", text: $serverURL)
                    .accessibilityIdentifier("serverURL")
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("App token", text: $appToken)
                    .accessibilityIdentifier("appToken")
            } header: {
                Text("Server")
            } footer: {
                Text("Your Rizzio server writes Premium and Plus replies and keeps what Rizzio learned about you.")
            }
            Section {
                Picker("Default tone", selection: $tone) {
                    ForEach(Tone.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Text("Me follows your persona. The keyboard can switch tone any time.")
            }
            Section {
                Button(saved ? "Saved ✓" : "Save") { save() }
                    .font(.body.weight(.semibold))
            }
        }
        .themedList()
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .onChange(of: serverURL) { _ in saved = false }
        .onChange(of: appToken) { _ in saved = false }
        .onChange(of: tone) { _ in saved = false }
    }

    private func save() {
        let store = SharedStore.shared
        store.serverURL = serverURL
        store.appToken = appToken
        store.tone = tone
        saved = true // stays until you change something, so it's clear it worked
    }
}

/// The last Back Tap error, to copy and report.
struct ErrorLogView: View {
    @State private var lastError = SharedStore.shared.lastError

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let lastError {
                    Text(lastError)
                        .font(.callout)
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .card(padding: 14, radius: 16)
                    HStack(spacing: 10) {
                        Button("Copy") { UIPasteboard.general.string = lastError }
                            .buttonStyle(.bordered)
                        Button("Clear", role: .destructive) {
                            SharedStore.shared.lastError = nil
                            SharedStore.shared.lastErrorAt = nil
                            self.lastError = nil
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("Tap Copy and send it to whoever runs your Rizzio server.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                } else {
                    Text("No errors so far. If a Back Tap fails, the reason shows up here.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                        .card(padding: 14, radius: 16)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Error log")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// How to set up the keyboard, the Shortcut and Back Tap.
struct SetupGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                guideCard("1", "Turn on the keyboard", [
                    "Settings → General → Keyboard → Keyboards → Add New Keyboard → Rizzio.",
                    "Tap Rizzio in that list and turn on Allow Full Access. The keyboard needs it to reach the internet and learn from what you pick.",
                ]) {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                guideCard("2", "Make the Shortcut", [
                    "Open the Shortcuts app → + → Add Action → search \"Take Screenshot\" and add it.",
                    "Add Action → search \"Copy to Clipboard\" and add it below Take Screenshot.",
                    "Add Action → search \"Get Rizzio Replies\" and add it. Leave its Screenshot field empty: Rizzio reads the screenshot from the clipboard.",
                    "Add Action → \"Copy to Clipboard\" again, last. Rizzio shows the replies, you tap one, and this step copies it, ready to paste (Rizzio learns your pick). Don't add Choose from List: Rizzio already asks.",
                    "The first time, iOS may ask to allow pasting. To stop it asking: Settings → Apps → Rizzio → Paste from Other Apps → Allow.",
                    "Name it \"Rizzio\". Optional: make a copy with Type set to Chat, for text conversations.",
                ]) {
                    Button("Open Shortcuts") {
                        if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                guideCard("3", "Put it on a button", [
                    "Action Button: Settings → Action Button → swipe to Shortcut → choose Rizzio.",
                    "Or Back Tap: Settings → Accessibility → Touch → Back Tap → Double Tap → Rizzio. You can set up both.",
                ]) { EmptyView() }
                guideCard("4", "Use it", [
                    "On a Hinge profile, press the Action Button (or double-tap the back). In a few seconds you pick one of up to 5 replies and it's copied. Each tap reads only the screenshot you just took.",
                    "Tap the comment box, hold 🌐, pick Rizzio, and tap a reply. 👎 the ones that aren't you.",
                    "For texts: copy their message, then tap Clipboard in the Rizzio keyboard. Or type a draft and tap Polish.",
                    "Mark wins in Chats. The more you use it, the more it sounds like you.",
                ]) { EmptyView() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Setup guide")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guideCard<Extra: View>(_ number: String, _ title: String, _ steps: [String], @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(number)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 24, height: 24)
                    .background(Theme.accent)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(steps, id: \.self) { step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(Theme.muted)
                    Text(step).font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            extra()
        }
        .card()
    }
}
