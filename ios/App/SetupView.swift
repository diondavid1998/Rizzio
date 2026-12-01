import SwiftUI

struct SetupView: View {
    @State private var serverURL = SharedStore.shared.serverURL
    @State private var appToken = SharedStore.shared.appToken
    @State private var tone = SharedStore.shared.tone
    @State private var saved = false
    @AppStorage("appearance") private var appearance = "system"
    @State private var engine = SharedStore.shared.engine

    @State private var lastError = SharedStore.shared.lastError
    @Environment(\.scenePhase) private var scenePhase

    private func refreshLastError() {
        BackTapLog.noteUnfinished()
        lastError = SharedStore.shared.lastError
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://rizzio-backend.up.railway.app", text: $serverURL)
                        .accessibilityIdentifier("serverURL")
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("App token", text: $appToken)
                        .accessibilityIdentifier("appToken")
                    Picker("Default tone", selection: $tone) {
                        ForEach(Tone.allCases) { Text($0.label).tag($0) }
                    }
                    Button(saved ? "Saved ✓" : "Save") { save() }
                } header: {
                    Text("Server")
                }
                Section {
                    if let lastError {
                        Text(lastError).font(.footnote).textSelection(.enabled)
                        Button("Copy") { UIPasteboard.general.string = lastError }
                        Button("Clear", role: .destructive) {
                            SharedStore.shared.lastError = nil
                            self.lastError = nil
                        }
                    } else {
                        Text("No errors so far.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Last Back Tap error")
                } footer: {
                    Text("If a Back Tap fails, the reason shows up here. Tap Copy and send it to whoever runs your Rizzio server.")
                }

                Section {
                    Picker("AI", selection: $engine) {
                        Text("Free").tag(Engine.free)
                        Text("Premium").tag(Engine.premium)
                        Text("Plus").tag(Engine.premiumPlus)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("engine")
                    .onChange(of: engine) { SharedStore.shared.engine = $0 }
                    if engine == .free, let reason = OnDeviceAI.unavailableReason {
                        Text(reason).font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("AI")
                } footer: {
                    switch engine {
                    case .free:
                        Text("Free: Apple Intelligence writes replies on your iPhone. Costs nothing, works offline, nothing leaves your phone. Replies are simpler.")
                    case .premium:
                        Text("Premium: Claude Haiku writes replies on your Rizzio server. Fast and wittier than Free. Uses your Claude API credits (under half a cent per set of replies).")
                    case .premiumPlus:
                        Text("Premium Plus: Claude Sonnet writes replies on your Rizzio server. Best at reading what a prompt is really asking, funniest and most like you. Uses your Claude API credits (about 5-6 cents per set of replies).")
                    }
                }

                Section {
                    Picker("Appearance", selection: $appearance) {
                        Text("Match iPhone").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("appearance")
                } header: {
                    Text("Appearance")
                }
                if !SharedStore.shared.isGroupAvailable {
                    Section {
                        Text("App Group isn't set up, so the keyboard can't see your replies. Check the App Groups capability in Xcode (see README).")
                            .foregroundStyle(.orange)
                    }
                }

                Section("1. Turn on the keyboard") {
                    Step("Settings → General → Keyboard → Keyboards → Add New Keyboard → Rizzio.")
                    Step("Tap Rizzio in that list and turn on Allow Full Access. The keyboard needs it to reach the internet and learn from what you pick.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Section("2. Make the Shortcut") {
                    Step("Open the Shortcuts app → + → Add Action → search \"Take Screenshot\" and add it.")
                    Step("Add Action → search \"Copy to Clipboard\" and add it below Take Screenshot.")
                    Step("Add Action → search \"Get Rizzio Replies\" and add it. Leave its Screenshot field empty: Rizzio reads the screenshot from the clipboard.")
                    Step("Add Action → \"Copy to Clipboard\" again, last. Rizzio shows the replies, you tap one, and this step copies it, ready to paste (Rizzio learns your pick). Don't add Choose from List: Rizzio already asks.")
                    Step("The first time, iOS may ask to allow pasting. To stop it asking: Settings → Apps → Rizzio → Paste from Other Apps → Allow.")
                    Step("Name it \"Rizzio\". Optional: make a copy with Type set to Chat, for text conversations.")
                }
                Section("3. Put it on a button") {
                    Step("Action Button: Settings → Action Button → swipe to Shortcut → choose Rizzio.")
                    Step("Or Back Tap: Settings → Accessibility → Touch → Back Tap → Double Tap → Rizzio. You can set up both.")
                }
                Section("4. Use it") {
                    Step("On a Hinge profile, press the Action Button (or double-tap the back). In a few seconds you pick one of up to 5 replies and it's copied. Each tap reads only the screenshot you just took.")
                    Step("Tap the comment box, hold 🌐, pick Rizzio, and tap a reply. 👎 the ones that aren't you.")
                    Step("For texts: copy their message, then tap Clipboard in the Rizzio keyboard. Or type a draft and tap Polish.")
                    Step("Mark wins in History. The more you use it, the more it sounds like you.")
                }
            }
            .themedList()
            .navigationTitle("Setup")
            .onAppear { refreshLastError() }
            .onChange(of: scenePhase) { if $0 == .active { refreshLastError() } }
            .onChange(of: serverURL) { _ in saved = false }
            .onChange(of: appToken) { _ in saved = false }
            .onChange(of: tone) { _ in saved = false }
            .keyboardDoneButton()
        }
    }

    private func save() {
        let store = SharedStore.shared
        store.serverURL = serverURL
        store.appToken = appToken
        store.tone = tone
        saved = true // stays until you change something, so it's clear it worked
    }
}

private struct Step: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout) }
}
