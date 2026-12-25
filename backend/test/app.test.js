import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, test } from "node:test";
import { createApp, REBUILD_EVERY, lieStatements, guideSamples } from "../src/app.js";
import { openDb, PROFILE_RULES } from "../src/db.js";
import { normalizeReview } from "../src/profileReview.js";

const TOKEN = "test-token";
const USER = "user-1234-abcd";

/** Fake Claude: records what it was asked and returns canned answers. */
class FakeAI {
  constructor() {
    this.calls = { replies: [], profile: [], extract: [] };
  }
  async generateReplies(args) {
    this.calls.replies.push(args);
    return {
      context: "Prompt: my irrational fear — geese",
      replies: this.replyTexts?.map((text) => ({ text, angle: "x" })) ?? Array.from({ length: 5 }, (_, i) => ({ text: `reply ${i}`, angle: `angle ${i}` })),
    };
  }
  async readScreen(args) {
    this.calls.read = [...(this.calls.read ?? []), args];
    return this.readResult ?? { context: "Replying to: Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza (dating profile)", read: { kind: "profile_prompt", visible_hooks: ["Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza", "Photo: at the beach"], sides: [{ label: "Guess", how: "x" }] } };
  }
  async rewriteTexts(args) {
    this.calls.shorten = [...(this.calls.shorten ?? []), args];
    return args.texts.map((t) => t.slice(0, 100));
  }
  async rewriteWithout(args) {
    this.calls.rewrite = [...(this.calls.rewrite ?? []), args];
    return args.texts.map((t) => t.replace(/that's a bold pick,? ?/i, "").replace(/hostage situation/i, "problem"));
  }
  async suggestAbout(args) {
    this.calls.about = [...(this.calls.about ?? []), args];
    return "27, Chicago, nurse, into climbing";
  }
  async rebuildProfile(args) {
    this.calls.profile.push(args);
    return `Voice: profile v${this.calls.profile.length}`;
  }
  async autoTune(args) {
    this.calls.autotune = [...(this.calls.autotune ?? []), args];
    return { settings: [{ key: "emoji", value: 5, reason: "never uses emoji" }], lowercase: true };
  }
  async extractUserMessages(args) {
    this.calls.extract.push(args);
    return ["lmaooo no way", "ok but tacos tho"];
  }
}

let server, base, ai, store;

async function call(method, path, body, { user = USER, token = TOKEN, headers = {} } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: {
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(user ? { "x-rizzio-user": user } : {}),
      ...headers,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, body: await res.json() };
}

const settle = () => new Promise((r) => setTimeout(r, 20));

beforeEach(async () => {
  store = openDb(":memory:");
  ai = new FakeAI();
  const app = createApp({ store, ai, appToken: TOKEN, log: { error() {} } });
  await new Promise((resolve) => {
    server = app.listen(0, resolve);
  });
  base = `http://127.0.0.1:${server.address().port}`;
});

afterEach(() => new Promise((resolve) => server.close(resolve)));

describe("faster replies", () => {
  const img = (s = "a fake screenshot") => ({ data: Buffer.from(s).toString("base64"), mediaType: "image/jpeg" });
  const oneHook = { context: "Replying to: My most irrational fear: geese", read: { kind: "profile_prompt", stage: "first_comment", hook: "My most irrational fear: geese", visible_hooks: ["My most irrational fear: geese"], reference: "", side_topic: "how to reply", sides: [{ label: "Play along", how: "x" }, { label: "Tease", how: "y" }] } };
  const writes = () => ai.calls.replies.length;
  const done = () => new Promise((r) => setTimeout(r, 60));

  test("the screen is read once, and the replies are written while the user picks", async () => {
    ai.readResult = oneHook;
    const body = { mode: "auto", image: img(), looksLike: "profile", tone: "me", length: "auto" };
    assert.equal((await call("POST", "/v1/read", body)).status, 200);
    await done();
    assert.equal(writes(), 1);
    assert.equal(ai.calls.replies[0].known.read.kind, "profile_prompt"); // the read is reused
    assert.match(ai.calls.replies[0].requestText, /option "Play along"[\s\S]*option "Tease"/); // every option gets drafts
    const r = await call("POST", "/v1/replies", body);
    assert.equal(r.status, 200);
    assert.equal(r.body.replies.length, 5);
    assert.ok(r.body.generationId);
    assert.equal(writes(), 1); // answered from the replies written ahead
    assert.equal(store.history(USER, 5).length, 1);
    // Asking again for the same screen gets new replies, still without reading it again.
    await call("POST", "/v1/replies", body);
    assert.equal(writes(), 2);
    assert.equal(ai.calls.replies[1].known.read.hook, "My most irrational fear: geese");
  });

  test("a tapped option takes its ready set; Pickup line and a changed setting are written fresh", async () => {
    ai.readResult = oneHook;
    ai.judgeReplies = async ({ texts }) => texts.map(() => ({ score: 7, issue: "", traits: [] }));
    ai.generateReplies = async (args) => {
      ai.calls.replies.push(args);
      return { context: oneHook.context, read: structuredClone(oneHook.read), replies: Array.from({ length: 10 }, (_, i) => ({ text: `${i % 2 ? "tease" : "play"} reply number ${i}`, form: "hook", angle: "a", option: i % 2 ? "Tease" : "Play along" })) };
    };
    const body = { mode: "auto", image: img("tease me"), looksLike: "profile", tone: "me" };
    await call("POST", "/v1/read", body);
    const r = await call("POST", "/v1/replies", { ...body, side: { label: "Tease", how: "y" } });
    assert.equal(writes(), 1);
    assert.ok(r.body.replies.length >= 3 && r.body.replies.every((x) => x.text.startsWith("tease")));
    assert.deepEqual((await call("GET", "/v1/me")).body.choices.sides, { Tease: 1 });

    await call("POST", "/v1/read", { ...body, image: img("pickup") });
    await done();
    await call("POST", "/v1/replies", { ...body, image: img("pickup"), pickup: true });
    assert.equal(writes(), 3); // Pickup line: written now (the ahead set is ordinary replies)
    assert.ok(ai.calls.replies[2].known); // ...still reusing the read

    await call("POST", "/v1/read", { ...body, image: img("flirty") });
    await call("POST", "/v1/replies", { ...body, image: img("flirty"), tone: "flirty" });
    assert.equal(writes(), 5);
  });

  test("with several prompts on screen, writing waits for which one; Let Rizzio pick starts it", async () => {
    const body = { mode: "auto", image: img("two prompts"), looksLike: "profile" };
    assert.equal((await call("POST", "/v1/prepare", body)).status, 409); // nothing read yet
    await call("POST", "/v1/read", body); // the default fake read shows 2 prompts
    await done();
    assert.equal(writes(), 0);
    assert.equal((await call("POST", "/v1/prepare", body)).status, 202);
    await done();
    assert.equal(writes(), 1);
    await call("POST", "/v1/replies", body);
    assert.equal(writes(), 1);
    // The phone says it won't ask which one: writing starts right after the read.
    await call("POST", "/v1/read", { ...body, image: img("no asking"), askWhich: false });
    await done();
    assert.equal(writes(), 2);
  });

  test("Pickup line reuses the read without the options; an empty set is an error, never an empty answer", async () => {
    ai.readResult = oneHook;
    const body = { mode: "auto", image: img("pickup only"), looksLike: "profile" };
    await call("POST", "/v1/read", body);
    await done();
    await call("POST", "/v1/replies", { ...body, pickup: true });
    assert.equal(ai.calls.replies.at(-1).knownOptions, false);
    ai.replyTexts = [];
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "Geese. They know what they did." });
    assert.equal(r.status, 502);
    assert.match(r.body.error, /Try again/);
  });

  test("chats are written with light thinking on Premium; Premium Plus keeps medium", async () => {
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: so what are you up to this weekend" });
    assert.equal(ai.calls.replies.at(-1).effort, "low");
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: so what are you up to this weekend" }, { headers: { "x-rizzio-tier": "plus" } });
    assert.equal(ai.calls.replies.at(-1).effort, "medium");
    await call("POST", "/v1/replies", { mode: "prompt", text: "Geese. They know what they did." }, { headers: { "x-rizzio-tier": "plus" } });
    assert.equal(ai.calls.replies.at(-1).effort, "low");
  });

  test("text-only requests and previews of another persona don't share replies written ahead", async () => {
    ai.readResult = oneHook;
    await call("POST", "/v1/read", { mode: "prompt", text: "My most irrational fear: geese" });
    await done();
    assert.equal(writes(), 0); // no screenshot: nothing to match
    const body = { mode: "auto", image: img("preview"), looksLike: "profile", preview: true, persona: { sliders: { emoji: 90 } } };
    await call("POST", "/v1/read", body);
    await done();
    assert.equal(writes(), 1);
    await call("POST", "/v1/replies", { ...body, persona: { sliders: { emoji: 0 } } });
    assert.equal(writes(), 2);
    assert.equal(store.history(USER, 5).length, 0); // previews are never saved
  });
});

describe("auth", () => {
  test("health is public", async () => {
    const res = await fetch(base + "/health");
    assert.equal(res.status, 200);
  });
  test("rejects a wrong token", async () => {
    const r = await call("GET", "/v1/me", null, { token: "nope" });
    assert.equal(r.status, 401);
  });
  test("requires a user id", async () => {
    const r = await call("GET", "/v1/me", null, { user: null });
    assert.equal(r.status, 400);
  });
});

describe("replies", () => {
  test("validates input", async () => {
    assert.equal((await call("POST", "/v1/replies", { mode: "nope", text: "x" })).status, 400);
    assert.equal((await call("POST", "/v1/replies", { mode: "prompt" })).status, 400);
    assert.equal((await call("POST", "/v1/replies", { mode: "prompt", image: { data: "x", mediaType: "image/bmp" } })).status, 400);
  });

  test("returns 5 replies with a generation id and sends the user's memory", async () => {
    await call("PUT", "/v1/me", { aboutMe: "nurse in nyc, climbs", styleExamples: ["ok but who hurt the geese"] });
    await settle();
    const r = await call("POST", "/v1/replies", { mode: "prompt", tone: "flirty", text: "geese. they know what they did." });
    assert.equal(r.status, 200);
    assert.equal(r.body.replies.length, 5);
    assert.ok(r.body.generationId);
    const sent = ai.calls.replies[0];
    assert.match(sent.memory, /nurse in nyc/);
    assert.match(sent.memory, /who hurt the geese/);
    assert.match(sent.memory, /Voice: profile v1/); // profile learned from the PUT
    assert.match(sent.requestText, /Tone for this request: flirty/);
    assert.match(sent.requestText, /not who is writing it/);
    assert.match(sent.memory, /Persona rules/);
  });
});

describe("voice guide", () => {
  // Made-up guide: never commit a real user's guide.
  const GUIDE = [
    "# Sam's texting guide",
    "## Voice rules",
    "- lowercase, no exclamation marks",
    "## Hard avoids",
    "- never mention the gym",
    "## True-story bank",
    "- Lisbon trip last spring (do not claim: speaking Portuguese)",
    "## Style samples",
    '- "ok but the pigeons were plotting"',
    "- * not a bullet but close",
    "- that's a felony in three states",
    "## How I'll brief you",
    "- give me 3 replies",
  ].join("\n");

  test("style samples are read from the guide", () => {
    assert.deepEqual(guideSamples(GUIDE), ["ok but the pigeons were plotting", "* not a bullet but close", "that's a felony in three states"]);
    assert.deepEqual(guideSamples("no headings here\n- a bullet"), []);
  });

  test("saved, returned, sent with every reply and the judge, and its samples become examples", async () => {
    ai.replyTexts = Array.from({ length: 10 }, (_, i) => `candidate ${i}`);
    ai.judgeReplies = async (args) => {
      ai.calls.judge = [...(ai.calls.judge ?? []), args];
      return args.texts.map(() => ({ score: 7, issue: "" }));
    };
    await call("PUT", "/v1/me", { voiceGuide: GUIDE });
    await settle();
    const me = (await call("GET", "/v1/me")).body;
    assert.equal(me.voiceGuide, GUIDE);
    assert.ok(!me.learnedExamples.some((e) => e.source === "guide"), "guide samples are not shown as learned");
    await call("POST", "/v1/replies", { mode: "prompt", text: "geese. they know what they did." });
    const sent = ai.calls.replies.at(-1);
    assert.match(sent.memory, /own voice guide/);
    assert.match(sent.memory, /never mention the gym/);
    assert.match(sent.memory, /Lisbon trip/);
    assert.match(sent.memory, /pigeons were plotting/);
    assert.match(ai.calls.judge.at(-1).memory, /never mention the gym/);
  });

  test("replacing or clearing the guide replaces its examples; reset keeps it", async () => {
    await call("PUT", "/v1/me", { voiceGuide: GUIDE });
    await call("DELETE", "/v1/me/memory");
    assert.equal((await call("GET", "/v1/me")).body.voiceGuide, GUIDE);
    await call("PUT", "/v1/me", { voiceGuide: "" });
    await settle();
    await call("POST", "/v1/replies", { mode: "prompt", text: "geese. they know what they did." });
    const sent = ai.calls.replies.at(-1);
    assert.doesNotMatch(sent.memory, /own voice guide|pigeons were plotting/);
  });
});

describe("rate my profile", () => {
  const IMG = { data: Buffer.from("fake").toString("base64"), mediaType: "image/jpeg" };
  const long = "x".repeat(170);
  const fakeReview = (over = {}) => ({
    score: 14, headline: "Good bones, weak lead photo.", strengths: ["Specific prompts"],
    sections: [{ name: "Photos", score: 4, note: "Sunglasses first." }, { name: "Nope", score: 5, note: "" }],
    audit: [{ field: "Photo 1", now: "Beach, sunglasses", verdict: "fix", why: "Eyes hidden." }],
    fixes: [{ fix: "Lead with the rooftop photo", why: "Clear face." }],
    photo_order: [{ photo: "Rooftop (now Photo 3)", job: "Clear face" }], missing_photos: ["Full body"],
    prompts: [{ prompt: "Typical Sunday", current: "naps", verdict: "fix", new_prompt: "ignored unless swap", options: [{ text: "farmers market, then a nap I deny", why: "specific", only_if_true: false }, { text: long, why: "long", only_if_true: true }], pick: 9 }],
    questions: ["What did you do last weekend?"], habits: ["Comment on every like."], progress: [],
    ...over,
  });

  test("checks the screenshots", async () => {
    assert.equal((await call("POST", "/v1/profile/review", {})).status, 400);
    assert.equal((await call("POST", "/v1/profile/review", { images: Array(13).fill(IMG) })).status, 400);
    assert.equal((await call("GET", "/v1/profile/review")).body.review, null);
  });

  test("rates with the user's voice and guide, fits Hinge's limit, saves it, and re-checks against the last one", async () => {
    ai.reviewProfile = async (args) => {
      ai.calls.review = [...(ai.calls.review ?? []), args];
      return fakeReview();
    };
    await call("PUT", "/v1/me", { aboutMe: "nurse in nyc, climbs", voiceGuide: "## Hard avoids\n- never mention the gym" });
    const r = await call("POST", "/v1/profile/review", { images: [IMG, IMG], goal: "right_people", context: "29, few likes", answers: "I make sourdough" }, { headers: { "x-rizzio-tier": "plus" } });
    assert.equal(r.status, 200);
    const sent = ai.calls.review[0];
    assert.equal(sent.images.length, 2);
    assert.equal(sent.plus, true);
    assert.match(sent.memory, /nurse in nyc/);
    assert.match(sent.memory, /never mention the gym/);
    assert.match(sent.requestText, /actually date/);
    assert.match(sent.requestText, /29, few likes/);
    assert.match(sent.requestText, /I make sourdough/);
    assert.match(sent.requestText, /no previous review/);
    const review = r.body.review;
    assert.equal(review.score, 10, "clamped to 1-10");
    assert.deepEqual(review.sections.map((x) => x.name), ["Photos"]);
    const p = review.prompts[0];
    assert.equal(p.pick, 1, "out-of-range pick falls back to the first option");
    assert.equal(p.newPrompt, "", "new_prompt only for a swap");
    assert.ok(p.options.every((o) => o.chars <= 150), "over-limit options are shortened");
    assert.equal(p.options[1].onlyIfTrue, true);
    assert.ok(r.body.reviewedAt);
    assert.equal((await call("GET", "/v1/profile/review")).body.review.headline, "Good bones, weak lead photo.");

    await call("POST", "/v1/profile/review", { images: [IMG] });
    assert.match(ai.calls.review[1].requestText, /previous review .*score 10\/10/s);
    assert.match(ai.calls.review[1].requestText, /Lead with the rooftop photo/);
    await call("POST", "/v1/profile/review", { images: [IMG], fresh: true });
    assert.match(ai.calls.review[2].requestText, /no previous review/);
  });

  test("normalizes a sparse answer without crashing", () => {
    const r = normalizeReview({ prompts: [{ options: [] }], score: "x" });
    assert.equal(r.score, 1);
    assert.equal(r.prompts[0].pick, 0);
    assert.deepEqual(r.fixes, []);
    assert.equal(r.charLimit, 150);
  });
});

describe("learning loop", () => {
  async function generate() {
    return (await call("POST", "/v1/replies", { mode: "chat", text: "hey whats up" })).body.generationId;
  }

  test("picked, edited and won messages become examples, strongest first", async () => {
    const g1 = await generate();
    await call("POST", "/v1/feedback", { generationId: g1, replyIndex: 2, kind: "picked" });
    const g2 = await generate();
    await call("POST", "/v1/feedback", { generationId: g2, replyIndex: 0, kind: "edited", text: "my own version lol" });
    await call("POST", "/v1/feedback", { generationId: g2, replyIndex: 0, kind: "match" });

    const me = (await call("GET", "/v1/me")).body;
    const bySource = Object.fromEntries(me.learnedExamples.map((e) => [e.text, e.source]));
    assert.equal(bySource["reply 2"], "picked");
    assert.equal(bySource["my own version lol"], "won"); // edited, then got a match → upgraded
    assert.equal(me.stats.wins, 1);

    await call("POST", "/v1/replies", { mode: "chat", text: "next" });
    const memory = ai.calls.replies.at(-1).memory;
    assert.match(memory, /\[WORKED \(may be Rizzio.s wording; style only\)\] my own version lol/);
    // AI-written pick: shown as what they chose to send, never quoted as their own voice.
    assert.doesNotMatch(memory.slice(0, memory.indexOf("chose to send")), /reply 2/);
    assert.match(memory.slice(memory.indexOf("chose to send")), /\] reply 2/);
  });

  test("re-learns the voice profile after enough feedback", async () => {
    const g = await generate();
    for (let i = 0; i < REBUILD_EVERY - 1; i++) {
      await call("POST", "/v1/feedback", { generationId: g, replyIndex: i % 5, kind: "rejected" });
    }
    await settle();
    assert.equal(ai.calls.profile.length, 0);
    await call("POST", "/v1/feedback", { generationId: g, replyIndex: 1, kind: "picked" });
    await settle();
    assert.equal(ai.calls.profile.length, 1);
    assert.match(ai.calls.profile[0].evidence, /REJECTED: "reply 0"/);
    assert.match(ai.calls.profile[0].evidence, /PICKED: "reply 1"/);
    assert.equal((await call("GET", "/v1/me")).body.voiceProfile, "Voice: profile v1");
  });

  test("feedback validation", async () => {
    assert.equal((await call("POST", "/v1/feedback", { kind: "loved" })).status, 400);
    assert.equal((await call("POST", "/v1/feedback", { kind: "picked", generationId: "missing" })).status, 404);
    const g = await generate();
    assert.equal((await call("POST", "/v1/feedback", { kind: "edited", generationId: g })).status, 400);
  });

  test("users can't see each other's generations", async () => {
    const g = await generate();
    const r = await call("POST", "/v1/feedback", { kind: "picked", generationId: g, replyIndex: 0 }, { user: "someone-else-999" });
    assert.equal(r.status, 404);
  });

  test("learns from a chat screenshot", async () => {
    const r = await call("POST", "/v1/learn/screenshot", { image: { data: "aGk=", mediaType: "image/png" } });
    assert.deepEqual(r.body.learned, ["lmaooo no way", "ok but tacos tho"]);
    const me = (await call("GET", "/v1/me")).body;
    assert.equal(me.learnedExamples.filter((e) => e.source === "imported").length, 2);
  });

  test("history shows generations with their feedback", async () => {
    const g = await generate();
    await call("POST", "/v1/feedback", { generationId: g, replyIndex: 3, kind: "picked" });
    const items = (await call("GET", "/v1/history")).body.items;
    assert.equal(items[0].id, g);
    assert.equal(items[0].signals[0].kind, "picked");
    assert.equal(items[0].signals[0].replyIndex, 3);
  });

  test("a voice profile built under the old rules is rebuilt once, without facts from Rizzio's suggestions", async () => {
    const u = "user-oldrules-0001";
    await call("GET", "/v1/me", undefined, { user: u });
    store.db.prepare("UPDATE users SET voice_profile = 'About them: does road trips', profile_rules = 0 WHERE id = ?").run(u);
    await call("GET", "/v1/me", undefined, { user: u });
    await settle();
    const after = store.getUser(u);
    assert.notEqual(after.voice_profile, "About them: does road trips");
    assert.equal(after.profile_rules, PROFILE_RULES);
  });

  test("reset forgets learning but keeps hand-written examples", async () => {
    await call("PUT", "/v1/me", { styleExamples: ["seed one"] });
    const g = await generate();
    await call("POST", "/v1/feedback", { generationId: g, replyIndex: 0, kind: "picked" });
    await settle();
    await call("DELETE", "/v1/me/memory");
    const me = (await call("GET", "/v1/me")).body;
    assert.deepEqual(me.styleExamples, ["seed one"]);
    assert.equal(me.learnedExamples.length, 0);
    assert.equal(me.voiceProfile, "");
  });
});

describe("review fixes", () => {
  test("Replying to: a trailing 'This is a dating profile...' sentence is stripped too", async () => {
    ai.readResult = { context: "Replying to: The kindest thing someone has ever done for me: is like my comment on letterboxd even though it wasn't funny. This is a dating profile (Hinge-style prompt with a photo).", read: { kind: "profile_prompt", sides: [{ label: "Ask about the comment", how: "x" }] } };
    const r = await call("POST", "/v1/read", { mode: "auto", text: "screenshot" });
    assert.equal(r.body.context, "Replying to: The kindest thing someone has ever done for me: is like my comment on letterboxd even though it wasn't funny");
    delete ai.readResult;
  });

  test("quick read says a profile is a profile (first_comment), so the app offers Pickup line", async () => {
    const read = (kind, stage) => ({ context: "Replying to: My most irrational fear: geese", read: { kind, ...(stage ? { stage } : {}), sides: [{ label: "Tease the geese", how: "x" }] } });
    // A profile prompt read as a statement or a hot take, with no stage: the phone saw a profile.
    ai.readResult = read("story_or_statement");
    assert.equal((await call("POST", "/v1/read", { mode: "auto", text: "screenshot", looksLike: "profile" })).body.read.stage, "first_comment");
    ai.readResult = read("challenge_or_hot_take");
    assert.equal((await call("POST", "/v1/read", { mode: "prompt", text: "I bet you can't name a better taco spot" })).body.read.stage, "first_comment");
    ai.readResult = read("challenge_or_hot_take", "other");
    assert.equal((await call("POST", "/v1/read", { mode: "auto", text: "screenshot", looksLike: "profile" })).body.read.stage, "first_comment");
    ai.readResult = read("photo", "getting_to_know");
    assert.equal((await call("POST", "/v1/read", { mode: "auto", text: "screenshot" })).body.read.stage, "first_comment");
    // A chat stays a chat, even one where only the user's own bubbles show (the model says reviving).
    ai.readResult = read("question", "reviving");
    assert.equal((await call("POST", "/v1/read", { mode: "auto", text: "screenshot", looksLike: "profile" })).body.read.stage, "reviving");
    ai.readResult = read("profile_prompt");
    assert.equal((await call("POST", "/v1/read", { mode: "chat", text: "Them: hey" })).body.read.stage, undefined);
    delete ai.readResult;
  });

  test("quick read: options to ask about within seconds, cleaned up like full replies", async () => {
    await call("PUT", "/v1/me/persona", { persona: { toggles: { noPhotos: true } } });
    const r = await call("POST", "/v1/read", { mode: "auto", text: "screenshot" });
    assert.equal(r.status, 200);
    assert.equal(r.body.context, "Replying to: Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza");
    assert.equal(r.body.read.side_topic, "which is the lie");
    assert.deepEqual(r.body.read.sides.map((s) => s.label), ["Lie: I can juggle", "Lie: I've met Beyonce", "Lie: I hate pizza"]);
    assert.deepEqual(r.body.read.visible_hooks, ["Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza"], "no photos with Scan photos off");
    assert.match(ai.calls.read.at(-1).requestText, /For now only read/);
    assert.equal(r.body.replies, undefined);
  });

  test("Two truths options are her exact statements, even if the model mixed in other prompts", async () => {
    assert.deepEqual(lieStatements(["Two truths and a lie: I've climbed in Yosemite, I can't parallel park, I've never seen Titanic"]), ["I've climbed in Yosemite", "I can't parallel park", "I've never seen Titanic"]);
    assert.deepEqual(lieStatements(["Replying to: Two truths and a lie: 1) met Beyonce 2) can juggle 3) hate pizza"]), ["met Beyonce", "can juggle", "hate pizza"]);
    assert.equal(lieStatements(["My simple pleasures: tacos"]), null);
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({
      context: "Replying to: Two truths and a lie: I've climbed in Yosemite, I can't parallel park, I've never seen Titanic",
      read: { kind: "profile_prompt", visible_hooks: ["Two truths and a lie: I've climbed in Yosemite, I can't parallel park, I've never seen Titanic", "I'm looking for: coffee"], sides: [{ label: "Guess the lie", how: "a" }, { label: "Bring the coffee", how: "b" }, { label: "Ask about the dog", how: "c" }] },
      replies: (await orig(args)).replies,
    });
    const r = await call("POST", "/v1/replies", { mode: "auto", text: "screenshot" });
    assert.equal(r.body.read.side_topic, "which is the lie");
    assert.deepEqual(r.body.read.sides.map((x) => x.label), ["Lie: I've climbed in Yosemite", "Lie: I can't parallel park", "Lie: I've never seen Titanic"]);
    ai.generateReplies = orig;
  });

  test("with Scan photos off, photos aren't offered as something to reply to", async () => {
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({ ...(await orig(args)), read: { kind: "profile_prompt", visible_hooks: ["Typical Sunday: naps", "Photo: Maya at the beach", "I'm looking for: coffee"], sides: [] } });
    const r1 = await call("POST", "/v1/replies", { mode: "auto", text: "screenshot", preview: true, persona: { toggles: { noPhotos: true } } });
    assert.deepEqual(r1.body.read.visible_hooks, ["Typical Sunday: naps", "I'm looking for: coffee"]);
    const r2 = await call("POST", "/v1/replies", { mode: "auto", text: "screenshot", preview: true, persona: { toggles: { noPhotos: false } } });
    assert.equal(r2.body.read.visible_hooks.length, 3);
    ai.generateReplies = orig;
  });

  test("Two truths and a lie is recognised from the prompt even if the options aren't labelled 'Lie:'", async () => {
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({ ...(await orig(args)), context: "This is a dating profile. Replying to: Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza (dating profile, 5 comments to get a match)", read: { kind: "profile_prompt", side_topic: "", sides: [{ label: "Guess the juggling", how: "x" }, { label: "Guess Beyonce", how: "y" }] } });
    const r = await call("POST", "/v1/replies", { mode: "auto", text: "screenshot" });
    assert.equal(r.body.read.side_topic, "which is the lie");
    assert.equal(r.body.context, "Replying to: Two truths and a lie: I can juggle, I've met Beyonce, I hate pizza", "notes after the prompt are stripped");
    ai.generateReplies = orig;
  });

  test("each option gets its own best replies from the same candidates (instant side answers, no extra calls)", async () => {
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({
      context: "Hot take: cereal is soup",
      read: { kind: "challenge_or_hot_take", side_topic: "cereal is soup", sides: [{ label: "Defend the soup", how: "a" }, { label: "Argue cereal", how: "b" }] },
      replies: Array.from({ length: 12 }, (_, i) => ({ text: `take ${i} on cereal soup`, form: "comeback", angle: "x", option: i % 2 ? "Argue cereal" : "Defend the soup" })),
    });
    ai.judgeReplies = async ({ texts }) => texts.map((_, i) => ({ score: 5 + (i % 5), issue: "" }));
    const calls = ai.calls.replies.length;
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: cereal is soup" });
    assert.deepEqual(Object.keys(r.body.bySide).sort(), ["Argue cereal", "Defend the soup"]);
    assert.ok(r.body.bySide["Argue cereal"].replies.every((x) => x.option === "Argue cereal"));
    assert.ok(r.body.bySide["Argue cereal"].generationId, "saved so picks train the ranking");
    const ids = (await call("GET", "/v1/history")).body.items.map((g) => g.id);
    assert.ok(!ids.includes(r.body.bySide["Argue cereal"].generationId), "side sets stay out of History until tapped");
    await call("POST", "/v1/choice", { side: "Argue cereal", generationId: r.body.bySide["Argue cereal"].generationId });
    assert.ok((await call("GET", "/v1/history")).body.items.some((g) => g.id === r.body.bySide["Argue cereal"].generationId));
    assert.equal(ai.calls.replies.length, calls, "no extra model calls");
    ai.generateReplies = orig;
    delete ai.judgeReplies;
  });

  test("a chat screenshot showing a Rizzio line got answered records the result and teaches the ranking", async () => {
    ai.replyTexts = ["bet you cheat at board games", "b", "c", "d", "e"];
    const first = await call("POST", "/v1/replies", { mode: "prompt", text: "I'm overly competitive about: board games" });
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({ ...(await orig(args)), read: { kind: "question", transcript: [{ from: "me", text: "bet you cheat at board games" }, { from: "them", text: "only at monopoly" }] } });
    ai.replyTexts = ["new 1", "new 2", "new 3", "new 4", "new 5"];
    const r = await call("POST", "/v1/replies", { mode: "chat", text: "chat screenshot" });
    assert.deepEqual(r.body.outcomes, [{ kind: "match", text: "bet you cheat at board games" }]);
    assert.equal(r.body.read.transcript, undefined, "the transcript isn't sent back");
    const hist = (await call("GET", "/v1/history")).body.items.find((g) => g.id === first.body.generationId);
    assert.ok(hist.signals.some((s) => s.kind === "match" && s.replyIndex === 0));
    assert.ok((await call("GET", "/v1/me")).body.taste.signals >= 1);
    ai.generateReplies = orig;
  });

  test("speculative side answers don't count as a choice; /v1/choice does", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: cereal is soup", side: { label: "Defend the soup", how: "x" }, speculative: true });
    assert.deepEqual((await call("GET", "/v1/me")).body.choices.sides, {});
    await call("POST", "/v1/choice", { side: "Defend the soup" });
    assert.deepEqual((await call("GET", "/v1/me")).body.choices.sides, { "Defend the soup": 1 });
  });

  test("side picks and typed takes are remembered and steer later replies", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: church at 11", side: { label: "Tease the take", how: "tease it" } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: cereal is soup", instruction: "Reply the way the user wants to tackle it: agree but roast the milk. All 5 messages follow this." });
    await call("POST", "/v1/replies", { mode: "prompt", text: "preview only", preview: true, side: { label: "Ignored", how: "x" } });
    const me = (await call("GET", "/v1/me")).body;
    assert.deepEqual(me.choices.sides, { "Tease the take": 1 });
    assert.deepEqual(me.choices.takes, ["agree but roast the milk"]);
    await call("POST", "/v1/replies", { mode: "prompt", text: "I go crazy for: tacos" });
    assert.match(ai.calls.replies.at(-1).memory, /they picked: "Tease the take" \(1x\)[\s\S]*agree but roast the milk/);
  });

  test("every reply set comes with ways to reply, even when the model offered none", async () => {
    const r = await call("POST", "/v1/replies", { mode: "chat", text: "Them: hey how was your day" });
    assert.ok(r.body.read.sides.length >= 2);
    assert.equal(r.body.read.side_topic, "how to reply");
  });

  test("ways to reply without a take still get a topic, so the app asks which way to go", async () => {
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({ ...(await orig(args)), read: { kind: "profile_prompt", side_topic: "", sides: [{ label: "Play it cool", how: "x" }, { label: "Light tease", how: "y" }] } });
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "A boundary of mine: no texting at work" });
    assert.equal(r.body.read.side_topic, "how to reply");
    ai.generateReplies = orig;
  });

  test("saved lines: stored, shown to the model, and sent word for word", async () => {
    const add = await call("POST", "/v1/me/lines", { text: "Ok but what's the most chaotic thing you've done this year?", useWhen: "a fun or adventurous profile" });
    assert.equal(add.status, 200);
    assert.equal((await call("GET", "/v1/me/lines")).body.lines.length, 1);
    ai.replyTexts = ["ok but whats the most chaotic thing youve done this year", "b", "c", "d", "e"];
    const origGen = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => {
      const out = await origGen(args);
      out.replies[0].form = "saved_line";
      return out;
    };
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "My most irrational fear: geese" });
    assert.match(ai.calls.replies.at(-1).requestText, /saved lines[\s\S]*use when: a fun or adventurous profile/);
    assert.equal(r.body.replies[0].text, "Ok but what's the most chaotic thing you've done this year?");
    ai.generateReplies = origGen;
    await call("DELETE", `/v1/me/lines/${add.body.line.id}`);
    assert.equal((await call("GET", "/v1/me/lines")).body.lines.length, 0);
  });

  test("a reply the model calls a saved line, but that isn't one of the user's, still follows the persona", async () => {
    ai.replyTexts = ["Coffee guess is my audition, I'm nervous", "b", "c", "d", "e"];
    const origGen = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => {
      const out = await origGen(args);
      out.replies[0].form = "saved_line";
      return out;
    };
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "The way to win me over is: guess my coffee order", preview: true, persona: { toggles: { lowercase: true } } });
    const reply = r.body.replies.find((x) => x.text.includes("audition"));
    assert.equal(reply.text, "coffee guess is my audition, i'm nervous");
    assert.notEqual(reply.form, "saved_line");
    ai.generateReplies = origGen;
  });

  test("10 candidates are judged and only the best reach the user; picks teach the ranking model", async () => {
    ai.replyTexts = Array.from({ length: 10 }, (_, i) => `candidate ${i}`);
    ai.judgeReplies = async (args) => {
      ai.calls.judge = [...(ai.calls.judge ?? []), args];
      return args.texts.map((_, i) => ({ score: [4, 9, 3, 8, 2, 7, 7, 5, 6, 1][i], issue: "" }));
    };
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: naps" });
    assert.equal(ai.calls.judge.at(-1).texts.length, 10);
    assert.deepEqual(r.body.replies.map((x) => x.text), ["candidate 1", "candidate 3", "candidate 5", "candidate 6", "candidate 8"]);
    await call("POST", "/v1/feedback", { generationId: r.body.generationId, replyIndex: 0, kind: "picked" });
    const me = (await call("GET", "/v1/me")).body;
    assert.equal(me.taste.signals, 1);
    await call("DELETE", "/v1/me/taste");
    assert.equal((await call("GET", "/v1/me")).body.taste.signals, 0);
    delete ai.judgeReplies;
  });

  test("Premium Plus (X-Rizzio-Tier: plus) asks for the stronger model; Premium doesn't", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: naps" });
    assert.equal(ai.calls.replies.at(-1).plus, false);
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: naps" }, { headers: { "x-rizzio-tier": "plus" } });
    assert.equal(ai.calls.replies.at(-1).plus, true);
  });

  test("auto mode asks the AI to detect profile vs chat", async () => {
    const r = await call("POST", "/v1/replies", { mode: "auto", text: "hey" });
    assert.equal(r.status, 200);
    assert.match(ai.calls.replies.at(-1).requestText, /first work out whether this is a dating profile/);
  });

  test("AI-written picks aren't fed back as the user's voice, but their own words are", async () => {
    const g = (await call("POST", "/v1/replies", { mode: "chat", text: "hi" })).body.generationId;
    await call("POST", "/v1/feedback", { generationId: g, replyIndex: 1, kind: "picked" });
    await call("POST", "/v1/feedback", { generationId: g, replyIndex: 2, kind: "edited", text: "nah ur wild for that" });
    await call("POST", "/v1/replies", { mode: "chat", text: "next" });
    const memory = ai.calls.replies.at(-1).memory;
    const voice = memory.slice(0, memory.indexOf("chose to send"));
    assert.doesNotMatch(voice, /reply 1/, "shown only as a reply they chose to send");
    assert.match(voice, /nah ur wild for that/);
  });

  test("rate limits AI calls per user", async () => {
    server.close();
    const app = createApp({ store, ai, appToken: TOKEN, log: { error() {} }, hourlyLimit: 2 });
    await new Promise((resolve) => { server = app.listen(0, resolve); });
    base = `http://127.0.0.1:${server.address().port}`;
    assert.equal((await call("POST", "/v1/replies", { mode: "auto", text: "a" })).status, 200);
    assert.equal((await call("POST", "/v1/replies", { mode: "auto", text: "b" })).status, 200);
    assert.equal((await call("POST", "/v1/replies", { mode: "auto", text: "c" })).status, 429);
    assert.equal((await call("POST", "/v1/replies", { mode: "auto", text: "d" }, { user: "other-user-1234" })).status, 200);
  });
});

describe("free mode (Apple Intelligence on the phone)", () => {
  test("stores phone-written replies, examples and profile without calling Claude", async () => {
    const g = await call("POST", "/v1/generations", {
      mode: "prompt", tone: "me", context: "Prompt: geese",
      replies: [{ text: "who hurt you, the geese?", angle: "tease" }, { text: "bad", extra: 1 }, { nope: true }],
    });
    assert.equal(g.status, 200);
    assert.ok(g.body.generationId);
    assert.equal((await call("POST", "/v1/feedback", { generationId: g.body.generationId, replyIndex: 0, kind: "picked" })).status, 200);
    assert.equal((await call("GET", "/v1/history")).body.items[0].replies.length, 2);

    const ex = await call("POST", "/v1/me/examples", { texts: ["lowkey yes", "", 5, "say less"] });
    assert.equal(ex.body.added, 2);
    assert.equal((await call("PUT", "/v1/me/profile", { voiceProfile: "short, lowercase" })).status, 200);

    const me = (await call("GET", "/v1/me")).body;
    assert.equal(me.voiceProfile, "short, lowercase");
    assert.ok(me.learnedExamples.some((e) => e.text === "say less" && e.source === "imported"));
    assert.equal(ai.calls.replies.length + ai.calls.profile.length + ai.calls.extract.length, 0);
  });

  test("validates free-mode input", async () => {
    assert.equal((await call("POST", "/v1/generations", { mode: "prompt", replies: [] })).status, 400);
    assert.equal((await call("PUT", "/v1/me/profile", { voiceProfile: " " })).status, 400);
  });
});

describe("persona", () => {
  test("starts with defaults, saves, and cleans bad values", async () => {
    const first = (await call("GET", "/v1/me/persona")).body;
    assert.equal(first.persona.sliders.flirt, 55);
    assert.equal(first.sliders.length, 12);

    const saved = await call("PUT", "/v1/me/persona", {
      persona: { sliders: { flirt: 140, humor: 10, bogus: 50 }, toggles: { lowercase: true }, goal: "date", avoid: "my ex" },
    });
    assert.equal(saved.body.persona.sliders.flirt, 100); // clamped
    assert.equal(saved.body.persona.sliders.humor, 10);
    assert.equal(saved.body.persona.sliders.bogus, undefined);
    assert.equal(saved.body.persona.goal, "date");

    const again = (await call("GET", "/v1/me/persona")).body.persona;
    assert.equal(again.toggles.lowercase, true);
    assert.equal(again.avoid, "my ex");
  });

  test("saved persona shapes every reply", async () => {
    await call("PUT", "/v1/me/persona", { persona: { sliders: { emoji: 0 }, toggles: { lowercase: true }, avoid: "politics" } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    const memory = ai.calls.replies.at(-1).memory;
    assert.match(memory, /Emoji \(0\/100\): no emoji/);
    assert.match(memory, /Write in all lowercase/);
    assert.match(memory, /Never bring up: politics/);
    assert.match(ai.calls.replies.at(-1).requestText, /follow the persona rules/);
  });

  test("keyboard chat follow-ups and the Humor tone reach the model", async () => {
    await call("POST", "/v1/replies", {
      mode: "prompt", tone: "humor", text: "Two truths and a lie: I have a dog, I hate pizza, I've been to Peru",
      instruction: "make it about the dog", previous: ["reply 0", "reply 1"],
    });
    const sent = ai.calls.replies.at(-1).requestText;
    assert.match(sent, /laugh-out-loud funny/);
    assert.match(sent, /asked for this change: "make it about the dog"/);
    assert.match(sent, /earlier suggestions[\s\S]*- reply 1/);
    await call("POST", "/v1/replies", { mode: "prompt", tone: "question", text: "I love hiking" });
    assert.match(ai.calls.replies.at(-1).requestText, /every message asks them a question/);
    assert.match(ai.calls.replies.at(-1).requestText, /must ask them a question and end with a question mark/);
    await call("POST", "/v1/replies", { mode: "prompt", tone: "witty", text: "I love hiking" });
    assert.match(ai.calls.replies.at(-1).requestText, /clever wordplay/);
    assert.doesNotMatch(ai.calls.replies.at(-1).requestText, /asked for this change/);
  });

  test("the user's own related messages steer wording; the library only gives ideas", async () => {
    // Older taco messages, then 30 newer ones: the tacos fall outside the 25 always shown and must be pulled in by topic.
    store.addExamplesBulk(USER, ["tacos are a personality trait and I have it bad", "honestly al pastor tacos or nothing"], "imported");
    store.addExamplesBulk(USER, Array.from({ length: 30 }, (_, i) => `filler message number ${i} about nothing much`), "imported");
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: ok what's your go-to taco order" });
    const sent = ai.calls.replies.at(-1);
    assert.match(sent.requestText, /Things the user has said before on this topic, possibly long ago.*NOT facts/);
    assert.match(sent.requestText, /al pastor tacos or nothing/);
    assert.match(sent.requestText, /tacos are a personality trait/);
    assert.doesNotMatch(sent.requestText.split("Things the user has said")[1].split("\n\n")[0], /filler message/);
    const free = await call("POST", "/v1/inspiration", { text: "what's your go-to taco order", mode: "chat" });
    assert.ok(free.body.own.includes("tacos are a personality trait and I have it bad"), "free mode gets them too");
  });

  test("earlier screenshots of the same profile are sent along (max 3)", async () => {
    const img = { data: Buffer.from("x").toString("base64"), mediaType: "image/jpeg" };
    await call("POST", "/v1/replies", { mode: "auto", image: img, earlierImages: [img, img, img, img, img] });
    const sent = ai.calls.replies.at(-1);
    assert.equal(sent.earlier.length, 3);
    assert.match(sent.requestText, /3 earlier screenshots of what's probably the same profile/);
    await call("POST", "/v1/replies", { mode: "auto", text: "My simple pleasures: night-shift tacos", earlierImages: [img, img] });
    assert.equal(ai.calls.replies.at(-1).earlier.length, 2, "a copied prompt is read with the recent profile screens");
    assert.match(ai.calls.replies.at(-1).requestText, /reply to the copied text/);
  });

  test("Reply to their photos switch: off means prompts and text only", async () => {
    await call("PUT", "/v1/me/persona", { persona: { toggles: { noPhotos: true } } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: church at 11" });
    assert.match(ai.calls.replies.at(-1).memory, /Photos are OFF/);
    await call("PUT", "/v1/me/persona", { persona: { toggles: { noPhotos: false } } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: church at 11" });
    assert.doesNotMatch(ai.calls.replies.at(-1).memory, /Photos are OFF/);
  });

  test("About you can be drafted from the user's messages, without saving it", async () => {
    assert.equal((await call("POST", "/v1/me/about/suggest")).status, 409, "needs something to go on");
    store.addExamplesBulk(USER, ["just got off a 12 hour shift at the hospital", "climbing gym tonight?"], "imported");
    const r = await call("POST", "/v1/me/about/suggest");
    assert.equal(r.status, 200);
    assert.equal(r.body.about, "27, Chicago, nurse, into climbing");
    assert.match(ai.calls.about.at(-1).evidence, /12 hour shift/);
    assert.equal((await call("GET", "/v1/me")).body.aboutMe, "", "not saved until the user taps Save");
  });

  test("Pick a side: the user's stance on the topic shapes all 5 replies", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: pineapple belongs on pizza", stance: "against", stanceTopic: "pineapple on pizza" });
    const sent = ai.calls.replies.at(-1).requestText;
    assert.match(sent, /picked a side on "pineapple on pizza": AGAINST/);
    assert.match(sent, /playfully disagree/);
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: pineapple belongs on pizza", stance: "both", stanceTopic: "pineapple on pizza" });
    assert.match(ai.calls.replies.at(-1).requestText, /some of the 5 take the for side and some take the against side/);
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: pineapple belongs on pizza", stance: "sideways" });
    assert.doesNotMatch(ai.calls.replies.at(-1).requestText, /picked a side/);
  });

  test("catchphrases Rizzio keeps repeating (that the user never says) are steered away from", async () => {
    ai.replyTexts = ["ok that slaps fr honestly", "ok but why", "tacos tonight?", "lol fair", "say more"];
    for (let i = 0; i < 3; i++) await call("POST", "/v1/replies", { mode: "prompt", text: `prompt number ${i}` });
    await call("POST", "/v1/replies", { mode: "prompt", text: "another prompt" });
    const sent = ai.calls.replies.at(-1).requestText;
    assert.match(sent, /overusing for this user[^\n]*"slaps fr honestly"/);
    // a phrase the user really says is never flagged
    store.addExamplesBulk(USER, ["ok that slaps fr honestly"], "imported");
    await call("POST", "/v1/replies", { mode: "prompt", text: "one more prompt" });
    assert.doesNotMatch(ai.calls.replies.at(-1).requestText, /slaps fr/);
  });

  test("a reply that still uses a stock phrase is rewritten; ones the user says are left alone", async () => {
    ai.replyTexts = ["that's a bold pick, why pineapple", "why though", "this is a hostage situation", "lol fair", "say more"];
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "pineapple pizza" });
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["that's a bold pick, why pineapple", "this is a hostage situation"]);
    assert.equal(r.body.replies[0].text, "why pineapple");
    assert.equal(r.body.replies[2].text, "this is a problem");
    assert.equal(r.body.replies[1].text, "why though");
    store.addExamplesBulk(USER, ["9am is a hostage situation", "that's a bold pick"], "imported");
    const before = ai.calls.rewrite.length;
    await call("POST", "/v1/replies", { mode: "prompt", text: "pineapple pizza again" });
    assert.equal(ai.calls.rewrite.length, before, "the user's own phrases are fine");
  });

  test("a first comment doesn't open with 'ok but' or 'ok because' out of nowhere; chats and pushback on a take still can", async () => {
    const origGen = ai.generateReplies.bind(ai);
    let read = { kind: "photo", stage: "first_comment", side_topic: "", sides: [] };
    ai.generateReplies = async (args) => ({ ...(await origGen(args)), read: structuredClone(read) });
    // A photo: nothing before the comment to push back on or explain.
    ai.replyTexts = ["ok but that view", "Ok, because this dog is unreal", "where was this taken?", "but the hat though", "that dog runs the house"];
    await call("POST", "/v1/replies", { mode: "auto", text: "Photo: hiking with a dog" });
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["ok but that view", "Ok, because this dog is unreal", "but the hat though"]);
    assert.deepEqual(ai.calls.rewrite.at(-1).phrases, ["ok but", "ok because", "but"]);
    // A chat: there's a message to answer, so "ok but" is fine.
    read = { kind: "story_or_statement", stage: "getting_to_know" };
    const before = ai.calls.rewrite.length;
    ai.replyTexts = ["ok but how was the hike", "b", "c", "d", "e"];
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: went hiking with my dog" });
    assert.equal(ai.calls.rewrite.length, before, "in a chat there's something to answer");
    // A prompt with a take: "ok but" pushes back on it; "ok because" still makes no sense.
    read = { kind: "profile_prompt", stage: "first_comment", side_topic: "pineapple belongs on pizza", sides: [{ label: "Agree", how: "x" }, { label: "Disagree", how: "y" }] };
    ai.replyTexts = ["ok but pineapple is a crime", "ok because same", "c", "d", "e"];
    await call("POST", "/v1/replies", { mode: "prompt", text: "Hot take: pineapple belongs on pizza" });
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["ok because same"]);
    // A prompt with no take to push back on: "ok but" is out of nowhere.
    read = { kind: "profile_prompt", stage: "first_comment", side_topic: "", sides: [] };
    ai.replyTexts = ["ok but where do you hike", "c", "d", "e", "f"];
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["ok but where do you hike"]);
  });

  test("the replies you send show the model what you go for, newest first, as its own wording", async () => {
    ai.replyTexts = ["tacos after?", "you'd lose at mini golf", "which bakery though", "d", "e"];
    const first = await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: farmers market" });
    assert.doesNotMatch(ai.calls.replies.at(-1).memory, /chose to send/, "nothing sent yet");
    await call("POST", "/v1/feedback", { generationId: first.body.generationId, replyIndex: 1, kind: "picked" });
    const second = await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: long run" });
    await call("POST", "/v1/feedback", { generationId: second.body.generationId, replyIndex: 2, kind: "picked" });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: brunch" });
    const memory = ai.calls.replies.at(-1).memory;
    assert.match(memory, /Replies the user chose to send \(Rizzio wrote these[\s\S]*never reuse/);
    const section = memory.slice(memory.indexOf("chose to send"));
    assert.ok(section.indexOf("which bakery though") < section.indexOf("you'd lose at mini golf"), "newest first");
    // Still not passed off as the user's own words.
    assert.doesNotMatch(memory.slice(0, memory.indexOf("chose to send")), /you'd lose at mini golf/);
  });

  test("a guy messaging women: the model is told so, and gushing reactions are rewritten", async () => {
    await call("PUT", "/v1/me/persona", { persona: { me: "man", into: "women" } });
    const saved = (await call("GET", "/v1/me/persona")).body.persona;
    assert.equal(saved.me, "man");
    assert.equal(saved.into, "women");
    ai.replyTexts = ["ok I'm impressed, what's the trick", "love that for you", "mini golf thursday?", "you seem like a cheater at board games", "fair"];
    await call("POST", "/v1/replies", { mode: "prompt", text: "Unusual skills: I can juggle" });
    assert.match(ai.calls.replies.at(-1).memory, /The user is a man messaging women[\s\S]*doesn't grade or cheerlead/);
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["ok I'm impressed, what's the trick", "love that for you"]);
    await call("PUT", "/v1/me/persona", { persona: { me: "woman", into: "men" } });
    const before = ai.calls.rewrite.length;
    ai.replyTexts = ["love that for you", "mini golf thursday?", "a", "b", "c"];
    await call("POST", "/v1/replies", { mode: "prompt", text: "Unusual skills: I can juggle" });
    assert.equal(ai.calls.rewrite.length, before, "the gush list only applies to a guy texting women");
    assert.doesNotMatch(ai.calls.replies.at(-1).memory, /doesn't grade or cheerlead/);
  });

  test("openers: the model sees how the user uses them; ones they never use are blocked", async () => {
    const mine = ["wait you've been to peru??", "wait what, since when", "lowkey want to try that", "lol fair enough", "ok but why tho"];
    const filler = Array.from({ length: 40 }, (_, i) => `plain message ${i} about my day`);
    store.addExamplesBulk(USER, [...filler, ...mine], "imported");
    ai.replyTexts = ["ngl that sounds fun", "wait you went alone?", "lowkey jealous", "ok but which trail", "lol fair"];
    const r = await call("POST", "/v1/replies", { mode: "chat", text: "Them: just got back from hiking in Peru" });
    const memory = ai.calls.replies.at(-1).memory;
    assert.match(memory, /How the user uses openers/);
    assert.match(memory, /"wait" \(2x\), e\.g\./);
    assert.match(memory, /Never used by the user, so don't use:[^\n]*"ngl"/);
    assert.ok(ai.calls.rewrite.at(-1).texts.includes("ngl that sounds fun"), "a reply with an opener they never use is rewritten");
    assert.ok(!ai.calls.rewrite.at(-1).texts.includes("wait you went alone?"), "their own openers are fine");
  });

  test("an opener in more than 2 of the 5 replies is dropped from the extras", async () => {
    ai.replyTexts = ["lol same", "lol rough one", "lol you get to rest now", "lol tired is right", "how was it"];
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: just got back from work" });
    assert.deepEqual(ai.calls.rewrite.at(-1).texts, ["lol you get to rest now", "lol tired is right"]);
    assert.deepEqual(ai.calls.rewrite.at(-1).phrases, ["lol"]);
  });

  test("a side the model offered (e.g. 'Team 11am') steers all 5 replies", async () => {
    await call("POST", "/v1/replies", {
      mode: "prompt", text: "Typical Sunday: church, but the 11am service because 9am is too early",
      side: { label: "Team 9am", how: "playfully defend the early service" }, stanceTopic: "11am church over 9am",
    });
    const sent = ai.calls.replies.at(-1).requestText;
    assert.match(sent, /picked a side on "11am church over 9am": "Team 9am" \(playfully defend the early service\)/);
  });

  test("Hinge comments over 150 characters are shortened; chat messages aren't", async () => {
    const long = "x".repeat(200);
    ai.replyTexts = [long, "short one", "another short", "fine", "ok then"];
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: brunch" });
    assert.match(ai.calls.shorten.at(-1).instruction, /under 150 characters/);
    assert.equal(r.body.replies[0].text.length, 100);
    const before = ai.calls.shorten.length;
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: tell me a story" });
    assert.equal(ai.calls.shorten.length, before, "no limit in chats");
  });

  test("Hinge prompt list is part of the reply instructions", async () => {
    const { REPLY_SYSTEM } = await import("../src/prompts.js");
    assert.match(REPLY_SYSTEM, /"One thing I'd love to know about you is"/);
    assert.match(REPLY_SYSTEM, /limited to 150 characters/);
    assert.match(REPLY_SYSTEM, /Getting Personal/);
  });

  test("the prompt the user picked to reply to steers all 5 replies", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "two prompts on screen", hook: "Typical Sunday: church at 11" });
    assert.match(ai.calls.replies.at(-1).requestText, /chose what to reply to: "Typical Sunday: church at 11"/);
  });

  test("Pickup line: 10 pickup lines by request, No pickup lines bypassed, counts and length skipped", async () => {
    const orig = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => {
      ai.calls.replies.push(args);
      return {
        context: "Replying to: My most irrational fear: geese",
        read: { kind: "profile_prompt", stage: "first_comment" },
        replies: Array.from({ length: 10 }, (_, i) => ({ text: `goose line ${i} is honk-estly the best thing on here`, form: "pickup_line", angle: "the geese fear", option: "" })),
      };
    };
    try {
      await call("PUT", "/v1/me/persona", { persona: { sliders: { length: 0, curiosity: 100, pace: 100 }, toggles: { noPickupLines: true } } });
      const r = await call("POST", "/v1/replies", { mode: "prompt", text: "My most irrational fear: geese", pickup: true, length: "phrase" });
      const sent = ai.calls.replies.at(-1);
      assert.match(sent.memory, /Persona rules for these pickup lines/);
      assert.doesNotMatch(sent.memory, /No canned pickup lines/);
      assert.match(sent.requestText, /the user tapped Pickup line/);
      assert.doesNotMatch(sent.requestText, /Plan for the 10 candidates|Length for this request/);
      assert.equal(r.body.replies.length, 5);
      assert.ok(r.body.replies.every((x) => x.form === "pickup_line"));
      // No length rewrite (1-5 words) and no questions or plans added by the count fixes.
      assert.ok(r.body.replies.every((x) => /^goose line \d is honk-estly the best thing on here$/.test(x.text)), JSON.stringify(r.body.replies.map((x) => x.text)));
      // Sending one isn't learned as an example of how the user usually texts.
      const before = (await call("GET", "/v1/me")).body.learnedExamples.length;
      await call("POST", "/v1/feedback", { kind: "picked", generationId: r.body.generationId, replyIndex: 0 });
      assert.equal((await call("GET", "/v1/me")).body.learnedExamples.length, before);
      // Without pickup, the setting is back in force.
      await call("POST", "/v1/replies", { mode: "prompt", text: "My most irrational fear: geese" });
      assert.match(ai.calls.replies.at(-1).memory, /No canned pickup lines/);
    } finally {
      ai.generateReplies = orig;
      await call("PUT", "/v1/me/persona", { persona: {} });
    }
  });

  test("keyboard length meter sets how long replies are", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking", length: "phrase" });
    assert.match(ai.calls.replies.at(-1).requestText, /Length for this request: a phrase: 1-5 words/);
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking", length: "long" });
    assert.match(ai.calls.replies.at(-1).requestText, /25-50 words/);
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking", length: "auto" });
    // Auto: the persona's Length slider decides (35 → 9-14 words), worked out in code.
    assert.match(ai.calls.replies.at(-1).requestText, /Length for this request: about 9-14 words per message/);
    assert.match(ai.calls.replies.at(-1).requestText, /Plan for the 10 candidates[\s\S]*\n10\. /);
    // A pasted chat with a 2-word last message pulls it shorter (Mirror their energy).
    await call("POST", "/v1/replies", { mode: "chat", text: "Me: how was your weekend\nThem: lol good" });
    assert.match(ai.calls.replies.at(-1).requestText, /about 5-9 words per message/);
  });

  test("No emoji toggle: the model is told, and any emoji that slip through are removed", async () => {
    ai.replyTexts = ["ok but who hurt you 😂😂", "say less 👍🏽 friday?", "🇯🇵 trip soon?", "no emoji here :)", "❤️"];
    await call("PUT", "/v1/me/persona", { persona: { toggles: { noEmoji: true } } });
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.match(ai.calls.replies.at(-1).memory, /Emoji: OFF/);
    assert.deepEqual(r.body.replies.map((x) => x.text), ["ok but who hurt you", "say less friday?", "trip soon?", "no emoji here :)"]);
    // With emoji on, the Emoji slider decides: at 100 every reply may carry them.
    await call("PUT", "/v1/me/persona", { persona: { sliders: { emoji: 100 }, toggles: { noEmoji: false } } });
    const withEmoji = await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.equal(withEmoji.body.replies[0].text, "ok but who hurt you 😂😂");
  });

  test("replies include relevant reference exchanges from the built-in library", async () => {
    await call("POST", "/v1/replies", { mode: "prompt", text: "My most irrational fear: geese" });
    const sent = ai.calls.replies.at(-1).requestText;
    assert.match(sent, /Reference exchanges \(from Rizzio's library, NOT the user's voice\)/);
    assert.match(sent, /geese have chosen violence/);
    assert.doesNotMatch(ai.calls.replies.at(-1).memory, /Reference exchanges/); // kept out of the cached memory
    const free = await call("POST", "/v1/inspiration", { text: "just got back from a hike with my dog", mode: "chat", limit: 3 });
    assert.equal(free.status, 200);
    assert.equal(free.body.items.length, 3);
    assert.ok(free.body.items.every((e) => e.them && e.reply));
  });

  test("test drive uses unsaved settings and isn't saved or learned from", async () => {
    const r = await call("POST", "/v1/replies", {
      mode: "prompt", text: "I love hiking", preview: true, persona: { sliders: { flirt: 3 } },
    });
    assert.equal(r.status, 200);
    assert.equal(r.body.generationId, null);
    assert.match(ai.calls.replies.at(-1).memory, /Flirty \(3\/100\): all 5: friendly, no flirting/);
    assert.equal((await call("GET", "/v1/history")).body.items.length, 0);
    assert.equal((await call("GET", "/v1/me/persona")).body.persona.sliders.flirt, 55); // not saved
  });

  test("Sound like me off: the user's own messages aren't shown to the writer", async () => {
    await call("PUT", "/v1/me", { styleExamples: ["ok but who hurt the geese"] });
    await settle();
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.match(ai.calls.replies.at(-1).memory, /who hurt the geese/);
    assert.match(ai.calls.replies.at(-1).memory, /Sound like me is ON/);
    await call("PUT", "/v1/me/persona", { persona: { toggles: { mimicMe: false } } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.doesNotMatch(ai.calls.replies.at(-1).memory, /who hurt the geese/);
    assert.match(ai.calls.replies.at(-1).memory, /Sound like me is OFF/);
    // The rules come before everything else the writer reads.
    assert.ok(ai.calls.replies.at(-1).memory.indexOf("Persona rules") < ai.calls.replies.at(-1).memory.indexOf("voice profile"));
  });

  test("the shown 5 match the sliders' counts, and length and emoji are fixed to fit", async () => {
    const texts = [
      "which taco spot wins", "who taught you that", "what got you into hiking", "how far was that trail",
      "hiking is my whole personality too", "you clearly out-hike me", "bring snacks next time", "that view is unreal",
      "i would get lost in five minutes and be found weeks later still looking for the car", "trail mix is a lifestyle",
    ];
    ai.replyTexts = texts;
    ai.judgeReplies = async ({ texts: t }) => t.map(() => ({ score: 7, issue: "", traits: [] }));
    ai.fixTexts = async ({ items }) => {
      ai.calls.fix = [...(ai.calls.fix ?? []), items];
      return items.map((x) => (/words/.test(x.fix) ? "lost in five minutes" : /emoji/.test(x.fix) ? `${x.text} 😅` : x.text));
    };
    await call("PUT", "/v1/me/persona", { persona: { sliders: { curiosity: 0, length: 0, emoji: 40, polish: 50 } } });
    const r = await call("POST", "/v1/replies", { mode: "chat", text: "Them: just got back from a hike" });
    const shown = r.body.replies.map((x) => x.text);
    assert.equal(shown.length, 5);
    assert.ok(shown.every((t) => !/^(which|who|what|how)\b/.test(t)), `no questions: ${shown.join(" | ")}`);
    assert.ok(shown.every((t) => t.split(/\s+/).length <= 7), `1-5 words (rewritten if over): ${shown.join(" | ")}`);
    assert.equal(shown.filter((t) => /😅/.test(t)).length, 2, "Emoji 40: 2 of the 5 carry one");
    assert.ok(!shown.some((t) => /still looking for the car/.test(t)), "the long one is left out");
    // Pace 40 in a chat: 1 of 5 suggests meeting up. No candidate did, so one reply gets a plan added.
    assert.equal(ai.calls.fix.flat().filter((x) => /plan to meet up/.test(x.fix)).length, 1);
    assert.ok(!ai.calls.fix.flat().some((x) => /question to them/.test(x.fix)), "Questions 0: no question is added");
    // When every candidate is too long, the shown ones are rewritten to the Length range.
    ai.replyTexts = Array.from({ length: 10 }, (_, i) => `reply number ${i} is far too long for a one to five word setting`);
    const long = await call("POST", "/v1/replies", { mode: "prompt", text: "I love hiking" });
    assert.ok(ai.calls.fix.flat().some((x) => /make it 1-5 words/.test(x.fix)));
    assert.ok(long.body.replies.some((x) => x.text === "lost in five minutes"));
    delete ai.judgeReplies;
    delete ai.fixTexts;
    delete ai.replyTexts;
  });

  test("Questions and Never needy: counts are fixed, and silence talk is rewritten", async () => {
    ai.replyTexts = ["tacos win", "sundays rule", "horror forever", "markets early", "crosswords are a sport"];
    ai.judgeReplies = async ({ texts: t }) => t.map(() => ({ score: 7, issue: "", traits: [] }));
    ai.fixTexts = async ({ items }) => {
      ai.calls.fix = [...(ai.calls.fix ?? []), items];
      return items.map((x) => x.text);
    };
    ai.calls.fix = [];
    await call("PUT", "/v1/me/persona", { persona: { sliders: { curiosity: 100, length: 0 } } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Typical Sunday: tacos" });
    assert.equal(ai.calls.fix.flat().filter((x) => /question to them/.test(x.fix)).length, 5, "Questions 100: all 5 ask");
    // "Ask me about..." prompts always ask, so Questions 0 doesn't take questions out there.
    ai.replyTexts = ["what's the best taco", "which one is it", "how did that go", "who taught you", "where is it"];
    ai.readResult = { context: "x", read: { kind: "profile_wants_from_user", visible_hooks: [], sides: [] } };
    ai.calls.fix = [];
    await call("PUT", "/v1/me/persona", { persona: { sliders: { curiosity: 0, length: 0 } } });
    const origGen = ai.generateReplies.bind(ai);
    ai.generateReplies = async (args) => ({ ...(await origGen(args)), read: { kind: "profile_wants_from_user", sides: [] } });
    await call("POST", "/v1/replies", { mode: "prompt", text: "Ask me about my sourdough" });
    assert.ok(!ai.calls.fix.flat().some((x) => /asks them nothing/.test(x.fix)));
    ai.generateReplies = origGen;
    delete ai.readResult;
    // Never needy: when it went quiet, a reply pointing at the silence is rewritten without it.
    ai.replyTexts = ["two days of radio silence, bold move", "best taco you had this week", "ok new question, beach or mountains", "tacos tonight", "sunday plans"];
    ai.calls.rewrite = [];
    await call("PUT", "/v1/me/persona", { persona: { sliders: { length: 50 } } });
    await call("POST", "/v1/replies", { mode: "chat", text: "Them: haha\nMe: how was your day" });
    assert.ok(ai.calls.rewrite.some((c) => c.phrases.includes("radio silence") || c.phrases.includes("silence")));
    delete ai.judgeReplies;
    delete ai.fixTexts;
    delete ai.replyTexts;
  });

  test("Polish 100: capitals and end punctuation are added in code", async () => {
    ai.replyTexts = ["ok i think the whistle is the lie", "which one is it"];
    await call("PUT", "/v1/me/persona", { persona: { sliders: { polish: 100 } } });
    const r = await call("POST", "/v1/replies", { mode: "prompt", text: "Two truths and a lie" });
    assert.deepEqual(r.body.replies.map((x) => x.text), ["Ok I think the whistle is the lie.", "Which one is it?"]);
    delete ai.replyTexts;
  });

  test("auto-tune needs training data first, then suggests values", async () => {
    assert.equal((await call("POST", "/v1/me/persona/autotune")).status, 409);
    await call("PUT", "/v1/me", { styleExamples: ["lol ok bet"] });
    const r = await call("POST", "/v1/me/persona/autotune");
    assert.equal(r.status, 200);
    assert.deepEqual(r.body.settings[0], { key: "emoji", value: 5, reason: "never uses emoji" });
    assert.match(ai.calls.autotune[0].evidence, /lol ok bet/);
  });
});
