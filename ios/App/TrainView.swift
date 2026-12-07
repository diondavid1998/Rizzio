import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// "Train": upload your chats and messages so Rizzio learns how you talk.
struct TrainView: View {
    @State private var me: MeResponse?
    @State private var aboutMe = ""
    @State private var examplesText = ""
    @State private var uploadItems: [PhotosPickerItem] = []
    @State private var uploads: [UploadResult] = []
    @State private var progress: String?
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var isBusy = false
    @State private var confirmReset = false

    /// One line per upload in "Just learned": a summary, not every message (exports can be huge).
    struct UploadResult: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let count: Int
    }

    /// An exported chat waiting for you to say which sender is you.
    struct PendingImport: Identifiable {
        let filename: String
        let preview: ImportPreview
        var id: String { preview.importId }
    }

    @State private var showFileImporter = false
    @State private var choosing: PendingImport?
    @State private var importQueue: [PendingImport] = []
    @State private var importedThisRound = 0

    /// Rough "how well does Rizzio know you" meter: real messages count most, wins count extra.
    private var voiceMatch: Double {
        guard let stats = me?.stats else { return 0 }
        let score = Double(stats.examples) * 3 + Double(stats.wins) * 8 + Double(stats.picks)
        return min(score, 100)
    }

    var body: some View {
        // Pushed from You, inside its navigation stack.
        Group {
            Form {
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }

                Section {
                    VoiceMatchCard(score: voiceMatch, stats: me?.stats)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                // MARK: Upload
                Section {
                    PhotosPicker(selection: $uploadItems, maxSelectionCount: 20, matching: .images) {
                        HStack(spacing: 14) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Upload chat screenshots").font(.headline)
                                Text("Up to 20 at a time: Hinge, iMessage, Instagram, anything")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .disabled(isBusy)
                    Button { showFileImporter = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "doc.text")
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import from Files").font(.headline).foregroundStyle(Theme.ink)
                                Text("Any chat export or file: WhatsApp, iMessage, Instagram, Messenger, Telegram, SMS backups, Hinge, Tinder, PDF, Word, Excel, CSV, email, zip, or images")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .disabled(isBusy)
                    if let progress {
                        HStack { ProgressView(); Text(progress).font(.callout) }
                    }
                } header: {
                    Text("Upload data")
                } footer: {
                    Text("Rizzio only learns from your messages, not theirs: the right-hand bubbles in screenshots, or the sender you pick in an export. Files and screenshots aren't stored, only your messages.")
                }

                if !uploads.isEmpty {
                    Section("Just learned") {
                        ForEach(uploads.prefix(10)) { upload in
                            HStack {
                                Label(upload.title, systemImage: upload.icon).lineLimit(1)
                                Spacer()
                                Text(upload.count == 0 ? "none found" : "\(upload.count) messages")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // MARK: Messages
                Section {
                    TextField("One message per line", text: $examplesText, axis: .vertical)
                        .accessibilityIdentifier("examples")
                        .lineLimit(4...12)
                    Button("Save messages") { Task { await saveText() } }.disabled(isBusy)
                } header: {
                    Text("Messages that worked")
                } footer: {
                    Text("Paste comments or texts you've sent that got matches or great replies. These count the most.")
                }

                Section {
                    TextField("e.g. 27, NYC, nurse, into climbing and cooking, dry humor", text: $aboutMe, axis: .vertical)
                        .accessibilityIdentifier("aboutMe")
                        .lineLimit(2...5)
                    Button {
                        Task { await fillAbout() }
                    } label: {
                        Label("Fill in from what Rizzio knows", systemImage: "wand.and.stars")
                    }
                    .disabled(isBusy)
                    .accessibilityIdentifier("fillAbout")
                    Button("Save") { Task { await saveText() } }.disabled(isBusy)
                } header: {
                    Text("About you")
                } footer: {
                    Text("The only facts Rizzio uses about you in replies, so keep it current: job, city, hobbies, your kind of humor. Your uploaded chats only teach how you text.")
                }

                // MARK: What it knows
                Section {
                    if let profile = me?.voiceProfile, !profile.isEmpty {
                        Text(profile).font(.callout)
                    } else {
                        Text("Nothing yet. Upload a few chats above.").foregroundStyle(.secondary)
                    }
                    Button("Re-learn now") { Task { await busy("Re-learning your texting style…", done: "Updated how Rizzio thinks you text.") { _ = try await RizzAPI.rebuildProfile() } } }
                        .disabled(isBusy)
                } header: {
                    Text("How Rizzio thinks you talk")
                } footer: {
                    Text("Rizzio writes this itself and updates it as you use the keyboard. Next: open Persona → \"Match how I actually text\" to set the sliders from it.")
                }

                // MARK: What you go for (the ranking model)
                Section {
                    if let taste = me?.taste, taste.signals > 0 {
                        if !taste.likes.isEmpty {
                            LabeledContent("You go for", value: taste.likes.joined(separator: ", "))
                        }
                        if !taste.dislikes.isEmpty {
                            LabeledContent("You skip", value: taste.dislikes.joined(separator: ", "))
                        }
                        if let sides = me?.choices?.sides, !sides.isEmpty {
                            LabeledContent("Your usual approach", value: sides.sorted { $0.value > $1.value }.prefix(3).map(\.key).joined(separator: ", "))
                        }
                        LabeledContent("Learned from", value: "\(taste.signals) picks and results")
                        LabeledContent("Say in the ranking", value: "\(taste.share)%")
                        Button("Reset what it learned", role: .destructive) {
                            Task { await busy("Resetting…", done: "Reset. Rizzio will learn your taste again from your picks.") { try await RizzAPI.resetTaste() } }
                        }
                        .disabled(isBusy)
                    } else {
                        Text("Nothing yet. Pick the replies you send, edit them, or tap \"Not me\" on ones you'd never send.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("What you go for")
                } footer: {
                    Text("Rizzio writes 10 replies and shows you the best. As you pick, it learns which kinds you like and which get matches, and ranks those higher. Its say grows as it learns, up to 60%.")
                }

                Section {
                    NavigationLink {
                        VoiceGuideView()
                    } label: {
                        HStack {
                            Label("Your voice guide", systemImage: "doc.text")
                            Spacer()
                            if let guide = me?.voiceGuide, !guide.isEmpty {
                                Text("On").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("voiceGuideLink")
                } footer: {
                    Text("Your own rules for how you text: what you say, what you never say, what's funny, true stories. Import a .md or .txt file or paste it. Every Premium and Plus reply follows it.")
                }

                Section {
                    NavigationLink {
                        SavedLinesView()
                    } label: {
                        Label("Your best lines", systemImage: "star")
                    }
                } footer: {
                    Text("Openers you know work. Rizzio offers one word for word when it fits (Premium and Plus). Long-press any reply to save it here.")
                }

                if let stats = me?.stats, stats.examples > 0 {
                    Section {
                        NavigationLink {
                            LearnedMessagesView()
                        } label: {
                            HStack {
                                Text("Messages Rizzio learned from")
                                Spacer()
                                Text("\(stats.examples)").foregroundStyle(.secondary)
                            }
                        }
                    } footer: {
                        Text("Search them, or swipe to remove anything that isn't you.")
                    }
                }

                Section {
                    Button("Forget everything learned", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Keeps About you, your pasted messages, and your Persona sliders.")
                }
            }
            .themedList()
            .navigationTitle("What Rizzio knows")
            .keyboardDoneButton()
            .safeAreaInset(edge: .bottom) {
                StatusBanner(progress: progress, error: errorMessage, success: successMessage)
            }
            .task { await load() }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { Task { await importFiles(urls) } }
            }
            .sheet(item: $choosing) { pending in
                WhichOneIsYouSheet(filename: pending.filename, preview: pending.preview) { sender in
                    Task { await finishChoice(pending, sender: sender) }
                }
            }
            .refreshable { await load() }
            .onChange(of: uploadItems) { items in
                guard !items.isEmpty else { return }
                Task { await upload(items) }
            }
            .confirmationDialog("Forget everything Rizzio learned?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { Task { await busy("Forgetting…", done: "Rizzio forgot what it learned.") { try await RizzAPI.resetMemory() } } }
            }
        }
    }

    private func label(for source: String) -> String {
        switch source {
        case "won": return "Got a match or reply"
        case "edited": return "Your rewrite"
        case "imported": return "From your chats"
        case "picked": return "You picked this"
        default: return source
        }
    }

    /// Reloads what Rizzio knows. Doesn't clear an error from the action that just ran,
    /// so a failed save or upload stays visible instead of vanishing on reload.
    @MainActor private func load(keepMessages: Bool = false) async {
        do {
            let me = try await RizzAPI.me()
            self.me = me
            aboutMe = me.aboutMe
            examplesText = me.styleExamples.joined(separator: "\n")
            if !keepMessages { errorMessage = nil }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Puts a draft from what Rizzio has learned into the box. Nothing is saved until the user taps Save.
    @MainActor private func fillAbout() async {
        var draft = ""
        await busy("Reading what Rizzio knows about you…", done: "Here's a draft. Edit anything, then tap Save.") {
            draft = try await RizzAPI.suggestAbout()
        }
        if !draft.isEmpty { aboutMe = draft }
        else if errorMessage == nil { successMessage = nil; errorMessage = "Rizzio doesn't know enough yet. Upload more of your chats first." }
    }

    @MainActor private func saveText() async {
        let examples = examplesText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        await busy("Saving…", done: "Saved \(examples.count) message\(examples.count == 1 ? "" : "s"). Rizzio updated your texting style.") {
            try await RizzAPI.updateMe(aboutMe: aboutMe, styleExamples: examples)
            progress = "Updating your texting style…"
            _ = try await RizzAPI.rebuildProfile()
        }
    }

    @MainActor private func upload(_ items: [PhotosPickerItem]) async {
        var result = (screens: 0, learned: 0)
        await busy("Reading your chats…") {
            result = try await Learner.upload(items, progress: { progress = $0 }) { _, learned in
                uploads.insert(UploadResult(title: "Screenshot", icon: "photo", count: learned.count), at: 0)
            }
        }
        uploadItems = []
        if errorMessage == nil {
            if result.learned == 0 {
                errorMessage = "Couldn't find any of your messages in those screenshots. Use chats where your messages are on the right."
            } else {
                successMessage = "Learned \(result.learned) of your messages from \(result.screens) screenshot\(result.screens == 1 ? "" : "s")."
            }
        }
    }

    // MARK: Importing files

    @MainActor private func importFiles(_ urls: [URL]) async {
        importQueue = []
        importedThisRound = 0
        await busy("Reading your files…") {
            for (i, url) in urls.enumerated() {
                progress = "Reading \(url.lastPathComponent) (\(i + 1) of \(urls.count))…"
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                guard data.count <= 100 * 1024 * 1024 else {
                    throw RizzError.server("\(url.lastPathComponent) is over 100 MB. Unzip it and pick just the messages files.")
                }
                // Photos (by content, not just name: HEIC, PNG, JPEG...) are read like screenshots.
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true || UIImage(data: data) != nil {
                    guard let jpeg = ImageTools.compressedJPEG(from: data) else { continue }
                    let learned = try await RizzAPI.learn(fromScreenshot: jpeg)
                    importedThisRound += learned.count
                    uploads.insert(UploadResult(title: url.lastPathComponent, icon: "photo", count: learned.count), at: 0)
                    continue
                }
                let preview = try await RizzAPI.previewImport(filename: url.lastPathComponent, data: data)
                let pending = PendingImport(filename: url.lastPathComponent, preview: preview)
                // One named sender: just learn it. Unlabeled lines (no names in the file) always ask first.
                if preview.senders.count == 1 && !preview.senders[0].name.hasPrefix("Unlabeled") {
                    try await commit(pending, sender: preview.senders[0].name)
                } else {
                    importQueue.append(pending) // ask "which one is you?" after reading everything
                }
            }
        }
        if errorMessage == nil { await nextChoiceOrFinish() }
    }

    @MainActor private func commit(_ pending: PendingImport, sender: String) async throws {
        let added = try await RizzAPI.commitImport(importId: pending.preview.importId, sender: sender)
        importedThisRound += added
        uploads.insert(UploadResult(title: pending.filename, icon: "doc.text", count: added), at: 0)
    }

    @MainActor private func finishChoice(_ pending: PendingImport, sender: String?) async {
        choosing = nil
        if let sender {
            await busy("Saving your messages…") { try await commit(pending, sender: sender) }
        }
        if errorMessage == nil { await nextChoiceOrFinish() }
    }

    @MainActor private func nextChoiceOrFinish() async {
        if !importQueue.isEmpty {
            choosing = importQueue.removeFirst()
            return
        }
        guard importedThisRound > 0 else {
            if errorMessage == nil, !uploads.isEmpty { errorMessage = "No new messages from you were found." }
            return
        }
        let count = importedThisRound
        importedThisRound = 0
        await busy("Updating your texting style…", done: "Learned \(count) of your messages.") {
            _ = try await RizzAPI.rebuildProfile()
        }
    }

    @MainActor private func busy(_ message: String, done: String? = nil, _ work: () async throws -> Void) async {
        isBusy = true
        progress = message
        errorMessage = nil
        successMessage = nil
        do {
            try await work()
            successMessage = done
        } catch {
            errorMessage = error.localizedDescription
        }
        isBusy = false
        progress = nil
        await load(keepMessages: true)
    }
}

struct VoiceMatchCard: View {
    let score: Double
    let stats: MeResponse.Stats?

    private var caption: String {
        switch score {
        case ..<15: return "Rizzio barely knows you yet. Upload some chats."
        case ..<50: return "Getting there. A few more chats will sharpen it."
        case ..<85: return "Rizzio has a good read on how you talk."
        default: return "Rizzio texts like you. Keep marking the replies you send."
        }
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Theme.hairline, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: score / 100)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(score))%").font(Theme.serif(.headline, weight: .bold))
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text("Style match").font(Theme.serif(.title3, weight: .bold))
                Text(caption).font(.caption).foregroundStyle(.secondary)
                if let stats {
                    Text("\(stats.examples) messages · \(stats.picks) picks · \(stats.wins) wins")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}


/// "Your best lines": openers you know work, offered word for word when one fits.
/// Your voice guide: a document about how you text. Rizzio follows its rules, uses its true stories
/// as facts about you, and learns your voice from its style samples.
struct VoiceGuideView: View {
    @State private var text = ""
    @State private var saved = ""
    @State private var loaded = false
    @State private var showImporter = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    private static let maxLength = 15_000
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            if let successMessage {
                Section { Text(successMessage).foregroundStyle(.green) }
            }
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 320)
                    .font(.callout)
                    .accessibilityIdentifier("voiceGuideText")
            } header: {
                Text("Your guide")
            } footer: {
                Text("\(text.count) / \(Self.maxLength) characters. Use headings like Voice rules, Hard avoids, Humor that works, True-story bank and Style samples. Lines under Style samples also teach Rizzio your voice.")
            }
            Section {
                Button {
                    showImporter = true
                } label: {
                    Label("Import a file (.md or .txt)", systemImage: "square.and.arrow.down")
                }
                Button {
                    Task { await save() }
                } label: {
                    Label(isSaving ? "Saving…" : "Save", systemImage: "checkmark")
                }
                .disabled(isSaving || !loaded || trimmed == saved.trimmingCharacters(in: .whitespacesAndNewlines) || text.count > Self.maxLength)
                .accessibilityIdentifier("saveVoiceGuide")
                if !saved.isEmpty {
                    Button("Remove guide", role: .destructive) {
                        text = ""
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            } footer: {
                Text("Saved on your Rizzio server, never shared. Its true stories become facts Rizzio may use (it keeps your \"don't claim\" notes); parts about output format or briefing are ignored. Free mode doesn't use it.")
            }
        }
        .themedList()
        .navigationTitle("Your voice guide")
        .task { await load() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "md") ?? .plainText, .item]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func load() async {
        do {
            let me = try await RizzAPI.me()
            saved = me.voiceGuide ?? ""
            if !loaded { text = saved }
            loaded = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            errorMessage = "Couldn't read that file. Use a .md or .txt file."
            return
        }
        text = content
        errorMessage = content.count > Self.maxLength ? "That file is \(content.count) characters; the limit is \(Self.maxLength). Trim it, then Save." : nil
        successMessage = content.count > Self.maxLength ? nil : "Imported \(url.lastPathComponent). Tap Save."
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await RizzAPI.saveVoiceGuide(trimmed)
            saved = trimmed
            text = trimmed
            errorMessage = nil
            successMessage = trimmed.isEmpty ? "Guide removed." : "Saved. Rizzio follows it from your next reply and is relearning your voice with it."
        } catch {
            errorMessage = error.localizedDescription
            successMessage = nil
        }
    }
}

struct SavedLinesView: View {
    @State private var lines: [SavedLine] = []
    @State private var newText = ""
    @State private var newUseWhen = ""
    @State private var errorMessage: String?

    var body: some View {
        Form {
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            Section {
                TextField("The line, exactly as you send it", text: $newText, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("newLine")
                TextField("Use when (optional), e.g. a travel prompt", text: $newUseWhen)
                Button("Save line") { Task { await add() } }
                    .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Add a line")
            }
            Section {
                if lines.isEmpty {
                    Text("No lines yet.").foregroundStyle(.secondary)
                }
                ForEach(lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text)
                        if !line.useWhen.isEmpty {
                            Text("Use when: \(line.useWhen)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in Task { await remove(idx) } }
            } header: {
                Text("Saved")
            } footer: {
                Text("Swipe to delete. A saved line is sent exactly as you wrote it.")
            }
        }
        .themedList()
        .navigationTitle("Your best lines")
        .task { await load() }
    }

    private func load() async {
        do { lines = try await RizzAPI.lines(); errorMessage = nil } catch { errorMessage = error.localizedDescription }
    }

    private func add() async {
        do {
            try await RizzAPI.addLine(newText.trimmingCharacters(in: .whitespacesAndNewlines), useWhen: newUseWhen.trimmingCharacters(in: .whitespacesAndNewlines))
            newText = ""; newUseWhen = ""
            await load()
        } catch { errorMessage = error.localizedDescription }
    }

    private func remove(_ idx: IndexSet) async {
        for i in idx { try? await RizzAPI.deleteLine(id: lines[i].id) }
        await load()
    }
}
