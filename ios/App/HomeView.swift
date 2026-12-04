import PhotosUI
import SwiftUI

/// Home: your last Back Tap and how it went, quick ways to get replies without Back Tap, and what Rizzio learned.
struct HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase

    @State private var batch = SharedStore.shared.latestBatch
    /// The latest set as the server has it, with what you picked and how it went.
    @State private var item: HistoryItem?
    @State private var me: MeResponse?
    @State private var reviewScore: Int?
    @State private var persona = SharedStore.shared.persona
    @State private var healthy = SetupHealth.isHealthy

    @State private var replies: RepliesSheet?
    @State private var photo: PhotosPickerItem?
    @State private var isWriting = false
    @State private var isMarking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                            .card(padding: 14, radius: 16)
                            .accessibilityIdentifier("home.error")
                    }
                    if let batch {
                        lastCard(batch)
                    } else {
                        emptyCard
                    }
                    quickActions
                    learnedCard
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .overlay { if isWriting { WritingOverlay() } }
            .sheet(item: $replies, onDismiss: { Task { await load() } }) { sheet in
                RepliesView(batch: sheet.batch) { Task { await load() } }
            }
            .task { await load() }
            .refreshable { await load() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { Task { await load() } }
            }
            .onChange(of: photo) { picked in
                guard let picked else { return }
                Task { await reply(to: picked) }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date().formatted(.dateTime.weekday(.wide)).uppercased())
                    .font(.footnote.weight(.semibold))
                    .tracking(0.3)
                    .foregroundStyle(Theme.muted)
                Text("Rizzio")
                    .font(Theme.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            NavigationLink {
                SetupView()
            } label: {
                HStack(spacing: 6) {
                    StatusDot(ok: healthy)
                    Text(healthy ? "Working" : "Check setup")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(healthy ? Theme.good : Theme.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Theme.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            }
            .accessibilityLabel(healthy ? "Back Tap and server: working" : "Back Tap and server: check setup")
            .accessibilityIdentifier("home.status")
        }
        .padding(.top, 12)
    }

    // MARK: Last Back Tap

    private func lastCard(_ batch: SuggestionBatch) -> some View {
        let target = batch.target
        let sameSet = item?.id == batch.generationId
        let picked = sameSet ? item?.pickedIndex : nil
        let shown = (sameSet ? item?.sentText : nil) ?? batch.replies.first?.text ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel("\(batch.hasScreenshot ? "Last Back Tap" : "Last replies") · \(batch.createdAt.ago)")
                Button("All \(batch.replies.count) replies") { replies = RepliesSheet(batch: batch) }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .fixedSize()
                    .accessibilityIdentifier("home.allReplies")
            }
            HStack(alignment: .top, spacing: 10) {
                KindAvatar(target: target, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    (Text(target.title).fontWeight(.semibold).foregroundColor(Theme.ink)
                        + Text(target.isChat ? " · their last message" : " · their words").foregroundColor(Theme.muted))
                        .font(.footnote)
                    Text("“\(target.words)”")
                        .font(Theme.serif(.body, weight: .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(4)
                }
            }
            VStack(alignment: .trailing, spacing: 4) {
                MineBubble(text: shown)
                    .frame(maxWidth: 320, alignment: .trailing)
                Text(picked != nil ? "You sent this" : "Rizzio's top pick")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            if let item, sameSet, picked != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Did \(persona.them) answer?").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    HStack(spacing: 8) {
                        outcomeButton("Matched", icon: "heart", kind: .match, item: item)
                        outcomeButton("Replied", icon: "bubble.left", kind: .replied, item: item)
                        outcomeButton("No reply", icon: "moon.zzz", kind: .ignored, item: item)
                    }
                    .disabled(isMarking)
                }
            } else {
                Button { replies = RepliesSheet(batch: batch) } label: {
                    Text("Pick the one you sent")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Theme.ink)
                        .background(Theme.background)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.pick")
            }
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.lastCard")
    }

    private func outcomeButton(_ title: String, icon: String, kind: FeedbackKind, item: HistoryItem) -> some View {
        let on = item.outcome == kind.rawValue
        return Button { Task { await mark(kind, item: item) } } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "\(icon).fill" : icon).font(.footnote)
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(on ? Color.white : Theme.ink)
            .background(on ? Theme.accent : Theme.background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? Color.clear : Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.outcome.\(kind.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Last Back Tap")
            Text("Nothing yet")
                .font(Theme.serif(.title3))
                .foregroundStyle(Theme.ink)
            Text("On a Hinge profile or chat, double-tap the back of your phone (or press the Action Button). Your replies show up here too.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
            NavigationLink {
                SetupGuideView()
            } label: {
                Text("Set up Back Tap")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 32)
            }
        }
        .card()
    }

    // MARK: Quick actions

    private var quickActions: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            PhotosPicker(selection: $photo, matching: .images) {
                QuickTile(icon: "photo.on.rectangle", title: "Reply to a screenshot")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.screenshot")
            Button { Task { await pasteMessage() } } label: {
                QuickTile(icon: "doc.on.clipboard", title: "Paste \(persona.their) message")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.paste")
            Button { router.tab = .profile } label: {
                QuickTile(icon: "person.crop.square", title: "Rate my profile",
                          subtitle: reviewScore.map { "Last: \($0)/10" })
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.profile")
            NavigationLink {
                SavedLinesView()
            } label: {
                QuickTile(icon: "star", title: "Your best lines")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.lines")
        }
        .disabled(isWriting)
    }

    // MARK: Learned

    private var learnedCard: some View {
        Button { router.tab = .you } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What Rizzio learned").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(learnedLine).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .card(padding: 14)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.learned")
    }

    private var learnedLine: String {
        if let taste = me?.taste, taste.signals > 0, !taste.likes.isEmpty {
            let likes = ListFormatter.localizedString(byJoining: Array(taste.likes.prefix(2)))
            var line = "You go for \(likes). Rizzio ranks those first."
            if let skip = taste.dislikes.first { line += " You skip \(skip)." }
            return line
        }
        if let examples = me?.stats.examples, examples > 0 {
            return "Learned from \(examples) of your messages. Pick replies and mark how chats went so it learns what works."
        }
        return "Pick replies and mark how chats went. Rizzio learns what works for you and ranks it first."
    }

    // MARK: Actions

    @MainActor private func load() async {
        batch = SharedStore.shared.latestBatch
        persona = SharedStore.shared.persona
        healthy = SetupHealth.isHealthy
        async let history = RizzAPI.history()
        async let profile = RizzAPI.me()
        async let review = RizzAPI.profileReview()
        let items = try? await history
        let me = try? await profile
        let rated = try? await review
        if let id = batch?.generationId { item = items?.first { $0.id == id } } else { item = nil }
        if let me { self.me = me }
        reviewScore = rated?.review?.score
    }

    @MainActor private func mark(_ kind: FeedbackKind, item: HistoryItem) async {
        isMarking = true
        defer { isMarking = false }
        do {
            try await OutcomeMarker.mark(kind, on: item)
            errorMessage = nil
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor private func pasteMessage() async {
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            errorMessage = "Copy \(persona.their) message or prompt first (long-press it, then Copy), then tap Paste."
            return
        }
        await write { try await RizzAPI.generateAndStore(mode: .auto, tone: SharedStore.shared.tone, text: String(text.prefix(2000))) }
    }

    @MainActor private func reply(to picked: PhotosPickerItem) async {
        defer { photo = nil }
        guard let data = try? await picked.loadTransferable(type: Data.self), let jpeg = ImageTools.compressedJPEG(from: data) else {
            errorMessage = "Couldn't open that image. Try another screenshot."
            return
        }
        await write { try await RizzAPI.generateAndStore(mode: .auto, tone: SharedStore.shared.tone, jpeg: jpeg, keepScreenshot: true) }
    }

    @MainActor private func write(_ work: () async throws -> SuggestionBatch) async {
        isWriting = true
        errorMessage = nil
        do {
            let new = try await work()
            batch = new
            item = nil
            replies = RepliesSheet(batch: new)
        } catch {
            errorMessage = error.localizedDescription
        }
        isWriting = false
    }
}

/// A set of replies to show in the Replies sheet.
struct RepliesSheet: Identifiable {
    let id = UUID()
    let batch: SuggestionBatch
}

/// One of the four shortcuts on Home.
struct QuickTile: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A round badge saying what a set of replies answered: a prompt, a photo or a chat.
struct KindAvatar: View {
    let target: ReplyTarget
    var size: CGFloat = 38

    private var icon: String {
        if target.isChat || target.title == "Their message" { return "bubble.left" }
        if target.title.lowercased().hasPrefix("photo") { return "camera" }
        return "text.quote"
    }

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(target.isChat ? Theme.blue : Theme.accent)
            .frame(width: size, height: size)
            .background(target.isChat ? Theme.blueSoft : Theme.accentSoft)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}

/// Shown while replies are being written from Home.
struct WritingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.15).ignoresSafeArea()
            VStack(spacing: 10) {
                ProgressView()
                Text("Writing replies…").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Marks how a chat went (match, replied, no reply) on the reply you sent.
enum OutcomeMarker {
    static func mark(_ kind: FeedbackKind, on item: HistoryItem) async throws {
        guard let index = item.pickedIndex else { return }
        try await RizzAPI.feedback(kind, generationId: item.id, replyIndex: index, text: item.sentText)
    }
}

/// Is Back Tap working? Used by Home's status pill and the Setup screen.
enum SetupHealth {
    /// A Back Tap failed more recently than one worked (and within the last week).
    static var backTapFailing: Bool {
        let store = SharedStore.shared
        guard store.lastError != nil, let failed = store.lastErrorAt else { return false }
        if let worked = store.lastBackTap?.date, worked > failed { return false }
        return Date().timeIntervalSince(failed) < 7 * 24 * 3600
    }

    static var isHealthy: Bool { SharedStore.shared.isConfigured && !backTapFailing }
}
