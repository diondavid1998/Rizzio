import SwiftUI

/// You: how Rizzio sees you, what's left to teach it, and the settings (persona, AI, Back Tap and server).
struct YouView: View {
    @EnvironmentObject private var router: AppRouter
    @State private var me: MeResponse?
    @State private var history: [HistoryItem] = []
    @State private var persona = SharedStore.shared.persona
    @State private var engine = SharedStore.shared.engine
    @State private var healthy = SetupHealth.isHealthy
    @State private var errorMessage: String?

    /// Messages that make the voice match solid.
    private static let plentyOfMessages = 200
    /// Sent replies that give the ranking a good start on what you go for.
    private static let enoughSent = 5

    private var sent: Int { history.filter { $0.status == .sent }.count }
    private var notSent: Int { history.filter { $0.status == .notSent }.count }
    private var examples: Int { me?.stats.examples ?? 0 }

    private struct Step {
        let id: String
        let title: String
        let subtitle: String
        let done: Bool
    }

    private var steps: [Step] {
        let about = me?.aboutMe.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let guide = me?.voiceGuide?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return [
            Step(id: "about", title: "About you", subtitle: about.isEmpty ? "Your job, city, what you're into" : about, done: !about.isEmpty),
            Step(id: "voiceGuide", title: "Voice guide", subtitle: guide.isEmpty ? "Your own rules for how you text" : "On · every Premium and Plus reply follows it", done: !guide.isEmpty),
            Step(id: "mark", title: sent >= Self.enoughSent ? "Replies you sent" : "Mark replies you send",
                 subtitle: "\(min(sent, Self.enoughSent)) of \(Self.enoughSent) sent · Rizzio learns from what you send",
                 done: sent >= Self.enoughSent),
            Step(id: "upload", title: examples >= Self.plentyOfMessages ? "Your chats" : "Upload more of your chats",
                 subtitle: "\(examples) message\(examples == 1 ? "" : "s") so far, \(Self.plentyOfMessages) is plenty",
                 done: examples >= Self.plentyOfMessages),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorMessage {
                        Text(errorMessage).font(.subheadline).foregroundStyle(.red)
                    }
                    seesYouCard
                    teachCard
                    settingsCard
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("You")
            .refreshable { await load() }
            // Also when coming back from Persona or Teach Rizzio, so the checklist is current.
            .onAppear { Task { await load() } }
        }
    }

    // MARK: How Rizzio sees you

    private var seesYouCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How Rizzio sees you")
                .font(Theme.serif(.title3))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if let profile = me?.voiceProfile, !profile.isEmpty {
                Text(profile)
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Nothing learned yet. Upload some of your chats or import your voice guide, and Rizzio writes down how you text.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            FlowChips(items: chips)
            NavigationLink {
                PersonaView()
            } label: {
                Text("Something off? Adjust your persona")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 28)
            }
            .accessibilityIdentifier("you.adjustPersona")
        }
        .card()
    }

    private var chips: [String] {
        var list: [String] = []
        if let who = persona.whoChip { list.append(who) }
        list.append(VibeCard.summary(for: persona))
        if let goal = GoalSpec.all.first(where: { $0.key == persona.goal }) { list.append(goal.title) }
        return list
    }

    // MARK: Teach Rizzio

    private var teachCard: some View {
        let list = steps
        let done = list.filter(\.done).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Teach Rizzio").font(.headline).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(done) of \(list.count) done").font(.footnote).foregroundStyle(Theme.muted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.paperDeep)
                    Capsule().fill(Theme.accent).frame(width: geo.size.width * CGFloat(done) / CGFloat(max(list.count, 1)))
                }
            }
            .frame(height: 6)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityHidden(true)
            ForEach(Array(list.enumerated()), id: \.element.id) { index, step in
                stepLink(step)
                if index < list.count - 1 { RowDivider(inset: 34) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private func stepLink(_ step: Step) -> some View {
        let row = HStack(spacing: 12) {
            Image(systemName: step.done ? "checkmark.circle" : "circle")
                .font(.title3)
                .foregroundStyle(step.done ? Theme.good : Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(step.subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !step.done {
                Text(step.id == "upload" ? "Add" : "Do it").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
            }
        }
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        let state = step.done ? "Done" : "Not done"

        switch step.id {
        case "mark":
            Button { router.openChats(notSent > 0 ? .notSent : .all) } label: { row }
                .buttonStyle(.plain)
                .accessibilityValue(state)
                .accessibilityIdentifier("you.mark")
        case "voiceGuide":
            NavigationLink { VoiceGuideView() } label: { row }
                .buttonStyle(.plain)
                .accessibilityValue(state)
                .accessibilityIdentifier("you.voiceGuide")
        default:
            NavigationLink { TrainView() } label: { row }
                .buttonStyle(.plain)
                .accessibilityValue(state)
                .accessibilityIdentifier("you.\(step.id)")
        }
    }

    // MARK: Settings

    private var settingsCard: some View {
        VStack(spacing: 0) {
            NavigationLink { PersonaView() } label: {
                // The vibe is already in the chips above, so the row keeps its subtitle on one line.
                CardRow(title: "Persona", subtitle: "Sliders, rules and test drive") { EmptyView() }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("you.persona")
            RowDivider()
            NavigationLink { TrainView() } label: {
                CardRow(title: "What Rizzio knows", subtitle: "Uploads, your best lines, what you go for") {
                    Text("\(examples)").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("you.train")
            RowDivider()
            NavigationLink { EngineView() } label: {
                CardRow(title: "AI") {
                    Text(engine.shortLabel).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("you.ai")
            RowDivider()
            NavigationLink { SetupView() } label: {
                CardRow(title: "Back Tap & server") {
                    HStack(spacing: 6) {
                        StatusDot(ok: healthy)
                        Text(healthy ? "Working" : "Check")
                    }
                    .font(.subheadline)
                    .foregroundStyle(healthy ? Theme.good : Theme.accent)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("you.setup")
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    @MainActor private func load() async {
        persona = SharedStore.shared.persona
        engine = SharedStore.shared.engine
        healthy = SetupHealth.isHealthy
        do {
            async let profile = RizzAPI.me()
            async let items = RizzAPI.history()
            me = try await profile
            history = (try? await items) ?? history
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Small rounded tags that wrap onto the next line when they don't fit.
struct FlowChips: View {
    let items: [String]

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.background)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            }
        }
    }
}

/// Lays children out left to right, wrapping to a new line when the row is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Who writes your replies: Free (on the phone), Premium (Claude Haiku) or Plus (Claude Sonnet).
struct EngineView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Who writes your replies")
                EnginePicker()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("AI")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Engine {
    var shortLabel: String { self == .premiumPlus ? "Plus" : label }
}
