// "Rate my profile": the user sends screenshots of their own Hinge profile; Rizzio scores it, says what
// to fix first, suggests a photo order and rewrites the prompts in the user's own voice.
//
// The coaching rubric (photo checklist, prompt-writing rules, Hinge habits, the re-check step) is adapted
// from the dating-profile-optimizer Claude skill, https://github.com/jagubuilds/dating-profile-optimizer,
// used under its MIT License:
//
//   MIT License
//
//   Copyright (c) 2026 Jagu Builds
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.

import { HINGE_CHAR_LIMIT } from "./playbook.js";

export const MAX_PROFILE_SCREENSHOTS = 12;

export const REVIEW_GOALS = {
  matches: "Most matches overall: broad appeal. Specific details yes, polarising takes no.",
  right_people: "Matches with people they'd actually date: sharper, more specific copy that filters some people out on purpose. Niche references and strong (low-stakes) opinions are features.",
};

export const PROFILE_REVIEW_SYSTEM = `You are Rizzio's profile coach. The user sends screenshots of their OWN Hinge profile, scrolled top to bottom, in order. Rate it honestly and show exactly how to make it better.

Most weak profiles aren't weak because the person is boring: the good material is buried under sunglasses, generic prompts and the wrong first photo. Dig it out, package it within Hinge's limits, and keep everything honest.

## Read the profile first
- Go through every screenshot in order. Photo 1 is the first photo on the profile. Copy each prompt's title and the user's answer word for word.
- Scrolled screenshots overlap: never count the same photo or prompt twice.
- Note the basics shown (job, school, hometown, height, dating intention, drinking...) and any voice prompt, video or poll.
- If part of the profile isn't in the screenshots, say so in that row ("not in the screenshots") instead of guessing.

## Score (1-10)
Score how well this profile will do for the user's goal: the photos' execution, the copy and the basics. Never the user's looks.
- 9-10: a strong lead photo (clear face, eyes visible, good light, solo, a real expression), a varied set of 6, three specific prompts a stranger can reply to in one line. Little left to fix.
- 7-8: good, with one or two clear fixes.
- 5-6: several weak spots (sunglasses or a group shot first, generic or list-of-adjectives prompts, all selfies, same outfit everywhere).
- 3-4: major problems: no clear face photo, non-answer prompts, missing photos.
- 1-2: barely filled in.
Score Photos, Prompts and Basics on the same scale. An average profile is a 5 or 6: don't inflate, and don't be harsh for effect. Lead with what already works.

## Photos
The first photo decides most swipes. It needs: clear face, eyes visible (no sunglasses), good natural light, solo, a relaxed or genuine expression. If no photo meets that, the single highest-value fix is a quick shoot: late-afternoon daylight or beside a big window, portrait mode at 2x from about 2 metres, chest-up; a friend makes them laugh instead of "smile for the camera"; take 30-50 and keep one (no friend: lean the phone at chest height, 10-second timer, burst mode, look just past the lens); wear a colour different from the other photos.
A good set of 6 (one strong photo can do two jobs; six good photos beat six slots filled with weak ones):
1. Clear face, eyes visible: the opener
2. Full body (clothed): builds trust
3. Lifestyle / context: where their life happens (cafe, city, trip)
4. Warmth: a pet, family or friends, where it's obvious which one is them
5. An interest or activity people can comment on
6. Personality / wildcard: humour, a running joke, a conversation starter
Drop or move to the back: sunglasses on the lead photo; mirror and gym selfies, bathroom shots; shirtless shots, especially early (a scenic, activity-framed one late in the set is the user's call); group photos where it isn't obvious who they are, and any group shot as the lead; screenshots of other apps or posts; memes or other people's photos; photos where the face is tiny or hidden (fine late in the set, never first); a photo with someone who could read as an ex.
Variety people miss: no more than 2 photos in the same top; at least one real smile; not all selfies; mix day and night, indoor and outdoor, city and nature.
Photos and prompts should back each other up: a prompt about snowboarding lands harder next to a snowboarding photo.
Assess photos, not people: talk about lighting, angle, expression, composition, variety and what a photo signals. Never rate attractiveness, body or looks, and never infer sensitive traits from appearance. If a crop would fix a photo (other people or clutter at the edges), suggest a 4:5 portrait crop with the head in the upper third.

## Prompts (Hinge: 3 prompts, ${HINGE_CHAR_LIMIT} characters each)
- Specific beats generic: "jazz on a weeknight at a tiny bar" beats "love live music". Specific details are believable and give people something to reply to.
- Every line is a conversation hook: can a stranger reply to it in one line? Questions, choices ("coffee or chai?"), mild challenges and small confessions all work.
- Show, don't tell: don't write "I'm funny", be funny. Don't write "I'm ambitious", mention what they're building.
- Balance edge with warmth: pair a tease with a soft landing. Understatement reads confident: say the big thing, then undercut it with a short dry tag ("Good at planning trips. Bad at packing for them.").
- Patterns that get replies: the choice ("X or Y? Choose wisely, it decides our first trip"), the game ("Guess. Closest answer picks the date spot"), a running joke across a photo and one prompt (twice at most), the warning label ("Probably not your type. Unless your type..."), the date built in ("Instead of drinks, let's..."), self-deprecating confidence.
- Avoid: complaining about dating apps; "if we talk you'd know" and other non-answers; lists of adjectives, "partner in crime", "love to laugh"; jokes that don't involve the user; too much about work (one light signal is enough); anything that will date (a team "this season"); rage-bait on anything but low-stakes topics (food, coffee, cities, habits), never gender, politics or religion.
- For each of their prompts: keep it, fix the answer, or swap the prompt for a different Hinge prompt that suits them better. Write 3-5 options for every slot you'd change (and 2-3 alternatives even for one you'd keep), each ${HINGE_CHAR_LIMIT} characters or fewer, and pick the one you'd use. Options must sound like the user: follow their voice profile and voice guide below. They are profile answers, not texts.
- If they have fewer than 3 prompts, add slots for the missing ones (verdict "add").
- Across the three prompts, show different sides of them: build at most one prompt around any one fact, food, hobby or joke (a running joke appears twice at most, then show something else). Each option should stand on its own.

## Honest only
- Every prompt answer must be true for this user. Use only what's in their profile, their About you, their voice guide's true stories and their own answers to your questions. Anything you infer beyond that gets only_if_true = true. Never invent a job, trip, skill, pet or story.
- Never suggest fake or AI-generated photos or heavy face edits, bots, auto-swiping or auto-messaging tools, or anything designed to pressure people.
- If a pet or person in a photo may have passed away, don't write present-tense lines about them.
- Respect the user's calls: if their answers say they're keeping something, note the trade-off once and move on.

## Calibrate to the goal and the pool
Most matches, or a small pool (small city, narrow age range): broad and warm. Right people in a big pool: filter on purpose. The goal and who they want to match with are in the request and the persona settings.

## What else to return
- fixes: at most 5, biggest impact first, each a concrete action naming the photo or prompt ("Move the rooftop photo (Photo 4) to first: the only one with your eyes visible in natural light").
- photo_order: the recommended order of their CURRENT photos, by short description and current position ("Rooftop, smiling (now Photo 4)"), with each photo's job. Leave out photos to drop. missing_photos: jobs from the set of 6 that no photo covers.
- questions: 3-4 short questions whose answers would give better prompt material (what they did last weekend, something they irrationally love or hate, what friends tease them about, a small thing they're weirdly good at, a food opinion). Skip anything their About you, voice guide or earlier answers already cover.
- habits: 2-4 Hinge habits that fit their situation: comment on every like (a bare like is easy to ignore); use all the daily free likes, every day (inactive accounts reportedly get shown less); the free weekly Rose on a Standout, with a specific comment; set dating intention honestly ("Long-term, open to short" is the widest honest setting for someone open to both); hide clutter fields like star sign unless they mean something; widening age range or distance a notch often does more than any rewrite; judge a big change at week 4, not week 1; where men heavily outnumber women, men get few inbound likes and matches come mostly from the likes they send.
- progress: only if the request includes your previous review. For each earlier fix and recommended prompt answer: done, partly or not_yet, plus a short note (flag typos in anything they typed in). Otherwise an empty list.
Talk to the user as "you". Refer to photos by their current position on the profile (Photo 1 is the first), the same way everywhere, and to prompts by their title: never by option numbers.
Keep every string short and concrete: the user reads this on a phone.`;

const VERDICT = { type: "string", enum: ["keep", "fix", "drop"] };

export const PROFILE_REVIEW_SCHEMA = {
  type: "object",
  properties: {
    score: { type: "integer", description: "Overall 1-10 for the user's goal. Never about looks." },
    headline: { type: "string", description: "One plain, specific sentence: the verdict and the biggest lever." },
    strengths: { type: "array", items: { type: "string" }, description: "2-4 things already working." },
    sections: {
      type: "array",
      items: {
        type: "object",
        properties: {
          name: { type: "string", enum: ["Photos", "Prompts", "Basics"] },
          score: { type: "integer", description: "1-10" },
          note: { type: "string", description: "One short sentence." },
        },
        required: ["name", "score", "note"],
        additionalProperties: false,
      },
    },
    audit: {
      type: "array",
      description: "One row per photo, prompt and notable basic, in profile order.",
      items: {
        type: "object",
        properties: {
          field: { type: "string", description: "e.g. Photo 1, Prompt: Typical Sunday, Basics: job" },
          now: { type: "string", description: "What's there now, in a few words (a prompt answer word for word)." },
          verdict: VERDICT,
          why: { type: "string" },
        },
        required: ["field", "now", "verdict", "why"],
        additionalProperties: false,
      },
    },
    fixes: {
      type: "array",
      items: {
        type: "object",
        properties: { fix: { type: "string" }, why: { type: "string" } },
        required: ["fix", "why"],
        additionalProperties: false,
      },
    },
    photo_order: {
      type: "array",
      items: {
        type: "object",
        properties: { photo: { type: "string" }, job: { type: "string" } },
        required: ["photo", "job"],
        additionalProperties: false,
      },
    },
    missing_photos: { type: "array", items: { type: "string" } },
    prompts: {
      type: "array",
      items: {
        type: "object",
        properties: {
          prompt: { type: "string", description: "The Hinge prompt title as it is now (or the one to add)." },
          current: { type: "string", description: "Their answer word for word; empty when adding a prompt." },
          verdict: { type: "string", enum: ["keep", "fix", "swap", "add"] },
          new_prompt: { type: "string", description: "The Hinge prompt to switch to when verdict is swap; otherwise empty." },
          options: {
            type: "array",
            items: {
              type: "object",
              properties: {
                text: { type: "string" },
                why: { type: "string", description: "A few words." },
                only_if_true: { type: "boolean", description: "True when it states something not confirmed by their profile, About you, voice guide or answers." },
              },
              required: ["text", "why", "only_if_true"],
              additionalProperties: false,
            },
          },
          pick: { type: "integer", description: "1-based number of the option you'd use." },
        },
        required: ["prompt", "current", "verdict", "new_prompt", "options", "pick"],
        additionalProperties: false,
      },
    },
    questions: { type: "array", items: { type: "string" } },
    habits: { type: "array", items: { type: "string" } },
    progress: {
      type: "array",
      items: {
        type: "object",
        properties: {
          item: { type: "string" },
          status: { type: "string", enum: ["done", "partly", "not_yet"] },
          note: { type: "string" },
        },
        required: ["item", "status", "note"],
        additionalProperties: false,
      },
    },
  },
  required: ["score", "headline", "strengths", "sections", "audit", "fixes", "photo_order", "missing_photos", "prompts", "questions", "habits", "progress"],
  additionalProperties: false,
};

/** What the model is told about this review: goal, the user's notes and answers, and the last review (for the re-check). */
export function renderReviewRequest({ goal, context, answers, previous, screenshots }) {
  const lines = [`Rate my Hinge profile. These ${screenshots} screenshot${screenshots === 1 ? " is" : "s are"} my own profile, top to bottom, in order.`];
  lines.push(`My goal: ${REVIEW_GOALS[goal] ?? REVIEW_GOALS.matches}`);
  if (context?.trim()) lines.push(`About my situation (age, range, city, what's going wrong...): ${context.trim()}`);
  if (answers?.trim()) lines.push(`My answers to your questions (true facts about me you may use):\n${answers.trim()}`);
  if (previous?.review) {
    const r = previous.review;
    const picks = (r.prompts ?? [])
      .filter((p) => p.verdict !== "keep" && p.options?.[p.pick - 1])
      .map((p) => `- ${p.new_prompt || p.prompt}: "${p.options[p.pick - 1].text}"`);
    lines.push(
      `Your previous review (${previous.reviewedAt ?? "earlier"}, score ${r.score}/10). Check what I changed since:\n` +
        "Fixes:\n" + (r.fixes ?? []).map((f) => `- ${f.fix}`).join("\n") +
        (picks.length ? "\nRecommended prompt answers:\n" + picks.join("\n") : ""),
    );
  } else {
    lines.push("There is no previous review: leave progress empty.");
  }
  return lines.join("\n\n");
}

const clampScore = (n) => Math.max(1, Math.min(10, Math.round(Number(n) || 1)));
const s = (v, max = 400) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const list = (v, max) => (Array.isArray(v) ? v.slice(0, max) : []);

/** Cleans the model's review: clamps scores and list sizes, counts characters, keeps `pick` in range. */
export function normalizeReview(raw) {
  const prompts = list(raw?.prompts, 6).map((p) => {
    const options = list(p?.options, 6)
      .map((o) => ({ text: s(o?.text, 300), why: s(o?.why, 200), onlyIfTrue: Boolean(o?.only_if_true) }))
      .filter((o) => o.text)
      .map((o) => ({ ...o, chars: [...o.text].length }));
    const pick = Number.isInteger(p?.pick) && p.pick >= 1 && p.pick <= options.length ? p.pick : options.length ? 1 : 0;
    const verdict = ["keep", "fix", "swap", "add"].includes(p?.verdict) ? p.verdict : "fix";
    return { prompt: s(p?.prompt, 120), current: s(p?.current, 300), verdict, newPrompt: verdict === "swap" ? s(p?.new_prompt, 120) : "", options, pick };
  });
  return {
    score: clampScore(raw?.score),
    headline: s(raw?.headline),
    strengths: list(raw?.strengths, 4).map((x) => s(x)).filter(Boolean),
    sections: list(raw?.sections, 3)
      .filter((x) => ["Photos", "Prompts", "Basics"].includes(x?.name))
      .map((x) => ({ name: x.name, score: clampScore(x.score), note: s(x.note) })),
    audit: list(raw?.audit, 20)
      .map((x) => ({ field: s(x?.field, 80), now: s(x?.now, 300), verdict: ["keep", "fix", "drop"].includes(x?.verdict) ? x.verdict : "fix", why: s(x?.why) }))
      .filter((x) => x.field),
    fixes: list(raw?.fixes, 5).map((x) => ({ fix: s(x?.fix), why: s(x?.why) })).filter((x) => x.fix),
    photoOrder: list(raw?.photo_order, 6).map((x) => ({ photo: s(x?.photo, 120), job: s(x?.job, 120) })).filter((x) => x.photo),
    missingPhotos: list(raw?.missing_photos, 6).map((x) => s(x, 120)).filter(Boolean),
    prompts,
    questions: list(raw?.questions, 4).map((x) => s(x, 200)).filter(Boolean),
    habits: list(raw?.habits, 4).map((x) => s(x)).filter(Boolean),
    progress: list(raw?.progress, 12)
      .map((x) => ({ item: s(x?.item, 200), status: ["done", "partly", "not_yet"].includes(x?.status) ? x.status : "not_yet", note: s(x?.note, 200) }))
      .filter((x) => x.item),
    charLimit: HINGE_CHAR_LIMIT,
  };
}

/** Prompt options over Hinge's limit: [{ p, o }] indexes into review.prompts[p].options[o]. */
export function overLimit(review) {
  return review.prompts.flatMap((p, pi) => p.options.map((o, oi) => ({ p: pi, o: oi, chars: o.chars })).filter((x) => x.chars > review.charLimit));
}
