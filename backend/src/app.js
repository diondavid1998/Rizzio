import express from "express";
import { createHash, timingSafeEqual } from "node:crypto";
import { AIError } from "./ai.js";
import { PROFILE_RULES, SIGNAL_KINDS } from "./db.js";
import { randomUUID } from "node:crypto";
import { ImportError, parseExport, summarizeSenders } from "./importers.js";
import { CHASING_PHRASES, DEFAULT_PERSONA, candidatePlan, GOALS, SLIDERS, TOGGLES, avoidPhrases, describePersona, enforcePersona, looksLikeQuestion, personaPhrases, personaTargets, renderPersona, sanitizePersona, stripEmoji } from "./persona.js";
import { inspiration, related, renderInspiration } from "./corpus.js";
import { HINGE_CHAR_LIMIT } from "./playbook.js";
import { choose, describeTaste, emptyTaste, learn, learnRedo } from "./rank.js";
import { findOutcomes } from "./outcomes.js";
import { MAX_PROFILE_SCREENSHOTS, normalizeReview, overLimit, renderReviewRequest } from "./profileReview.js";
import { OPENERS, STOCK_PHRASES, renderChoices, openerUsage, overusedPhrases, phrasesIn, pivotOpener, renderOpenerUsage, renderAutoTuneEvidence, renderMemory, renderProfileEvidence, renderReplyRequest, renderSent } from "./prompts.js";

const MODES = ["auto", "prompt", "chat", "draft"];
/** The keyboard's length meter as word ranges (the same as LENGTHS in prompts.js). */
const KEYBOARD_LENGTHS = { phrase: [1, 5], short: [5, 12], medium: [12, 25], long: [25, 50] };
const EMOJI = /\p{Extended_Pictographic}/u;
/** How a reply is changed when the shown set has too few or too many of these (the Questions, Pace and Goal rules). */
const COUNT_FIXES = {
  question: { add: "end it with one short, specific question to them", remove: "make it a statement that asks them nothing, but still answer anything they asked" },
  asks_out: { add: "add a specific, easy plan to meet up (a day and an activity tied to what they said)", remove: "take out any suggestion to meet up" },
  asks_number: { add: "casually ask for their number or Instagram", remove: "take out asking for their number or socials" },
};
const wordsIn = (t) => (typeof t === "string" ? t.trim().split(/\s+/).filter(Boolean).length : 0);
/** Their last message in pasted chat text ("Them: ..." lines at the end, after the user's last "Me:"). */
function lastFromThem(text) {
  const lines = String(text ?? "").split("\n").map((l) => l.trim()).filter(Boolean);
  const out = [];
  for (let i = lines.length - 1; i >= 0; i--) {
    const m = /^them:\s*(.*)$/i.exec(lines[i]);
    if (m) out.unshift(m[1]);
    else if (out.length || /^me:/i.test(lines[i])) break;
  }
  return out.join(" ");
}
const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif"];
const MAX_IMAGE_B64 = 7_000_000; // ~5 MB
const USER_ID = /^[A-Za-z0-9-]{8,64}$/;
/** After this many new signals, the agent re-learns the user's voice in the background. */
export const REBUILD_EVERY = 6;

/** Example sources written by Rizzio rather than the user: good for style, never for facts about the user. */
const AI_WRITTEN = new Set(["picked", "won"]);
/** Recent sent replies shown to the reply model as evidence of what the user goes for. */
const SENT_SHOWN = 8;
/** The saved line a reply was meant to be (most shared words), so it can be sent verbatim. */
function closestLine(text, lines) {
  const words = (s) => new Set(String(s).toLowerCase().match(/[a-z0-9']+/g) ?? []);
  const t = words(text);
  let best = null;
  let bestScore = 0;
  for (const l of lines) {
    const w = words(l.text);
    const shared = [...w].filter((x) => t.has(x)).length / Math.max(1, Math.max(w.size, t.size));
    if (shared > bestScore) [best, bestScore] = [l.text, shared];
  }
  return bestScore >= 0.5 ? best : null;
}

/**
 * Cleans up what the model read, the same way for the quick read and for full replies: photos out when
 * Scan photos is off, "Replying to" is only their exact words, there are always options to ask about,
 * and Two truths and a lie gets her exact statements as options.
 */
function normalizeRead(raw, { persona, hook, text, mode }) {
  raw.read ??= {};
  // Scan photos off: photos aren't offered in "Which one should I reply to?".
  if (persona.toggles?.noPhotos && Array.isArray(raw.read.visible_hooks)) raw.read.visible_hooks = raw.read.visible_hooks.filter((h) => !/^photo\b/i.test(h));
  // "Replying to: ..." is their exact words and nothing else (the model sometimes adds notes in brackets).
  if (typeof raw.context === "string") {
    const at = raw.context.search(/replying to:/i);
    raw.context = (at > 0 ? raw.context.slice(at) : raw.context)
      .replace(/[.\s]+(This is|These are|It's an?|Note:)\s+[^.]*\b(dating profile|hinge|prompt|comments?|replies|chat)\b[\s\S]*$/i, "")
      .replace(/\s*\([^)]*\b(dating profile|comments?|replies|reply|match|first message|this is|these are|note)\b[^)]*\)\s*$/i, "")
      .trim();
  }
  if (!raw.read.sides?.length) raw.read.sides = DEFAULT_SIDES;
  if (raw.read?.sides?.length && !raw.read.side_topic?.trim()) raw.read.side_topic = "how to reply";
  // Two truths and a lie: one fixed topic, so the app knows to ask "Which one's the lie?".
  // Recognised from the prompt itself (what's being replied to), not just from how the model labelled the options.
  const lieGame = /two truths/i.test([raw.context, hook, mode === "auto" || mode === "prompt" ? text : ""].filter(Boolean).join(" "));
  if (raw.read?.sides?.some((s) => /^lie:/i.test(s.label)) || (lieGame && raw.read?.sides?.length)) {
    raw.read.side_topic = "which is the lie";
    // The options are her own statements, word for word, built from what's on screen (not left to the model).
    const statements = lieStatements([...(raw.read.visible_hooks ?? []), raw.context, mode === "prompt" ? text : ""]);
    if (statements) {
      raw.read.sides = statements.map((st) => {
        const own = raw.read.sides.find((s) => s.label.toLowerCase().includes(st.toLowerCase().slice(0, 15)));
        return { label: `Lie: ${st}`, how: `Guess that "${st}" is the lie, with a playful reason, and treat the other two as true.`, ...(own ? { model: own.label } : {}) };
      });
      // Candidates were tagged with the model's labels: re-tag them so each option still has ready replies.
      for (const c of raw.replies ?? []) {
        const hit = raw.read.sides.find((s) => s.model && s.model === c.option) ?? raw.read.sides.find((s) => c.option && s.label.toLowerCase().includes(String(c.option).replace(/^lie:\s*/i, "").toLowerCase().slice(0, 15)));
        if (hit) c.option = hit.label;
      }
      raw.read.sides = raw.read.sides.map(({ label, how }) => ({ label, how }));
    }
  }
  return raw;
}

/** The statements of a "Two truths and a lie" answer, exactly as written, or null if they can't be split cleanly. */
export function lieStatements(sources) {
  for (const src of sources) {
    const m = /two truths and a lie\s*:?\s*(.+)$/i.exec(String(src ?? "").replace(/^replying to:\s*/i, "").trim());
    if (!m) continue;
    const parts = m[1].split(/\s*(?:,|;|\n|\s\/\s|\d\)|\d\.)\s*/).map((p) => p.replace(/^(and|or)\s+/i, "").replace(/[.!]+$/, "").trim()).filter((p) => p.length > 1);
    if (parts.length >= 2 && parts.length <= 5) return parts;
  }
  return null;
}

/** The lines under a "Style samples" heading of a voice guide (bullets, quotes stripped), as the user's own words. */
export function guideSamples(guide) {
  const out = [];
  let inSamples = false;
  for (const line of String(guide).split(/\r?\n/)) {
    if (/^#{1,6}\s/.test(line)) {
      inSamples = /style samples|lines (he|she|they|i) (sent|liked)|messages that worked/i.test(line);
      continue;
    }
    const m = inSamples && /^\s*[-*•]\s+(.+)$/.exec(line);
    if (!m) continue;
    const text = m[1].trim().replace(/^["“'‘]+|["”'’]+$/g, "").trim();
    if (text.length >= 3) out.push(text.slice(0, 500));
  }
  return out.slice(0, 40);
}

/** Ways to reply when the model offered none (so the app can always ask). */
const DEFAULT_SIDES = [
  { label: "Keep it light", how: "Playful and easy to answer, no big moves." },
  { label: "Flirt a little", how: "A bit of charged teasing or a confident compliment about a choice they made." },
  { label: "Be direct", how: "Confident and straightforward: a clear take, or move toward a plan if it fits." },
];

const str = (v, max) => (typeof v === "string" ? v.slice(0, max) : undefined);

function parseImage(raw) {
  if (raw == null) return null;
  if (typeof raw !== "object" || typeof raw.data !== "string" || raw.data.length > MAX_IMAGE_B64) {
    throw new AIError("image.data is missing or too large.", 400);
  }
  const mediaType = raw.mediaType ?? "image/jpeg";
  if (!IMAGE_TYPES.includes(mediaType)) throw new AIError("Unsupported image type.", 400);
  return { data: raw.data, mediaType };
}

function safeEqual(a, b) {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

/** Max AI calls per user per hour. */
export const HOURLY_LIMIT = Number(process.env.RIZZIO_HOURLY_LIMIT) || 300; // instant side answers send one request per option

export function createApp({ store, ai, appToken, log = console, hourlyLimit = HOURLY_LIMIT, storage = { persistent: true } }) {
  const app = express();
  const usage = new Map(); // userId -> timestamps of AI calls in the last hour

  function rateLimit(req, res, next) {
    const now = Date.now();
    const recent = (usage.get(req.userId) ?? []).filter((t) => now - t < 3_600_000);
    if (recent.length >= hourlyLimit) {
      return res.status(429).json({ error: "You've hit the hourly limit. Try again in a bit." });
    }
    recent.push(now);
    usage.set(req.userId, recent);
    next();
  }
  const rebuilding = new Map(); // userId -> Promise, so two rebuilds never overlap

  async function rebuildProfile(userId) {
    if (rebuilding.has(userId)) return rebuilding.get(userId);
    const job = (async () => {
      const user = store.getUser(userId);
      const evidence = renderProfileEvidence(user, store.bestExamples(userId, 60), store.recentSignals(userId, 80));
      const profile = await ai.rebuildProfile({ evidence });
      store.setVoiceProfile(userId, profile);
      return profile;
    })().finally(() => rebuilding.delete(userId));
    rebuilding.set(userId, job);
    return job;
  }

  function rebuildInBackground(userId) {
    rebuildProfile(userId).catch((err) => log.error?.(`profile rebuild failed for ${userId}:`, err.message));
  }

  /** A chat screenshot shows one of Rizzio's lines got answered: record the real result (match / replied). */
  function recordOutcomes(userId, transcript, skipGenerationId = null) {
    const found = findOutcomes(transcript, store.history(userId, 200, { includeHidden: true }).filter((g) => g.id !== skipGenerationId));
    for (const o of found) {
      store.addSignal(userId, { generationId: o.generationId, replyIndex: o.replyIndex, kind: o.kind, text: o.text });
      const gen = store.getGeneration(userId, o.generationId);
      if (gen) store.setTaste(userId, learn(store.getTaste(userId) ?? emptyTaste(), o.kind, gen.replies, o.replyIndex));
    }
    if (found.length) maybeRebuild(userId);
    return found.map(({ kind, text }) => ({ kind, text }));
  }

  function maybeRebuild(userId) {
    if (store.getUser(userId).signals_since_rebuild >= REBUILD_EVERY) rebuildInBackground(userId);
  }

  // "persistent: false" means the database isn't on a Railway Volume and is wiped on every deploy.
  app.get("/health", (_req, res) => res.json({ ok: true, persistent: storage.persistent }));

  // Everything under /v1 needs the app token and a user id (a random id the app makes on first launch).
  app.use("/v1", (req, res, next) => {
    const auth = req.get("authorization") ?? "";
    if (!appToken || !safeEqual(auth, `Bearer ${appToken}`)) return res.status(401).json({ error: "Unauthorized" });
    const userId = req.get("x-rizzio-user") ?? "";
    if (!USER_ID.test(userId)) return res.status(400).json({ error: "Missing or invalid X-Rizzio-User header." });
    store.ensureUser(userId);
    const u = store.getUser(userId);
    if (u.voice_profile?.trim() && (u.profile_rules ?? 0) < PROFILE_RULES) rebuildInBackground(userId);
    req.userId = userId;
    next();
  });
  // Bodies are read only once the token checks out. Rate my profile sends up to 12 screenshots in one request.
  app.use("/v1/profile/review", express.json({ limit: "32mb" }));
  app.use(express.json({ limit: "8mb" }));

  /**
   * Quick read (2-4 s): what's on screen and the options to ask about, without writing replies yet.
   * Back Tap shows its first question right away, then writes the replies once for the choice made,
   * so no single wait is long enough for iOS to drop the shortcut.
   */
  // ---- Faster replies: read the screen once, and write while the user picks ----
  // Back Tap reads the screen first (a few seconds), asks how to reply, then asks for replies. The read is kept for a
  // few minutes so the writing reuses it instead of reading the screenshot again, and right after the read the
  // replies are written ahead ("Let Rizzio decide", with every offered option covered). When the user's pick matches,
  // the replies are ready or nearly so. All in memory: a restart only loses the head start.
  const READ_TTL_MS = 10 * 60 * 1000;
  const AHEAD_TTL_MS = 5 * 60 * 1000;
  const reads = new Map(); // `${userId}|${screen}` → { at, raw: { context, read } }
  const ahead = new Map(); // userId → { key, at, job, done, out }
  const prune = (map, ttl) => {
    const now = Date.now();
    for (const [k, v] of map) if (now - v.at > ttl) map.delete(k);
    while (map.size > 500) map.delete(map.keys().next().value);
  };
  /** One screenshot (with any copied text), for one prompt or photo, in one mode. Screenshots only. */
  const screenKey = (b) => {
    if (!b.image || typeof b.image.data !== "string") return null;
    return createHash("sha1").update(b.image.data).update("\0" + (str(b.text, 8000) ?? "") + "\0" + (str(b.hook, 200) ?? "") + "\0" + b.mode).digest("hex");
  };
  function rememberRead(userId, b, raw) {
    const key = screenKey(b);
    if (!key) return;
    prune(reads, READ_TTL_MS);
    reads.set(`${userId}|${key}`, { at: Date.now(), raw: structuredClone({ context: raw.context, read: raw.read }) });
  }
  /** The quick read of this same screen, if there was one in the last few minutes. */
  function knownRead(userId, b) {
    if (b.mode === "draft" || b.draft || b.earlierImages?.length) return null;
    const key = screenKey(b);
    const hit = key ? reads.get(`${userId}|${key}`) : null;
    return hit && Date.now() - hit.at <= READ_TTL_MS ? structuredClone(hit.raw) : null;
  }
  /** The persona a request is written with: a preview (Test drive, the eval scripts) can try unsaved settings. */
  const requestPersona = (userId, b) => (b.preview === true && b.persona ? sanitizePersona(b.persona) : sanitizePersona(store.getPersona(userId)));
  /** Everything that must match for replies written ahead to be the ones asked for, except the option picked. */
  const aheadKey = (userId, b, plus) => {
    const length = str(b.length, 20);
    const previous = Array.isArray(b.previous) ? b.previous.filter((t) => typeof t === "string").slice(0, 10).map((t) => t.slice(0, 300)) : [];
    const preview = b.preview === true;
    return JSON.stringify([
      screenKey(b), b.mode, str(b.tone, 40) || "me", KEYBOARD_LENGTHS[length] ? length : null, previous, str(b.instruction, 300) || null,
      b.looksLike ?? null, plus, preview, preview ? b.effort ?? null : null, requestPersona(userId, b),
    ]);
  };
  /** Starts writing "Let Rizzio decide" for this screen in the background (one per user; a new screen replaces it). */
  function writeAhead(userId, b, plus) {
    const body = { mode: b.mode, image: b.image, text: b.text, hook: b.hook, looksLike: b.looksLike, tone: b.tone, length: b.length, previous: b.previous, instruction: b.instruction };
    if (b.preview === true) Object.assign(body, { preview: true, persona: b.persona, effort: b.effort });
    if (!screenKey(body)) return;
    const key = aheadKey(userId, body, plus);
    prune(ahead, AHEAD_TTL_MS);
    if (ahead.get(userId)?.key === key) return;
    const known = knownRead(userId, body);
    // Options the plan gives 3+ of the 10 drafts (all of them when there are up to 3): worth waiting for when tapped.
    const labels = (known?.read?.sides ?? []).map((o) => o.label);
    const covers = new Set(labels.filter((_, i) => Math.floor((10 - i - 1) / labels.length) + 1 >= 3));
    const entry = { key, at: Date.now(), done: false, out: null, covers };
    entry.job = composeReplies(userId, body, { plus, known })
      .then((out) => (entry.out = out))
      .catch((err) => {
        log.error?.(`writing ahead failed: ${err.message}`);
        return null;
      })
      .finally(() => {
        entry.done = true;
      });
    ahead.set(userId, entry);
  }
  /** A set written ahead, as the answer to this request: the whole set, or one option's ready set. */
  function fromAhead(out, side) {
    const copy = structuredClone(out);
    copy.timings = { ...copy.timings, ahead: true };
    if (!side) return copy;
    return { ...copy, result: { ...copy.result, replies: copy.bySide[side.label] }, bySide: {}, side };
  }
  /**
   * The replies for a request: from the set written ahead when it answers it ("Let Rizzio decide" takes the set; an
   * option takes its ready set of 3+), otherwise written now, reusing the quick read. A typed take, Pickup line or a
   * changed setting is always written now.
   */
  async function answerReplies(userId, b, plus) {
    const writeNow = () => composeReplies(userId, b, { plus, known: knownRead(userId, b) });
    const entry = ahead.get(userId);
    const usable =
      entry && Date.now() - entry.at <= AHEAD_TTL_MS && b.speculative !== true && b.pickup !== true && !b.stance && !b.draft && !b.earlierImages?.length && entry.key === aheadKey(userId, b, plus);
    if (!usable) return writeNow();
    // Used once: asking again for the same screen (a redo) gets new replies.
    ahead.delete(userId);
    const side = b.side && typeof b.side === "object" && str(b.side.label, 60) ? { label: str(b.side.label, 60), how: str(b.side.how, 200) ?? "" } : null;
    const ready = (out) => out && (!side || out.bySide?.[side.label]?.length >= 3);
    if (!side) {
      // Let Rizzio decide: the set written ahead is the answer, even if it's still being written.
      const out = await entry.job;
      return ready(out) ? fromAhead(out, null) : writeNow();
    }
    if (entry.done) return ready(entry.out) ? fromAhead(entry.out, side) : writeNow();
    // Still being written: wait for it if the plan gave this option enough drafts, otherwise write it now.
    if (!entry.covers.has(side.label)) return writeNow();
    const out = await entry.job;
    return ready(out) ? fromAhead(out, side) : writeNow();
  }

  /** The persona, voice and history part of every reply prompt: the same for the quick read and the writing. */
  function replyMemory(userId, persona, { pickup = false } = {}) {
    const user = store.getUser(userId);
    const best = store.bestExamples(userId, 25, { ownWordsOnly: true });
    const ownAll = store.listExamples(userId).filter((e) => !AI_WRITTEN.has(e.source)).map((e) => e.text);
    const sentLately = store.listExamples(userId, "picked").slice(-SENT_SHOWN).reverse();
    const mimic = persona.toggles.mimicMe;
    return [renderPersona(persona, { pickup }), renderMemory(user, best, { mimic }), mimic ? renderSent(sentLately) : "", mimic ? renderOpenerUsage(openerUsage(ownAll)) : "", renderChoices(store.getChoices(userId))].filter(Boolean).join("\n\n");
  }

  app.post("/v1/read", rateLimit, async (req, res, next) => {
    try {
      const b = req.body ?? {};
      if (!MODES.includes(b.mode)) return res.status(400).json({ error: "mode must be auto, prompt, chat or draft." });
      const image = parseImage(b.image);
      const text = str(b.text, 8000);
      const hook = str(b.hook, 200);
      if (!image && !text?.trim()) return res.status(400).json({ error: "Send an image or text." });
      if (!ai.readScreen) return res.status(501).json({ error: "Quick read isn't available on this server." });
      const persona = requestPersona(req.userId, b);
      // The same memory as the writing step, so the writing reads it from the cache this call fills.
      const memory = replyMemory(req.userId, persona);
      const requestText =
        renderReplyRequest({ mode: b.mode, tone: "me", text, hasImage: !!image, current: !!image, hook }) +
        "\n\nFor now only read: fill in read and context. The replies are written in a second step, after the user picks how to reply.";
      const plus = req.get("x-rizzio-tier") === "plus";
      const raw = await ai.readScreen({ memory, requestText, image, plus });
      normalizeRead(raw, { persona, hook, text, mode: b.mode });
      // A profile prompt read as a hot take or a statement is still a profile: say so, so the app offers Pickup line.
      if (raw.read) {
        const kind = String(raw.read.kind ?? "");
        // "other" or no stage is no chat stage: trust the phone, which saw no bubbles on both sides.
        const unsure = !raw.read.stage || raw.read.stage === "other";
        const profile = b.mode === "prompt" || kind.startsWith("profile") || kind === "photo" || (unsure && b.mode === "auto" && b.looksLike === "profile");
        if (profile && b.mode !== "chat") raw.read.stage = "first_comment";
      }
      res.json({ context: raw.context, read: raw.read });
      // Kept for the writing step (no second read), and the replies start being written while the user picks.
      rememberRead(req.userId, b, raw);
      if (b.ahead !== false && b.mode !== "draft") {
        // Several prompts and photos on screen: Back Tap asks which one first, unless the phone says it won't.
        const asksWhich = !b.hook && (raw.read?.visible_hooks ?? []).filter((h) => String(h ?? "").trim()).length >= 2 && b.askWhich !== false;
        if (!asksWhich) writeAhead(req.userId, b, plus);
      }
    } catch (err) {
      next(err);
    }
  });

  /**
   * Start writing the replies for a screen that was just read, before they're asked for: Back Tap calls this after
   * "Let Rizzio pick" (which prompt), so the replies are written while the user picks how to reply.
   */
  app.post("/v1/prepare", rateLimit, (req, res) => {
    const b = req.body ?? {};
    if (!MODES.includes(b.mode) || b.mode === "draft") return res.status(400).json({ error: "mode must be auto, prompt or chat." });
    if (!knownRead(req.userId, b)) return res.status(409).json({ error: "Read the screen first." });
    writeAhead(req.userId, b, req.get("x-rizzio-tier") === "plus");
    res.status(202).json({ ok: true });
  });

  /**
   * Writes the replies for one request (the AI part) without saving anything. The route saves what it sends, and a
   * set written ahead (while the user picks in Back Tap) is saved only if it's the one used.
   */
  async function composeReplies(userId, b, { plus = false, known = null } = {}) {
    const image = parseImage(b.image);
    // Recent screenshots of the same profile (the user scrolled and Back Tapped again), oldest first.
    // They also come with copied text, so a copied prompt is read knowing who the person is.
    const earlier = Array.isArray(b.earlierImages) ? b.earlierImages.slice(image ? -3 : -4).map(parseImage) : [];
    const text = str(b.text, 8000);
    const draft = str(b.draft, 2000);
    const tone = str(b.tone, 40) || "me";
    // Follow-ups from the keyboard's chat: "make it about the dog", "shorter", "use the 2nd prompt".
    const instruction = str(b.instruction, 300);
    const length = str(b.length, 20); // keyboard length meter: phrase / short / medium / long (anything else = persona)
    const stance = ["for", "against", "neutral", "both"].includes(b.stance) ? b.stance : null; // keyboard "Pick a side"
    const stanceTopic = str(b.stanceTopic, 120);
    const hook = str(b.hook, 200); // the prompt or photo the user chose to reply to
    // A side the model offered for this take ("Team 11am"), picked in the Back Tap popup or the keyboard.
    const side = b.side && typeof b.side === "object" && str(b.side.label, 60)
      ? { label: str(b.side.label, 60), how: str(b.side.how, 200) ?? "" }
      : null;
    // "Pickup line" picked after Back Tap: 10 pickup lines for this profile, the best 5 shown.
    const pickup = b.pickup === true && b.mode !== "draft";
    const previous = Array.isArray(b.previous) ? b.previous.filter((t) => typeof t === "string").slice(0, 10).map((t) => t.slice(0, 300)) : [];
    if (!image && !earlier.length && !text?.trim() && !draft?.trim()) throw new AIError("Send an image, text, or draft.", 400);

    // A preview (the app's Test drive) can try unsaved slider settings and isn't saved or learned from.
    const preview = b.preview === true;
    const persona = requestPersona(userId, b);
    // Asked for on purpose, so the No pickup lines setting doesn't block them.
    if (pickup) persona.toggles = { ...persona.toggles, noPickupLines: false };
    const best = store.bestExamples(userId, 25, { ownWordsOnly: true });
    // How the user really uses "wait", "ngl", "lowkey"... from all of their own messages.
    const openers = openerUsage(store.listExamples(userId).filter((e) => !AI_WRITTEN.has(e.source)).map((e) => e.text));
    // The persona rules come first and win; "Sound like me" off leaves out the user's own messages and habits.
    const mimic = persona.toggles.mimicMe;
    // The same as the quick read's, so the writing reuses its cached copy.
    const memory = replyMemory(userId, persona, { pickup });
    // Remember how the user chose to tackle this one: the side they picked, or their own typed take.
    const TAKE = "Reply the way the user wants to tackle it: ";
    const take = instruction?.startsWith(TAKE) ? instruction.slice(TAKE.length).replace(/\. All 5 messages follow this\.$/, "").trim() : null;
    // Instant side answers write every option ahead of time; only the one the user taps is their choice (POST /v1/choice).
    const speculative = b.speculative === true;
    // The user's own messages most related to this one (beyond the 25 always shown), so wording follows how they talk about it.
    const shown = new Set(best.map((e) => e.text));
    const own = store.listExamples(userId).filter((e) => !AI_WRITTEN.has(e.source) && !shown.has(e.text)).map((e) => e.text);
    const ownRelated = mimic ? related([text, draft].filter(Boolean).join("\n"), own, 8) : [];
    // Catchphrases Rizzio keeps writing that the user never says ("that's a bold pick"): steer away from them.
    const overused = overusedPhrases(store.history(userId, 20).map((g) => g.replies.map((r) => r.text)), [...own, ...shown]);
    // The user's saved lines (their proven openers), offered word for word when one fits.
    const savedLines = store.listLines(userId).slice(0, 30);
    // A few relevant exchanges from the built-in library, as ideas for angle and flow (not voice).
    const refs = renderInspiration(inspiration([text, draft, instruction].filter(Boolean).join("\n"), { mode: b.mode, limit: b.mode === "draft" ? 3 : 6 }));
    // The word range the writer aims for (the read isn't in yet: a pasted chat's last message is used for Mirror).
    const aim = personaTargets(persona, { firstComment: b.mode === "prompt", theirWords: b.mode === "chat" || b.mode === "auto" ? wordsIn(lastFromThem(text)) : 0 });
    const aimWords = aim.words;
    // A draft keeps the user's own message, so it gets no plan; a typed take or a picked side still does.
    // Pickup lines get neither: the counts and word range don't apply to them.
    // With the quick read reused and no option picked, the plan also spreads the offered options over the 10.
    const offered = !side?.label && !stance && !pickup ? (known?.read?.sides ?? []).map((o) => o.label) : [];
    const plan = b.mode === "draft" || pickup ? null : candidatePlan(aim, 10, offered);
    const requestText = [renderReplyRequest({ mode: b.mode, tone, text, draft, hasImage: !!image || earlier.length > 0, earlier: earlier.length, current: !!image, instruction, previous, length: pickup ? null : length, ownRelated, stance, stanceTopic, side, overused, hook, lines: savedLines, words: pickup ? null : aimWords, plan, pickup }), refs].filter(Boolean).join("\n\n");
    const t0 = Date.now();
    // Previews (the eval script) can try another thinking depth, to measure speed against quality.
    // Light thinking: the code plans the mix of the 10, so on Haiku more thinking only added wait (chats measured at
    // 34 s vs 13 s, with replies as good in a blind read). Premium Plus chats keep medium (not measured on Sonnet).
    // Back Tap sends mode auto, so the phone hints what it saw (bubbles on both sides = chat).
    const looksLikeProfile = b.mode === "prompt" || (b.mode === "auto" && b.looksLike === "profile");
    const effort = preview && ["low", "medium", "high"].includes(b.effort) ? b.effort : looksLikeProfile || !plus ? "low" : "medium";
    // Each Claude call's tokens, for previews (input, cache reads and writes, output).
    const meter = [];
    // Pickup lines take none of the offered options, so the reused read leaves them out.
    const raw = await ai.generateReplies({ memory, requestText, image, earlier, plus, effort, known, knownOptions: !pickup, meter });
    // Never answer with an empty set: say so, so the app can offer to try again.
    if (!raw.replies?.length) throw new AIError("The AI didn't write any replies this time. Try again.", 502);
    const timings = { generateMs: Date.now() - t0 };
    // "saved_line" means one of the user's own saved lines: it's sent word for word and skips the persona clean-ups.
    // A candidate the model labels that way without matching one of them is an ordinary reply.
    raw.replies = (raw.replies ?? []).map((r) => (r.form === "saved_line" && !closestLine(r.text, savedLines) ? { ...r, form: "hook" } : r));
    // Ways to reply offered without a take to agree or disagree with (a boundary, what they want from the user):
    // give them a topic anyway, so the app still asks which way to go.
    // The user is asked how to reply after every screenshot: make sure there are options and a topic.
    normalizeRead(raw, { persona, hook, text, mode: b.mode });
    const ownText = [...own, ...shown].join("\n");
    // A comment on a profile (a prompt or a photo), not a chat: Hinge's 150-character limit, no "ok but" out of nowhere.
    const kind = String(raw.read?.kind ?? "");
    const firstComment = b.mode === "prompt" || kind.startsWith("profile") || kind === "photo" || raw.read?.stage === "first_comment";
    const theirTake = kind !== "photo" && Boolean(raw.read?.side_topic?.trim()) && raw.read.side_topic !== "how to reply";
    const pivot = (r) => {
      const p = firstComment && r.form !== "saved_line" ? pivotOpener(r.text, { take: theirTake }) : null;
      return p ? [p] : [];
    };
    // "Never mention" topics are caught in code too, even ones the user has said themselves.
    // Never needy, when it went quiet (the read says reviving, or the user sent the last message): no pointing at the silence.
    const wentQuiet = raw.read?.stage === "reviving" || /^me:/i.test(String(text ?? "").trim().split("\n").filter((l) => /^(me|them):/i.test(l.trim())).at(-1)?.trim() ?? "");
    const chasing = persona.toggles.noDoubleText && wentQuiet ? CHASING_PHRASES : [];
    const banned = [...new Set([...[...STOCK_PHRASES, ...personaPhrases(persona), ...overused, ...(mimic ? openers.never : [])].filter((p) => phrasesIn(ownText, [p]).length === 0), ...avoidPhrases(persona), ...chasing])];
    // What the 5 shown replies should look like: the word range and how many ask, joke, flirt... (the sliders).
    const theirWords = wordsIn(raw.read?.their_last) || (b.mode === "chat" || b.mode === "auto" ? wordsIn(lastFromThem(text)) : 0);
    const targets = personaTargets(persona, { firstComment, stage: raw.read?.stage, theirWords, length: KEYBOARD_LENGTHS[length] ?? null });
    // Write many, show the best: a judge scores every candidate (misread, generic, invented facts, not the user),
    // stock phrases cost points, and the user's learned taste nudges the order. Weak ones are dropped.
    let scores = null;
    let judgeError = null;
    if (ai.judgeReplies && raw.replies.length >= 3) {
      try {
        const tj = Date.now();
        scores = await ai.judgeReplies({ memory, requestText, read: raw.read, texts: raw.replies.map((r) => r.text), image, plus, meter });
        timings.judgeMs = Date.now() - tj;
      } catch (err) {
        judgeError = err.message;
        log.error?.(`judging replies failed: ${err.message}`); // fall back to the model's own order
      }
    }
    const candidates = raw.replies;
    const candidateFlags = candidates.map((r) => [...phrasesIn(r.text, banned), ...pivot(r)]);
    const taste = store.getTaste(userId);
    const wantJoke = Boolean(raw.read?.her_humor?.trim());
    raw.replies = choose(candidates, { scores, flags: candidateFlags, taste, wantJoke, targets: pickup ? null : targets });
    // Instant side answers at no extra cost: the candidates already cover every option, tagged with it.
    // For each option with 3+ clean ones, the judge's best are kept as their own set, ready for when the user taps it.
    const bySide = {};
    // Any instruction (a redo, "shorter", a typed take) shapes every candidate, so the per-side sets still fit it.
    if (scores && !side?.label && !stance && !pickup) {
      for (const o of raw.read?.sides ?? []) {
        const idx = candidates
          .map((_, i) => i)
          .filter((i) => candidates[i].option === o.label && !candidateFlags[i].length && (!firstComment || candidates[i].text.length <= HINGE_CHAR_LIMIT));
        if (idx.length < 3) continue;
        const replies = enforcePersona(persona, choose(idx.map((i) => candidates[i]), { scores: idx.map((i) => scores[i]), taste, wantJoke, targets }));
        bySide[o.label] = replies; // saved (hidden) when the set is sent
      }
    }
    // Safety net: a shown reply that still uses a stock or overused phrase the user never says is rewritten once.
    const flagged = raw.replies.map((r) => [...phrasesIn(r.text, banned), ...pivot(r)]);
    // An opener ("lol", "wait", "ok but"...) in more than 2 of the 5 reads like a tic: drop it from the extra ones.
    for (const o of OPENERS) {
      const withIt = raw.replies.map((r, i) => (phrasesIn(r.text, [o]).length ? i : -1)).filter((i) => i >= 0);
      for (const i of withIt.slice(2)) flagged[i].push(o);
    }
    const bad = flagged.map((found, i) => [i, [...new Set(found)]]).filter(([, found]) => found.length);
    const rewriteStock = async () => {
      if (!bad.length || !ai.rewriteWithout) return;
      try {
        const fixed = await ai.rewriteWithout({ plus, memory, meter, texts: bad.map(([i]) => raw.replies[i].text), phrases: [...new Set(bad.flatMap(([, f]) => f))] });
        bad.forEach(([i], k) => { if (typeof fixed[k] === "string" && fixed[k].trim()) raw.replies[i] = { ...raw.replies[i], text: fixed[k].trim() }; });
      } catch (err) {
        log.error?.(`rewrite without stock phrases failed: ${err.message}`); // keep the originals
      }
    };
    // Persona fixes the picking couldn't make: a reply outside the Length range is rewritten to fit,
    // a profile comment over Hinge's 150 characters is shortened, and replies get emoji added (or removed)
    // until as many carry one as the Emoji slider says. Saved lines are the user's own words: never touched.
    const [lo, hi] = targets.words;
    const lengthFix = (r) => {
      const w = wordsIn(r.text);
      if (!pickup && (w < lo - 1 || w > hi + 1)) return `make it ${lo}-${hi} words (it has ${w})${firstComment ? ", under 150 characters" : ""}`;
      if (firstComment && r.text.length > HINGE_CHAR_LIMIT) return "shorten it to under 150 characters";
      return null;
    };
    const fixes = raw.replies.map((r) => (r.form === "saved_line" ? [] : [lengthFix(r)].filter(Boolean)));
    const withEmoji = raw.replies.map((r) => EMOJI.test(r.text));
    let emojiShort = targets.emoji - withEmoji.filter(Boolean).length;
    for (let i = raw.replies.length - 1; i >= 0 && emojiShort < 0; i--) {
      if (withEmoji[i] && raw.replies[i].form !== "saved_line") { raw.replies[i] = { ...raw.replies[i], text: stripEmoji(raw.replies[i].text) }; emojiShort++; }
    }
    for (let i = 0; i < raw.replies.length && emojiShort > 0; i++) {
      if (!withEmoji[i] && raw.replies[i].form !== "saved_line") { fixes[i].push("add one or two emoji that fit"); emojiShort--; }
    }
    // Counts the picking couldn't reach (too few candidates of that kind): a question, a plan to meet or asking
    // for a number is added to, or taken out of, a few of the lowest-ranked replies. Not for rewrites of a draft.
    if (scores && b.mode !== "draft" && !pickup) {
      const has = (i, t) => (t === "question" ? raw.replies[i].traits?.includes(t) || looksLikeQuestion(raw.replies[i].text) : Boolean(raw.replies[i].traits?.includes(t)));
      for (const [trait, how] of Object.entries(COUNT_FIXES)) {
        const want = targets.counts[trait];
        // "Ask me anything" prompts: every reply asks, whatever the Questions slider says.
        if (!want || (trait === "question" && raw.read?.kind === "profile_wants_from_user")) continue;
        const shown = raw.replies.map((_, i) => i);
        const n = shown.filter((i) => has(i, trait)).length;
        const editable = shown.filter((i) => raw.replies[i].form !== "saved_line").reverse(); // lowest-ranked first
        if (n < want[0]) editable.filter((i) => !has(i, trait)).slice(0, want[0] - n).forEach((i) => fixes[i].push(how.add));
        if (n > want[1]) editable.filter((i) => has(i, trait)).slice(0, n - want[1]).forEach((i) => fixes[i].push(how.remove));
      }
    }
    const runFixes = async (list) => {
      if (!list.length || !ai.fixTexts) return;
      try {
        const fixed = await ai.fixTexts({ plus, memory, meter, items: list.map(([i, f]) => ({ text: raw.replies[i].text, fix: f.join("; ") })) });
        list.forEach(([i], k) => { if (typeof fixed[k] === "string" && fixed[k].trim()) raw.replies[i] = { ...raw.replies[i], text: fixed[k].trim() }; });
      } catch (err) {
        log.error?.(`persona fixes failed: ${err.message}`); // keep the originals
      }
    };
    // The two rewrites run side by side; a reply that needs both gets its persona fix after the stock-phrase one.
    const badSet = new Set(bad.map(([i]) => i));
    const tf = Date.now();
    await Promise.all([rewriteStock(), runFixes(fixes.map((f, i) => [i, f]).filter(([i, f]) => f.length && !badSet.has(i)))]);
    await runFixes(
      [...badSet]
        // The length note is worked out again on the rewritten text; the other notes carry over.
        .map((i) => [i, [lengthFix(raw.replies[i]), ...fixes[i].filter((f) => !/^(make it \d|shorten it)/.test(f))].filter(Boolean)])
        .filter(([i, f]) => f.length && raw.replies[i].form !== "saved_line"),
    );
    timings.fixMs = Date.now() - tf;
    // Hinge comments are capped at 150 characters: shorten any profile comment that's over.
    const tooLong = firstComment ? raw.replies.map((r, i) => [i, r.text]).filter(([, t]) => t.length > HINGE_CHAR_LIMIT) : [];
    if (tooLong.length && ai.rewriteTexts) {
      try {
        const short = await ai.rewriteTexts({
          plus,
          memory,
          meter,
          texts: tooLong.map(([, t]) => t),
          instruction: `Shorten each of these Hinge comments to under ${HINGE_CHAR_LIMIT} characters, keeping the idea, the voice and the question if there is one.`,
        });
        tooLong.forEach(([i], k) => { if (typeof short[k] === "string" && short[k].trim()) raw.replies[i] = { ...raw.replies[i], text: short[k].trim() }; });
      } catch (err) {
        log.error?.(`shortening long comments failed: ${err.message}`);
      }
    }
    // A saved line goes out exactly as the user saved it, even if the model changed a word.
    raw.replies = raw.replies.map((r) => (r.form === "saved_line" ? { ...r, text: closestLine(r.text, savedLines) ?? r.text } : r));
    // Persona clean-ups (lowercase, no emoji...) don't touch a saved line: it's already the user's own wording.
    const result = { ...raw, replies: enforcePersona(persona, raw.replies).map((r, i) => (raw.replies[i].form === "saved_line" ? { ...r, text: raw.replies[i].text } : r)) };
    timings.usage = meter;
    return { result, bySide, timings, judgeError, preview, speculative, side, take, tone };
  }

  /** Saves the replies being sent (and any ready per-option sets) and builds the response. */
  function saveReplies(userId, b, out) {
    const { result, timings, judgeError, preview, speculative, side, take, tone } = out;
    if (!preview && !speculative && (side?.label || take)) store.recordChoice(userId, { side: side?.label, take });
    const bySide = {};
    for (const [label, replies] of Object.entries(out.bySide ?? {})) {
      bySide[label] = { generationId: preview ? null : store.saveGeneration(userId, { mode: b.mode, tone, context: result.context, replies }, { hidden: true }), replies };
    }
    const generationId = preview ? null : store.saveGeneration(userId, { mode: b.mode, tone, ...result });
    // A chat screenshot: if it shows one of Rizzio's earlier lines got an answer, learn from that real result.
    const outcomes = !preview && !speculative && result.read?.transcript?.length ? recordOutcomes(userId, result.read.transcript, generationId) : [];
    if (result.read) delete result.read.transcript;
    // Previews (Test drive, the eval script) also say if the judge failed, to make that visible.
    return { generationId, ...result, ...(Object.keys(bySide).length ? { bySide } : {}), ...(outcomes.length ? { outcomes } : {}), ...(preview ? { timings, ...(judgeError ? { judgeError } : {}) } : {}) };
  }

  /** Write 5 replies in the user's voice. */
  app.post("/v1/replies", rateLimit, async (req, res, next) => {
    try {
      const b = req.body ?? {};
      if (!MODES.includes(b.mode)) return res.status(400).json({ error: "mode must be auto, prompt, chat or draft." });
      // Premium Plus (the app sends X-Rizzio-Tier: plus) is written by the stronger model.
      const plus = req.get("x-rizzio-tier") === "plus";
      const t0 = Date.now();
      const out = await answerReplies(req.userId, b, plus);
      out.timings = { ...out.timings, totalMs: Date.now() - t0 };
      res.json(saveReplies(req.userId, b, out));
    } catch (err) {
      next(err);
    }
  });

  // ---- Free mode (Apple Intelligence on the phone): store results, no AI calls here ----

  /** Relevant exchanges from the built-in library, for the on-phone model's prompt. No AI. */
  app.post("/v1/inspiration", (req, res) => {
    const b = req.body ?? {};
    const mode = MODES.includes(b.mode) ? b.mode : "auto";
    const limit = Math.min(Math.max(Number(b.limit) || 4, 1), 10);
    const text = str(b.text, 4000) ?? "";
    const own = store.listExamples(req.userId).filter((e) => !AI_WRITTEN.has(e.source)).map((e) => e.text);
    res.json({ items: inspiration(text, { mode, limit }), own: related(text, own, 6) });
  });

  const cleanReplies = (raw) =>
    Array.isArray(raw)
      ? raw
          .filter((r) => r && typeof r.text === "string")
          .slice(0, 5)
          .map((r) => ({ text: r.text.slice(0, 500), angle: typeof r.angle === "string" ? r.angle.slice(0, 60) : "" }))
      : [];

  /** Saves replies written on the phone so History and learning work the same as Premium. */
  app.post("/v1/generations", (req, res) => {
    const b = req.body ?? {};
    const replies = cleanReplies(b.replies);
    if (!MODES.includes(b.mode) || replies.length === 0) return res.status(400).json({ error: "Send mode and replies." });
    const generationId = store.saveGeneration(req.userId, {
      mode: b.mode,
      tone: str(b.tone, 40) || "me",
      context: str(b.context, 300) || "",
      replies,
    });
    res.json({ generationId });
  });

  /** Adds messages the phone read from your chat screenshots. */
  app.post("/v1/me/examples", (req, res) => {
    const texts = Array.isArray(req.body?.texts)
      ? req.body.texts.filter((t) => typeof t === "string" && t.trim()).map((t) => t.slice(0, 500)).slice(0, 60)
      : [];
    for (const t of texts) store.addExample(req.userId, t, "imported");
    res.json({ added: texts.length });
  });

  /** Saves a texting-style summary the phone wrote itself. */
  app.put("/v1/me/profile", (req, res) => {
    const profile = str(req.body?.voiceProfile, 4000);
    if (!profile?.trim()) return res.status(400).json({ error: "Send voiceProfile." });
    store.setVoiceProfile(req.userId, profile.trim());
    res.json({ voiceProfile: profile.trim() });
  });

  /** Tell the agent what happened: picked, edited, rejected, match, replied, ignored. */
  app.post("/v1/feedback", (req, res) => {
    const b = req.body ?? {};
    if (!SIGNAL_KINDS.includes(b.kind)) return res.status(400).json({ error: `kind must be one of ${SIGNAL_KINDS.join(", ")}.` });
    const generationId = str(b.generationId, 64) ?? null;
    if (generationId && !store.getGeneration(req.userId, generationId)) return res.status(404).json({ error: "Unknown generationId." });
    const replyIndex = Number.isInteger(b.replyIndex) && b.replyIndex >= 0 && b.replyIndex < 10 ? b.replyIndex : null;
    const text = str(b.text, 2000)?.trim() || null;
    if (b.kind === "edited" && !text) return res.status(400).json({ error: "edited needs the text you sent." });

    store.addSignal(req.userId, { generationId, replyIndex, kind: b.kind, text });
    // Teach the ranking model what this user goes for.
    const gen = generationId ? store.getGeneration(req.userId, generationId) : null;
    if (gen && b.kind === "redo") store.setTaste(req.userId, learnRedo(store.getTaste(req.userId) ?? emptyTaste(), gen.replies));
    else if (gen && replyIndex != null) store.setTaste(req.userId, learn(store.getTaste(req.userId) ?? emptyTaste(), b.kind, gen.replies, replyIndex));
    maybeRebuild(req.userId);
    res.json({ ok: true });
  });

  /** What Rizzio knows about you. */
  app.get("/v1/me", (req, res) => {
    const user = store.getUser(req.userId);
    res.json({
      aboutMe: user.about_me,
      voiceGuide: user.voice_guide ?? "",
      taste: describeTaste(store.getTaste(req.userId)),
      choices: store.getChoices(req.userId),
      styleExamples: store.listExamples(req.userId, "seed").map((e) => e.text),
      voiceProfile: user.voice_profile,
      profileUpdatedAt: user.profile_updated_at,
      learnedExamples: store
        .listExamples(req.userId)
        .filter((e) => e.source !== "seed" && e.source !== "guide")
        .slice(0, 30) // a sample; the full list is paged via /v1/me/examples
        .map((e) => ({ id: e.id, text: e.text, source: e.source })),
      stats: store.stats(req.userId),
    });
  });

  /** Drafts About you from the user's own messages and profile. Returns the text; nothing is saved. */
  app.post("/v1/me/about/suggest", rateLimit, async (req, res, next) => {
    try {
      const user = store.getUser(req.userId);
      const own = store.listExamples(req.userId).filter((e) => !AI_WRITTEN.has(e.source)).slice(0, 150);
      if (!own.length && !user.voice_profile?.trim()) {
        return res.status(409).json({ error: "Upload some of your chats in Train first, so Rizzio has something to go on." });
      }
      const evidence = [
        `## Current note\n${user.about_me?.trim() || "(empty)"}`,
        `## Voice profile\n${user.voice_profile?.trim() || "(not learned yet)"}`,
        `## Messages the user sent\n${own.map((e) => `- ${e.text}`).join("\n") || "(none)"}`,
      ].join("\n\n");
      res.json({ about: await ai.suggestAbout({ evidence }) });
    } catch (err) {
      next(err);
    }
  });

  /** Update about-me and hand-written examples, then re-learn. */
  app.put("/v1/me", (req, res) => {
    const b = req.body ?? {};
    if (typeof b.aboutMe === "string") store.updateAboutMe(req.userId, b.aboutMe.slice(0, 2000));
    // The user's own voice guide (a document about how they text); its style samples also become examples.
    if (typeof b.voiceGuide === "string") {
      const guide = b.voiceGuide.slice(0, 15000);
      store.updateVoiceGuide(req.userId, guide, guideSamples(guide));
    }
    if (Array.isArray(b.styleExamples)) {
      const texts = b.styleExamples.filter((t) => typeof t === "string").map((t) => t.slice(0, 500)).slice(0, 40);
      store.setSeedExamples(req.userId, texts);
    }
    rebuildInBackground(req.userId);
    res.json({ ok: true });
  });

  // ---- Import exported chats (WhatsApp, Instagram, Telegram, Hinge, Tinder, CSV/JSON/TXT, zips) ----
  // Step 1 parses the file and asks "which one is you?"; step 2 saves only that person's messages.
  const pendingImports = new Map(); // importId -> { userId, senders, expires }
  const MAX_IMPORT_BYTES = 100 * 1024 * 1024;
  const MAX_IMPORT_MESSAGES = 1500;

  app.post(
    "/v1/learn/file/preview",
    express.raw({ type: () => true, limit: MAX_IMPORT_BYTES }),
    async (req, res) => {
      const name = str(req.query.name, 200) || "upload.txt";
      if (!Buffer.isBuffer(req.body) || req.body.length === 0) return res.status(400).json({ error: "Send the file contents." });
      let parsed;
      try {
        parsed = await parseExport(name, new Uint8Array(req.body));
      } catch (err) {
        if (err instanceof ImportError) return res.status(err.kind === "image" ? 415 : 400).json({ error: err.message, kind: err.kind });
        return res.status(400).json({ error: err.message });
      }
      const { senders, guess } = summarizeSenders(parsed.messages);
      if (senders.length === 0) {
        return res.status(422).json({ error: "Couldn't find any messages in that file. Try a WhatsApp .txt, Instagram/Telegram JSON, or a .csv." });
      }
      for (const [id, p] of pendingImports) if (p.expires < Date.now()) pendingImports.delete(id);
      const importId = randomUUID();
      pendingImports.set(importId, { userId: req.userId, senders, expires: Date.now() + 30 * 60_000 });
      res.json({
        importId,
        format: parsed.format,
        total: senders.reduce((n, s) => n + s.count, 0),
        guess,
        senders: senders.slice(0, 20).map((s) => ({ name: s.name, count: s.count, samples: s.texts.slice(-3) })),
      });
    },
  );

  app.post("/v1/learn/file/commit", (req, res) => {
    const pending = pendingImports.get(str(req.body?.importId, 64) ?? "");
    if (!pending || pending.userId !== req.userId || pending.expires < Date.now()) {
      return res.status(404).json({ error: "That import expired. Pick the file again." });
    }
    const sender = pending.senders.find((s) => s.name === req.body?.sender);
    if (!sender) return res.status(400).json({ error: "Pick which person is you." });
    const texts = sender.texts.slice(-MAX_IMPORT_MESSAGES); // most recent messages are the best picture of how you text now
    const added = store.addExamplesBulk(req.userId, texts, "imported");
    pendingImports.delete(req.body.importId);
    res.json({ added, considered: texts.length });
  });

  /** Everything Rizzio learned from you, a page at a time (the app doesn't load it all at once). */
  app.get("/v1/me/examples", (req, res) => {
    const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 200);
    const offset = Math.max(Number(req.query.offset) || 0, 0);
    res.json(store.examplesPage(req.userId, { limit, offset, q: str(req.query.q, 100) ?? "" }));
  });

  /** Teach Rizzio from a screenshot of one of your own chats. */
  app.post("/v1/learn/screenshot", rateLimit, async (req, res, next) => {
    try {
      const image = parseImage(req.body?.image);
      if (!image) return res.status(400).json({ error: "Send an image." });
      const messages = await ai.extractUserMessages({ image });
      for (const m of messages) store.addExample(req.userId, m, "imported");
      if (messages.length) rebuildInBackground(req.userId);
      res.json({ learned: messages });
    } catch (err) {
      next(err);
    }
  });

  // ---- Rate my profile: the user's own Hinge profile, scored, with fixes and prompt rewrites in their voice ----

  app.get("/v1/profile/review", (req, res) => {
    res.json(store.getProfileReview(req.userId) ?? { review: null, reviewedAt: null });
  });

  app.post("/v1/profile/review", rateLimit, async (req, res, next) => {
    try {
      const b = req.body ?? {};
      if (!Array.isArray(b.images) || !b.images.length) return res.status(400).json({ error: "Add screenshots of your Hinge profile, top to bottom." });
      if (b.images.length > MAX_PROFILE_SCREENSHOTS) return res.status(400).json({ error: `Up to ${MAX_PROFILE_SCREENSHOTS} screenshots.` });
      const images = b.images.map(parseImage);
      if (images.some((img) => !img)) return res.status(400).json({ error: "One of the screenshots is empty." });
      const plus = req.get("x-rizzio-tier") === "plus";
      const user = store.getUser(req.userId);
      const persona = sanitizePersona(store.getPersona(req.userId));
      // Their voice, About you, voice guide and persona: the prompt rewrites must sound like them and stay true.
      const memory = [renderMemory(user, store.bestExamples(req.userId, 25, { ownWordsOnly: true }), { mimic: persona.toggles.mimicMe }), describePersona(persona)].filter(Boolean).join("\n\n");
      const previous = b.fresh ? null : store.getProfileReview(req.userId);
      const requestText = renderReviewRequest({ goal: b.goal, context: str(b.context, 600), answers: str(b.answers, 2000), previous, screenshots: images.length });
      const review = normalizeReview(await ai.reviewProfile({ memory, requestText, images, plus }));
      // Hinge cuts prompt answers at its limit: shorten any option that's over, keeping the joke and the voice.
      const over = overLimit(review);
      if (over.length && ai.rewriteTexts) {
        try {
          const texts = await ai.rewriteTexts({
            memory,
            plus,
            texts: over.map((x) => review.prompts[x.p].options[x.o].text),
            instruction: `These are Hinge prompt answers. Shorten each to ${review.charLimit} characters or fewer, keeping its meaning, its joke and the user's voice.`,
          });
          over.forEach((x, k) => {
            const t = String(texts?.[k] ?? "").trim();
            if (t && [...t].length <= review.charLimit) Object.assign(review.prompts[x.p].options[x.o], { text: t, chars: [...t].length });
          });
        } catch (err) {
          log.warn?.(`Couldn't shorten prompt options: ${err.message}`); // the app shows the count in red
        }
      }
      store.setProfileReview(req.userId, review);
      res.json(store.getProfileReview(req.userId));
    } catch (err) {
      next(err);
    }
  });

  app.delete("/v1/me/examples/:id", (req, res) => {
    store.deleteExample(req.userId, Number(req.params.id));
    res.json({ ok: true });
  });

  /** The persona sliders, plus the slider definitions so the app and server agree. */
  app.get("/v1/me/persona", (req, res) => {
    res.json({
      persona: sanitizePersona(store.getPersona(req.userId)),
      defaults: DEFAULT_PERSONA,
      sliders: SLIDERS,
      toggles: TOGGLES.map((t) => t.key),
      goals: Object.keys(GOALS),
    });
  });

  app.put("/v1/me/persona", (req, res) => {
    const persona = sanitizePersona(req.body?.persona ?? req.body);
    store.setPersona(req.userId, persona);
    res.json({ persona });
  });

  /** Suggests slider values from how the user actually texts. Doesn't save; the app shows them first. */
  app.post("/v1/me/persona/autotune", rateLimit, async (req, res, next) => {
    try {
      const user = store.getUser(req.userId);
      const examples = store.bestExamples(req.userId, 60);
      if (!user.voice_profile?.trim() && examples.length === 0) {
        return res.status(409).json({ error: "Upload some of your chats first so Rizzio knows how you text." });
      }
      const evidence = renderAutoTuneEvidence(user, examples, SLIDERS);
      res.json(await ai.autoTune({ evidence }));
    } catch (err) {
      next(err);
    }
  });

  /** Re-learn now and return the new profile. */
  app.post("/v1/me/rebuild", rateLimit, async (req, res, next) => {
    try {
      res.json({ voiceProfile: await rebuildProfile(req.userId) });
    } catch (err) {
      next(err);
    }
  });

  /** Forget everything learned (keeps your about-me and hand-written examples). */
  /** The side the user tapped when the options were written ahead of time (instant side answers). */
  app.post("/v1/choice", (req, res) => {
    const side = str(req.body?.side, 60)?.trim();
    if (side) store.recordChoice(req.userId, { side });
    const generationId = str(req.body?.generationId, 64);
    if (generationId) store.unhideGeneration(req.userId, generationId);
    res.json({ ok: true });
  });

  /** Free mode: the phone read a chat screenshot itself; check it for results of Rizzio's earlier lines. */
  app.post("/v1/outcomes", (req, res) => {
    const lines = Array.isArray(req.body?.lines) ? req.body.lines.slice(0, 80).map((l) => ({ from: l?.from, text: str(l?.text, 500) })) : [];
    res.json({ outcomes: recordOutcomes(req.userId, lines) });
  });

  /** "Your best lines": openers the user knows work. */
  app.get("/v1/me/lines", (req, res) => res.json({ lines: store.listLines(req.userId) }));

  app.post("/v1/me/lines", (req, res) => {
    const text = str(req.body?.text, 300)?.trim();
    if (!text) return res.status(400).json({ error: "Send the line's text." });
    if (store.listLines(req.userId).length >= 100) return res.status(400).json({ error: "You can save up to 100 lines." });
    res.json({ line: store.addLine(req.userId, text, str(req.body?.useWhen, 200)?.trim() ?? "") });
  });

  app.delete("/v1/me/lines/:id", (req, res) => {
    store.deleteLine(req.userId, Number(req.params.id));
    res.json({ ok: true });
  });

  /** Forget the ranking model only (what the user tends to pick). */
  app.delete("/v1/me/taste", (req, res) => {
    store.setTaste(req.userId, null);
    res.json({ ok: true });
  });

  app.delete("/v1/me/memory", (req, res) => {
    store.resetLearning(req.userId);
    res.json({ ok: true });
  });

  app.get("/v1/history", (req, res) => {
    const limit = Math.min(Math.max(Number(req.query.limit) || 30, 1), 100);
    res.json({ items: store.history(req.userId, limit) });
  });

  app.use((_req, res) => res.status(404).json({ error: "Not found" }));

  // eslint-disable-next-line no-unused-vars
  app.use((err, _req, res, _next) => {
    if (err instanceof AIError) return res.status(err.status).json({ error: err.message });
    if (err?.type === "entity.parse.failed") return res.status(400).json({ error: "Invalid JSON" });
    if (err?.type === "entity.too.large") return res.status(413).json({ error: "Upload too large." });
    log.error?.(err);
    res.status(500).json({ error: "Unexpected server error." });
  });

  return app;
}
