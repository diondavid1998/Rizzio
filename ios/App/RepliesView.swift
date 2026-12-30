import SwiftUI

/// All the replies for one screen: pick a side on their take, tap a reply to copy it, or ask for another angle.
/// The same set the keyboard shows; whatever you pick here is what Rizzio learns from.
struct RepliesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The set as first written ("Rizzio decides"), to switch back to after trying a side.
    private let original: SuggestionBatch
    @State private var batch: SuggestionBatch
    @State private var side: String?
    @State private var copied: Int?
    @State private var rejected: Set<Int> = []
    @State private var toast: String?
    /// Counts the toasts, so an older one's timer can't hide a newer one with the same words.
    @State private var toastCount = 0
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var askingTake = false
    @State private var take = ""
    /// Called once the server has your pick, so the screen behind can show it.
    private let onPicked: () -> Void

    init(batch: SuggestionBatch, onPicked: @escaping () -> Void = {}) {
        self.onPicked = onPicked
        original = batch
        _batch = State(initialValue: batch)
        _side = State(initialValue: batch.sideLabel)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    promptCard
                    if let options = batch.sideOptions, !options.isEmpty {
                        sidePicker(options)
                    }
                    if let errorMessage {
                        Text(errorMessage).font(.subheadline).foregroundStyle(Theme.accent)
                    }
                    replyList
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
            bottomBar
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let toast {
                Toast(text: toast)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 92)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
            }
        }
        .presentationDragIndicator(.visible)
        .alert("Your take", isPresented: $askingTake) {
            TextField("e.g. tease her about the geese", text: $take)
                .accessibilityIdentifier("ownTake")
            Button("Write replies") { Task { await rewrite(instruction: take) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Say how you'd come at it. Rizzio writes 5 replies that way, in your voice.")
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center) {
            Text("Your replies")
                .font(Theme.serif(.title2))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.card)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("replies.close")
        }
    }

    private var promptCard: some View {
        let target = batch.target
        return VStack(alignment: .leading, spacing: 6) {
            (Text(target.title).fontWeight(.semibold).foregroundColor(Theme.ink)
                + Text(target.isChat ? " · their last message" : " · their exact words").foregroundColor(Theme.muted))
                .font(.footnote)
            Text(target.words)
                .font(Theme.serif(.title3, weight: .regular))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
        }
        .card(padding: 16, radius: 18)
    }

    private func sidePicker(_ options: [SideChoice]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(sideQuestion).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { pickSide(nil) } label: {
                        ChipLabel(text: "Rizzio decides", selected: side == nil, height: 40)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(side == nil ? .isSelected : [])
                    ForEach(options, id: \.self) { option in
                        Button { pickSide(option) } label: {
                            ChipLabel(text: option.label, selected: side == option.label, height: 40)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityAddTraits(side == option.label ? .isSelected : [])
                    }
                }
                .padding(.trailing, 20)
            }
            .padding(.trailing, -20)
            .disabled(isLoading)
        }
    }

    private var sideQuestion: String {
        let topic = batch.sideTopic ?? ""
        if topic.lowercased().contains("lie") { return "Which one's the lie?" }
        if !topic.isEmpty { return "Your take on “\(topic)”" }
        return "Come at it as"
    }

    @ViewBuilder
    private var replyList: some View {
        if isLoading {
            HStack(spacing: 10) {
                ProgressView()
                Text("Writing replies…").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            VStack(alignment: .trailing, spacing: 10) {
                ForEach(Array(batch.replies.enumerated()), id: \.offset) { index, reply in
                    Button { copy(index) } label: {
                        VStack(alignment: .trailing, spacing: 4) {
                            MineBubble(text: reply.text)
                                .frame(maxWidth: 330, alignment: .trailing)
                            HStack(spacing: 4) {
                                if copied == index {
                                    Image(systemName: "checkmark")
                                    Text("Copied")
                                } else {
                                    if index == 0 { Image(systemName: "star.fill").foregroundStyle(Theme.accent) }
                                    Text(index == 0 ? "Rizzio's pick · \(reply.angle)" : reply.angle)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(copied == index ? Theme.good : Theme.muted)
                            .padding(.trailing, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(rejected.contains(index) ? 0.4 : 1)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Copies it")
                    .contextMenu {
                        Button { copy(index) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button {
                            Task { try? await RizzAPI.addLine(reply.text); show("Saved to your best lines.") }
                        } label: { Label("Save to my best lines", systemImage: "star") }
                        Button(role: .destructive) { reject(index) } label: { Label("Not me", systemImage: "hand.thumbsdown") }
                    }
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button { Task { await rewrite(instruction: nil) } } label: {
                Label("Different angle", systemImage: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.ink)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("replies.redo")
            Button { take = ""; askingTake = true } label: {
                Label("My own take", systemImage: "pencil")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("replies.take")
        }
        .disabled(isLoading || !canRewrite)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    // MARK: Actions

    /// Rewriting needs what the replies were written for: the saved screenshot or the copied text.
    private var canRewrite: Bool {
        (batch.hasScreenshot && SharedStore.shared.loadScreenshot() != nil) || batch.sourceText != nil || batch.sourceDraft != nil
    }

    private func copy(_ index: Int) {
        let text = batch.replies[index].text
        UIPasteboard.general.string = text
        Haptics.success()
        copied = index
        show(batch.target.isChat ? "Copied. Paste it in your chat." : "Copied. Paste it in Hinge.")
        guard let id = batch.generationId else { return }
        let store = SharedStore.shared
        if let last = store.lastBackTap, last.generationId == id || last.replies == original.replies.map(\.text) {
            store.lastBackTap?.picked = true
        }
        // So the keyboard can tell later if you changed it before sending.
        store.pendingInsert = PendingInsert(generationId: id, replyIndex: index, text: text)
        let done = onPicked
        Task {
            try? await RizzAPI.feedback(.picked, generationId: id, replyIndex: index)
            await MainActor.run { done() }
        }
    }

    private func reject(_ index: Int) {
        Haptics.tap()
        rejected.insert(index)
        guard let id = batch.generationId else { return }
        RizzAPI.feedbackInBackground(.rejected, generationId: id, replyIndex: index)
    }

    private func show(_ text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { toast = text }
        toastCount += 1
        let shown = toastCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard toastCount == shown else { return }
            withAnimation(.easeOut(duration: 0.25)) { toast = nil }
        }
    }

    /// Picks a side on their take. Replies for each side were written with the first set, so this is instant;
    /// if one wasn't, Rizzio writes it now.
    private func pickSide(_ option: SideChoice?) {
        Haptics.selection()
        copied = nil
        rejected = []
        guard let option else {
            side = nil
            batch = original
            RizzAPI.use(original)
            return
        }
        side = option.label
        if let set = original.bySide?[option.label], set.replies.count >= 3 {
            let switched = original.switched(to: set, side: option)
            batch = switched
            RizzAPI.use(switched)
            RizzAPI.recordChoiceInBackground(option.label, generationId: set.generationId)
            return
        }
        Task { await rewrite(instruction: nil, side: option) }
    }

    @MainActor private func rewrite(instruction: String?, side: SideChoice? = nil) async {
        let current = batch
        let jpeg = current.hasScreenshot ? SharedStore.shared.loadScreenshot() : nil
        guard jpeg != nil || current.sourceText != nil || current.sourceDraft != nil else {
            errorMessage = "Back Tap the screen again to get new replies."
            return
        }
        let trimmed = instruction?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ask = (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(300))
        let chosenSide = side ?? current.sideOptions?.first { $0.label == self.side }
        isLoading = true
        errorMessage = nil
        copied = nil
        rejected = []
        defer { isLoading = false }
        do {
            var fresh = try await RizzAPI.generateAndStore(
                mode: current.mode, tone: SharedStore.shared.tone, jpeg: jpeg, text: current.sourceText,
                draft: current.sourceDraft, instruction: ask, previous: current.replies.map(\.text),
                stanceTopic: current.sideTopic, side: chosenSide, sideOptions: current.sideOptions, hook: current.hook
            )
            // Keep the side options on screen even if this answer didn't send them again.
            if fresh.sideOptions == nil, let options = current.sideOptions { fresh.sideOptions = options }
            batch = fresh
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
