import SwiftUI

/// First run: connect the server, say who you're texting as, and put Rizzio on Back Tap.
struct OnboardingView: View {
    var onDone: () -> Void

    /// Shown on first launch when there's no server yet or Rizzio doesn't know who you're texting as.
    /// UI tests skip it unless they ask for it.
    static var isNeeded: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["RIZZIO_UITEST_SERVER"] != nil { return env["RIZZIO_UITEST_ONBOARDING"] == "1" }
        let store = SharedStore.shared
        return !store.isConfigured || (store.persona.me.isEmpty && store.persona.into.isEmpty)
    }

    @State private var step = 0
    @State private var serverURL = SharedStore.shared.serverURL
    @State private var appToken = SharedStore.shared.appToken
    @State private var connected = SharedStore.shared.isConfigured
    @State private var checking = false
    @State private var errorMessage: String?
    @State private var me = SharedStore.shared.persona.me
    @State private var into = SharedStore.shared.persona.into

    private let steps = 3

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    progress
                    switch step {
                    case 0: connectStep
                    case 1: whoStep
                    default: backTapStep
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
            }
            footer
        }
        .background(Theme.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .task {
            // Start from what the server already knows about you.
            guard connected, let saved = try? await RizzAPI.persona() else { return }
            SharedStore.shared.persona = saved
            if me.isEmpty { me = saved.me }
            if into.isEmpty { into = saved.into }
        }
    }

    private var progress: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<steps, id: \.self) { i in
                    Capsule().fill(i <= step ? Theme.accent : Theme.hairline).frame(height: 5)
                }
            }
            Text("Step \(step + 1) of \(steps)").font(.footnote).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step + 1) of \(steps)")
    }

    private func heading(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.serif(.largeTitle))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(body)
                .font(.body)
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
    }

    // MARK: Step 1: server

    private var connectStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Replies that sound like you", "Rizzio reads a Hinge profile or chat and writes replies in your voice. First, connect your Rizzio server.")
            if connected {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
                    Text("Connected to \(URL(string: serverURL)?.host ?? serverURL)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                }
                .card(padding: 14, radius: 16)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Server address", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("onboarding.serverURL")
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    SecureField("App token", text: $appToken)
                        .accessibilityIdentifier("onboarding.appToken")
                }
                .card(padding: 14, radius: 16)
                Text("Whoever runs your Rizzio server has both. You can change them later in You → Back Tap & server.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(Theme.accent)
            }
        }
    }

    // MARK: Step 2: who

    private var whoStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Who are you texting as?", "So your replies sound like you texting \(previewThem), not a generic dating-app voice.")
            choiceGroup("I’m a", selection: $me, options: [("man", "Man"), ("woman", "Woman"), ("nonbinary person", "Other")])
            choiceGroup("I’m messaging", selection: $into, options: [("women", "Women"), ("men", "Men"), ("everyone", "Everyone")])
            example
        }
    }

    private var previewThem: String { into == "women" ? "her" : into == "men" ? "him" : "them" }

    private func choiceGroup(_ title: String, selection: Binding<String>, options: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    let (value, label) = option
                    let on = selection.wrappedValue == value
                    Button { selection.wrappedValue = value } label: {
                        Text(label)
                            .font(.body.weight(on ? .bold : .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                    .accessibilityIdentifier("onboarding.\(value)")
                }
            }
        }
    }

    private var example: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("What this changes")
            (Text("Their prompt: ").foregroundColor(Theme.inkSoft).font(.footnote)
                + Text("“My most irrational fear: geese”").font(Theme.serif(.body, weight: .regular)).foregroundColor(Theme.ink))
            VStack(alignment: .leading, spacing: 4) {
                Text("Generic").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                Text("omg same, geese are SO scary 😂 I’m impressed you admit it!")
                    .font(.subheadline)
                    .strikethrough(true, color: Theme.accent)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Theme.paperDeep)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text("You, set up").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                MineBubble(text: "geese have one setting and it’s violence. you’re right to fear them")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    // MARK: Step 3: Back Tap

    private var backTapStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Put Rizzio on Back Tap", "Double-tap the back of your phone on any profile or chat. Pick a reply and it's copied, ready to paste.")
            VStack(alignment: .leading, spacing: 12) {
                numbered(1, "In Shortcuts, make a shortcut: Take Screenshot → Copy to Clipboard → Get Rizzio Replies → Copy to Clipboard.")
                numbered(2, "Settings → Accessibility → Touch → Back Tap → Double Tap → your shortcut. Or put it on the Action Button.")
                numbered(3, "Optional: add the Rizzio keyboard to tweak replies right in Hinge.")
            }
            .card()
            Button {
                if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
            } label: {
                Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
            }
            Text("The full step-by-step guide is in You → Back Tap & server → Setup guide.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
    }

    private func numbered(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 22, height: 22)
                .background(Theme.accent)
                .clipShape(Circle())
            Text(text).font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 6) {
            Button { Task { await next() } } label: {
                HStack(spacing: 8) {
                    if checking { ProgressView().tint(Theme.onAccent) }
                    Text(step == steps - 1 ? "Done" : "Continue")
                }
                .font(.body.weight(.bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(canContinue ? Theme.accent : Theme.muted)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canContinue || checking)
            .accessibilityIdentifier("onboarding.next")
            Button(step == 0 ? "Skip for now" : "Back") {
                if step == 0 { onDone() } else { step -= 1 }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.inkSoft)
            .frame(minHeight: 44)
            .accessibilityIdentifier("onboarding.back")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Theme.background)
    }

    private var canContinue: Bool {
        switch step {
        case 0: return connected || (!serverURL.trimmingCharacters(in: .whitespaces).isEmpty && !appToken.trimmingCharacters(in: .whitespaces).isEmpty)
        default: return true
        }
    }

    @MainActor private func next() async {
        switch step {
        case 0:
            if !connected {
                let store = SharedStore.shared
                store.serverURL = serverURL
                store.appToken = appToken
                checking = true
                defer { checking = false }
                do {
                    _ = try await RizzAPI.persona()
                    connected = true
                    errorMessage = nil
                } catch {
                    errorMessage = "Couldn't connect: \(error.localizedDescription)"
                    return
                }
            }
            withAnimation { step = 1 }
        case 1:
            // Change only these two on the server's copy, so sliders set on another phone stay as they are.
            checking = true
            var persona = (try? await RizzAPI.persona()) ?? SharedStore.shared.persona
            checking = false
            persona.me = me
            persona.into = into
            SharedStore.shared.persona = persona
            let toSave = persona
            Task { try? await RizzAPI.savePersona(toSave) }
            withAnimation { step = 2 }
        default:
            onDone()
        }
    }
}
