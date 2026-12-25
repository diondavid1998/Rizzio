// The persona: how the user wants Rizzio to sound, set with sliders in the app.
// Every slider is 0-100. The iOS app has a matching list (ios/Shared/Persona.swift); keep the keys in sync.

export const SLIDERS = [
  // key, left label (0), right label (100), default
  { key: "flirt", left: "friendly, no flirting", right: "openly flirty", def: 55 },
  { key: "humor", left: "sincere", right: "joking around", def: 65 },
  { key: "humorStyle", left: "goofy and silly", right: "dry and deadpan", def: 50 },
  { key: "boldness", left: "easygoing and safe", right: "bold and daring", def: 55 },
  { key: "tease", left: "supportive", right: "playfully teasing", def: 45 },
  { key: "warmth", left: "cool and aloof", right: "warm and affectionate", def: 60 },
  { key: "spice", left: "strictly PG", right: "cheeky innuendo (never explicit)", def: 25 },
  { key: "length", left: "a few words", right: "a couple of sentences", def: 35 },
  { key: "emoji", left: "no emoji", right: "lots of emoji", def: 15 },
  { key: "polish", left: "casual texting", right: "polished and proper", def: 25 },
  { key: "curiosity", left: "statements", right: "always ends with a question", def: 60 },
  { key: "pace", left: "slow burn", right: "moves fast toward a date", def: 40 },
];

export const TOGGLES = [
  { key: "lowercase", text: "Write in all lowercase." },
  { key: "noEmoji", text: "Never use emoji (text emoticons like :) are fine only if the user writes them)." },
  { key: "noPhotos", text: "Ignore their photos completely: reply only to their written prompts, profile text and messages. Never mention, describe or guess from what's in their pictures or how they look, and never pick a photo as the hook." },
  { key: "noPickupLines", text: "Never use canned pickup lines or cheesy puns." },
  { key: "mirrorEnergy", text: "Mirror the other person's energy and message length." },
  { key: "useMyInterests", text: "Work in the user's own interests and life details when it fits." },
  { key: "noDoubleText", text: "Never write anything needy or chasing (no 'hello??', no guilt trips)." },
  // Rendered on its own (see renderPersona): whether replies copy the user's own texting habits.
  { key: "mimicMe", text: "" },
];

export const GOALS = {
  match: "Get the match: stand out and make them want to reply.",
  keepGoing: "Keep the conversation going and build rapport.",
  number: "Move toward swapping numbers or socials, when it's natural.",
  date: "Move toward setting up a date, when it's natural.",
  friend: "Just be a good friend: supportive, fun, genuine.",
};

export const DEFAULT_PERSONA = {
  sliders: Object.fromEntries(SLIDERS.map((s) => [s.key, s.def])),
  toggles: { lowercase: false, noEmoji: false, noPhotos: false, noPickupLines: true, mirrorEnergy: true, useMyInterests: true, noDoubleText: true, mimicMe: true },
  goal: "match",
  avoid: "",
  notes: "",
  me: "", // who's texting: man / woman / nonbinary person ("" = not set)
  into: "", // who they're messaging: women / men / everyone
};

export const ME = ["man", "woman", "nonbinary person"];
export const INTO = ["women", "men", "everyone"];

/** Reactions that read as grading or gushing, not how a guy texts a woman he's into. Caught by the safety net. */
export const GUSH_PHRASES = [
  "i'm impressed", "im impressed", "impressive", "love that", "love this", "obsessed", "so cute", "slay", "queen", "bestie", "yass", "yasss", "omg", "that's amazing", "so proud",
];

/** Extra phrases to keep out of this persona's replies. */
export function personaPhrases(persona) {
  return persona?.me === "man" && persona?.into === "women" ? GUSH_PHRASES : [];
}

/** With Never needy on: words that point at their silence ("radio silence", "left me on read"), caught in code. */
export const CHASING_PHRASES = ["silence", "radio silence", "left me on read", "left on read", "ghosted", "ghosting", "ghost me", "ignored me", "ignoring me", "didn't reply", "didnt reply", "haven't replied", "havent replied", "no reply", "still waiting", "you alive", "sent to spam", "went quiet", "gone quiet", "disappeared on me", "vanished on me", "still owe me", "owe me a reply", "owe me an answer", "not letting this go", "where'd you go", "where did you go", "forgot about me", "forget about me", "earth to"];

/** The "Never mention" topics as phrases to catch in code ("politics, my ex" → politics, my ex, ex). */
export function avoidPhrases(persona) {
  const out = new Set();
  for (const part of String(persona?.avoid ?? "").toLowerCase().split(/[,;/\n]|\band\b|\bor\b/)) {
    const p = part.replace(/[^a-z0-9' ]+/g, " ").replace(/\s+/g, " ").trim();
    if (p.length < 2) continue;
    out.add(p);
    const core = p.replace(/^(?:my|the|about|any|talking about|mentioning)\s+/, "");
    if (core !== p && core.length >= 2) out.add(core);
  }
  return [...out];
}

const clamp = (n) => Math.max(0, Math.min(100, Math.round(n)));

/** Accepts anything, returns a clean persona (unknown keys dropped, values clamped, defaults filled in). */
export function sanitizePersona(raw, base = DEFAULT_PERSONA) {
  const out = structuredClone(base);
  if (!raw || typeof raw !== "object") return out;
  for (const s of SLIDERS) {
    const v = raw.sliders?.[s.key];
    if (typeof v === "number" && Number.isFinite(v)) out.sliders[s.key] = clamp(v);
  }
  for (const t of TOGGLES) {
    const v = raw.toggles?.[t.key];
    if (typeof v === "boolean") out.toggles[t.key] = v;
  }
  if (typeof raw.goal === "string" && raw.goal in GOALS) out.goal = raw.goal;
  if (typeof raw.avoid === "string") out.avoid = raw.avoid.slice(0, 300);
  if (typeof raw.notes === "string") out.notes = raw.notes.slice(0, 500);
  if (ME.includes(raw.me) || raw.me === "") out.me = raw.me;
  if (INTO.includes(raw.into) || raw.into === "") out.into = raw.into;
  return out;
}

/** Who's texting whom, and what that means for how replies sound. */
function renderWho(p) {
  if (!p.me && !p.into) return "";
  const line = `## Who's texting\n${p.me ? `The user is a ${p.me}` : "The user"}${p.into ? ` messaging ${p.into}` : ""}. Every reply is them texting the person they're messaging, so it has to sound like that: how a ${p.me || "person"} like the user actually texts someone they're into, not a neutral or generic "dating app" voice.`;
  if (p.me !== "man" || p.into !== "women") return line;
  return `${line}
Sounding like a straight guy texting a woman he's into:
- He reacts with a tease, a confident guess about her, his own take, a callback or a plan. He doesn't grade or cheerlead what she said ("I'm impressed", "impressive", "love that", "so cute", "obsessed", "that's amazing", "bold move", "respect", "so proud").
- No girl-talk or bestie register ("slay", "queen", "bestie", "yass", "omg", "literally dying", "I'm screaming"), no strings of exclamation marks, no heart or sparkle emoji.
- Compliments, when they fit, are specific and a little understated, often with a tease attached ("ok that's a good answer. still wrong about pineapple though"), never gushing.
- Confident and relaxed, not eager: he's interested, not auditioning. Short, dry and playful beats long and enthusiastic.
- Still follow the user's own voice and settings above all; this is about register, not about sounding like a stereotype.`;
}

// ---------- Settings as rules ----------
// Every slider is a concrete, checkable rule (a word range, or how many of the 5 replies show a trait),
// and the rules override the user's own texting habits ("Sound like me" only fills in what they don't decide).

/** How many of the 5 replies show a trait at slider value v: 0-19 → 0, 20-39 → 1 … 80-99 → 4, 100 → 5. */
export const outOfFive = (v) => Math.max(0, Math.min(5, Math.floor(v / 20)));

/** Words per reply for the Length slider: 0 → 1-5, 35 → 9-14, 65 → 15-23, 100 → 23-32. */
export function wordRange(v) {
  return [Math.max(1, Math.round(1 + v * 0.22)), Math.round(5 + v * 0.27)];
}

/** Hinge comments are capped at 150 characters (about 26 words). */
const COMMENT_MAX_WORDS = 26;

/** Mirror their energy: the word range moves halfway toward the length of their last message. */
export function mirrorRange([lo, hi], theirWords) {
  if (!theirWords) return [lo, hi];
  const t = ((lo + hi) / 2 + theirWords) / 2;
  const half = Math.max(2, Math.round(t * 0.3));
  return [Math.max(1, Math.round(t - half)), Math.max(3, Math.round(t + half))];
}

/** Suggests meeting up: 0-39 → none, 40-59 → 1, 60-79 → 2, 80-99 → 3, 100 → 4 of the 5 (in a chat). */
const paceCount = (v) => Math.max(0, Math.min(4, Math.floor((v - 20) / 20)));

/** Traits the judge tags on each candidate, so the shown 5 can match the counts the settings ask for. */
export const TRAITS = ["question", "joke", "deadpan", "goofy", "flirty", "bold", "tease", "warm", "cheeky", "asks_out", "asks_number", "uses_interest", "photo"];

/**
 * What the 5 shown replies should look like, from the persona and what's being replied to:
 * words: [min, max] per reply; emoji: replies that carry emoji; polish: 0-100;
 * counts: trait → [min, max] of the 5 that show it.
 */
export function personaTargets(persona, { firstComment = false, stage = "", theirWords = 0, length = null } = {}) {
  const p = sanitizePersona(persona);
  const s = p.sliders;
  const t = p.toggles;
  let words = wordRange(s.length);
  if (length) words = length; // the keyboard's length meter for this one request
  else if (t.mirrorEnergy && !firstComment && theirWords > 0) words = mirrorRange(words, theirWords);
  if (firstComment) words = [Math.min(words[0], COMMENT_MAX_WORDS - 6), Math.min(words[1], COMMENT_MAX_WORDS)];
  const exact = (n) => [n, n];
  const jokes = outOfFive(s.humor);
  const deadpan = Math.round((jokes * s.humorStyle) / 100);
  let asksOut = paceCount(s.pace);
  if (firstComment) asksOut = Math.floor(asksOut / 2);
  else if (stage === "getting_to_know" && s.pace < 60) asksOut = 0;
  let questions = outOfFive(s.curiosity);
  let flirty = outOfFive(s.flirt);
  let cheeky = outOfFive(s.spice);
  let asksNumber = null;
  if (p.goal === "date") asksOut = Math.max(asksOut, firstComment ? 1 : 2);
  if (p.goal === "number") asksNumber = firstComment ? 0 : 2;
  if (p.goal === "keepGoing") { asksOut = 0; questions = Math.max(questions, 3); }
  if (p.goal === "friend") { asksOut = 0; flirty = 0; cheeky = 0; }
  const counts = {
    question: exact(questions),
    joke: exact(jokes),
    deadpan: exact(deadpan),
    goofy: exact(jokes - deadpan),
    flirty: exact(flirty),
    bold: exact(outOfFive(s.boldness)),
    tease: exact(outOfFive(s.tease)),
    warm: exact(outOfFive(s.warmth)),
    cheeky: exact(cheeky),
    asks_out: exact(asksOut),
    uses_interest: t.useMyInterests ? [1, 5] : [0, 0],
  };
  if (asksNumber !== null) counts.asks_number = exact(asksNumber);
  if (t.noPhotos) counts.photo = [0, 0];
  return { words, emoji: t.noEmoji ? 0 : outOfFive(s.emoji), polish: s.polish, counts };
}

/** "2 of the 5: a flirty edge; the other 3: friendly". */
const few = (n, what, rest) => (n === 0 ? (rest ? `all 5: ${rest}` : `none of the 5: ${what}`) : n === 5 ? `all 5: ${what}` : `exactly ${n} of the 5: ${what}${rest ? `; the other ${5 - n}: ${rest}` : ""}`);

function polishRule(v) {
  if (v <= 10) return "all lowercase, no full stop at the end, relaxed grammar and texting shorthand (u, rn, ngl) where it fits";
  if (v <= 35) return "casual texting: lowercase first letter, no full stop at the end, relaxed grammar";
  if (v < 65) return "normal casual texting: capitals and punctuation as they come naturally";
  if (v < 90) return "tidy: start with a capital letter, capital I, and end with a full stop or question mark";
  return "polished and proper: full sentences, correct grammar and punctuation, capital letters, no slang or shorthand";
}

/** Where each trait sits in the 10 candidates (spread so the mixes vary), and how a slot with or without it reads. */
const PLAN_TRAITS = [
  { key: "question", offset: 0, yes: "asks them a question", no: "asks nothing (a statement, guess or take)" },
  { key: "joke", offset: 1, yes: "a joke" },
  { key: "flirty", offset: 2, yes: "flirty" },
  { key: "bold", offset: 3, yes: "bold" },
  { key: "tease", offset: 4, yes: "teases them" },
  { key: "warm", offset: 5, yes: "warm" },
  { key: "cheeky", offset: 6, yes: "cheeky innuendo" },
  { key: "asks_out", offset: 7, yes: "suggests a specific plan to meet" },
  { key: "asks_number", offset: 8, yes: "asks for their number or Instagram" },
  { key: "uses_interest", offset: 9, yes: "works in one of the user's interests" },
];

/**
 * A line per candidate saying what it does, worked out from the persona's counts (2 of 10 per 1 of 5), so the
 * writer doesn't have to plan the mix itself (that planning made it slow, and sometimes ran out of room).
 */
export function candidatePlan(targets, n = 10, options = []) {
  const slots = Array.from({ length: n }, () => []);
  const emojiSlots = new Set();
  const spread = (k, offset) => Array.from({ length: Math.min(n, k) }, (_, j) => (Math.floor((j * n) / Math.min(n, k)) + offset) % n);
  for (const t of PLAN_TRAITS) {
    const want = targets.counts?.[t.key]?.[0] ?? 0;
    const k = Math.min(n, want * 2);
    const at = new Set(spread(k, t.offset));
    let jokes = 0;
    for (let i = 0; i < n; i++) {
      if (at.has(i)) {
        if (t.key === "joke") {
          // Humor style: the first share of the joke slots are dry, the rest goofy.
          const dry = (targets.counts?.deadpan?.[0] ?? 0) * 2;
          slots[i].push(jokes++ < dry ? "a dry, deadpan joke" : "a goofy, silly joke");
        } else slots[i].push(t.yes);
      } else if (t.no && targets.counts?.[t.key]) slots[i].push(t.no);
    }
  }
  for (const i of spread(Math.min(n, (targets.emoji ?? 0) * 2), 3)) emojiSlots.add(i);
  // The options the user is offered, taken in turn, so each one gets its share of the 10 (ready the moment it's tapped).
  const option = (i) => (options.length ? `option "${options[i % options.length]}"` : null);
  return slots.map((s, i) => `${i + 1}. ${[option(i), ...s, emojiSlots.has(i) ? "one or two emoji" : null].filter(Boolean).join(" · ") || "plain"}`);
}

/** Turns the settings into the rules the reply model (and the judge) follow. */
export function renderPersona(persona, { pickup = false } = {}) {
  const p = sanitizePersona(persona);
  if (pickup) return renderPickupPersona(p);
  const s = p.sliders;
  const t = p.toggles;
  const tg = personaTargets(p);
  const chat = personaTargets(p, { stage: "building_rapport" });
  const first = personaTargets(p, { firstComment: true });
  const c = (k) => tg.counts[k]?.[0] ?? 0;
  const lines = [
    `- Length (${s.length}/100): every message is ${tg.words[0]}-${tg.words[1]} words${first.words[1] < tg.words[1] ? ` (a comment on a dating profile: ${first.words[0]}-${first.words[1]} words, under 150 characters)` : ""}.`,
    t.noEmoji ? "- Emoji: OFF. No emoji at all in any message." : `- Emoji (${s.emoji}/100): ${tg.emoji === 0 ? "no emoji in any message" : few(tg.emoji, "one or two emoji that fit", "no emoji")}.`,
    `- Polish (${s.polish}/100): ${polishRule(s.polish)}.`,
    `- Questions (${s.curiosity}/100): ${few(c("question"), "ask them something", "statements, guesses or takes that ask nothing")}. Exceptions: always answer a question they asked, and when they asked to be asked something, every message asks.`,
    `- Flirty (${s.flirt}/100): ${few(c("flirty"), "a flirty edge (playful interest in them, a compliment with a wink, light romantic tension)", "friendly, no flirting")}.`,
    `- Humor (${s.humor}/100): ${few(c("joke"), "a joke or a clearly funny line", "sincere, no joking")}.${c("joke") ? ` Humor style (${s.humorStyle}/100): of those jokes, ${c("deadpan")} dry and deadpan, ${c("goofy")} goofy and silly.` : ""}`,
    `- Boldness (${s.boldness}/100): ${few(c("bold"), "bold (a daring take, a confident claim about them, a dare, a direct ask)", "easygoing and safe")}.`,
    `- Teasing (${s.tease}/100): ${few(c("tease"), "a playful tease (a light roast or poke at them)", "supportive, no teasing")}.`,
    `- Warmth (${s.warmth}/100): ${few(c("warm"), "warm and affectionate (kind, openly glad about them)", "cool and unbothered, a little aloof")}.`,
    `- Spice (${s.spice}/100): ${few(c("cheeky"), "cheeky innuendo: a playful double meaning or a suggestive wink, never explicit or crude (\"you seem like trouble\", \"careful, I might take that as an invitation\")", "strictly PG")}.`,
    `- Pace (${s.pace}/100): in a chat, ${few(chat.counts.asks_out[0], "ask them out or suggest a specific plan (a day and an activity)", "keep it in the chat, no hints at meeting up")}; on a first comment on a profile, ${few(first.counts.asks_out[0], "suggest meeting up", "no mention of meeting up")}.`,
    `- Goal: ${GOALS[p.goal]}${p.goal === "number" ? " In a chat, exactly 2 of the 5 casually ask for their number or Instagram." : ""}${p.goal === "date" ? " In a chat, at least 2 of the 5 suggest a specific plan." : ""}${p.goal === "friend" ? " No flirting, innuendo or asking out, whatever the sliders say." : ""}${p.goal === "keepGoing" ? " Don't ask them out; at least 3 of the 5 ask them something." : ""}`,
  ];
  const rules = [];
  if (t.lowercase) rules.push("- Write in all lowercase.");
  if (t.noPhotos) rules.push("- Photos are OFF: never mention, describe, guess from or reply to their photos, photo captions or how they look; reply only to their written prompts, profile text and messages.");
  if (t.noPickupLines) rules.push("- No canned pickup lines or cheesy puns.");
  if (t.mirrorEnergy) rules.push("- Mirror their energy: in a chat, move the length halfway toward their last message (they wrote 3 words → shorter; a long excited message → longer and just as excited).");
  rules.push(t.useMyInterests ? "- Use my interests: at least 1 of the 5 works in one of the user's own interests or details from About you, where it fits." : "- Don't bring up the user's own hobbies or life details unless they asked about the user.");
  if (t.noDoubleText) rules.push("- Never needy or chasing: no 'hello??', no guilt trips. If they went quiet, never mention the silence, the wait or that they didn't reply, not even as a joke: open with a fresh, easy hook as if no time passed.");
  if (p.avoid.trim()) rules.push(`- Never bring up: ${p.avoid.trim()}. Not even in passing; if they mention it, reply to something else.`);
  if (p.notes.trim()) rules.push(`- The user's own instructions (follow them in every message): ${p.notes.trim()}`);
  const parts = [
    "## Persona rules (the user set these; they override everything else, including how the user usually texts)",
    "Each count is out of the 5 messages the user will see. The request includes a plan for the 10 candidates that already covers these counts: write each candidate to its line of the plan, without re-planning or counting. Rizzio picks the 5 and fixes counts and lengths afterwards.",
    lines.join("\n"),
    rules.join("\n"),
    t.mimicMe
      ? "Sound like me is ON: the user's wording, slang, pet phrases, what they notice and how they react come from their voice profile and real messages, but only where a rule above doesn't decide. When their habits and a rule disagree (length, emoji, capitals, questions, humor, flirting, boldness, pace), the rule wins."
      : "Sound like me is OFF: don't copy how the user's messages are worded. Write in a natural voice for someone in their 20s that follows the rules above. Their About you facts still apply.",
  ];
  const who = renderWho(p);
  if (who) parts.unshift(who);
  return parts.join("\n\n");
}

/**
 * Pickup line (picked after Back Tap): the user asked for pickup lines, so only the style rules apply
 * (emoji, capitals, spice, photos, topics to avoid). Length, question, humor and flirting counts don't.
 */
function renderPickupPersona(p) {
  const s = p.sliders;
  const t = p.toggles;
  const tg = personaTargets(p, { firstComment: true });
  const lines = [
    t.noEmoji ? "- Emoji: OFF. No emoji at all." : `- Emoji (${s.emoji}/100): ${tg.emoji === 0 ? "no emoji" : few(tg.emoji, "one or two emoji that fit", "no emoji")}.`,
    `- Polish (${s.polish}/100): ${polishRule(s.polish)}.`,
    p.goal === "friend"
      ? "- Goal: just friends. Keep the lines playful and friendly, never romantic or suggestive."
      : `- Spice (${s.spice}/100): ${s.spice >= 20 ? "a cheeky wink or double meaning is fine in a few, never explicit or crude" : "strictly PG, sweet or silly rather than suggestive"}.`,
  ];
  if (t.lowercase) lines.push("- Write in all lowercase.");
  if (t.noPhotos) lines.push("- Photos are OFF: build the lines on their written prompts and profile text, never their photos or how they look.");
  if (p.avoid.trim()) lines.push(`- Never bring up: ${p.avoid.trim()}.`);
  if (p.notes.trim()) lines.push(`- The user's own instructions: ${p.notes.trim()}`);
  const parts = [
    "## Persona rules for these pickup lines (the user set these; they override how the user usually texts)",
    "The user tapped Pickup line, so the No pickup lines setting and the length, question, humor and flirting counts don't apply this time. These still do:",
    lines.join("\n"),
    t.mimicMe ? "Sound like me is ON: use the user's slang and how they word things where it fits a pickup line." : "Sound like me is OFF: write in a natural voice for someone in their 20s.",
  ];
  const who = renderWho(p);
  if (who) parts.unshift(who);
  return parts.join("\n\n");
}

/** A plain description of the settings, for things that aren't 5 replies (the profile review). */
export function describePersona(persona) {
  const p = sanitizePersona(persona);
  const lines = SLIDERS.map((s) => {
    const v = p.sliders[s.key];
    return `- ${s.key}: ${v}/100 (0 = ${s.left}, 100 = ${s.right})`;
  });
  const parts = ["## Persona settings (the user set these with sliders; follow them closely)", lines.join("\n")];
  const who = renderWho(p);
  if (who) parts.unshift(who);
  if (p.toggles.lowercase) parts.push("Write in all lowercase.");
  if (p.avoid.trim()) parts.push(`Never bring up: ${p.avoid.trim()}`);
  if (p.notes.trim()) parts.push(`The user's extra instructions: ${p.notes.trim()}`);
  return parts.join("\n\n");
}

// Emoji, skin tones, flags, keycaps and the joiners that glue them together.
const EMOJI = /(?:\p{Extended_Pictographic}|\p{Regional_Indicator}|[\u{1F3FB}-\u{1F3FF}\u{FE0F}\u{200D}\u{20E3}])+/gu;

/** Removes emoji from a reply (for the "No emoji" toggle), tidying the spaces left behind. */
export function stripEmoji(text) {
  return text.replace(EMOJI, "").replace(/[ \t]{2,}/g, " ").replace(/ +([.,!?])/g, "$1").trim();
}

const QUESTION_START = /(^|[.!,]\s+|\b(?:and|so|but)\s+)(what|which|who|whose|how|why|where|when|is|are|was|were|do|does|did|have|has|would|could|can|will|should)\b[^.!]*$/i;
/** A rough check for a question without its question mark ("which one is it", "pen or pencil"). */
export const looksLikeQuestion = (text) => /\?/.test(text) || QUESTION_START.test(text.trim()) || /\b\w+ or \w+$/i.test(text.trim().replace(/[.!]+$/, ""));

const ENDS_IN_EMOJI = /(?:\p{Extended_Pictographic}|[\u{FE0F}\u{200D}\u{1F3FB}-\u{1F3FF}])\s*$/u;

/** Capitals and punctuation for the Polish slider (question: whether the reply asks something). */
export function applyPolish(text, level, { question = looksLikeQuestion(text) } = {}) {
  let t = text.trim();
  if (!t) return t;
  if (level <= 10) return t.toLowerCase().replace(/(?<!\.)\.$/, "");
  // 11-35: the writer is told to start lowercase; code only drops a full stop at the end (capitals are left alone,
  // so a capitalized name or "I" never gets broken).
  if (level <= 35) return t.replace(/(?<!\.)\.$/, "");
  if (level < 65) return t;
  t = t
    .replace(/^[a-z]/, (c) => c.toUpperCase())
    .replace(/(^|[^\w'’])i(?=$|[\s'’,.!?])/g, "$1I")
    .replace(/([.!?]\s+)([a-z])/g, (_, a, b) => a + b.toUpperCase());
  if (!/[.!?…)"'”]$/.test(t) && !ENDS_IN_EMOJI.test(t)) t += question ? "?" : ".";
  else if (question && /\.$/.test(t) && !/\.\.$/.test(t)) t = t.slice(0, -1) + "?";
  return t;
}

/** Applies the persona's hard rules to finished replies, so they hold even if the model slips. */
export function enforcePersona(persona, replies) {
  const p = sanitizePersona(persona);
  return replies.map((r) => {
    let text = r.text;
    if (p.toggles.noEmoji || p.sliders.emoji < 20) text = stripEmoji(text);
    text = applyPolish(text, p.sliders.polish, { question: r.traits ? r.traits.includes("question") : looksLikeQuestion(text) });
    if (p.toggles.lowercase) text = text.toLowerCase();
    return { ...r, text };
  }).filter((r) => r.text);
}
