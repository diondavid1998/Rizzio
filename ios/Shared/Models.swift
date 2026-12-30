import Foundation

enum RizzMode: String, Codable {
    case auto     // let the AI work out profile vs chat
    case prompt   // a dating-app profile prompt
    case chat     // an ongoing conversation
    case draft    // improve what the user already typed
}

enum Tone: String, CaseIterable, Codable, Identifiable {
    /// Follow your Persona settings as they are.
    case me
    case witty, humor, question, flirty, chill, bold, sweet, corny
    var id: String { rawValue }
    var label: String { self == .me ? "Me" : rawValue.capitalized }
    /// What the tone means to the AI (the server has the same list in prompts.js).
    var hint: String {
        switch self {
        case .me: return "the user's own persona settings"
        case .witty: return "witty: clever wordplay and quick comebacks"
        case .humor: return "humor: laugh-out-loud funny, a joke, an absurd bit or a silly hypothetical"
        case .flirty: return "flirty: openly interested, compliments with a wink"
        case .chill: return "chill: low-key and relaxed"
        case .bold: return "bold: confident and direct, a daring take or a clear ask"
        case .sweet: return "sweet: warm and genuine"
        case .corny: return "corny: on-purpose cheesy puns played for laughs"
        case .question: return "question: every message asks them a specific, fun question about their profile or what they said"
        }
    }
}

/// The keyboard's length meter. Auto follows the Length slider in Persona.
enum ReplyLength: String, CaseIterable, Codable, Identifiable {
    case auto, phrase, short, medium, long
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// How many bars the meter fills.
    var level: Int { ReplyLength.allCases.firstIndex(of: self) ?? 0 }
    /// What it means to the AI (the server has the same list in prompts.js).
    var hint: String? {
        switch self {
        case .auto: return nil
        case .phrase: return "a phrase: 1-5 words, like a quick reaction"
        case .short: return "short: 5-12 words, one quick line"
        case .medium: return "medium: 12-25 words, one or two sentences"
        case .long: return "long: 25-50 words, a few sentences with a real story, opinion or question"
        }
    }
}

struct Reply: Codable, Hashable {
    let text: String
    let angle: String
}

/// One set of suggestions, saved in the shared App Group so the keyboard can show it.
struct SuggestionBatch: Codable {
    let generationId: String?
    let context: String
    let replies: [Reply]
    let mode: RizzMode
    let createdAt: Date
    /// True when a screenshot is saved alongside, so the keyboard can regenerate with another tone.
    let hasScreenshot: Bool
    /// The copied text or draft these replies were written for, so the keyboard can rewrite them without a screenshot.
    var sourceText: String? = nil
    var sourceDraft: String? = nil
    /// Set when what they wrote invites taking a side; the keyboard then offers For / Against / Neutral.
    var sideTopic: String? = nil
    /// The side already picked for this topic (for / against / neutral / both), e.g. in the Back Tap popup.
    var stance: String? = nil
    /// Sides offered for this take, labelled to fit it ("Team 11am", "Defend naps"), and the one picked.
    var sideOptions: [SideChoice]? = nil
    var sideLabel: String? = nil
    /// Every prompt or photo on screen that could be replied to, and the one the user picked (if any).
    var visibleHooks: [String]? = nil
    var hook: String? = nil
    /// How many earlier Rizzio lines this screenshot showed got an answer.
    var wins: Int? = nil
    /// Replies already written for each side option (from the same request), so picking a side is instant.
    var bySide: [String: SideSet]? = nil
}

extension SuggestionBatch {
    /// The same screen, switched to the replies already written for one side option (instant, no new request).
    func switched(to set: SideSet, side: SideChoice) -> SuggestionBatch {
        SuggestionBatch(
            generationId: set.generationId, context: context, replies: set.replies, mode: mode, createdAt: Date(),
            hasScreenshot: hasScreenshot, sourceText: sourceText, sourceDraft: sourceDraft, sideTopic: sideTopic,
            stance: nil, sideOptions: sideOptions, sideLabel: side.label, visibleHooks: visibleHooks, hook: hook,
            wins: nil, bySide: bySide
        )
    }
}

/// The best replies for one side option, saved on the server as their own set.
struct SideSet: Codable {
    let generationId: String?
    let replies: [Reply]
}

/// One way to come at their take, offered by the AI: a short label and how replies should approach it.
struct SideChoice: Codable, Hashable {
    let label: String
    let how: String
}

/// What the server found in an exported chat file, before you say which sender is you.
struct ImportPreview: Decodable, Identifiable {
    struct Sender: Decodable, Identifiable, Hashable {
        let name: String
        let count: Int
        let samples: [String]
        var id: String { name }
    }
    let importId: String
    let format: String
    let total: Int
    let guess: String?
    let senders: [Sender]
    var id: String { importId }
}

/// One page of the messages Rizzio learned from.
struct ExamplesPage: Decodable {
    let items: [MeResponse.Learned]
    let total: Int
}

/// Which AI writes the replies.
enum Engine: String, Codable, CaseIterable, Identifiable {
    case free         // Apple Intelligence on the iPhone, $0
    case premium      // Claude Haiku on the Rizzio server
    case premiumPlus  // Claude Sonnet on the Rizzio server: reads prompts best
    var id: String { rawValue }
    var label: String {
        switch self {
        case .free: return "Free"
        case .premium: return "Premium"
        case .premiumPlus: return "Premium Plus"
        }
    }
}

/// What the agent learns from. Mirrors the backend's signal kinds.
enum FeedbackKind: String, Codable {
    case picked    // chose this reply
    case edited    // changed it before sending (text = what was sent)
    case rejected  // "not me"
    case match     // it got a match
    case replied   // they replied
    case ignored   // no response
    case redo      // Back Tapped the same screen again without picking any of the set
}

/// The last Back Tap, so tapping the same screen again counts as "not these, try another angle".
struct LastBackTap: Codable {
    let date: Date
    let fingerprint: [UInt8]
    let generationId: String?
    let replies: [String]
    var picked: Bool
}

/// The reply the keyboard last inserted, so it can notice if you edited it.
struct PendingInsert: Codable {
    let generationId: String
    let replyIndex: Int
    let text: String
    /// Optional so one saved by an older version still reads back (and counts as expired).
    var createdAt: Date? = Date()
    /// The reply has been in the text box. Once it has, an empty box means it was sent.
    var seen: Bool? = nil

    /// After this, whatever is in the text box is a new message, not this reply.
    static let lifetime: TimeInterval = 10 * 60

    var isExpired: Bool {
        guard let createdAt else { return true }
        return Date().timeIntervalSince(createdAt) > PendingInsert.lifetime
    }

    /// Whether `current` is this reply with changes, rather than a different message that shares a few words
    /// with it. Being wrong here would teach Rizzio from (and send it) something you never got from it.
    func looksEdited(as current: String) -> Bool {
        let original = PendingInsert.words(text), now = PendingInsert.words(current)
        let shared = original.intersection(now).count
        return shared >= 2 && Double(shared) >= 0.5 * Double(max(original.count, now.count))
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.map(String.init))
    }
}

/// What Rizzio has learned about you (GET /v1/me).
struct MeResponse: Decodable {
    struct Learned: Decodable, Identifiable, Hashable {
        let id: Int
        let text: String
        let source: String
    }
    struct Stats: Decodable {
        let generations: Int
        let examples: Int
        let wins: Int
        let picks: Int
    }
    let aboutMe: String
    let styleExamples: [String]
    let voiceProfile: String
    let profileUpdatedAt: String?
    let learnedExamples: [Learned]
    let stats: Stats
    /// What the ranking model learned from your picks (older servers don't send it).
    var taste: Taste? = nil
    /// Your own written guide to how you text (voice rules, avoids, humor, true stories).
    var voiceGuide: String? = nil
    /// How you chose to tackle replies: side labels you picked (counts) and your own typed takes.
    var choices: Choices? = nil

    struct Choices: Decodable {
        let sides: [String: Int]
        let takes: [String]
    }

    struct Taste: Decodable {
        let signals: Int
        let share: Int // how much it counts in the ranking, 0-60 (%)
        let likes: [String]
        let dislikes: [String]
    }
}

/// One of "Your best lines": an opener you know works, sent word for word when it fits.
struct SavedLine: Decodable, Identifiable, Hashable {
    let id: Int
    let text: String
    let useWhen: String
}

struct HistoryItem: Decodable, Identifiable {
    struct Signal: Decodable, Hashable {
        let kind: String
        let replyIndex: Int?
        let text: String?
    }
    let id: String
    let mode: String
    let tone: String
    let context: String
    let replies: [Reply]
    let createdAt: String
    let signals: [Signal]

    /// The reply you picked, if any.
    var pickedIndex: Int? { signals.last(where: { $0.kind == "picked" || $0.kind == "edited" })?.replyIndex }
    var outcome: String? { signals.last(where: { ["match", "replied", "ignored"].contains($0.kind) })?.kind }
    var rejected: Set<Int> { Set(signals.filter { $0.kind == "rejected" }.compactMap(\.replyIndex)) }
}

/// "Rate my profile": the server's review of your own Hinge profile.
struct ProfileReview: Codable, Equatable {
    struct Section: Codable, Equatable { let name: String; let score: Int; let note: String }
    struct AuditRow: Codable, Equatable { let field: String; let now: String; let verdict: String; let why: String }
    struct Fix: Codable, Equatable { let fix: String; let why: String }
    struct PhotoSlot: Codable, Equatable { let photo: String; let job: String }
    struct Option: Codable, Equatable { let text: String; let why: String; let onlyIfTrue: Bool; let chars: Int }
    struct PromptPlan: Codable, Equatable {
        let prompt: String
        let current: String
        /// keep, fix, swap (for newPrompt) or add
        let verdict: String
        let newPrompt: String
        let options: [Option]
        /// 1-based option Rizzio would use (0 when there are no options).
        let pick: Int
    }
    struct Progress: Codable, Equatable { let item: String; let status: String; let note: String }

    let score: Int
    let headline: String
    let strengths: [String]
    let sections: [Section]
    let audit: [AuditRow]
    let fixes: [Fix]
    let photoOrder: [PhotoSlot]
    let missingPhotos: [String]
    let prompts: [PromptPlan]
    let questions: [String]
    let habits: [String]
    let progress: [Progress]
    let charLimit: Int
}

struct ProfileReviewResponse: Decodable {
    let review: ProfileReview?
    let reviewedAt: String?
}

/// What a set of replies answers, split for display: "Replying to: Two truths and a lie: I've climbed…"
/// becomes the prompt's title ("Two truths and a lie") and their own words.
struct ReplyTarget {
    let title: String
    let words: String
    let isChat: Bool

    init(context: String, mode: String) {
        var text = context.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Replying to:", "Replying to"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        let chat = mode == "chat" || mode == "draft"
        if !chat, let range = text.range(of: ": "), text.distance(from: text.startIndex, to: range.lowerBound) <= 60 {
            title = String(text[..<range.lowerBound])
            words = String(text[range.upperBound...])
        } else {
            title = mode == "draft" ? "Your draft" : (chat ? "Chat" : "Their message")
            words = text
        }
        isChat = chat
    }
}

extension SuggestionBatch {
    var target: ReplyTarget { ReplyTarget(context: context, mode: mode.rawValue) }
}

extension HistoryItem {
    /// Sent: you picked one (in Back Tap, the keyboard, Replies or Chats). Rizzio learns from what you send.
    enum Status { case notSent, sent }

    var status: Status { pickedIndex == nil ? .notSent : .sent }

    /// What you sent: your edited version if you changed it, else the reply you picked.
    var sentText: String? {
        if let edited = signals.last(where: { $0.kind == "edited" })?.text, !edited.isEmpty { return edited }
        guard let i = pickedIndex, i < replies.count else { return nil }
        return replies[i].text
    }

    var target: ReplyTarget { ReplyTarget(context: context, mode: mode) }

    /// The server stores UTC times as "2026-12-04 01:23:45".
    var date: Date? { HistoryItem.serverDate.date(from: createdAt) }

    static let serverDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}

extension Date {
    /// "2 min ago", "yesterday".
    var ago: String {
        if Date().timeIntervalSince(self) < 60 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: self, relativeTo: Date())
    }
}
