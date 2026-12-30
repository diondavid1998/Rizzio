import assert from "node:assert/strict";
import { test } from "node:test";
import Anthropic from "@anthropic-ai/sdk";
import { ClaudeAI } from "../src/ai.js";

const badRequest = (msg) => new Anthropic.BadRequestError(400, { type: "error", error: { type: "invalid_request_error", message: msg } }, msg, new Headers());

function fakeClient({ rejectBeta = false, rejectFormat = false, text }) {
  const calls = [];
  const create = async (req) => {
    calls.push(req);
    if (rejectFormat && req.output_config?.format) throw badRequest("output_config.format: not supported");
    return { stop_reason: "end_turn", content: [{ type: "text", text }] };
  };
  return {
    calls,
    messages: { create },
    beta: {
      messages: {
        create: async (req) => {
          calls.push(req);
          if (rejectBeta) throw badRequest("fallbacks: unknown parameter");
          return create(req);
        },
      },
    },
  };
}

test("falls back to simpler requests when Claude rejects newer features, and remembers", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  ai.client = fakeClient({ rejectBeta: true, rejectFormat: true, text: 'Sure!\n```json\n{"profile":"short, lowercase"}\n```' });
  const origError = console.error; const origWarn = console.warn; console.error = () => {}; console.warn = () => {};
  try {
    assert.equal(await ai.rebuildProfile({ evidence: "x" }), "short, lowercase");
    assert.equal(ai.workingVariants.get(ai.model), "plain-json");
    assert.equal(ai.model, "claude-haiku-5-5");
    assert.equal(ai.plusModel, "claude-sonnet-5-6");
    assert.equal(ai.client.calls.length, 3);
    await ai.rebuildProfile({ evidence: "y" });
    assert.equal(ai.client.calls.length, 4, "second call should go straight to the working shape");
  } finally {
    console.error = origError; console.warn = origWarn;
  }
});

test("reports Claude's actual reason when every shape is rejected", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const c = fakeClient({ text: "" });
  c.messages.create = async () => { throw badRequest("model: claude-nope is not a valid model"); };
  c.beta.messages.create = c.messages.create;
  ai.client = c;
  const origError = console.error; console.error = () => {};
  try {
    await assert.rejects(ai.rebuildProfile({ evidence: "x" }), /AI error \(400\): .*not a valid model/);
  } finally {
    console.error = origError;
  }
});

test("explains an empty Claude balance in plain English", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const c = fakeClient({ text: "" });
  c.beta.messages.create = async () => { throw badRequest("Your credit balance is too low to access the Anthropic API."); };
  ai.client = c;
  await assert.rejects(ai.rebuildProfile({ evidence: "x" }), /out of credits/);
});

test("replies: the model reads the message first and labels each reply's form", async () => {
  const out = {
    read: { kind: "several_questions", questions: ["what do you do?", "dogs or cats?"], needs: "answer both, then ask back" },
    context: "Their two questions",
    replies: [{ text: "nurse by day, chaos by night. dogs, obviously. you?", form: "answer_and_ask", angle: "answer + ask" }],
  };
  const ai = new ClaudeAI({ apiKey: "x" });
  ai.client = fakeClient({ text: JSON.stringify(out) });
  const r = await ai.generateReplies({ memory: "m", requestText: "Task: chat" });
  assert.deepEqual(r.read.questions, ["what do you do?", "dogs or cats?"]);
  assert.equal(r.replies[0].form, "answer_and_ask");
  const req = ai.client.calls[0];
  const schema = req.output_config.format.schema;
  assert.deepEqual(Object.keys(schema.properties), ["read", "context", "replies"], "read comes first so it's decided before writing");
  assert.ok(schema.properties.replies.items.properties.form.enum.includes("comeback"));
  const system = req.system.map((b) => b.text).join("\n");
  assert.match(system, /rhetorical question/i);
  assert.match(system, /challenge, rebuttal or hot take/);
  assert.match(system, /at least 4 different forms/);
  assert.match(system, /Write 10 candidate messages/);
  assert.match(system, /profile_wants_from_user/);
  assert.ok(schema.properties.read.required.includes("play"), "the model settles on one read before writing");
  assert.match(system, /Questions back to them: as many as the user's Questions rule says/);
  assert.match(system, /The user's persona rules come first/);
  assert.match(system, /Never borrow their wording, tone or opinions/);
  assert.ok(schema.properties.read.required.includes("play"), "the model settles on the angle before writing");
  assert.ok(schema.properties.read.required.includes("side_topic"), "it spots prompts that invite taking a side");
  assert.equal(schema.properties.read.properties.sides.items.properties.label.type, "string", "and offers sides labelled for the take");
});

test("profile screenshots: earlier screens come first, the current one last, with more effort", async () => {
  const out = { read: { person: "Maya, 27, nurse", hook: "geese prompt", kind: "profile_prompt", questions: [], needs: "x", as_user: "x" }, context: "c", replies: [] };
  const ai = new ClaudeAI({ apiKey: "x" });
  ai.client = fakeClient({ text: JSON.stringify(out) });
  const img = (d) => ({ data: d, mediaType: "image/jpeg" });
  const r = await ai.generateReplies({ memory: "m", requestText: "t", image: img("NOW"), earlier: [img("A"), img("B")] });
  assert.equal(r.read.person, "Maya, 27, nurse");
  const req = ai.client.calls[0];
  const blocks = req.messages[0].content;
  const images = blocks.filter((b) => b.type === "image").map((b) => b.source.data);
  assert.deepEqual(images, ["A", "B", "NOW"]);
  assert.ok(blocks.some((b) => b.type === "text" && /on screen now/.test(b.text)));
  assert.equal(req.output_config.effort, "medium");
  assert.deepEqual(req.output_config.format.schema.properties.read.required.slice(0, 2), ["person", "hook"]);
  await ai.generateReplies({ memory: "m", requestText: "text only" });
  assert.equal(ai.client.calls.at(-1).output_config.effort, "medium");
});

test("reply writing that runs out of room is retried once with less thinking", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const calls = [];
  const hi = { text: "hi", form: "guess", angle: "a", option: "" };
  const good = JSON.stringify({ context: "c", read: {}, replies: [hi, hi, hi] });
  const create = async (req) => {
    calls.push(req);
    return calls.length === 1
      ? { stop_reason: "max_tokens", content: [{ type: "text", text: '{"context":"c","rea' }] }
      : { stop_reason: "end_turn", content: [{ type: "text", text: good }] };
  };
  ai.client = { messages: { create }, beta: { messages: { create } } };
  const origWarn = console.warn; console.warn = () => {};
  try {
    const out = await ai.generateReplies({ memory: "m", requestText: "r" });
    assert.equal(out.replies[0].text, "hi");
    assert.equal(calls.length, 2);
    assert.equal(calls[0].output_config.effort, "medium");
    assert.equal(calls[1].output_config.effort, "low");
    assert.equal(calls[0].max_tokens, 12000);
  } finally {
    console.warn = origWarn;
  }
});

test("instructions and the persona are cached for an hour; if the API refuses that, the default cache is used", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const calls = [];
  let refuse = false;
  const create = async (req) => {
    calls.push(req);
    if (refuse && req.system.some((b) => b.cache_control?.ttl)) throw badRequest("system.0.cache_control.ttl: not supported");
    return { stop_reason: "end_turn", content: [{ type: "text", text: JSON.stringify({ context: "c", read: {} }) }], usage: { input_tokens: 10, cache_read_input_tokens: 900, cache_creation_input_tokens: 0, output_tokens: 50 } };
  };
  ai.client = { messages: { create }, beta: { messages: { create } } };
  const meter = [];
  await ai.readScreen({ memory: "m", requestText: "r", meter });
  assert.deepEqual(calls[0].system.map((b) => b.cache_control), [{ type: "ephemeral", ttl: "1h" }, { type: "ephemeral", ttl: "1h" }]);
  assert.deepEqual(meter, [{ step: "read", in: 10, cacheRead: 900, cacheWrite: 0, out: 50 }]);
  refuse = true;
  const origWarn = console.warn; console.warn = () => {};
  try {
    await ai.readScreen({ memory: "m", requestText: "r" });
  } finally {
    console.warn = origWarn;
  }
  assert.equal(ai.longCache, false);
  assert.deepEqual(calls.at(-1).system.map((b) => b.cache_control), [{ type: "ephemeral" }, { type: "ephemeral" }]);
});

test("writing right after a quick read reuses it: only the rest of the read is asked for", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const reply = { text: "geese are just loud ducks with a plan", form: "hook", angle: "play along", option: "Play along" };
  ai.client = fakeClient({ text: JSON.stringify({ read: { person: "funny", questions: [], needs: "play", her_humor: "dry", her_wants: "", their_last: "", play: "joke" }, replies: [reply, reply, reply] }) });
  const known = { context: "Replying to: My most irrational fear: geese", read: { kind: "profile_prompt", stage: "first_comment", hook: "My most irrational fear: geese", visible_hooks: [], reference: "", side_topic: "how to reply", sides: [{ label: "Play along", how: "x" }] } };
  const out = await ai.generateReplies({ memory: "m", requestText: "r", known });
  const req = ai.client.calls[0];
  const schema = req.output_config.format.schema;
  assert.deepEqual(schema.required, ["read", "replies"]);
  assert.ok(!schema.properties.read.required.includes("kind") && schema.properties.read.required.includes("play"));
  assert.match(req.messages[0].content.map((c) => c.text).join("\n"), /already read this screen[\s\S]*Play along/);
  assert.equal(out.context, known.context);
  assert.equal(out.read.kind, "profile_prompt");
  assert.equal(out.read.play, "joke");
  assert.equal(out.replies[0].option, "Play along");
});

test("an answer with hardly any replies is retried once, reading the screen afresh", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  const calls = [];
  const reply = { text: "geese are just loud ducks with a plan", form: "hook", angle: "a", option: "" };
  const create = async (req) => {
    calls.push(req);
    const replies = calls.length === 1 ? [] : [reply, reply, reply];
    return { stop_reason: "end_turn", content: [{ type: "text", text: JSON.stringify({ context: "fresh", read: { kind: "profile_prompt" }, replies }) }] };
  };
  ai.client = { messages: { create }, beta: { messages: { create } } };
  const known = { context: "Replying to: geese", read: { kind: "profile_prompt", sides: [{ label: "Play along", how: "x" }] } };
  const origWarn = console.warn; console.warn = () => {};
  try {
    const out = await ai.generateReplies({ memory: "m", requestText: "r", known, knownOptions: false, effort: "low" });
    assert.equal(calls.length, 2);
    assert.ok(!calls[0].output_config.format.schema.required.includes("context")); // first: the read reused
    assert.doesNotMatch(calls[0].messages[0].content.map((c) => c.text).join("\n"), /Options the user is offered/); // pickup: no options
    assert.ok(calls[1].output_config.format.schema.required.includes("context")); // retry: read afresh
    assert.equal(out.replies.length, 3);
    assert.equal(out.context, "fresh");
  } finally {
    console.warn = origWarn;
  }
});

/** A client that gives each answer in turn. */
function answers(list) {
  const calls = [];
  const create = async (req) => {
    calls.push(req);
    return list[Math.min(calls.length, list.length) - 1];
  };
  return { calls, messages: { create }, beta: { messages: { create } } };
}
const text = (t) => ({ type: "text", text: t });

test("an answer that ignores the JSON format is asked for once more", async () => {
  const origWarn = console.warn; console.warn = () => {};
  try {
    for (const bad of [
      { stop_reason: "schema_enforcement_failed", content: [text('{"profile":')] },
      { stop_reason: "end_turn", content: [text("Here you go!")] },
    ]) {
      const ai = new ClaudeAI({ apiKey: "x" });
      ai.client = answers([bad, { stop_reason: "end_turn", content: [text('{"profile":"short"}')] }]);
      assert.equal(await ai.rebuildProfile({ evidence: "x" }), "short");
      assert.equal(ai.client.calls.length, 2);

      ai.client = answers([bad]);
      await assert.rejects(ai.rebuildProfile({ evidence: "x" }), /Couldn't read the AI's answer/);
      assert.equal(ai.client.calls.length, 2, "twice, not forever");
    }
  } finally {
    console.warn = origWarn;
  }
});

test("reads the last text block, past any thinking", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  ai.client = answers([{ stop_reason: "end_turn", content: [{ type: "thinking", thinking: "", signature: "s" }, text('{"prof'), text('{"profile":"short"}')] }]);
  assert.equal(await ai.rebuildProfile({ evidence: "x" }), "short");
});

test("Premium Plus gets room to think, within what the API takes without streaming", async () => {
  const ai = new ClaudeAI({ apiKey: "x" });
  ai.client = answers([{ stop_reason: "end_turn", content: [text('{"read":{},"context":"c","texts":["a"]}')] }]);
  await ai.readScreen({ memory: "m", requestText: "r", plus: true });
  await ai.readScreen({ memory: "m", requestText: "r" });
  await ai.reviewProfile({ memory: "m", requestText: "r", images: [], plus: true });
  assert.deepEqual(ai.client.calls.map((c) => [c.model, c.max_tokens]), [["claude-sonnet-5-6", 16000], ["claude-haiku-5-5", 8000], ["claude-sonnet-5-6", 21000]]);
});
