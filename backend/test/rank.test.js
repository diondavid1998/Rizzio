import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { choose, describeTaste, emptyTaste, features, learn, learnRedo, tasteBoost, tasteShare } from "../src/rank.js";

const c = (text, form = "guess") => ({ text, form, angle: "x" });

describe("choosing what to show", () => {
  test("keeps the best 5 by judge score, weakest left out", () => {
    const cands = ["a", "b", "c", "d", "e", "f", "g"].map((t) => c(`reply ${t}`));
    const scores = [3, 9, 8, 2, 7, 4, 6].map((score) => ({ score, issue: "" }));
    const out = choose(cands, { scores });
    assert.deepEqual(out.map((r) => r.text), ["reply b", "reply c", "reply e", "reply g", "reply f"]);
    assert.equal(out[0].score, 9);
    const weak = choose(cands, { scores: cands.map(() => ({ score: 3, issue: "generic" })) });
    assert.equal(weak.length, 5, "always the best 5 of the candidates");
  });

  test("a stock phrase costs points; a good question back is kept", () => {
    const cands = [c("that's a bold move"), c("statement one"), c("statement two"), c("statement three"), c("statement four"), c("statement five"), c("which trail was it?", "follow_up_question")];
    const scores = [9, 8, 8, 8, 8, 8, 6].map((score) => ({ score, issue: "" }));
    const out = choose(cands, { scores, flags: [["bold move"], [], [], [], [], [], []] });
    assert.ok(out.some((r) => r.form === "follow_up_question"), "question swapped in");
    assert.notEqual(out[0].text, "that's a bold move");
  });

  test("duplicates are dropped; no judge keeps the model's order", () => {
    const out = choose([c("same thing"), c("Same thing!"), c("other"), c("third"), c("fourth")]);
    assert.deepEqual(out.map((r) => r.text), ["same thing", "other", "third", "fourth"]);
  });
});

describe("taste: the per-user ranking model", () => {
  test("features describe a reply", () => {
    const f = features(c("ok but why geese?", "comeback"));
    assert.equal(f.form_comeback, 1);
    assert.equal(f.question, 1);
    assert.equal(f.opener, 1);
    assert.equal(f.len_short, 1);
  });

  test("learns from picks and results, and its say grows with signals", () => {
    let taste = emptyTaste();
    const set = [c("you seem like a cheater at board games", "guess"), c("I love that for you!", "compliment_back"), c("what's the story there?", "follow_up_question")];
    for (let i = 0; i < 40; i++) {
      taste = learn(taste, "picked", set, 0);
      taste = learn(taste, "rejected", set, 1);
    }
    taste = learn(taste, "match", set, 0);
    assert.equal(taste.signals, 81);
    assert.ok(tasteShare(taste) > 0.3 && tasteShare(taste) <= 0.6);
    assert.ok(tasteBoost(taste, c("bet you cheat at cards", "guess")) > 0);
    assert.ok(tasteBoost(taste, c("love that so much!", "compliment_back")) < 0);
    const d = describeTaste(taste);
    assert.ok(d.likes.includes("guesss") || d.likes.some((l) => /guess/.test(l)));
    assert.ok(d.dislikes.some((l) => /compliment|exclamation/.test(l)));
    assert.equal(tasteShare(emptyTaste()), 0);
  });

  test("unknown signals and missing replies change nothing", () => {
    const t = emptyTaste();
    assert.equal(learn(t, "picked", [], 0), t);
    assert.equal(learn(t, "nonsense", [c("x")], 0), t);
  });
});

describe("variety", () => {
  test("five takes on the same idea don't all make it when there are different good ones", () => {
    const same = Array.from({ length: 5 }, (_, i) => c(`weekend is open so pitch me something and gary can vote ${i}`, "play_along"));
    const other = [c("gary sounds like the real boss of the house", "tease_back"), c("saturday farmers market then we see if gary approves?", "make_plans")];
    const scores = [...same.map(() => ({ score: 8, issue: "" })), { score: 7, issue: "" }, { score: 7, issue: "" }];
    const out = choose([...same, ...other], { scores });
    assert.ok(out.some((r) => r.form === "tease_back"));
    assert.ok(out.some((r) => r.form === "make_plans"));
    assert.ok(out.filter((r) => r.form === "play_along").length <= 3);
  });
});

describe("redo", () => {
  test("Back Tapping again without picking is one mild signal against the whole set", () => {
    const set = [c("you seem like a cheater at board games", "guess"), c("what's the story there?", "follow_up_question")];
    const t = learnRedo(emptyTaste(), set);
    assert.equal(t.signals, 1);
    assert.ok(t.weights.form_guess < 0 && t.weights.form_guess > -0.1);
  });
});

describe("humor they signal", () => {
  test("when they like humor, a good joke is always in the shown set", () => {
    const cands = [c("alpha beta gamma", "guess"), c("delta epsilon zeta", "tease_back"), c("eta theta iota", "comeback"), c("which trail?", "follow_up_question"), c("kappa lambda mu", "play_along"), c("nu xi omicron", "agree_and_raise"), c("my GPS has trust issues with your hiking boots", "joke")];
    const scores = [9, 9, 9, 8, 8, 8, 6].map((score) => ({ score, issue: "" }));
    assert.ok(!choose(cands, { scores }).some((r) => r.form === "joke"), "not forced without a humor signal");
    const out = choose(cands, { scores, wantJoke: true });
    assert.ok(out.some((r) => r.form === "joke"));
    assert.ok(out.some((r) => r.form === "follow_up_question"), "the question back stays");
  });
});

describe("matching the persona's counts", () => {
  const t = (text, traits, score = 7) => ({ c: { text, form: "guess", angle: "x" }, s: { score, issue: "", traits } });
  const run = (rows, targets) => choose(rows.map((r) => r.c), { scores: rows.map((r) => r.s), targets });
  const targets = (counts, words = [1, 40]) => ({ words, emoji: 0, polish: 50, counts });

  test("Questions 0 of 5: the shown set asks nothing, even when questions score higher", () => {
    const rows = [
      t("what is the best taco in town", ["question"], 9),
      t("which one is the lie", ["question"], 9),
      t("how did you pull that off", ["question"], 9),
      t("whistling is clearly fake", [], 7),
      t("beyonce sounds made up", [], 7),
      t("you would have led with skydiving", [], 7),
      t("i refuse to believe that", [], 7),
      t("parachutes check out honestly", [], 7),
    ];
    const shown = run(rows, targets({ question: [0, 0] }));
    assert.equal(shown.length, 5);
    assert.ok(shown.every((r) => !r.traits.includes("question")), shown.map((r) => r.text).join(" | "));
  });

  test("Flirty 2 of 5 picks exactly 2 flirty ones", () => {
    const rows = [
      ...["you seem trouble", "cute and right", "bet you blush", "dangerous smile"].map((x) => t(x, ["flirty"], 8)),
      ...["tacos win", "sundays rule", "horror forever", "markets early"].map((x) => t(x, [], 7)),
    ];
    const shown = run(rows, targets({ flirty: [2, 2] }));
    assert.equal(shown.filter((r) => r.traits.includes("flirty")).length, 2);
  });

  test("photos off: a reply about their photos is left out", () => {
    const rows = [t("love the hiking pic", ["photo"], 10), ...["tacos win", "sunday plans sound elite", "crosswords are a sport", "true crime keeps me up", "farmers markets forever"].map((x) => t(x, [], 6))];
    const shown = run(rows, targets({ photo: [0, 0] }));
    assert.ok(!shown.some((r) => r.text.includes("hiking")));
  });

  test("Length: replies inside the word range are preferred", () => {
    const rows = [
      t("this one is way too long for a phrase setting honestly", [], 8),
      t("way too long as well for the phrase setting here", [], 8),
      ...["tacos win", "sundays rule", "crosswords forever", "horror nights", "markets early"].map((x) => t(x, [], 7)),
    ];
    const shown = run(rows, targets({}, [1, 5]));
    assert.ok(shown.every((r) => r.text.split(" ").length <= 5), shown.map((r) => r.text).join(" | "));
  });
});
