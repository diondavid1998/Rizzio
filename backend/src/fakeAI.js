// Demo/test mode (RIZZIO_FAKE_AI=1): canned, instant answers in the real response shapes.
// Used by the automated iPhone UI tests so they run without a Claude key or cost.
export class FakeAI {
  async generateReplies({ memory, requestText }) {
    const lower = memory.includes("Write in all lowercase");
    const context = requestText.includes("draft") ? "Your draft" : "Prompt: Typical Sunday";
    return {
      context,
      replies: [1, 2, 3, 4, 5].map((n) => ({
        text: lower ? `fake reply ${n} lol` : `Fake reply ${n}`,
        form: ["tease_back", "answer_and_ask", "comeback", "callback", "make_plans"][n - 1],
        angle: ["playful tease", "curious", "bold", "callback", "date ask"][n - 1],
      })),
      read: { kind: "profile_prompt", questions: [], needs: "riff on their answer", play: "tease their answer", side_topic: "", sides: [], visible_hooks: [] },
    };
  }

  async reviewProfile({ requestText }) {
    const recheck = requestText.includes("previous review");
    return {
      score: 6,
      headline: "Fake review: good prompts, but the lead photo hides your eyes.",
      strengths: ["Specific prompts", "Varied settings"],
      sections: [
        { name: "Photos", score: 5, note: "Sunglasses on the lead photo." },
        { name: "Prompts", score: 7, note: "Specific and easy to reply to." },
        { name: "Basics", score: 6, note: "Dating intention is set." },
      ],
      audit: [
        { field: "Photo 1", now: "Beach, sunglasses", verdict: "fix", why: "Eyes hidden on the lead photo." },
        { field: "Prompt: Typical Sunday", now: "naps", verdict: "fix", why: "Too short to reply to." },
      ],
      fixes: [{ fix: "Move the rooftop photo (Photo 3) to first", why: "Only clear-face photo." }],
      photo_order: [{ photo: "Rooftop, smiling (now Photo 3)", job: "Clear face" }],
      missing_photos: ["Full body"],
      prompts: [{
        prompt: "Typical Sunday", current: "naps", verdict: "fix", new_prompt: "",
        options: [
          { text: "Fake option one: farmers market, then a nap I'll deny taking", why: "specific", only_if_true: false },
          { text: "Fake option two: pancakes or waffles? Choose wisely", why: "a choice", only_if_true: true },
        ],
        pick: 1,
      }],
      questions: ["What did you do last weekend?"],
      habits: ["Comment on every like."],
      progress: recheck ? [{ item: "Move the rooftop photo to first", status: "done", note: "" }] : [],
    };
  }

  async readScreen() {
    return { context: "Replying to: Typical Sunday: naps", read: { kind: "profile_prompt", hook: "Typical Sunday: naps", visible_hooks: ["Typical Sunday: naps"], reference: "", side_topic: "naps", sides: [{ label: "Defend naps", how: "x" }, { label: "Tease the naps", how: "y" }] } };
  }

  async rewriteTexts({ texts }) {
    return texts.map((t) => t.slice(0, 140));
  }

  async rewriteWithout({ texts, phrases }) {
    return texts.map((t) => phrases.reduce((s, p) => s.replace(new RegExp(p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "gi"), "").trim(), t));
  }

  async suggestAbout() {
    return "27, Chicago, nurse, into climbing and tacos, dry humor";
  }

  async rebuildProfile({ evidence }) {
    const own = (evidence.match(/\[(?:OWN WORDS|WON)\]/g) ?? []).length;
    return `Voice: test profile built from ${own} of your messages.`;
  }

  async autoTune() {
    return {
      settings: [
        { key: "emoji", value: 0, reason: "never uses emoji" },
        { key: "length", value: 15, reason: "keeps it short" },
      ],
      lowercase: true,
    };
  }

  async extractUserMessages() {
    return ["lmao no", "ok but tacos tho"];
  }
}
