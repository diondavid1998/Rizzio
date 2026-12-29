import Foundation

enum RizzError: LocalizedError {
    case notConfigured
    case server(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Open Rizzio → You → Back Tap & server and add your server URL and token."
        case .server(let msg): return msg
        case .network(let msg): return "Network problem: \(msg)"
        }
    }
}

/// Shortcuts only shows an action's error text when the error provides it this way;
/// otherwise it just says "Get Rizzio Replies encountered an error".
extension RizzError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        LocalizedStringResource(stringLiteral: errorDescription ?? "Something went wrong.")
    }
}

struct RizzResult: Decodable {
    let generationId: String
    let context: String
    let replies: [Reply]
    /// What the model read; side_topic is set when the prompt invites taking a side ("pineapple on pizza").
    struct ReadInfo: Decodable {
        let side_topic: String?
        var sides: [SideChoice]? = nil
        var visible_hooks: [String]? = nil
        /// What kind of message it is ("profile_prompt", "photo", "question"...) and where the chat is ("first_comment"...).
        var kind: String? = nil
        var stage: String? = nil
    }
    var read: ReadInfo? = nil
    /// Earlier Rizzio lines this chat screenshot shows got an answer (learned as real results).
    struct Outcome: Decodable { let kind: String; let text: String }
    var outcomes: [Outcome]? = nil
    var bySide: [String: SideSet]? = nil
}

/// Talks to the Rizzio backend (backend/ folder).
enum RizzAPI {
    private struct ImagePayload: Encodable { let data: String; let mediaType: String }
    private struct ErrorBody: Decodable { let error: String }
    private struct Empty: Decodable {}

    // MARK: Replies

    private struct ReplyPayload: Encodable {
        let mode: RizzMode
        let tone: String
        let text: String?
        let draft: String?
        let image: ImagePayload?
        var instruction: String? = nil
        var previous: [String]? = nil
        var length: String? = nil
        var earlierImages: [ImagePayload]? = nil
        var stance: String? = nil
        var stanceTopic: String? = nil
        var side: SideChoice? = nil
        var hook: String? = nil
        /// Written ahead of time for an option the user may not pick (not counted as their choice).
        var speculative: Bool? = nil
        /// What the phone saw on a Back Tap screenshot ("profile" / "chat"), so the server can think less on profiles.
        var looksLike: String? = nil
        /// "Pickup line" picked after Back Tap: pickup lines for this profile instead of ordinary replies.
        var pickup: Bool? = nil
    }

    static func generate(mode: RizzMode, tone: Tone? = nil, jpeg: Data? = nil, text: String? = nil, draft: String? = nil,
                         instruction: String? = nil, previous: [String] = [], length: ReplyLength? = nil,
                         earlier: [Data] = [], stance: String? = nil, stanceTopic: String? = nil,
                         side: SideChoice? = nil, hook: String? = nil, speculative: Bool = false, looksLike: String? = nil,
                         pickup: Bool = false) async throws -> RizzResult {
        let payload = ReplyPayload(
            mode: mode,
            tone: (tone ?? SharedStore.shared.tone).rawValue,
            text: text,
            draft: draft,
            image: jpeg.map { ImagePayload(data: $0.base64EncodedString(), mediaType: "image/jpeg") },
            instruction: instruction,
            previous: previous.isEmpty ? nil : previous,
            length: (length ?? SharedStore.shared.replyLength).rawValue,
            earlierImages: earlier.isEmpty ? nil : earlier.map { ImagePayload(data: $0.base64EncodedString(), mediaType: "image/jpeg") },
            stance: stance,
            stanceTopic: stanceTopic,
            side: side,
            hook: hook,
            speculative: speculative ? true : nil,
            looksLike: looksLike,
            pickup: pickup ? true : nil
        )
        return try await send("POST", "v1/replies", body: payload, timeout: 60)
    }

    /// What a quick read of the screen found (no replies yet): the prompt, what's on screen and the options to ask about.
    struct QuickRead: Decodable {
        let context: String
        var read: RizzResult.ReadInfo? = nil
    }

    /// Quick read (a few seconds), so Back Tap can ask its first question right away.
    static func readScreen(mode: RizzMode, jpeg: Data?, text: String? = nil, hook: String? = nil, looksLike: String? = nil,
                           tone: Tone? = nil, previous: [String] = [], instruction: String? = nil, askWhich: Bool? = nil,
                           ahead: Bool? = nil) async throws -> QuickRead {
        let body = AheadBody(mode: mode, jpeg: jpeg, text: text, hook: hook, looksLike: looksLike, tone: tone, previous: previous,
                             instruction: instruction, askWhich: askWhich, ahead: ahead)
        return try await send("POST", "v1/read", body: body, timeout: 30)
    }

    /// Starts the server writing the replies for a screen it just read, while the user picks how to reply
    /// (after "Let Rizzio pick"). Sent with the same settings the reply request will use, so the server can match them.
    static func prepareInBackground(mode: RizzMode, jpeg: Data?, looksLike: String? = nil, tone: Tone? = nil,
                                    previous: [String] = [], instruction: String? = nil) {
        let body = AheadBody(mode: mode, jpeg: jpeg, text: nil, hook: nil, looksLike: looksLike, tone: tone, previous: previous,
                             instruction: instruction, askWhich: nil, ahead: nil)
        Task { _ = try? await send("POST", "v1/prepare", body: body, timeout: 15) as Empty }
    }

    /// A quick read (or a prepare), with the settings the reply request will send: the server starts writing
    /// those replies right away. Tone, length, previous and instruction match `generate` exactly.
    private struct AheadBody: Encodable {
        let mode: RizzMode
        let image: ImagePayload?
        let text: String?
        let hook: String?
        let looksLike: String?
        let tone: String
        let length: String
        let previous: [String]?
        let instruction: String?
        /// Whether Back Tap will ask "Which one should I reply to?" when several prompts are on screen.
        let askWhich: Bool?
        /// false: don't write ahead (a fixed side is set, so "Let Rizzio decide" replies wouldn't be used).
        let ahead: Bool?

        init(mode: RizzMode, jpeg: Data?, text: String?, hook: String?, looksLike: String?, tone: Tone?, previous: [String],
             instruction: String?, askWhich: Bool?, ahead: Bool?) {
            self.mode = mode
            image = jpeg.map { ImagePayload(data: $0.base64EncodedString(), mediaType: "image/jpeg") }
            self.text = text
            self.hook = hook
            self.looksLike = looksLike
            self.tone = (tone ?? SharedStore.shared.tone).rawValue
            length = SharedStore.shared.replyLength.rawValue
            self.previous = previous.isEmpty ? nil : previous
            self.instruction = instruction
            self.askWhich = askWhich
            self.ahead = ahead
        }
    }

    /// Generates and saves the result so the keyboard picks it up.
    @discardableResult
    static func generateAndStore(
        mode: RizzMode,
        tone: Tone? = nil,
        jpeg: Data? = nil,
        text: String? = nil,
        draft: String? = nil,
        keepScreenshot: Bool = false,
        instruction: String? = nil,
        previous: [String] = [],
        earlier: [Data] = [],
        stance: String? = nil,
        stanceTopic: String? = nil,
        side: SideChoice? = nil,
        sideOptions: [SideChoice]? = nil,
        hook: String? = nil,
        looksLike: String? = nil,
        pickup: Bool = false
    ) async throws -> SuggestionBatch {
        let batch = try await generateBatch(mode: mode, tone: tone, jpeg: jpeg, text: text, draft: draft, instruction: instruction,
                                            previous: previous, earlier: earlier, stance: stance, stanceTopic: stanceTopic,
                                            side: side, sideOptions: sideOptions, hook: hook, looksLike: looksLike, pickup: pickup)
        use(batch, jpeg: jpeg, keepScreenshot: keepScreenshot)
        return batch
    }

    /// Makes a batch the current one: the keyboard and history pick it up.
    static func use(_ batch: SuggestionBatch, jpeg: Data? = nil, keepScreenshot: Bool = false) {
        if jpeg != nil, keepScreenshot { SharedStore.shared.saveScreenshot(jpeg) }
        SharedStore.shared.latestBatch = batch
    }

    /// Writes replies without making them the current set (instant side answers write each option ahead of time).
    static func generateBatch(
        mode: RizzMode,
        tone: Tone? = nil,
        jpeg: Data? = nil,
        text: String? = nil,
        draft: String? = nil,
        instruction: String? = nil,
        previous: [String] = [],
        earlier: [Data] = [],
        stance: String? = nil,
        stanceTopic: String? = nil,
        side: SideChoice? = nil,
        sideOptions: [SideChoice]? = nil,
        hook: String? = nil,
        speculative: Bool = false,
        looksLike: String? = nil,
        pickup: Bool = false
    ) async throws -> SuggestionBatch {
        let store = SharedStore.shared
        let result: RizzResult
        if store.engine == .free {
            // Apple Intelligence writes the replies on the phone; the server only stores them (if reachable).
            let me = try? await RizzAPI.me()
            let local = try await OnDeviceAI.replies(mode: mode, tone: tone ?? store.tone, jpeg: jpeg, text: text,
                                                     draft: draft, persona: store.persona, me: me,
                                                     instruction: instruction, previous: previous,
                                                     length: store.replyLength, earlier: earlier,
                                                     stance: stance, stanceTopic: stanceTopic, side: side, hook: hook, pickup: pickup)
            let saved = try? await saveGeneration(mode: mode, tone: tone ?? store.tone, context: local.context, replies: local.replies)
            result = RizzResult(generationId: saved ?? "", context: local.context, replies: local.replies,
                                read: .init(side_topic: local.sideTopic, sides: local.sideOptions))
        } else {
            result = try await generate(mode: mode, tone: tone, jpeg: jpeg, text: text, draft: draft,
                                        instruction: instruction, previous: previous, earlier: earlier,
                                        stance: stance, stanceTopic: stanceTopic, side: side, hook: hook, speculative: speculative, looksLike: looksLike,
                                        pickup: pickup)
        }
        // Did one of Rizzio's earlier lines get an answer? The phone reads the chat bubbles itself (no AI cost),
        // and the server matches them against what Rizzio wrote.
        if let jpeg, !speculative, looksLike != "profile" { reportOutcomesInBackground(jpeg) } // profiles have no chat to check
        let batch = SuggestionBatch(
            generationId: result.generationId.isEmpty ? nil : result.generationId,
            context: result.context,
            replies: result.replies,
            mode: mode,
            createdAt: Date(),
            hasScreenshot: jpeg != nil,
            sourceText: text,
            sourceDraft: draft,
            sideTopic: [stanceTopic, result.read?.side_topic].compactMap { $0 }.first { !$0.isEmpty },
            stance: stance,
            sideOptions: sideOptions ?? result.read?.sides,
            sideLabel: side?.label,
            visibleHooks: result.read?.visible_hooks,
            hook: hook,
            wins: result.outcomes?.count,
            bySide: result.bySide
        )
        return batch
    }

    /// The side tapped when the options were written ahead of time, so it counts as the user's choice.
    static func recordChoiceInBackground(_ side: String, generationId: String? = nil) {
        struct Body: Encodable { let side: String; let generationId: String? }
        Task { _ = try? await send("POST", "v1/choice", body: Body(side: side, generationId: generationId)) as Empty }
    }

    /// Free mode: the chat lines the phone read, so the server can spot earlier Rizzio lines that got an answer.
    static func reportOutcomesInBackground(_ jpeg: Data) {
        struct Line: Encodable { let from: String; let text: String }
        struct Body: Encodable { let lines: [Line] }
        struct Result: Decodable {}
        Task {
            guard let lines = try? OnDeviceAI.read(jpeg) else { return }
            let chat = lines.compactMap { l -> Line? in
                switch l.side { case .me: return Line(from: "me", text: l.text); case .them: return Line(from: "them", text: l.text); case .unknown: return nil }
            }
            guard chat.contains(where: { $0.from == "them" }) else { return }
            _ = try? await send("POST", "v1/outcomes", body: Body(lines: chat)) as Result
        }
    }

    // MARK: Reference library

    struct InspirationItem: Codable { let them: String; let reply: String }
    private struct InspirationRequest: Codable { let text: String; let mode: String; let limit: Int }
    private struct InspirationResponse: Codable { let items: [InspirationItem]; let own: [String]? }

    /// Relevant example exchanges from the server's built-in library, plus the user's own messages on the same topic,
    /// for the on-phone model. Never fails: empty if offline.
    static func inspiration(text: String, mode: RizzMode, limit: Int = 4) async -> (items: [InspirationItem], own: [String]) {
        let request = InspirationRequest(text: String(text.prefix(3000)), mode: mode.rawValue, limit: limit)
        let response: InspirationResponse? = try? await send("POST", "v1/inspiration", body: request, timeout: 5)
        return (response?.items ?? [], response?.own ?? [])
    }

    // MARK: Persona

    private struct PersonaEnvelope: Codable { let persona: Persona }

    static func persona() async throws -> Persona {
        let result: PersonaEnvelope = try await send("GET", "v1/me/persona")
        SharedStore.shared.persona = result.persona
        return result.persona
    }

    static func savePersona(_ persona: Persona) async throws {
        let result: PersonaEnvelope = try await send("PUT", "v1/me/persona", body: PersonaEnvelope(persona: persona))
        SharedStore.shared.persona = result.persona
    }

    static func autoTune() async throws -> AutoTuneResult {
        if SharedStore.shared.engine == .free { return try await OnDeviceAI.autoTune(me: try await me()) }
        return try await send("POST", "v1/me/persona/autotune", timeout: 90)
    }

    // MARK: Free mode storage (no AI on the server)

    private struct GenerationPayload: Encodable { let mode: RizzMode; let tone: String; let context: String; let replies: [Reply] }
    private struct GenerationSaved: Decodable { let generationId: String }

    static func saveGeneration(mode: RizzMode, tone: Tone, context: String, replies: [Reply]) async throws -> String {
        let saved: GenerationSaved = try await send("POST", "v1/generations",
                                                    body: GenerationPayload(mode: mode, tone: tone.rawValue, context: context, replies: replies))
        return saved.generationId
    }

    private struct ExamplesPayload: Encodable { let texts: [String] }
    private struct ProfilePayload: Codable { let voiceProfile: String }

    private struct PreviewPayload: Encodable {
        let mode: RizzMode
        let tone: String
        let text: String?
        let image: ImagePayload?
        let preview: Bool
        let persona: Persona
    }

    private struct PreviewResult: Decodable { let context: String; let replies: [Reply] }

    /// Test drive: replies with unsaved settings. Not saved to History and not learned from.
    static func preview(persona: Persona, text: String?, jpeg: Data?, mode: RizzMode = .prompt) async throws -> (context: String, replies: [Reply]) {
        if SharedStore.shared.engine == .free {
            let local = try await OnDeviceAI.replies(mode: jpeg != nil ? .auto : mode, tone: .me, jpeg: jpeg, text: text,
                                                     draft: nil, persona: persona, me: try? await me())
            return (local.context, local.replies)
        }
        let payload = PreviewPayload(
            mode: mode, tone: Tone.me.rawValue, text: text,
            image: jpeg.map { ImagePayload(data: $0.base64EncodedString(), mediaType: "image/jpeg") },
            preview: true, persona: persona
        )
        let result: PreviewResult = try await send("POST", "v1/replies", body: payload, timeout: 60)
        return (result.context, result.replies)
    }

    // MARK: Learning

    private struct FeedbackPayload: Encodable {
        let generationId: String?
        let replyIndex: Int?
        let kind: FeedbackKind
        let text: String?
    }

    static func feedback(_ kind: FeedbackKind, generationId: String?, replyIndex: Int? = nil, text: String? = nil) async throws {
        let _: Empty = try await send("POST", "v1/feedback", body: FeedbackPayload(generationId: generationId, replyIndex: replyIndex, kind: kind, text: text))
    }

    /// Fire-and-forget version for the keyboard: learning should never get in the way of typing.
    static func feedbackInBackground(_ kind: FeedbackKind, generationId: String?, replyIndex: Int? = nil, text: String? = nil) {
        Task.detached { try? await RizzAPI.feedback(kind, generationId: generationId, replyIndex: replyIndex, text: text) }
    }

    static func me() async throws -> MeResponse {
        try await send("GET", "v1/me")
    }

    private struct MePayload: Encodable { let aboutMe: String; let styleExamples: [String] }

    static func updateMe(aboutMe: String, styleExamples: [String]) async throws {
        let _: Empty = try await send("PUT", "v1/me", body: MePayload(aboutMe: aboutMe, styleExamples: styleExamples))
    }

    // MARK: Rate my profile

    private struct ReviewPayload: Encodable {
        let images: [ImagePayload]
        let goal: String
        let context: String
        let answers: String
        let fresh: Bool
    }

    /// The last review of your Hinge profile (nil review if there isn't one yet).
    static func profileReview() async throws -> ProfileReviewResponse {
        try await send("GET", "v1/profile/review")
    }

    /// Rates your own Hinge profile from screenshots (JPEGs, top to bottom). fresh: don't compare with the last review.
    static func reviewProfile(screenshots: [Data], goal: String, context: String, answers: String, fresh: Bool) async throws -> ProfileReviewResponse {
        let images = screenshots.map { ImagePayload(data: $0.base64EncodedString(), mediaType: "image/jpeg") }
        let body = ReviewPayload(images: images, goal: goal, context: context, answers: answers, fresh: fresh)
        return try await send("POST", "v1/profile/review", body: body, timeout: 240)
    }

    private struct VoiceGuidePayload: Encodable { let voiceGuide: String }

    /// Saves your voice guide (empty clears it). Rizzio follows it in every reply and relearns your voice from it.
    static func saveVoiceGuide(_ guide: String) async throws {
        let _: Empty = try await send("PUT", "v1/me", body: VoiceGuidePayload(voiceGuide: guide))
    }

    private struct LearnPayload: Encodable { let image: ImagePayload }
    private struct LearnResult: Decodable { let learned: [String] }

    /// Teach Rizzio from a screenshot of one of your own chats. Returns the messages it learned.
    static func learn(fromScreenshot jpeg: Data) async throws -> [String] {
        if SharedStore.shared.engine == .free {
            // Read the chat on the phone; only the text of your own messages goes to the server.
            let mine = try OnDeviceAI.myMessages(fromScreenshot: jpeg)
            if !mine.isEmpty {
                let _: Empty = try await send("POST", "v1/me/examples", body: ExamplesPayload(texts: mine))
            }
            return mine
        }
        let result: LearnResult = try await send(
            "POST", "v1/learn/screenshot",
            body: LearnPayload(image: ImagePayload(data: jpeg.base64EncodedString(), mediaType: "image/jpeg")),
            timeout: 60
        )
        return result.learned
    }

    private struct RebuildResult: Decodable { let voiceProfile: String }

    static func rebuildProfile() async throws -> String {
        if SharedStore.shared.engine == .free {
            let profile = try await OnDeviceAI.styleProfile(me: try await me())
            let saved: ProfilePayload = try await send("PUT", "v1/me/profile", body: ProfilePayload(voiceProfile: profile))
            return saved.voiceProfile
        }
        let result: RebuildResult = try await send("POST", "v1/me/rebuild", timeout: 90)
        return result.voiceProfile
    }

    private struct AboutSuggestion: Decodable { let about: String }

    /// A draft "About you" from what Rizzio has learned. Not saved: the user edits it and taps Save.
    static func suggestAbout() async throws -> String {
        if SharedStore.shared.engine == .free {
            return try await OnDeviceAI.suggestAbout(me: try await me())
        }
        let result: AboutSuggestion = try await send("POST", "v1/me/about/suggest", timeout: 60)
        return result.about
    }

    static func deleteExample(id: Int) async throws {
        let _: Empty = try await send("DELETE", "v1/me/examples/\(id)")
    }

    private struct LinesResult: Decodable { let lines: [SavedLine] }
    private struct LineBody: Encodable { let text: String; let useWhen: String }
    private struct LineResult: Decodable { let line: SavedLine }

    static func lines() async throws -> [SavedLine] {
        let r: LinesResult = try await send("GET", "v1/me/lines")
        return r.lines
    }

    @discardableResult
    static func addLine(_ text: String, useWhen: String = "") async throws -> SavedLine {
        let r: LineResult = try await send("POST", "v1/me/lines", body: LineBody(text: text, useWhen: useWhen))
        return r.line
    }

    static func deleteLine(id: Int) async throws {
        let _: Empty = try await send("DELETE", "v1/me/lines/\(id)")
    }

    /// Forget what the ranking model learned from your picks.
    static func resetTaste() async throws {
        let _: Empty = try await send("DELETE", "v1/me/taste")
    }

    static func resetMemory() async throws {
        let _: Empty = try await send("DELETE", "v1/me/memory")
    }

    private struct HistoryResult: Decodable { let items: [HistoryItem] }

    static func history() async throws -> [HistoryItem] {
        let result: HistoryResult = try await send("GET", "v1/history?limit=50")
        return result.items
    }

    // MARK: Importing exported chats

    /// Sends a file (WhatsApp .txt, Instagram/Telegram JSON, CSV, zip...) for the server to read. No AI involved.
    static func previewImport(filename: String, data: Data) async throws -> ImportPreview {
        let name = filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "upload"
        return try await sendRaw("v1/learn/file/preview?name=\(name)", data: data)
    }

    private struct CommitPayload: Encodable { let importId: String; let sender: String }
    private struct CommitResult: Decodable { let added: Int; let considered: Int }

    /// Saves only the chosen sender's messages. Returns how many new ones were learned.
    static func commitImport(importId: String, sender: String) async throws -> Int {
        let result: CommitResult = try await send("POST", "v1/learn/file/commit", body: CommitPayload(importId: importId, sender: sender))
        return result.added
    }

    static func examples(offset: Int, limit: Int = 50, query: String = "") async throws -> ExamplesPage {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return try await send("GET", "v1/me/examples?offset=\(offset)&limit=\(limit)&q=\(q)")
    }

    // MARK: Transport

    private static func sendRaw<R: Decodable>(_ path: String, data: Data) async throws -> R {
        let store = SharedStore.shared
        let base = store.serverURL.hasSuffix("/") ? store.serverURL : store.serverURL + "/"
        guard store.isConfigured, let url = URL(string: base + path) else { throw RizzError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(store.appToken)", forHTTPHeaderField: "Authorization")
        request.setValue(store.userId, forHTTPHeaderField: "X-Rizzio-User")
        let (body, response): (Data, URLResponse)
        do {
            (body, response) = try await URLSession.shared.upload(for: request, from: data)
        } catch {
            throw RizzError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error
                ?? (status == 413 ? "That file is too big (100 MB max). Unzip it and pick just the messages files." : "Server error (\(status)).")
            throw RizzError.server(msg)
        }
        do { return try JSONDecoder().decode(R.self, from: body) } catch { throw RizzError.server("Unexpected response from the server.") }
    }

    private struct NoBody: Encodable {}

    private static func send<R: Decodable>(_ method: String, _ path: String, timeout: TimeInterval = 20) async throws -> R {
        try await send(method, path, body: Optional<NoBody>.none, timeout: timeout)
    }

    private static func send<B: Encodable, R: Decodable>(_ method: String, _ path: String, body: B?, timeout: TimeInterval = 20) async throws -> R {
        let store = SharedStore.shared
        let base = store.serverURL.hasSuffix("/") ? store.serverURL : store.serverURL + "/"
        guard store.isConfigured, let url = URL(string: base + path) else { throw RizzError.notConfigured }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(store.appToken)", forHTTPHeaderField: "Authorization")
        request.setValue(store.userId, forHTTPHeaderField: "X-Rizzio-User")
        if store.engine == .premiumPlus { request.setValue("plus", forHTTPHeaderField: "X-Rizzio-Tier") }
        if let body { request.httpBody = try JSONEncoder().encode(body) }

        // The server restarts for a minute or two after each update (502/503/504, or the connection drops):
        // wait and try again a few times instead of failing right away.
        let waits: [UInt64] = [2, 4, 6] // short: iOS gives a Shortcuts action limited time
        var data = Data()
        var status = 0
        for attempt in 0...waits.count {
            do {
                let (body, response) = try await URLSession.shared.data(for: request)
                data = body
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if [502, 503, 504].contains(status), attempt < waits.count {
                    try await Task.sleep(nanoseconds: waits[attempt] * 1_000_000_000)
                    continue
                }
                break
            } catch let error as URLError where [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed].contains(error.code) && attempt < waits.count {
                try await Task.sleep(nanoseconds: waits[attempt] * 1_000_000_000)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RizzError.network(error.localizedDescription)
            }
        }
        guard (200..<300).contains(status) else {
            if [502, 503, 504].contains(status) || status == 0 {
                throw RizzError.server("Rizzio's server is restarting after an update. Try again in a minute.")
            }
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "Server error (\(status))."
            throw RizzError.server(msg)
        }
        do {
            return try JSONDecoder().decode(R.self, from: data)
        } catch {
            throw RizzError.server("Unexpected response from the server.")
        }
    }
}
