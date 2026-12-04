import SwiftUI

enum ChatsFilter: String, CaseIterable {
    case all, waiting, replied, matched
}

/// Chats: every set of replies, what you sent and how it went. Marking how it went is how Rizzio learns what works.
struct ChatsView: View {
    @EnvironmentObject private var router: AppRouter
    @State private var items: [HistoryItem] = []
    @State private var errorMessage: String?
    @State private var loaded = false

    private var sent: Int { items.filter { $0.pickedIndex != nil }.count }
    private var gotReply: Int { items.filter { $0.status == .replied || $0.status == .match }.count }
    private var matches: Int { items.filter { $0.status == .match }.count }
    private var waiting: Int { items.filter { $0.status == .waiting }.count }

    private var filtered: [HistoryItem] {
        switch router.chatsFilter {
        case .all: return items
        case .waiting: return items.filter { $0.status == .waiting }
        case .replied: return items.filter { $0.status == .replied }
        case .matched: return items.filter { $0.status == .match }
        }
    }

    private struct DaySection: Identifiable {
        let title: String
        let items: [HistoryItem]
        var id: String { title }
    }

    /// Today, Yesterday, This week, Earlier.
    private var sections: [DaySection] {
        let calendar = Calendar.current
        var order: [String] = []
        var groups: [String: [HistoryItem]] = [:]
        for item in filtered {
            let title: String
            if let date = item.date {
                if calendar.isDateInToday(date) { title = "Today" }
                else if calendar.isDateInYesterday(date) { title = "Yesterday" }
                else if Date().timeIntervalSince(date) < 7 * 24 * 3600 { title = "This week" }
                else { title = "Earlier" }
            } else {
                title = "Earlier"
            }
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(item)
        }
        return order.map { DaySection(title: $0, items: groups[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    statsCard
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    filterChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
                if loaded && filtered.isEmpty && errorMessage == nil {
                    Section {
                        Text(emptyText).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .listRowBackground(Theme.card)
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            NavigationLink {
                                HistoryDetailView(item: item) { Task { await load() } }
                            } label: {
                                ChatRow(item: item)
                            }
                            .listRowBackground(Theme.card)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if item.pickedIndex != nil {
                                    Button { Task { await mark(.ignored, item) } } label: { Label("No reply", systemImage: "moon.zzz") }
                                        .tint(.gray)
                                    Button { Task { await mark(.replied, item) } } label: { Label("Replied", systemImage: "bubble.left") }
                                        .tint(Theme.blue)
                                    Button { Task { await mark(.match, item) } } label: { Label("Match", systemImage: "heart") }
                                        .tint(Theme.accent)
                                }
                            }
                        }
                    } header: {
                        Text(section.title)
                    }
                }
                if !items.isEmpty {
                    Section {
                        Text("Swipe a row left to mark how it went. Every mark teaches the ranking.")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .themedList()
            .navigationTitle("Chats")
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private var emptyText: String {
        switch router.chatsFilter {
        case .all: return "Your replies show up here after a Back Tap. Mark which ones got a match so Rizzio learns what works."
        case .waiting: return "Nothing waiting. Every reply you sent is marked."
        case .replied: return "No replies marked yet."
        case .matched: return "No matches marked yet."
        }
    }

    private var statsCard: some View {
        HStack(spacing: 0) {
            stat(sent, "sent", Theme.ink)
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 40)
            stat(gotReply, "got a reply", Theme.blue)
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 40)
            stat(matches, "matches", Theme.accent)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    private func stat(_ value: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(Theme.serif(.title2)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(.all, "All")
                chip(.waiting, waiting > 0 ? "Waiting · \(waiting)" : "Waiting")
                chip(.replied, "Replied")
                chip(.matched, "Matched")
            }
        }
    }

    private func chip(_ filter: ChatsFilter, _ label: String) -> some View {
        let on = router.chatsFilter == filter
        return Button { router.chatsFilter = filter } label: {
            ChipLabel(text: label, selected: on, dark: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.\(filter.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @MainActor private func load() async {
        do {
            items = try await RizzAPI.history()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        loaded = true
    }

    @MainActor private func mark(_ kind: FeedbackKind, _ item: HistoryItem) async {
        do {
            try await OutcomeMarker.mark(kind, on: item)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One set of replies in Chats: what it answered, what you sent, how it went.
struct ChatRow: View {
    let item: HistoryItem

    var body: some View {
        let target = item.target
        HStack(spacing: 12) {
            KindAvatar(target: target)
            VStack(alignment: .leading, spacing: 2) {
                (Text(target.title).fontWeight(.semibold).foregroundColor(Theme.ink)
                    + Text(" · \(target.words)").foregroundColor(Theme.muted))
                    .font(.subheadline)
                    .lineLimit(1)
                Text(item.sentText ?? "Nothing picked yet")
                    .font(.footnote)
                    .foregroundStyle(item.sentText == nil ? Theme.muted : Theme.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            StatusChip(status: item.status)
        }
        .padding(.vertical, 4)
    }
}

/// Waiting, Replied, Match, No reply or Not sent.
struct StatusChip: View {
    let status: HistoryItem.Status

    private var style: (label: String, icon: String?, fg: Color, bg: Color, outline: Bool) {
        switch status {
        case .match: return ("Match", "heart.fill", Theme.accent, Theme.accentSoft, false)
        case .replied: return ("Replied", nil, Theme.blue, Theme.blueSoft, false)
        case .waiting: return ("Waiting", nil, Theme.inkSoft, Theme.paperDeep, false)
        case .noReply: return ("No reply", nil, Theme.muted, .clear, true)
        case .notSent: return ("Not sent", nil, Theme.muted, .clear, true)
        }
    }

    var body: some View {
        let s = style
        HStack(spacing: 4) {
            if let icon = s.icon { Image(systemName: icon).font(.caption2) }
            Text(s.label)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .foregroundStyle(s.fg)
        .background(s.bg)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(s.outline ? Theme.hairline : Color.clear, lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("status.\(s.label.lowercased().replacingOccurrences(of: " ", with: ""))")
    }
}

/// One set of replies: which you sent, your edit, and how it went.
struct HistoryDetailView: View {
    let item: HistoryItem
    var onChange: () -> Void

    @State private var selected: Int?
    @State private var sentText = ""
    @State private var outcome: String?
    @State private var saved = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let target = item.target
                VStack(alignment: .leading, spacing: 6) {
                    (Text(target.title).fontWeight(.semibold).foregroundColor(Theme.ink)
                        + Text(target.isChat ? " · their last message" : " · their words").foregroundColor(Theme.muted))
                        .font(.footnote)
                    Text(target.words)
                        .font(Theme.serif(.title3, weight: .regular))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                }
                .card(radius: 18)

                SectionLabel("Which one did you send?")
                VStack(spacing: 10) {
                    ForEach(Array(item.replies.enumerated()), id: \.offset) { index, reply in
                        Button {
                            selected = index
                            sentText = reply.text
                            saved = false
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: selected == index ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selected == index ? Theme.accent : Theme.hairline)
                                Spacer(minLength: 20)
                                VStack(alignment: .trailing, spacing: 3) {
                                    MineBubble(text: reply.text)
                                    Text(reply.angle).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).padding(.trailing, 4)
                                }
                            }
                            .opacity(item.rejected.contains(index) ? 0.45 : 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected == index ? .isSelected : [])
                    }
                }

                if selected != nil {
                    SectionLabel("Did you change it?")
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("What you actually sent", text: $sentText, axis: .vertical)
                            .accessibilityIdentifier("sentText")
                            .lineLimit(1...5)
                            .onChange(of: sentText) { _ in saved = false }
                        Text("Your edits teach Rizzio how you really text.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    .card(padding: 14, radius: 16)

                    SectionLabel("How did it go?")
                    HStack(spacing: 8) {
                        outcomeChip(nil, "Not yet")
                        outcomeChip("match", "Matched")
                        outcomeChip("replied", "Replied")
                        outcomeChip("ignored", "No reply")
                    }

                    Button { Task { await save() } } label: {
                        Text(saved ? "Saved ✓" : "Save")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(saved ? Theme.good : Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                    .accessibilityLabel(saved ? "Saved ✓" : "Save")
                    .padding(.top, 4)
                }

                if let errorMessage {
                    Text(errorMessage).font(.subheadline).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(item.target.title)
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .onAppear {
            selected = item.pickedIndex
            if let i = item.pickedIndex, i < item.replies.count {
                sentText = item.signals.last(where: { $0.kind == "edited" })?.text ?? item.replies[i].text
            }
            outcome = item.outcome
            saved = false
        }
    }

    private func outcomeChip(_ value: String?, _ label: String) -> some View {
        let on = outcome == value
        return Button {
            outcome = value
            saved = false
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .background(on ? Theme.accent : Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? Color.clear : Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("outcome.\(value ?? "none")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @MainActor private func save() async {
        guard let index = selected else { return }
        let reply = item.replies[index].text
        let sent = sentText.trimmingCharacters(in: .whitespacesAndNewlines)
        isSaving = true
        defer { isSaving = false }
        do {
            if item.pickedIndex != index {
                try await RizzAPI.feedback(.picked, generationId: item.id, replyIndex: index)
            }
            if !sent.isEmpty, sent != reply {
                try await RizzAPI.feedback(.edited, generationId: item.id, replyIndex: index, text: sent)
            }
            if let outcome, outcome != item.outcome, let kind = FeedbackKind(rawValue: outcome) {
                try await RizzAPI.feedback(kind, generationId: item.id, replyIndex: index, text: sent.isEmpty ? nil : sent)
            }
            saved = true
            errorMessage = nil
            onChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
