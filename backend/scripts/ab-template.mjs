#!/usr/bin/env node
// A/B test: Rizzio's reply pipeline vs one fill-in-the-blanks prompt.
//
//   A = the live server's /v1/replies: reads the prompt, writes 10 replies, a second AI pass judges them, checks, top 5.
//   B = one request to the same model with a filled-in template ("I am a man on Hinge… this is her prompt… persona
//       values… my texting pattern… give me 5 replies").
//
// Both get the same made-up user (eval/ab/persona.json) and the same cases (eval/cases.json). A separate, stronger
// model then judges each case blind: it sees "Set 1" and "Set 2" in a random order, and judges every case twice
// with the order swapped, so a preference for whichever set comes first cancels out.
//
//   node scripts/ab-template.mjs                    # everything
//   node scripts/ab-template.mjs --arms a           # only the server version (needs no Claude key)
//   node scripts/ab-template.mjs --only askout,chat # some cases (ids or id prefixes)
//
// Env: RIZZIO_URL (the server for A), APP_TOKEN (if that server has one), ANTHROPIC_API_KEY (B and the judge).
// Behind an HTTPS proxy (Claude Code on the web), run it with NODE_USE_ENV_PROXY=1 so Node's fetch uses the proxy.
// Results go to eval/results/ab-<time>/ (git-ignored): a.json, b.json, judge.json and report.md.
// Each arm's file is reused when you pass --out with a folder that already has it, so a judged run can be resumed.
// Cost: A ~0.4 cents a case, B ~0.1 cents a case, the judge ~2-4 cents a case (two judgings on Claude Opus).

import Anthropic from "@anthropic-ai/sdk";
import { readFileSync, writeFileSync, mkdirSync, existsSync } from "node:fs";
import { SLIDERS, TOGGLES, personaPhrases } from "../src/persona.js";

const args = process.argv.slice(2);
const opt = (name) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args[i + 1] : undefined;
};
const BASE = (process.env.RIZZIO_URL ?? "https://rizzio-production-bcd8.up.railway.app").replace(/\/$/, "");
const ARMS = (opt("arms") ?? "a,b").split(",");
const MODEL = opt("model") ?? "claude-haiku-5-5"; // what Premium uses, so B runs on the same model as A
const JUDGE = opt("judge") ?? "claude-opus-5-5";
const OUT = opt("out") ?? new URL(`../eval/results/ab-${new Date().toISOString().replace(/[:.]/g, "-")}`, import.meta.url).pathname;


const fixture = JSON.parse(readFileSync(new URL("../eval/ab/persona.json", import.meta.url), "utf8"));
const { cases: allCases } = JSON.parse(readFileSync(new URL("../eval/cases.json", import.meta.url), "utf8"));
const only = opt("only")?.split(",");
const cases = only ? allCases.filter((c) => only.some((o) => c.id.startsWith(o))) : allCases;

// ---- the same automatic checks for both versions ----
const STOCK = /\b(bold (pick|move|claim|take|choice)|i respect|respectfully|sweet spot|elite|iconic|a whole vibe|die on that hill|i'?m impressed|genuinely|underrated|the way you|something about you)\b/i;
const gush = personaPhrases(fixture.persona);
export function check(c, texts) {
  const lower = fixture.persona.toggles.lowercase;
  const noEmoji = fixture.persona.toggles.noEmoji;
  const issues = [];
  for (const t of texts) {
    for (const re of c.mustNot ?? []) if (new RegExp(re, "i").test(t)) issues.push({ kind: "misread", re, t });
    if (STOCK.test(t)) issues.push({ kind: "stock phrase", t });
    const g = gush.find((p) => t.toLowerCase().includes(p));
    if (g) issues.push({ kind: "gushing", t, phrase: g });
    if (c.mode === "prompt" && t.length > 150) issues.push({ kind: "over 150 chars", t });
    if (lower && t !== t.toLowerCase()) issues.push({ kind: "not lowercase", t });
    if (noEmoji && /\p{Extended_Pictographic}/u.test(t)) issues.push({ kind: "emoji", t });
  }
  if (texts.length < 5) issues.push({ kind: "fewer than 5 replies", t: `${texts.length} shown` });
  return issues;
}

// ---- A: the live Rizzio pipeline ----
async function rizzio(path, method, user, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      "content-type": "application/json",
      "x-rizzio-user": user,
      ...(process.env.APP_TOKEN ? { authorization: `Bearer ${process.env.APP_TOKEN}` } : {}),
    },
    body: JSON.stringify(body),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(json.error ?? `HTTP ${res.status}`);
  return json;
}

async function runA() {
  // A throwaway user with the same About you and texting examples B gets. Requests are previews: nothing is learned.
  const user = `ab-${Math.random().toString(36).slice(2, 10)}`;
  await rizzio("/v1/me", "PUT", user, { aboutMe: fixture.about });
  await rizzio("/v1/me/examples", "POST", user, { texts: fixture.texts });
  return mapLimit(cases, 2, async (c) => {
    const started = Date.now();
    try {
      const r = await rizzio("/v1/replies", "POST", user, { preview: true, persona: fixture.persona, mode: c.mode, text: c.text });
      const texts = r.replies.map((x) => x.text);
      const calls = r.usage ?? null; // per Claude call: step, model, ms, tokens (servers from this branch on)
      log(`A ${c.id.padEnd(20)} ${texts.length} replies ${secs(started)}${calls ? `, ${calls.length} Claude calls, ${tokens(calls)}` : ""}`);
      return { id: c.id, texts, ms: Date.now() - started, timings: r.timings ?? null, calls, replies: r.replies.map((x) => ({ text: x.text, form: x.form, score: x.score })), read: { kind: r.read?.kind, stage: r.read?.stage, play: r.read?.play, needs: r.read?.needs, reference: r.read?.reference } };
    } catch (err) {
      log(`A ${c.id.padEnd(20)} ERROR ${err.message}`);
      return { id: c.id, texts: [], ms: Date.now() - started, error: err.message };
    }
  });
}

// ---- B: the fill-in-the-blanks template ----
export function personaValues(p) {
  const values = SLIDERS.map((s) => `- ${s.key}: ${p.sliders[s.key]} (0 = ${s.left}, 100 = ${s.right})`);
  const rules = TOGGLES.filter((t) => p.toggles[t.key]).map((t) => `- ${t.text}`);
  return [...values, ...rules].join("\n");
}

export function templatePrompt(c) {
  const who = `I am a male on Hinge (dating app) interested in girls.`;
  const what =
    c.mode === "prompt"
      ? `This is her prompt:\n"${c.text}"`
      : `This is our chat so far ("Me" is me, "Them" is her):\n"${c.text}"\nI need my next message.`;
  return [
    who,
    what,
    `Give me the best form of response that will guarantee a reply based on these persona values, 100 being your maximum ability:\n${personaValues(fixture.persona)}`,
    `Phrase the responses by looking at my texting pattern:\n${fixture.texts.map((t) => `- ${t}`).join("\n")}`,
    `More about me: ${fixture.about}`,
    `Give me a list of 5 replies. Write only the 5 replies, one per line, with no numbering, quotes or anything else.`,
  ].join("\n\n");
}

// The Claude API itself, not whatever ANTHROPIC_BASE_URL a tool running this script may have set for its own use.
let claude;
const client = () => (claude ??= new Anthropic({ baseURL: "https://api.anthropic.com", maxRetries: 4 }));
// $ per million tokens (input, output). Cache reads bill at 0.1x input, cache writes at 1.25x (5-minute cache).
const PRICE = { "claude-haiku-5-5": [0.1, 0.5], "claude-sonnet-5-5": [2, 10], "claude-opus-5-5": [4, 20] };
const callOf = (step, msg, ms) => {
  const u = msg.usage ?? {};
  return { step, model: msg.model ?? MODEL, ms, input: u.input_tokens ?? 0, cacheRead: u.cache_read_input_tokens ?? 0, cacheWrite: u.cache_creation_input_tokens ?? 0, output: u.output_tokens ?? 0 };
};
const priceOf = (model) => PRICE[Object.keys(PRICE).find((k) => String(model).startsWith(k))] ?? [0, 0];
const dollars = (calls) =>
  (calls ?? []).reduce((n, c) => {
    const [pi, po] = priceOf(c.model);
    return n + (c.input * pi + c.cacheRead * pi * 0.1 + c.cacheWrite * pi * 1.25 + c.output * po) / 1e6;
  }, 0);
const sumOf = (calls, k) => (calls ?? []).reduce((n, c) => n + c[k], 0);
const tokensIn = (calls) => sumOf(calls, "input") + sumOf(calls, "cacheRead") + sumOf(calls, "cacheWrite");
const tokens = (calls) => `${tokensIn(calls)} in / ${sumOf(calls, "output")} out tokens, $${dollars(calls).toFixed(4)}`;
const judgeCalls = [];
const textOf = (msg) => msg.content.filter((b) => b.type === "text").map((b) => b.text).join("\n");

async function runB() {
  return mapLimit(cases, 4, async (c) => {
    const started = Date.now();
    try {
      const msg = await client().messages.create({ model: MODEL, max_tokens: 16000, messages: [{ role: "user", content: templatePrompt(c) }] });
      const calls = [callOf("write", msg, Date.now() - started)];
      if (msg.stop_reason === "refusal") throw new Error("the model declined");
      const texts = textOf(msg)
        .split("\n")
        .map((l) => l.replace(/^\s*(\d+[.)]|[-*•])\s*/, "").replace(/^["“](.*)["”]$/, "$1").trim())
        .filter(Boolean)
        .slice(0, 5);
      log(`B ${c.id.padEnd(20)} ${texts.length} replies ${secs(started)}, ${tokens(calls)}`);
      return { id: c.id, texts, ms: Date.now() - started, calls };
    } catch (err) {
      log(`B ${c.id.padEnd(20)} ERROR ${err.message}`);
      return { id: c.id, texts: [], ms: Date.now() - started, error: err.message };
    }
  });
}

// ---- the blind judge ----
const JUDGE_SYSTEM = `You judge reply suggestions for a dating app. A man is messaging women on Hinge. You get who he is, his style settings, how he actually texts, what she wrote, and two sets of 5 suggested replies (Set 1 and Set 2) made by two different systems. You don't know which system made which set; judge only what's on the page.

Score each set from 1 to 10 on:
- reply_chance: how likely she is to reply, judging the 2-3 replies he'd most likely pick from the set
- specific: built on what she actually wrote, so it couldn't be sent to anyone else
- sounds_like_him: matches how he texts (his examples) and his settings
- natural: reads like a real person texting, not try-hard, cheesy, needy, salesy or AI-sounding
Also count misreads: replies that misunderstand what she said or asked, dodge her question, or hand her own ask back to her.

Then say which set is better overall ("1", "2" or "tie"), copy the single best reply from either set exactly, and give a one-sentence reason.`;

const SCORE = {
  type: "object",
  properties: {
    reply_chance: { type: "integer" },
    specific: { type: "integer" },
    sounds_like_him: { type: "integer" },
    natural: { type: "integer" },
    misreads: { type: "integer" },
  },
  required: ["reply_chance", "specific", "sounds_like_him", "natural", "misreads"],
  additionalProperties: false,
};
const VERDICT = {
  type: "object",
  properties: {
    set1: SCORE,
    set2: SCORE,
    winner: { type: "string", enum: ["1", "2", "tie"] },
    best_reply: { type: "string" },
    reason: { type: "string" },
  },
  required: ["set1", "set2", "winner", "best_reply", "reason"],
  additionalProperties: false,
};

function judgePrompt(c, first, second) {
  const list = (texts) => (texts.length ? texts.map((t, i) => `${i + 1}. ${t}`).join("\n") : "(no replies)");
  return [
    `## Him\nA man on Hinge, messaging women. ${fixture.about}.`,
    `## His style settings\n${personaValues(fixture.persona)}`,
    `## How he actually texts\n${fixture.texts.map((t) => `- ${t}`).join("\n")}`,
    c.mode === "prompt" ? `## Her profile prompt he's replying to\n${c.text}` : `## Their chat so far ("Me" is him, "Them" is her); he's writing the next message\n${c.text}`,
    `## Set 1\n${list(first)}`,
    `## Set 2\n${list(second)}`,
  ].join("\n\n");
}

async function judgeOnce(c, first, second) {
  const msg = await client().beta.messages.create({
    model: JUDGE,
    max_tokens: 16000,
    system: JUDGE_SYSTEM,
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    output_config: { effort: "medium", format: { type: "json_schema", schema: VERDICT } },
    messages: [{ role: "user", content: judgePrompt(c, first, second) }],
  });
  judgeCalls.push(callOf("judge", msg, 0));
  if (msg.stop_reason === "refusal") throw new Error("the judge declined");
  return JSON.parse(textOf(msg));
}

async function runJudge(a, b) {
  const byId = (rows) => Object.fromEntries(rows.map((r) => [r.id, r]));
  const A = byId(a);
  const B = byId(b);
  return mapLimit(cases, 4, async (c) => {
    if (!A[c.id]?.texts.length && !B[c.id]?.texts.length) return { id: c.id, error: "no replies from either version" };
    try {
      // Both orders: A first, then B first. Map the answers back to A and B.
      const [ab, ba] = await Promise.all([judgeOnce(c, A[c.id].texts, B[c.id].texts), judgeOnce(c, B[c.id].texts, A[c.id].texts)]);
      const pick = (v, oneIs) => (v.winner === "tie" ? "tie" : v.winner === "1" ? oneIs : oneIs === "A" ? "B" : "A");
      const votes = [pick(ab, "A"), pick(ba, "B")];
      const winner = votes[0] === votes[1] ? votes[0] : "tie";
      const avg = (x, y) => Object.fromEntries(Object.keys(x).map((k) => [k, (x[k] + y[k]) / 2]));
      const r = { id: c.id, winner, votes, A: avg(ab.set1, ba.set2), B: avg(ab.set2, ba.set1), best: [ab.best_reply, ba.best_reply], reasons: [ab.reason, ba.reason] };
      log(`judge ${c.id.padEnd(16)} ${winner === "tie" ? "tie" : `${winner} wins`} (${votes.join("/")})`);
      return r;
    } catch (err) {
      log(`judge ${c.id.padEnd(16)} ERROR ${err.message}`);
      return { id: c.id, error: err.message };
    }
  });
}

// ---- speed and cost ----
const avg = (xs) => (xs.length ? xs.reduce((n, x) => n + x, 0) / xs.length : null);
const median = (xs) => {
  if (!xs.length) return null;
  const v = [...xs].sort((x, y) => x - y);
  return v.length % 2 ? v[(v.length - 1) / 2] : (v[v.length / 2 - 1] + v[v.length / 2]) / 2;
};
const f1 = (n) => (n == null ? "n/a" : n.toFixed(1));
const usd = (n) => (n == null ? "n/a" : `$${n.toFixed(4)}`);

/** Per version: seconds (avg, median, slowest), Claude calls, tokens and dollars per reply set, and per step. */
function armStats(rows) {
  const ok = (rows ?? []).filter((r) => !r.error);
  const metered = ok.filter((r) => r.calls?.length);
  const steps = {};
  for (const r of metered) {
    for (const c of r.calls) {
      steps[c.step] ??= { calls: 0, ms: [], in: [], out: [], dollars: [] };
      const st = steps[c.step];
      st.calls++;
      st.ms.push(c.ms);
      st.in.push(tokensIn([c]));
      st.out.push(c.output);
      st.dollars.push(dollars([c]));
    }
  }
  return {
    sets: ok.length,
    errors: (rows ?? []).length - ok.length,
    seconds: { avg: avg(ok.map((r) => r.ms / 1000)), median: median(ok.map((r) => r.ms / 1000)), max: ok.length ? Math.max(...ok.map((r) => r.ms / 1000)) : null },
    metered: metered.length,
    perSet: metered.length
      ? {
          calls: avg(metered.map((r) => r.calls.length)),
          tokensIn: avg(metered.map((r) => tokensIn(r.calls))),
          tokensOut: avg(metered.map((r) => sumOf(r.calls, "output"))),
          dollars: avg(metered.map((r) => dollars(r.calls))),
        }
      : null,
    total: metered.length ? { tokensIn: metered.reduce((n, r) => n + tokensIn(r.calls), 0), tokensOut: metered.reduce((n, r) => n + sumOf(r.calls, "output"), 0), dollars: metered.reduce((n, r) => n + dollars(r.calls), 0) } : null,
    steps: Object.fromEntries(
      Object.entries(steps).map(([k, st]) => [k, { calls: st.calls, avgSeconds: avg(st.ms) / 1000, avgTokensIn: avg(st.in), avgTokensOut: avg(st.out), avgDollars: avg(st.dollars) }]),
    ),
    models: [...new Set(metered.flatMap((r) => r.calls.map((c) => c.model)))],
  };
}

function speedAndCost(a, b) {
  const sa = armStats(a);
  const sb = armStats(b);
  const per1000 = (st) => (st.perSet ? `$${(st.perSet.dollars * 1000).toFixed(2)}` : "n/a");
  const lines = [
    `## Speed and cost`,
    ``,
    `Seconds are wall-clock for one reply set, as the user waits for it. Tokens and dollars are what Claude billed (cache reads at 0.1x, cache writes at 1.25x input price).`,
    ``,
    `| | A: pipeline | B: template |`,
    `|---|---|---|`,
    `| Model | ${sa.models.join(", ") || "n/a"} | ${sb.models.join(", ") || "n/a"} |`,
    `| Reply sets (errors) | ${sa.sets} (${sa.errors}) | ${sb.sets} (${sb.errors}) |`,
    `| Seconds: average | ${f1(sa.seconds.avg)} | ${f1(sb.seconds.avg)} |`,
    `| Seconds: median | ${f1(sa.seconds.median)} | ${f1(sb.seconds.median)} |`,
    `| Seconds: slowest | ${f1(sa.seconds.max)} | ${f1(sb.seconds.max)} |`,
    `| Claude calls per set | ${f1(sa.perSet?.calls)} | ${f1(sb.perSet?.calls)} |`,
    `| Tokens in per set | ${sa.perSet ? Math.round(sa.perSet.tokensIn) : "n/a"} | ${sb.perSet ? Math.round(sb.perSet.tokensIn) : "n/a"} |`,
    `| Tokens out per set (incl. thinking) | ${sa.perSet ? Math.round(sa.perSet.tokensOut) : "n/a"} | ${sb.perSet ? Math.round(sb.perSet.tokensOut) : "n/a"} |`,
    `| Cost per set | ${usd(sa.perSet?.dollars)} | ${usd(sb.perSet?.dollars)} |`,
    `| Cost per 1,000 sets | ${per1000(sa)} | ${per1000(sb)} |`,
    `| Total for this run | ${sa.total ? `${sa.total.tokensIn} in / ${sa.total.tokensOut} out, ${usd(sa.total.dollars)}` : "n/a"} | ${sb.total ? `${sb.total.tokensIn} in / ${sb.total.tokensOut} out, ${usd(sb.total.dollars)}` : "n/a"} |`,
  ];
  if (!sa.metered && a?.length) lines.push(``, `A's tokens aren't shown: the server it ran against doesn't report them yet (they come with the server code on this branch).`);
  for (const [name, st] of [["A", sa], ["B", sb]]) {
    if (!Object.keys(st.steps).length) continue;
    lines.push(``, `**${name}, per step (averages)**`, ``, `| Step | Calls | Seconds | Tokens in | Tokens out | Cost |`, `|---|---|---|---|---|---|`);
    for (const [k, v] of Object.entries(st.steps)) lines.push(`| ${k} | ${v.calls} | ${f1(v.avgSeconds)} | ${Math.round(v.avgTokensIn)} | ${Math.round(v.avgTokensOut)} | ${usd(v.avgDollars)} |`);
  }
  lines.push(``, `**Each case**`, ``, `| Case | A seconds | A write / judge (s) | A tokens in / out | A cost | B seconds | B tokens in / out | B cost |`, `|---|---|---|---|---|---|---|---|`);
  for (const c of cases) {
    const ra = a?.find((r) => r.id === c.id);
    const rb = b?.find((r) => r.id === c.id);
    const t = ra?.timings;
    const io = (r) => (r?.calls?.length ? `${tokensIn(r.calls)} / ${sumOf(r.calls, "output")}` : "n/a");
    lines.push(
      `| ${c.id} | ${ra ? (ra.error ? "error" : f1(ra.ms / 1000)) : "-"} | ${t ? `${f1(t.generateMs / 1000)} / ${f1((t.judgeMs ?? 0) / 1000)}` : "n/a"} | ${io(ra)} | ${ra?.calls?.length ? usd(dollars(ra.calls)) : "n/a"} | ${rb ? (rb.error ? "error" : f1(rb.ms / 1000)) : "-"} | ${io(rb)} | ${rb?.calls?.length ? usd(dollars(rb.calls)) : "n/a"} |`,
    );
  }
  if (judgeCalls.length) lines.push(``, `The blind judge (${JUDGE}, test only, not part of either version) used ${tokensIn(judgeCalls)} tokens in / ${sumOf(judgeCalls, "output")} out over ${judgeCalls.length} judgings: ${usd(dollars(judgeCalls))}.`);
  return { lines, A: sa, B: sb, judge: judgeCalls.length ? { judgings: judgeCalls.length, dollars: dollars(judgeCalls) } : null };
}

// ---- report ----
function report(a, b, judged) {
  const done = judged.filter((j) => !j.error);
  const count = (w) => done.filter((j) => j.winner === w).length;
  const mean = (arm, k) => done.reduce((n, j) => n + j[arm][k], 0) / Math.max(1, done.length);
  const issues = (rows) => rows.flatMap((r) => check(cases.find((c) => c.id === r.id), r.texts).map((i) => ({ ...i, id: r.id })));
  const ia = issues(a);
  const ib = issues(b);
  const kinds = [...new Set([...ia, ...ib].map((i) => i.kind))];
  const sc = speedAndCost(a, b);
  const summary = {
    cases: cases.length,
    judged: done.length,
    wins: { A: count("A"), B: count("B"), tie: count("tie") },
    scores: Object.fromEntries(["reply_chance", "specific", "sounds_like_him", "natural", "misreads"].map((k) => [k, { A: mean("A", k), B: mean("B", k) }])),
    checks: Object.fromEntries(kinds.map((k) => [k, { A: ia.filter((i) => i.kind === k).length, B: ib.filter((i) => i.kind === k).length }])),
    speedAndCost: { A: sc.A, B: sc.B, judge: sc.judge },
  };
  const lines = [
    `# Rizzio pipeline (A) vs fill-in-the-blanks prompt (B)`,
    ``,
    `${done.length} of ${cases.length} cases judged blind by ${JUDGE}, each twice with the order swapped. A case counts as a win only if both judgings agree.`,
    ``,
    `| | A: pipeline | B: template |`,
    `|---|---|---|`,
    `| Cases won | ${summary.wins.A} | ${summary.wins.B} |`,
    `| Ties / split | ${summary.wins.tie} | |`,
    ...Object.entries(summary.scores).map(([k, v]) => `| ${k}${k === "misreads" ? " (per 5 replies, lower is better)" : " (1-10)"} | ${v.A.toFixed(1)} | ${v.B.toFixed(1)} |`),
    ...Object.entries(summary.checks).map(([k, v]) => `| check: ${k} | ${v.A} | ${v.B} |`),
    ``,
    ...sc.lines,
    ``,
    `## Each case`,
  ];
  for (const c of cases) {
    const j = judged.find((x) => x.id === c.id);
    const ra = a.find((r) => r.id === c.id);
    const rb = b.find((r) => r.id === c.id);
    lines.push(``, `### ${c.id}: ${j?.error ? `not judged (${j.error})` : j?.winner === "tie" ? "tie" : `${j?.winner} wins`}`, "```", c.text, "```");
    lines.push(`**A (pipeline)**`, ...(ra?.texts.length ? ra.texts.map((t) => `- ${t}`) : [`- (none: ${ra?.error})`]));
    lines.push(`**B (template)**`, ...(rb?.texts.length ? rb.texts.map((t) => `- ${t}`) : [`- (none: ${rb?.error})`]));
    if (j && !j.error) lines.push(`Judge: ${j.reasons[0]} / ${j.reasons[1]}`);
  }
  writeFileSync(`${OUT}/report.md`, lines.join("\n"));
  writeFileSync(`${OUT}/summary.json`, JSON.stringify(summary, null, 2));
  return summary;
}

// ---- helpers ----
function log(s) {
  console.log(s);
}
function printSpeed(sc) {
  for (const [name, st] of [["A (pipeline)", sc.A], ["B (template)", sc.B]]) {
    if (!st.sets) continue;
    const p = st.perSet;
    console.log(`  ${name}: ${f1(st.seconds.avg)}s avg, ${f1(st.seconds.median)}s median, ${f1(st.seconds.max)}s slowest` + (p ? `; ${f1(p.calls)} calls, ${Math.round(p.tokensIn)} in / ${Math.round(p.tokensOut)} out tokens, ${usd(p.dollars)} per set` : "; tokens not reported"));
  }
  if (sc.judge) console.log(`  judge: ${sc.judge.judgings} judgings, ${usd(sc.judge.dollars)}`);
}
function secs(started) {
  return `${Math.round((Date.now() - started) / 1000)}s`;
}
async function mapLimit(items, limit, fn) {
  const out = new Array(items.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(limit, items.length) }, async () => {
      while (next < items.length) {
        const i = next++;
        out[i] = await fn(items[i]);
      }
    }),
  );
  return out;
}
function load(name) {
  return existsSync(`${OUT}/${name}.json`) ? JSON.parse(readFileSync(`${OUT}/${name}.json`, "utf8")) : null;
}
function save(name, rows) {
  writeFileSync(`${OUT}/${name}.json`, JSON.stringify(rows, null, 2));
  return rows;
}

if (process.argv[1] === new URL(import.meta.url).pathname) {
  mkdirSync(OUT, { recursive: true });
  console.log(`Results: ${OUT}`);
  const a = ARMS.includes("a") ? load("a") ?? save("a", await runA()) : load("a");
  const b = ARMS.includes("b") ? load("b") ?? save("b", await runB()) : load("b");
  if (a && b) {
    const judged = load("judge") ?? save("judge", await runJudge(a, b));
    const s = report(a, b, judged);
    console.log(`\nA (pipeline) won ${s.wins.A}, B (template) won ${s.wins.B}, ${s.wins.tie} tied or split, of ${s.judged} judged.`);
    for (const [k, v] of Object.entries(s.scores)) console.log(`  ${k.padEnd(16)} A ${v.A.toFixed(1)}  B ${v.B.toFixed(1)}`);
    for (const [k, v] of Object.entries(s.checks)) console.log(`  check: ${k.padEnd(20)} A ${v.A}  B ${v.B}`);
    printSpeed(s.speedAndCost);
    console.log(`\nReport: ${OUT}/report.md`);
  } else {
    // One version only: still write its speed and cost.
    const sc = speedAndCost(a ?? [], b ?? []);
    writeFileSync(`${OUT}/stats.md`, sc.lines.join("\n"));
    printSpeed(sc);
    console.log(`\nSaved ${[a && "A", b && "B"].filter(Boolean).join(" and ")} (stats in ${OUT}/stats.md). Run again with --out ${OUT} and the other arm to finish.`);
  }
}
