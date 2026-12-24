import Foundation

/// How you want Rizzio to sound. Keys must match backend/src/persona.js.
struct Persona: Codable, Equatable {
    var sliders: [String: Double]
    var toggles: [String: Bool]
    var goal: String
    var avoid: String
    var notes: String
    /// Who's texting and who they're messaging ("man"/"woman"/"nonbinary", "women"/"men"/"everyone"; "" = not set).
    var me: String = ""
    var into: String = ""

    static let `default` = Persona(
        sliders: Dictionary(uniqueKeysWithValues: SliderSpec.all.map { ($0.key, $0.defaultValue) }),
        toggles: ["lowercase": false, "noEmoji": false, "noPhotos": false, "noPickupLines": true, "mirrorEnergy": true, "useMyInterests": true, "noDoubleText": true, "mimicMe": true],
        goal: "match",
        avoid: "",
        notes: ""
    )

    init(sliders: [String: Double], toggles: [String: Bool], goal: String, avoid: String, notes: String, me: String = "", into: String = "") {
        self.sliders = sliders; self.toggles = toggles; self.goal = goal; self.avoid = avoid; self.notes = notes
        self.me = me; self.into = into
    }

    // Personas saved before "me"/"into" existed still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sliders = try c.decode([String: Double].self, forKey: .sliders)
        toggles = try c.decode([String: Bool].self, forKey: .toggles)
        goal = try c.decode(String.self, forKey: .goal)
        avoid = try c.decodeIfPresent(String.self, forKey: .avoid) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        me = try c.decodeIfPresent(String.self, forKey: .me) ?? ""
        into = try c.decodeIfPresent(String.self, forKey: .into) ?? ""
    }

    /// One line for the prompt, e.g. "The user is a man messaging women."
    var whoLine: String? {
        guard !me.isEmpty || !into.isEmpty else { return nil }
        let who = me.isEmpty ? "The user" : "The user is a \(me)"
        return into.isEmpty ? "\(who)." : "\(who) messaging \(into)."
    }

    /// "she" / "he" / "they" for the people you message, for labels like "Did she answer?".
    var them: String { into == "women" ? "she" : into == "men" ? "he" : "they" }
    var their: String { into == "women" ? "her" : into == "men" ? "his" : "their" }

    /// "Man · messaging women", or nil when neither is set.
    var whoChip: String? {
        let meLabel = ["man": "Man", "woman": "Woman", "nonbinary person": "Non-binary"][me]
        let intoLabel = into.isEmpty ? nil : "messaging \(into)"
        let parts = [meLabel, intoLabel].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func value(_ key: String) -> Double { sliders[key] ?? SliderSpec.byKey[key]?.defaultValue ?? 50 }
    /// A switch saved before it existed reads as its default ("Sound like me" starts on).
    func isOn(_ key: String) -> Bool { toggles[key] ?? Persona.default.toggles[key] ?? false }
}

struct SliderSpec: Identifiable {
    enum Group: String, CaseIterable {
        case vibe = "Vibe"
        case style = "Style"
        case strategy = "Strategy"
    }

    let key: String
    let title: String
    let icon: String
    let left: String
    let right: String
    let group: Group
    let defaultValue: Double
    var id: String { key }

    static let all: [SliderSpec] = [
        .init(key: "flirt", title: "Flirty", icon: "heart.fill", left: "Friendly", right: "Flirty", group: .vibe, defaultValue: 55),
        .init(key: "humor", title: "Humor", icon: "face.smiling", left: "Sincere", right: "Jokey", group: .vibe, defaultValue: 65),
        .init(key: "boldness", title: "Boldness", icon: "bolt.fill", left: "Easygoing", right: "Daring", group: .vibe, defaultValue: 55),
        .init(key: "warmth", title: "Warmth", icon: "sun.max.fill", left: "Cool", right: "Affectionate", group: .vibe, defaultValue: 60),
        .init(key: "spice", title: "Spice", icon: "flame.fill", left: "PG", right: "Cheeky", group: .vibe, defaultValue: 25),
        .init(key: "humorStyle", title: "Humor style", icon: "theatermasks.fill", left: "Goofy", right: "Deadpan", group: .style, defaultValue: 50),
        .init(key: "tease", title: "Teasing", icon: "hand.point.right.fill", left: "Supportive", right: "Roasty", group: .style, defaultValue: 45),
        .init(key: "length", title: "Length", icon: "text.alignleft", left: "Few words", right: "Paragraph", group: .style, defaultValue: 35),
        .init(key: "emoji", title: "Emoji", icon: "face.dashed", left: "None", right: "Lots", group: .style, defaultValue: 15),
        .init(key: "polish", title: "Polish", icon: "sparkles", left: "Casual", right: "Proper", group: .style, defaultValue: 25),
        .init(key: "curiosity", title: "Questions", icon: "questionmark.bubble.fill", left: "Statements", right: "Always ask", group: .strategy, defaultValue: 60),
        .init(key: "pace", title: "Pace", icon: "hare.fill", left: "Slow burn", right: "Ask them out", group: .strategy, defaultValue: 40),
    ]

    static let byKey = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0) })
}

struct ToggleSpec: Identifiable {
    let key: String
    let title: String
    let subtitle: String
    var id: String { key }

    static let all: [ToggleSpec] = [
        .init(key: "mimicMe", title: "Sound like me", subtitle: "copy my wording and slang from my texts; the sliders still win"),
        .init(key: "lowercase", title: "all lowercase", subtitle: "texts like this, no capitals"),
        .init(key: "noPickupLines", title: "No pickup lines", subtitle: "skip the canned, cheesy stuff"),
        .init(key: "mirrorEnergy", title: "Mirror their energy", subtitle: "match how much they put in"),
        .init(key: "useMyInterests", title: "Use my interests", subtitle: "work in things from About you"),
        .init(key: "noDoubleText", title: "Never needy", subtitle: "no chasing, no guilt trips"),
    ]
}

struct GoalSpec: Identifiable {
    let key: String
    let title: String
    let icon: String
    var id: String { key }

    static let all: [GoalSpec] = [
        .init(key: "match", title: "Get the match", icon: "heart.circle"),
        .init(key: "keepGoing", title: "Keep it going", icon: "bubble.left.and.bubble.right"),
        .init(key: "number", title: "Get their number", icon: "phone"),
        .init(key: "date", title: "Set up a date", icon: "calendar"),
        .init(key: "friend", title: "Just friends", icon: "person.2"),
    ]
}

/// One-tap starting points. Only the sliders listed change; everything else stays as you set it.
struct PersonaPreset: Identifiable {
    let name: String
    let emoji: String
    let sliders: [String: Double]
    var id: String { name }

    static let all: [PersonaPreset] = [
        .init(name: "Smooth", emoji: "😎", sliders: ["flirt": 75, "humor": 55, "boldness": 70, "warmth": 55, "tease": 45, "humorStyle": 70, "length": 30, "emoji": 5, "polish": 40, "pace": 60]),
        .init(name: "Golden retriever", emoji: "🐶", sliders: ["flirt": 50, "humor": 70, "boldness": 45, "warmth": 95, "tease": 15, "humorStyle": 20, "emoji": 55, "curiosity": 80]),
        .init(name: "Dry wit", emoji: "🍸", sliders: ["flirt": 45, "humor": 85, "humorStyle": 95, "tease": 70, "warmth": 35, "emoji": 0, "length": 20, "polish": 30]),
        .init(name: "Hopeless romantic", emoji: "🌹", sliders: ["flirt": 80, "warmth": 90, "humor": 40, "spice": 15, "length": 60, "polish": 55, "pace": 55]),
        .init(name: "Chaos", emoji: "🌀", sliders: ["humor": 95, "humorStyle": 10, "boldness": 90, "tease": 75, "spice": 45, "emoji": 40, "polish": 5]),
        .init(name: "Chill", emoji: "🧊", sliders: ["flirt": 40, "humor": 55, "boldness": 30, "warmth": 50, "length": 15, "emoji": 10, "polish": 10, "pace": 25]),
    ]
}

/// Slider values Rizzio suggests from how you actually text.
struct AutoTuneResult: Decodable {
    struct Setting: Decodable, Identifiable {
        let key: String
        let value: Double
        let reason: String
        var id: String { key }
    }
    let settings: [Setting]
    let lowercase: Bool
}

// MARK: - Settings as rules (the same as backend/src/persona.js)

extension Persona {
    /// How many of the 5 replies show a trait at slider value v: 0-19 → 0, 20-39 → 1 … 100 → 5.
    static func outOfFive(_ v: Double) -> Int { max(0, min(5, Int(v / 20))) }

    /// Words per reply for the Length slider: 0 → 1-5, 35 → 9-14, 100 → 23-32.
    static func wordRange(_ v: Double) -> ClosedRange<Int> {
        let lo = max(1, Int((1 + v * 0.22).rounded())), hi = Int((5 + v * 0.27).rounded())
        return lo...max(lo, hi)
    }

    /// Suggests meeting up: 0-39 → none, 40-59 → 1 … 100 → 4 of the 5 (in a chat).
    static func paceCount(_ v: Double) -> Int { max(0, min(4, Int((v - 20) / 20))) }

    func count(_ key: String) -> Int { Persona.outOfFive(value(key)) }

    /// "2 of 5: …; the other 3: …".
    private static func few(_ n: Int, _ what: String, _ rest: String) -> String {
        n == 0 ? "all 5: \(rest)" : n == 5 ? "all 5: \(what)" : "exactly \(n) of the 5: \(what); the other \(5 - n): \(rest)"
    }

    static func polishRule(_ v: Double) -> String {
        if v <= 10 { return "all lowercase, no full stop at the end, relaxed grammar and texting shorthand" }
        if v <= 35 { return "casual texting: lowercase first letter, no full stop at the end" }
        if v < 65 { return "normal casual texting" }
        if v < 90 { return "tidy: capital first letter, capital I, end with a full stop or question mark" }
        return "polished: full sentences, correct grammar and punctuation, no slang"
    }

    /// The settings as rules for the on-phone model; they override the user's own texting habits.
    func rulesText(firstComment: Bool, theirWords: Int = 0, pickup: Bool = false) -> String {
        if pickup { return pickupRulesText() }
        var words = Persona.wordRange(value("length"))
        if isOn("mirrorEnergy") && !firstComment && theirWords > 0 {
            let t = (Double(words.lowerBound + words.upperBound) / 2 + Double(theirWords)) / 2
            let half = max(2, Int((t * 0.3).rounded()))
            words = max(1, Int((t - Double(half)).rounded()))...max(3, Int((t + Double(half)).rounded()))
        }
        if firstComment { words = min(words.lowerBound, 20)...min(words.upperBound, 26) }
        var asksOut = Persona.paceCount(value("pace"))
        if firstComment { asksOut /= 2 }
        var questions = count("curiosity"), flirty = count("flirt"), cheeky = count("spice")
        if goal == "date" { asksOut = max(asksOut, firstComment ? 1 : 2) }
        if goal == "keepGoing" { asksOut = 0; questions = max(questions, 3) }
        if goal == "friend" { asksOut = 0; flirty = 0; cheeky = 0 }
        let jokes = count("humor"), deadpan = Int((Double(jokes) * value("humorStyle") / 100).rounded())
        let emoji = isOn("noEmoji") ? 0 : count("emoji")
        var lines: [String] = [
            "Every message is \(words.lowerBound)-\(words.upperBound) words.",
            "Emoji: " + Persona.few(emoji, "one or two emoji", "no emoji") + ".",
            "Capitals and punctuation: " + Persona.polishRule(value("polish")) + ".",
            "Questions: " + Persona.few(questions, "ask them something", "statements that ask nothing") + " (always answer what they asked).",
            "Flirty: " + Persona.few(flirty, "a flirty edge", "friendly, no flirting") + ".",
            "Humor: " + Persona.few(jokes, "a joke", "sincere") + (jokes > 0 ? " (\(deadpan) dry, \(jokes - deadpan) goofy)." : "."),
            "Bold: " + Persona.few(count("boldness"), "a bold take or a dare", "easygoing") + ".",
            "Teasing: " + Persona.few(count("tease"), "a playful tease", "supportive, no teasing") + ".",
            "Warmth: " + Persona.few(count("warmth"), "warm and affectionate", "cool and unbothered") + ".",
            "Spice: " + Persona.few(cheeky, "a cheeky double meaning or wink, never explicit", "strictly PG") + ".",
            "Asking out: " + Persona.few(asksOut, "suggest a specific plan to meet", "no hints at meeting up") + ".",
        ]
        if goal == "number" && !firstComment { lines.append("Exactly 2 of the 5 casually ask for their number or Instagram.") }
        if isOn("noPhotos") { lines.append("Never mention their photos or how they look.") }
        if isOn("useMyInterests") { lines.append("At least 1 of the 5 works in one of the user's own interests.") }
        else { lines.append("Don't bring up the user's own hobbies or life details.") }
        if isOn("noPickupLines") { lines.append("No canned pickup lines.") }
        if isOn("noDoubleText") { lines.append("Never needy or chasing. If they went quiet, never mention the silence or the wait, not even as a joke.") }
        if !avoid.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("Never bring up: \(avoid).") }
        if !notes.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("The user's own instructions: \(notes)") }
        return lines.map { "- " + $0 }.joined(separator: "\n")
    }

    /// Pickup line (picked after Back Tap): only the style rules apply; No pickup lines and the counts don't.
    func pickupRulesText() -> String {
        let emoji = isOn("noEmoji") ? 0 : count("emoji")
        var lines: [String] = [
            "Emoji: " + Persona.few(emoji, "one or two emoji", "no emoji") + ".",
            "Capitals and punctuation: " + Persona.polishRule(value("polish")) + ".",
            goal == "friend" ? "Keep them playful and friendly, never romantic or suggestive."
                : value("spice") >= 20 ? "A cheeky wink is fine in a few, never explicit." : "Strictly PG: sweet or silly, not suggestive.",
        ]
        if isOn("noPhotos") { lines.append("Never mention their photos or how they look: build on their written prompts.") }
        if !avoid.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("Never bring up: \(avoid).") }
        if !notes.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("The user's own instructions: \(notes)") }
        return lines.map { "- " + $0 }.joined(separator: "\n")
    }

    /// Applies the hard rules (emoji, capitals and punctuation, all lowercase) to finished replies, whichever AI wrote them.
    func enforce(_ replies: [Reply]) -> [Reply] {
        replies.compactMap { reply in
            var text = reply.text
            if isOn("noEmoji") || value("emoji") < 20 { text = text.withoutEmoji }
            text = text.polished(value("polish"))
            if isOn("lowercase") { text = text.lowercased() }
            return text.isEmpty ? nil : Reply(text: text, angle: reply.angle)
        }
    }
}

extension SliderSpec {
    /// What the slider does at this value, in a few words, shown under it.
    func rule(at v: Double) -> String {
        let n = Persona.outOfFive(v)
        let of5 = n == 0 ? "None of the 5 replies" : n == 5 ? "All 5 replies" : "\(n) of 5 replies"
        switch key {
        case "length": let r = Persona.wordRange(v); return "\(r.lowerBound)-\(r.upperBound) words per reply"
        case "emoji": return n == 0 ? "No emoji" : "\(of5) get an emoji"
        case "polish": return Persona.polishRule(v).prefix(1).uppercased() + Persona.polishRule(v).dropFirst()
        case "curiosity": return "\(of5) ask a question"
        case "flirt": return "\(of5) flirt"
        case "humor": return "\(of5) are jokes"
        case "humorStyle": return v >= 50 ? "Jokes lean dry and deadpan" : "Jokes lean goofy"
        case "boldness": return "\(of5) are bold"
        case "tease": return "\(of5) tease them"
        case "warmth": return "\(of5) are warm"
        case "spice": return n == 0 ? "Strictly PG" : "\(of5) are cheeky"
        case "pace": let p = Persona.paceCount(v); return p == 0 ? "Never asks them out" : "In a chat, \(p) of 5 ask them out"
        default: return ""
        }
    }
}

extension String {
    /// Capitals and end punctuation for the Polish slider (the same rules as the server).
    func polished(_ level: Double) -> String {
        var t = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return t }
        let dropStop = { (s: String) -> String in s.hasSuffix(".") && !s.hasSuffix("..") ? String(s.dropLast()) : s }
        if level <= 10 { return dropStop(t.lowercased()) }
        if level <= 35 { return dropStop(t) } // the model is told to start lowercase; code only drops the full stop
        if level < 65 { return t }
        t = t.prefix(1).uppercased() + t.dropFirst()
        t = t.replacingOccurrences(of: "(^|[^\\w'’])i(?=$|[\\s'’,.!?])", with: "$1I", options: .regularExpression)
        let asks = t.contains("?") || t.range(of: "^(what|which|who|how|why|where|when|is|are|do|does|did|have|would|could|can|will)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        if let last = t.unicodeScalars.last, !".!?…)\"'”".unicodeScalars.contains(last), !last.properties.isEmoji || last.value < 0x238C {
            t += asks ? "?" : "."
        }
        return t
    }


    /// The text with emoji (including skin tones, flags and joined emoji) removed and spacing tidied.
    var withoutEmoji: String {
        let kept = unicodeScalars.filter { scalar in
            let p = scalar.properties
            if scalar.value == 0x200D || scalar.value == 0xFE0F || scalar.value == 0x20E3 { return false }
            if (0x1F3FB...0x1F3FF).contains(scalar.value) || (0x1F1E6...0x1F1FF).contains(scalar.value) { return false }
            // Digits, # and * count as "emoji" in Unicode; only drop real pictographs.
            return !(p.isEmojiPresentation || (p.isEmoji && scalar.value > 0x238C))
        }
        var out = String(String.UnicodeScalarView(kept))
        while out.contains("  ") { out = out.replacingOccurrences(of: "  ", with: " ") }
        for mark in [".", ",", "!", "?"] { out = out.replacingOccurrences(of: " " + mark, with: mark) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
