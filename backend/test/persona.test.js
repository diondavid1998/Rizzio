import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { applyPolish, avoidPhrases, candidatePlan, enforcePersona, looksLikeQuestion, mirrorRange, outOfFive, personaTargets, renderPersona, wordRange } from "../src/persona.js";

describe("persona rules", () => {
  test("every slider value is a count out of the 5 replies", () => {
    assert.deepEqual([0, 19, 20, 39, 40, 60, 80, 99, 100].map(outOfFive), [0, 0, 1, 1, 2, 3, 4, 4, 5]);
    const t = personaTargets({ sliders: { curiosity: 0, flirt: 100, humor: 60, humorStyle: 100, boldness: 40, tease: 20, warmth: 80, spice: 0 } });
    assert.deepEqual(t.counts.question, [0, 0]);
    assert.deepEqual(t.counts.flirty, [5, 5]);
    assert.deepEqual(t.counts.joke, [3, 3]);
    assert.deepEqual(t.counts.deadpan, [3, 3]); // humor style 100: every joke is dry
    assert.deepEqual(t.counts.goofy, [0, 0]);
    assert.deepEqual(t.counts.bold, [2, 2]);
    assert.deepEqual(t.counts.tease, [1, 1]);
    assert.deepEqual(t.counts.warm, [4, 4]);
    assert.deepEqual(t.counts.cheeky, [0, 0]);
  });

  test("Length is a word range, and the keyboard's meter or their last message can move it", () => {
    assert.deepEqual(wordRange(0), [1, 5]);
    assert.deepEqual(wordRange(100), [23, 32]);
    assert.deepEqual(personaTargets({ sliders: { length: 0 } }).words, [1, 5]);
    assert.deepEqual(personaTargets({ sliders: { length: 0 } }, { length: [25, 50] }).words, [25, 50]);
    // Mirror their energy: a 2-word message pulls a 9-14 word setting shorter.
    const mirrored = personaTargets({ sliders: { length: 35 } }, { theirWords: 2 }).words;
    assert.deepEqual(mirrored, mirrorRange([9, 14], 2));
    assert.ok(mirrored[1] < 14);
    assert.deepEqual(personaTargets({ sliders: { length: 35 }, toggles: { mirrorEnergy: false } }, { theirWords: 2 }).words, [9, 14]);
    // A Hinge comment stays under 150 characters, so long settings are capped there.
    assert.ok(personaTargets({ sliders: { length: 100 } }, { firstComment: true }).words[1] <= 26);
  });

  test("Pace and Goal decide how many ask them out", () => {
    const chat = (p) => personaTargets(p, { stage: "building_rapport" }).counts;
    assert.deepEqual(chat({ sliders: { pace: 0 } }).asks_out, [0, 0]);
    assert.deepEqual(chat({ sliders: { pace: 100 } }).asks_out, [4, 4]);
    assert.deepEqual(personaTargets({ sliders: { pace: 100 } }, { firstComment: true }).counts.asks_out, [2, 2]);
    assert.deepEqual(chat({ sliders: { pace: 0 }, goal: "date" }).asks_out, [2, 2]);
    assert.deepEqual(chat({ goal: "number" }).asks_number, [2, 2]);
    assert.deepEqual(chat({ sliders: { flirt: 100, spice: 100, pace: 100 }, goal: "friend" }).flirty, [0, 0]);
    assert.deepEqual(chat({ sliders: { pace: 100 }, goal: "keepGoing" }).asks_out, [0, 0]);
  });

  test("switches become rules: photos off, emoji off, interests", () => {
    assert.deepEqual(personaTargets({ toggles: { noPhotos: true } }).counts.photo, [0, 0]);
    assert.equal(personaTargets({ sliders: { emoji: 100 }, toggles: { noEmoji: true } }).emoji, 0);
    assert.equal(personaTargets({ sliders: { emoji: 100 } }).emoji, 5);
    assert.deepEqual(personaTargets({ toggles: { useMyInterests: false } }).counts.uses_interest, [0, 0]);
  });

  test("the rules say they override the user's habits, and Sound like me decides the rest", () => {
    const on = renderPersona({ sliders: { length: 0, curiosity: 0 } });
    assert.match(on, /override everything else, including how the user usually texts/);
    assert.match(on, /Length \(0\/100\): every message is 1-5 words/);
    assert.match(on, /Questions \(0\/100\): all 5: statements/);
    assert.match(on, /Sound like me is ON/);
    assert.match(on, /the rule wins/);
    const off = renderPersona({ toggles: { mimicMe: false } });
    assert.match(off, /Sound like me is OFF/);
  });

  test("Polish sets capitals and end punctuation", () => {
    assert.equal(applyPolish("Which One Is It.", 5), "which one is it");
    assert.equal(applyPolish("Beyoncé is the lie.", 20), "Beyoncé is the lie");
    assert.equal(applyPolish("Kept as is.", 50), "Kept as is.");
    assert.equal(applyPolish("ok i think the whistle is the lie", 80), "Ok I think the whistle is the lie.");
    assert.equal(applyPolish("which one is it", 80), "Which one is it?");
    assert.equal(applyPolish("i bet you finish it 😂", 80), "I bet you finish it 😂");
    assert.ok(looksLikeQuestion("pen or pencil"));
    assert.ok(!looksLikeQuestion("the whistle is the lie"));
  });

  test("enforcing: Emoji under 20 strips them, the lowercase switch beats Polish", () => {
    const out = enforcePersona({ sliders: { emoji: 10, polish: 100 }, toggles: { lowercase: true } }, [{ text: "Nice one 😂" }]);
    assert.equal(out[0].text, "nice one.");
  });

  test("Never mention topics become phrases caught in code", () => {
    assert.deepEqual(avoidPhrases({ avoid: "politics, my ex and my job" }), ["politics", "my ex", "ex", "my job", "job"]);
    assert.deepEqual(avoidPhrases({ avoid: "" }), []);
  });

  test("the candidate plan spreads each count over the 10 (2 of 10 per 1 of 5)", () => {
    const plan = candidatePlan(personaTargets({ sliders: { curiosity: 60, flirt: 0, humor: 100, humorStyle: 100, emoji: 40 } }));
    assert.equal(plan.length, 10);
    assert.equal(plan.filter((l) => l.includes("asks them a question")).length, 6);
    assert.equal(plan.filter((l) => l.includes("asks nothing")).length, 4);
    assert.equal(plan.filter((l) => l.includes("flirty")).length, 0);
    assert.equal(plan.filter((l) => l.includes("dry, deadpan joke")).length, 10);
    assert.equal(plan.filter((l) => l.includes("emoji")).length, 4);
  });
});
