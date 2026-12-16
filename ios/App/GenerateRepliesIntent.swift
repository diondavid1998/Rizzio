import AppIntents
import SwiftUI
import UIKit
import Foundation

/// Shows up in the Shortcuts app as "Get Rizzio Replies".
/// Shortcut: Take Screenshot → Get Rizzio Replies. Assign it to Back Tap.
/// Runs in the background, so you never leave Hinge.
struct GenerateRepliesIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Rizzio Replies"
    static var description = IntentDescription("Reads a screenshot (a dating profile or a chat) and writes 5 replies. Open the Rizzio keyboard to use them.")
    static var openAppWhenRun: Bool = false

    /// Connects to the previous action's output (Take Screenshot) automatically, so nobody has to pick a file.
    /// Optional: if it's empty, the screenshot is taken from the clipboard (Take Screenshot → Copy to Clipboard → this).
    @Parameter(title: "Screenshot", supportedTypeIdentifiers: ["public.image"], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Get Rizzio replies for \(\.$screenshot)") {
            \.$kind
            \.$tone
            \.$side
            \.$pickHere
            // Has to be listed here: since iOS 18, the "Type my own…" text box doesn't appear for a parameter
            // left out of the summary (requestValue fails with error 4099 instead).
            \.$myTake
        }
    }

    @Parameter(title: "Type", default: .auto)
    var kind: ScreenKind

    @Parameter(title: "Tone (optional)")
    var tone: ToneOption?

    /// Which side of their take to reply from ("11am church over 9am"): ask each time, or always use one.
    /// Asked only when Scan photos is off (replies are about their prompts, not photos).
    @Parameter(title: "Pick a side", default: .ask)
    var side: SideOption

    /// Holds the side picked from the options Rizzio offers for this prompt ("Team 11am"). Filled when it asks.
    @Parameter(title: "Picked side", default: "")
    var pickedSide: String

    /// When several prompts or photos are on screen: ask which one to reply to, or let Rizzio pick.
    @Parameter(title: "Pick what to reply to", default: true)
    var askWhichPrompt: Bool

    /// Rizzio shows the replies, you tap one, it's copied and noted as your pick (no Choose from List needed).
    @Parameter(title: "Pick and copy here", default: true)
    var pickHere: Bool

    /// Holds the reply you tapped.
    @Parameter(title: "Picked reply", default: "")
    var pickedReply: String

    /// Holds what you type after picking "Type my own…": how Rizzio should tackle the reply.
    @Parameter(title: "Your own take", description: "Rizzio asks for this when you pick \"Type my own…\". Leave it empty here.", default: "")
    var myTake: String

    /// Holds the prompt or photo picked when it asks.
    @Parameter(title: "Picked prompt", default: "")
    var pickedHook: String

    /// Holds the answer to "Still writing your replies…" (see TimeGuard).
    @Parameter(title: "Still writing", default: "")
    var stillWriting: String

    /// The text box after "Type my own…": where you want the replies to go, in your own words.
    static let ownTakeQuestion = "Where should the replies go? Say it your way, e.g. tease the 9am thing, ask about the dog, suggest tacos"

    /// Returns the 5 replies as a list, so the shortcut can show them with "Choose from List" and copy the one you tap.
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        try await BackTapLog.track(progress: reportedProgress) { try await run() }
    }

    /// iOS 17+: the progress Shortcuts watches (see Heartbeat).
    private var reportedProgress: Progress? {
        if #available(iOS 17.0, *) { return progress }
        return nil
    }

    private func run() async throws -> some IntentResult & ReturnsValue<[String]> {
        // The connected Screenshot, or else an image on the clipboard (when the shortcut copies it there).
        let raw = screenshot?.data ?? UIPasteboard.general.image?.pngData()
        guard let raw, let jpeg = ImageTools.compressedJPEG(from: raw) else {
            throw RizzError.server("No screenshot reached Rizzio. In your shortcut, add Copy to Clipboard between Take Screenshot and Get Rizzio Replies.")
        }
        let mode: RizzMode
        switch kind {
        case .auto: mode = .auto
        case .profile: mode = .prompt
        case .chat: mode = .chat
        }
        // Screenshots from the last few minutes are usually the same profile, scrolled: send them too.
        let store = SharedStore.shared
        // Every screenshot is read on its own: nothing from earlier Back Taps is mixed in.
        let earlier: [Data] = []
        let pickedTone = tone.flatMap { Tone(rawValue: $0.rawValue) }
        // A quick on-phone read (no AI): bubbles on both sides means a chat. Profiles get lighter, faster thinking.
        let looksLike: String? = mode == .auto ? ((try? OnDeviceAI.read(jpeg, fast: true)).map { lines in
            lines.contains { $0.side == .me } && lines.contains { $0.side == .them } ? "chat" : "profile"
        }) : nil
        // Back Tapped the same screen again within 3 minutes: the last replies (or their angle) didn't work.
        // Don't repeat them; if none was picked, say so (a mild "not these" for the ranking) and change the angle.
        let fingerprint = ImageTools.fingerprint(jpeg)
        var avoid: [String] = []
        var redoNote: String? = nil
        if let fp = fingerprint, let last = store.lastBackTap, Date().timeIntervalSince(last.date) < 180,
           ImageTools.distance(fp, last.fingerprint) <= 3 {
            avoid = last.replies
            if !last.picked {
                redoNote = "The user Back Tapped this same screen again without picking any of the earlier replies: they didn't like those or their angle. Take clearly different angles and forms this time."
                if let id = last.generationId { RizzAPI.feedbackInBackground(.redo, generationId: id) }
            }
        }
        var batch: SuggestionBatch
        if store.engine != .free {
            // Premium / Plus: a quick read first (2-4 s) so the first question shows up right away, then the replies
            // are written once, for the choice made. A long wait before a question gets the shortcut dropped by iOS
            // (error 4099: the connection to the shortcut was interrupted).
            var quick = try await TimeGuard.run($stillWriting) { try await RizzAPI.readScreen(mode: mode, jpeg: jpeg, looksLike: looksLike) }
            var chosenHook: String? = nil
            let hooks = (quick.read?.visible_hooks ?? []).filter { !$0.isEmpty }
            if askWhichPrompt, hooks.count >= 2 {
                let letRizzio = "Let Rizzio pick"
                BackTapLog.step("waiting for you to pick a prompt", asking: true)
                let picked = try await $pickedHook.requestDisambiguation(
                    among: hooks + [letRizzio],
                    dialog: IntentDialog(stringLiteral: "Which one should I reply to?")
                )
                if picked != letRizzio {
                    chosenHook = picked
                    BackTapLog.step("reading the prompt you picked")
                    quick = try await TimeGuard.run($stillWriting) { try await RizzAPI.readScreen(mode: mode, jpeg: jpeg, hook: picked, looksLike: looksLike) }
                }
            }
            let topic = quick.read?.side_topic ?? ""
            let options = quick.read?.sides ?? []
            var chosenSide: SideChoice? = nil
            var stance: String? = nil
            var instruction = redoNote
            if !topic.isEmpty, side != .decide {
                if side == .ask, !options.isEmpty {
                    let isLieGame = topic == "which is the lie"
                    let decide = isLieGame ? "Let Rizzio guess" : "Let Rizzio decide"
                    let typeOwn = "Type my own…"
                    let title = isLieGame ? "Which one's the lie?" : topic == "how to reply" ? "How should I reply?" : "\(topic.prefix(1).uppercased() + topic.dropFirst()): which side?"
                    BackTapLog.step("waiting for you to pick a side", asking: true)
                    let picked = try await $pickedSide.requestDisambiguation(
                        among: options.map(\.label) + [typeOwn, decide],
                        dialog: IntentDialog(stringLiteral: title)
                    )
                    if picked == typeOwn {
                        // A text box: say in your own words how to tackle it ("agree but tease her about the 9am").
                        BackTapLog.step("waiting for your own take", asking: true)
                        let take = try await $myTake.requestValue(IntentDialog(stringLiteral: Self.ownTakeQuestion))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !take.isEmpty { instruction = "Reply the way the user wants to tackle it: \(take.prefix(250)). All 5 messages follow this." }
                    } else {
                        chosenSide = options.first { $0.label == picked } // nil = Let Rizzio decide: best across every option
                    }
                } else {
                    stance = side.stance
                }
            }
            BackTapLog.step("writing replies")
            let instructionNow = instruction, stanceNow = stance, sideNow = chosenSide, hookNow = chosenHook
            batch = try await TimeGuard.run($stillWriting) {
                try await RizzAPI.generateAndStore(
                    mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true, instruction: instructionNow, previous: avoid,
                    earlier: earlier, stance: stanceNow, stanceTopic: topic.isEmpty ? nil : topic, side: sideNow,
                    sideOptions: options, hook: hookNow, looksLike: looksLike
                )
            }
            store.clearProfileScreens()
        } else {
            // Free (Apple Intelligence on the phone): write first, then ask.
            BackTapLog.step("writing replies")
            batch = try await TimeGuard.run($stillWriting) {
                try await RizzAPI.generateAndStore(
                    mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true, instruction: redoNote, previous: avoid, earlier: earlier, looksLike: looksLike
                )
            }
            store.clearProfileScreens() // drop anything older builds kept

            // Several prompts or photos on screen: ask which one to reply to.
            var chosenHook: String? = nil
            let hooks = (batch.visibleHooks ?? []).filter { !$0.isEmpty }
            if askWhichPrompt, hooks.count >= 2 {
                let letRizzio = "Let Rizzio pick"
                BackTapLog.step("waiting for you to pick a prompt", asking: true)
                let picked = try await $pickedHook.requestDisambiguation(
                    among: hooks + [letRizzio],
                    dialog: IntentDialog(stringLiteral: "Which one should I reply to?")
                )
                if picked != letRizzio {
                    chosenHook = picked
                    BackTapLog.step("writing replies")
                    batch = try await TimeGuard.run($stillWriting) {
                        try await RizzAPI.generateAndStore(
                            mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true, previous: avoid, earlier: earlier, hook: picked, looksLike: looksLike
                        )
                    }
                }
            }

            // Ask how to reply after every screenshot: which side of their take (options written for this prompt),
            // which one's the lie (Two truths and a lie), or ways to reply. Then write the replies from that.
            let isLieGame = batch.sideTopic == "which is the lie"
            // Asked after every screenshot (photos on or off): a side when there's a take, otherwise ways to reply.
            let howToReply = batch.sideTopic == "how to reply"
            if let topic = batch.sideTopic, !topic.isEmpty, side != .decide {
                let options = batch.sideOptions ?? []
                if side == .ask, !options.isEmpty {
                    let decide = isLieGame ? "Let Rizzio guess" : "Let Rizzio decide"
                    let typeOwn = "Type my own…"
                    // Instant answers: the first set's candidates already covered every option, so the server kept
                    // the best replies for each one. Tapping an option switches to those with no new AI request.
                    let firstBatch = batch
                    BackTapLog.step("waiting for you to pick a side", asking: true)
                    let picked = try await $pickedSide.requestDisambiguation(
                        among: options.map(\.label) + [typeOwn, decide],
                        dialog: IntentDialog(stringLiteral: isLieGame ? "Which one's the lie?" : howToReply ? "How should I reply?" : "\(topic.prefix(1).uppercased() + topic.dropFirst()): which side?")
                    )
                    if picked == typeOwn {
                        // A text box: say in your own words how to tackle it ("agree but tease her about the 9am").
                        BackTapLog.step("waiting for your own take", asking: true)
                        let typed = try await $myTake.requestValue(IntentDialog(stringLiteral: Self.ownTakeQuestion))
                        let take = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !take.isEmpty {
                            BackTapLog.step("writing replies")
                            let hookNow = chosenHook
                            batch = try await TimeGuard.run($stillWriting) {
                                try await RizzAPI.generateAndStore(
                                    mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true,
                                    instruction: "Reply the way the user wants to tackle it: \(take.prefix(250)). All 5 messages follow this.",
                                    previous: avoid, earlier: earlier, stanceTopic: topic, sideOptions: options, hook: hookNow, looksLike: looksLike
                                )
                            }
                        }
                    } else if let choice = options.first(where: { $0.label == picked }) {
                        if let ready = firstBatch.bySide?[choice.label], ready.replies.count >= 3 {
                            var instant = firstBatch.switched(to: ready, side: choice)
                            instant.sideTopic = topic
                            batch = instant
                            RizzAPI.use(instant, jpeg: jpeg, keepScreenshot: true)
                            RizzAPI.recordChoiceInBackground(choice.label, generationId: ready.generationId)
                        } else {
                            BackTapLog.step("writing replies")
                            let hookNow = chosenHook
                            batch = try await TimeGuard.run($stillWriting) {
                                try await RizzAPI.generateAndStore(
                                    mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true, previous: avoid, earlier: earlier,
                                    stanceTopic: topic, side: choice, sideOptions: options, hook: hookNow, looksLike: looksLike
                                )
                            }
                        }
                    } else {
                        batch = firstBatch // Let Rizzio decide: the best 5 across every option
                    }
                } else if let stance = side.stance {
                    BackTapLog.step("writing replies")
                    let hookNow = chosenHook
                    batch = try await TimeGuard.run($stillWriting) {
                        try await RizzAPI.generateAndStore(
                            mode: mode, tone: pickedTone, jpeg: jpeg, keepScreenshot: true, previous: avoid, earlier: earlier,
                            stance: stance, stanceTopic: topic, sideOptions: options, hook: hookNow, looksLike: looksLike
                        )
                    }
                }
            }
        }
        guard !batch.replies.isEmpty else { throw RizzError.server("No replies this time. Try another screenshot.") }
        let replies = batch.replies.map(\.text)
        store.lastBackTap = LastBackTap(date: Date(), fingerprint: fingerprint ?? [], generationId: batch.generationId, replies: replies, picked: false)
        let winNote = (batch.wins ?? 0) > 0 ? "Nice, one of your Rizzio lines got a reply. Rizzio learned from it.\n" : ""
        // No card after picking: a result card only lets the next shortcut step (Copy to Clipboard) run once
        // you tap Done, and swiping it away stops the shortcut. So the pick goes straight on to that step.
        if pickHere, let chosen = try await PickAndCopy.run(replies: replies, batch: batch, param: $pickedReply, note: winNote) {
            return .result(value: [chosen])
        }
        return .result(value: replies) // Pick and copy off: the shortcut's Choose from List shows them
    }
}


/// Shows up in Shortcuts as "Get Rizzio Replies (Several Screenshots)".
/// For one profile across 2-4 screenshots, so Rizzio knows the whole person (hinge-auto reads whole profiles).
/// Shortcut: Select Photos (Select Multiple on) → this. The last photo is the one to reply to.
/// Only the screenshots you pick together are sent, so nobody else's profile gets mixed in.
struct GenerateFromScreenshotsIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Rizzio Replies (Several Screenshots)"
    static var description = IntentDescription("Reads 2-4 screenshots of the same profile together (the last one is what you reply to) and writes replies. Open the Rizzio keyboard to use them.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Screenshots", supportedTypeIdentifiers: ["public.image"], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshots: [IntentFile]

    @Parameter(title: "Tone (optional)")
    var tone: ToneOption?

    @Parameter(title: "Pick and copy here", default: true)
    var pickHere: Bool

    @Parameter(title: "Picked reply", default: "")
    var pickedReply: String

    /// Holds the answer to "Still writing your replies…" (see TimeGuard).
    @Parameter(title: "Still writing", default: "")
    var stillWriting: String

    static var parameterSummary: some ParameterSummary {
        Summary("Get Rizzio replies for \(\.$screenshots)") {
            \.$tone
            \.$pickHere
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        try await BackTapLog.track(progress: reportedProgress) { try await run() }
    }

    /// iOS 17+: the progress Shortcuts watches (see Heartbeat).
    private var reportedProgress: Progress? {
        if #available(iOS 17.0, *) { return progress }
        return nil
    }

    private func run() async throws -> some IntentResult & ReturnsValue<[String]> {
        let images = screenshots.suffix(4).compactMap { ImageTools.compressedJPEG(from: $0.data) }
        guard let current = images.last else {
            throw RizzError.server("No screenshots reached Rizzio. In your shortcut, use Select Photos with Select Multiple on, then this action.")
        }
        BackTapLog.step("writing replies")
        let pickedTone = tone.flatMap { Tone(rawValue: $0.rawValue) }
        let batch = try await TimeGuard.run($stillWriting) {
            try await RizzAPI.generateAndStore(mode: .prompt, tone: pickedTone, jpeg: current, keepScreenshot: true, earlier: Array(images.dropLast()))
        }
        guard !batch.replies.isEmpty else { throw RizzError.server("No replies this time. Try other screenshots.") }
        let replies = batch.replies.map(\.text)
        if pickHere, let chosen = try await PickAndCopy.run(replies: replies, batch: batch, param: $pickedReply) {
            return .result(value: [chosen])
        }
        return .result(value: replies)
    }
}

/// Keeps track of Back Tap runs so failures show up in Setup, including ones iOS stops mid-run
/// (too long, a crash, the shortcut closed), which can't report themselves.
enum BackTapLog {
    /// What the run is doing now, so a failure says where it stopped ("while writing replies").
    /// asking: a question is up, waiting on you (tapping outside it cancels on purpose).
    static func step(_ doing: String, asking: Bool = false) {
        let store = SharedStore.shared
        if store.backTapAsking { TimeGuard.answered() } // the question before this step was answered
        if asking { TimeGuard.asking() }
        store.backTapStep = doing
        store.backTapAsking = asking
    }

    static func track<T>(progress: Progress?, _ body: () async throws -> T) async throws -> T {
        let store = SharedStore.shared
        let started = Date()
        store.backTapStarted = started
        store.backTapAsking = false
        TimeGuard.start()
        step("reading the screenshot")
        let heartbeat = progress.map(Heartbeat.start)
        defer { // never reached if iOS kills the run, which is how those get noticed
            heartbeat?.cancel()
            store.backTapStarted = nil
            store.backTapStep = nil
            store.backTapAsking = false
        }
        do {
            return try await body()
        } catch {
            let seconds = Int(Date().timeIntervalSince(started))
            let sinceTap = Int(TimeGuard.sinceAnswer)
            let doing = store.backTapStep ?? "working"
            // Ended early on purpose ("Use the keyboard"): the replies are still on their way there. Not a failure.
            if error is HandOff { throw error }
            if error is CancellationError || "\(error)".localizedCaseInsensitiveContains("cancel") {
                // Tapping outside a question ends quietly. A long run cancelled in the middle of work is
                // most likely iOS's time limit, so that one is kept for Setup.
                if !store.backTapAsking, seconds >= 20 {
                    let after = sinceTap < seconds - 1 ? ", \(sinceTap) s after your last tap" : ""
                    let still = doing.contains("writing") ? " The replies keep being written and should be in the Rizzio keyboard in a few seconds." : ""
                    record("Back Tap stopped \(seconds) s in\(after), while \(doing): it was closed, or iOS stopped it for taking too long.\(still)")
                }
                throw error
            }
            let ns = error as NSError
            let interrupted = ns.domain == NSCocoaErrorDomain && (ns.code == 4097 || ns.code == 4099)
            let message = (error as? RizzError)?.errorDescription
                ?? (interrupted
                    ? "Back Tap was interrupted \(seconds) s in, while \(doing): iOS closed the shortcut. Any replies already written are in the Rizzio keyboard."
                    : "Rizzio hit a problem: \(String(describing: error).prefix(300))")
            record(message)
            throw (error as? RizzError) ?? RizzError.server(message)
        }
    }

    private static func record(_ message: String) {
        let store = SharedStore.shared
        store.lastError = "\(Date().formatted(date: .abbreviated, time: .shortened)): \(message)"
        store.lastErrorAt = Date()
    }

    /// A run that started but never ended (and isn't still going): record it as a failure.
    static func noteUnfinished() {
        let store = SharedStore.shared
        guard let started = store.backTapStarted, Date().timeIntervalSince(started) > 150 else { return }
        let doing = store.backTapStep.map { " while \($0)" } ?? ""
        store.lastError = "\(started.formatted(date: .abbreviated, time: .shortened)): That Back Tap didn't finish: it stopped\(doing). It was closed, or iOS stopped it (it took too long or crashed)."
        store.lastErrorAt = started
        store.backTapStarted = nil
        store.backTapStep = nil
        store.backTapAsking = false
    }
}

/// Reports a little progress every second while Back Tap runs. iOS can stop an App Intent that goes about
/// 30 seconds without reporting progress (error 4099, "the connection to the shortcut was interrupted"),
/// and writing replies alone takes 10-30 s, on top of the time you spend on the questions.
enum Heartbeat {
    static func start(_ progress: Progress) -> Task<Void, Never> {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 0
        return Task.detached {
            while !Task.isCancelled {
                // Creep forward without ever finishing: near the end, widen the total so it keeps moving.
                if progress.completedUnitCount >= progress.totalUnitCount - 5 { progress.totalUnitCount += 50 }
                progress.completedUnitCount += 1
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

/// iOS stops a Back Tap shortcut after about 30 s of work (runs were stopped mid-write, 55 s in: time a question
/// spends waiting on you doesn't seem to count, but that isn't documented). Writing replies usually takes 8-18 s,
/// chats sometimes 30+. So every server call runs in the background here, and if one is still going near the
/// limit, "Still writing your replies…" comes up: the call keeps going while it's on screen.
enum TimeGuard {
    /// When the last question was answered (or Back Tap started).
    static var lastAnswer = Date()
    /// Work done before that, not counting time a question spent waiting on you.
    static var workedBefore: TimeInterval = 0
    static let keepWaiting = "Keep waiting"
    static let useKeyboard = "Stop, I'll use the keyboard"

    static func start() { lastAnswer = Date(); workedBefore = 0 }
    static func asking() { workedBefore += Date().timeIntervalSince(lastAnswer) }
    static func answered() { lastAnswer = Date() }
    static var sinceAnswer: TimeInterval { Date().timeIntervalSince(lastAnswer) }
    static var worked: TimeInterval { workedBefore + sinceAnswer }

    /// Well under 30 s whether the clock restarts after each answer or only pauses during questions.
    /// After one "Keep waiting", only a few more seconds before handing off to the keyboard.
    static func nearLimit(waitedOnce: Bool) -> Bool {
        waitedOnce ? sinceAnswer >= 6 : (sinceAnswer >= 20 || worked >= 22)
    }

    static func run<T>(_ question: IntentParameter<String>, _ work: @escaping () async throws -> T) async throws -> T {
        let box = ResultBox<T>()
        // Not tied to the shortcut: if iOS ends it anyway, the replies still get written and saved for the keyboard.
        BackgroundTime.task {
            do { box.set(.success(try await work())) } catch { box.set(.failure(error)) }
        }
        var waited = false
        while true {
            if let result = box.get() { return try result.get() }
            if nearLimit(waitedOnce: waited) {
                let doing = SharedStore.shared.backTapStep ?? "writing replies"
                let writing = doing.contains("writing")
                if waited { throw HandOff(writing: writing) }
                BackTapLog.step("waiting on you while \(doing) finishes", asking: true)
                let picked = try await question.requestDisambiguation(
                    among: [keepWaiting, useKeyboard],
                    dialog: IntentDialog(stringLiteral: writing ? "Still writing your replies…" : "Still reading the screenshot…")
                )
                BackTapLog.step(doing)
                if picked == useKeyboard { throw HandOff(writing: writing) }
                waited = true
                continue
            }
            try await Task.sleep(nanoseconds: 200_000_000) // throws if the shortcut is ended meanwhile
        }
    }
}

/// Back Tap ending early on purpose, before iOS would stop it: the replies are still being written.
struct HandOff: Error, CustomLocalizedStringResourceConvertible {
    let writing: Bool
    var localizedStringResource: LocalizedStringResource {
        LocalizedStringResource(stringLiteral: writing
            ? "Almost done. Your replies will be in the Rizzio keyboard in a few seconds."
            : "Rizzio's server is slow right now. Try Back Tap again in a moment.")
    }
}

/// The result of work running in the background, checked by TimeGuard.
final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<T, Error>?
    func set(_ result: Result<T, Error>) { lock.lock(); value = result; lock.unlock() }
    func get() -> Result<T, Error>? { lock.lock(); defer { lock.unlock() }; return value }
}

/// Keeps the app running for a little while after the shortcut ends, so replies that are almost written
/// still get saved for the keyboard, and a pick still reaches the server.
enum BackgroundTime {
    private final class Holder: @unchecked Sendable { var id: UIBackgroundTaskIdentifier = .invalid }

    static func task(_ work: @escaping () async -> Void) {
        Task {
            let holder = Holder()
            await MainActor.run {
                holder.id = UIApplication.shared.beginBackgroundTask(withName: "Rizzio replies") {
                    UIApplication.shared.endBackgroundTask(holder.id)
                    holder.id = .invalid
                }
            }
            await work()
            await MainActor.run {
                if holder.id != .invalid { UIApplication.shared.endBackgroundTask(holder.id); holder.id = .invalid }
            }
        }
    }
}

@available(iOS 17.0, *)
extension GenerateRepliesIntent: ProgressReportingIntent {}

@available(iOS 17.0, *)
extension GenerateFromScreenshotsIntent: ProgressReportingIntent {}

/// Shows the replies to tap, tries to copy the one you pick, and tells Rizzio it was your pick (trains the ranking).
/// The intent returns only that reply, so a Copy to Clipboard step after it copies it reliably: iOS doesn't
/// always let an app running in the background write the clipboard.
/// iOS asks "Allow Paste?" whenever an app reads what another app copied, so Rizzio does the picking itself
/// instead of checking the clipboard afterwards.
enum PickAndCopy {
    static func run(replies: [String], batch: SuggestionBatch, param: IntentParameter<String>, note: String = "") async throws -> String? {
        let numbered = replies.enumerated().map { "\($0.offset + 1). \($0.element)" }
        BackTapLog.step("waiting for you to pick a reply", asking: true)
        let picked = try await param.requestDisambiguation(among: numbered, dialog: IntentDialog(stringLiteral: note + "Which one? It'll be copied"))
        guard let index = numbered.firstIndex(of: picked) else { return nil }
        BackTapLog.step("saving your pick")
        let chosen = replies[index]
        await MainActor.run { UIPasteboard.general.string = chosen }
        SharedStore.shared.lastBackTap?.picked = true
        if let id = batch.generationId {
            // So the keyboard can notice later if you changed it before sending.
            SharedStore.shared.pendingInsert = PendingInsert(generationId: id, replyIndex: index, text: chosen)
            // Sent in the background: the shortcut finishes right away instead of waiting on the server.
            BackgroundTime.task { try? await RizzAPI.feedback(.picked, generationId: id, replyIndex: index) }
        }
        return chosen
    }
}

/// Shows up in Shortcuts as "Tell Rizzio Which One I Picked".
/// Put it after Choose from List (Back Tap shortcut), so Rizzio learns which reply you went with,
/// the same as tapping one in the keyboard. Runs silently in the background.
struct RecordPickIntent: AppIntent {
    static var title: LocalizedStringResource = "Tell Rizzio Which One I Picked"
    static var description = IntentDescription("Put this after Choose from List. Rizzio learns which reply you picked, so it ranks that kind of reply higher next time.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Picked reply", inputConnectionBehavior: .connectToPreviousIntentResult)
    var picked: String

    static var parameterSummary: some ParameterSummary {
        Summary("Tell Rizzio I picked \(\.$picked)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = SharedStore.shared
        let text = picked.trimmingCharacters(in: .whitespacesAndNewlines)
        if let batch = store.latestBatch, let id = batch.generationId,
           let index = batch.replies.firstIndex(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == text })
                ?? batch.replies.firstIndex(where: { $0.text.hasPrefix(text.prefix(40)) }) {
            try? await RizzAPI.feedback(.picked, generationId: id, replyIndex: index)
            // So the keyboard can notice later if you changed it before sending.
            store.pendingInsert = PendingInsert(generationId: id, replyIndex: index, text: batch.replies[index].text)
        }
        // Passes the text through, so Copy to Clipboard can come after this too.
        return .result(value: picked)
    }
}

enum ScreenKind: String, AppEnum {
    case auto, profile, chat
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Screen type"
    static var caseDisplayRepresentations: [ScreenKind: DisplayRepresentation] = [
        .auto: "Auto-detect",
        .profile: "Dating profile",
        .chat: "Chat conversation",
    ]
}

enum ToneOption: String, AppEnum {
    case witty, humor, question, flirty, chill, bold, sweet, corny
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Tone"
    static var caseDisplayRepresentations: [ToneOption: DisplayRepresentation] = [
        .witty: "Witty", .humor: "Humor", .question: "Question", .flirty: "Flirty", .chill: "Chill", .bold: "Bold", .sweet: "Sweet", .corny: "Corny",
    ]
}

/// The card shown after Back Tap: replies numbered 1-5, each on its own line.
struct RepliesSnippet: View {
    let replies: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(replies.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").font(.callout.weight(.bold)).monospacedDigit()
                    Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

/// Which side to take when a prompt invites one. "Ask" pops up a choice each time.
enum SideOption: String, AppEnum {
    case ask, forIt, against, neutral, both, decide
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Side"
    static var caseDisplayRepresentations: [SideOption: DisplayRepresentation] = [
        .ask: "Ask each time", .forIt: "For", .against: "Against", .neutral: "Neutral", .both: "Both", .decide: "Let Rizzio decide",
    ]
    /// The value the server expects, or nil to let Rizzio decide.
    var stance: String? {
        switch self {
        case .forIt: return "for"
        case .against: return "against"
        case .neutral: return "neutral"
        case .both: return "both"
        case .ask, .decide: return nil
        }
    }
}
