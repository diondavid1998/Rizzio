# Rizzio

AI reply suggestions for Hinge prompts and any text conversation, without leaving the app you're in.

**How it works**

1. On a Hinge profile, **press the Action Button** (iPhone 15 Pro / 16 and newer) or **double-tap the back of your iPhone** (Back Tap).
2. A Shortcut takes a screenshot and sends it to Rizzio in the background. Rizzio doesn't open.
3. If several prompts or photos are on screen, Rizzio first asks which one to reply to. With Scan photos off, it then asks which side of their take you want, with options written for that prompt (like "Team 11am · Team 9am · Church on a Sunday?"), or let it decide. A few seconds later your 5 replies appear numbered 1-5, then a list to tap one and copy it, ready to paste.
4. Tap the comment box, switch to the **Rizzio keyboard**, and tap a reply to insert it.

**One screenshot at a time:** every Back Tap reads only the screenshot you just took, nothing from earlier ones. Before writing, Rizzio notes who they are and which prompt or photo it is replying to.

The keyboard can also:
- **Chat with Rizzio** (speech-bubble button): quick asks like Shorter, Funnier, Bolder, Ask them out, Other prompt, Use their photo, More like me, or type any request in the text box ("make it about her dog", "use the second prompt") and tap **Ask**. Requests stack, so "shorter" then "about the dog" means both.
- **Pick a side**: when a prompt invites one (a hot take, a debate, a this-or-that), the keyboard shows **For <topic> · Against <topic> · Neutral · Both** (Both splits the 5 between the two sides). Tap one and the replies follow it, in your voice. Tap it again to let Rizzio decide.
- **Length meter** (Auto · Phrase · Short · Medium · Long): how long replies are, from a 1-5 word reaction to a 25-50 word answer. Auto follows the Length slider in Persona. Each reply shows its word count, and the choice also applies to the next Back Tap.
- **Switch tone** with one tap (Me, Witty, Humor, Question, Flirty, Chill, Bold, Sweet, Corny; Question makes all 5 a specific question about them): the replies are rewritten in that tone right away.
- **Clipboard**: copy a profile prompt or someone's message, tap Clipboard, and get 5 replies (works in iMessage, Instagram, anything). Rizzio works out whether it's a prompt or a message,.
- **Polish**: type a rough draft and get 5 better versions.
- **↻**: 5 fresh replies for the same screenshot or text.

## Free, Premium or Premium Plus

Setup → **AI** switches the engine for everything (Action Button, keyboard, Train, Persona):

- **Free:** Apple Intelligence on the iPhone (iOS 26+, Apple Intelligence on). Screenshots are read on the phone and replies are written by Apple's on-device model. Costs nothing, works offline; the server only stores history and learned messages. Replies are simpler.
- **Premium:** Claude Haiku on your Rizzio server (`RIZZIO_MODEL` overrides it). Fast, wittier than Free. Under half a cent per set of replies.
- **Premium Plus:** Claude Sonnet 5.6 on your Rizzio server (`RIZZIO_PLUS_MODEL` overrides it). Best at reading what a prompt is really asking. About 5-6 cents per set of replies.

## The app is the control room

The everyday flow is the Action Button and the keyboard. The app is where you shape how Rizzio sounds:

- **Persona**: 12 sliders (Flirty, Humor, Boldness, Warmth, Spice, Humor style, Teasing, Length, Emoji, Polish, Questions, Pace), presets (Smooth, Golden retriever, Dry wit, Hopeless romantic, Chaos, Chill), a **Scan photos** switch (off = only their written prompts and messages) and an **Emoji in replies** on/off switch (also a one-tap button on the keyboard; when off, emoji are removed from every reply), rules like "all lowercase" and "no pickup lines", a goal (match, keep it going, number, date, friends), a "never mention" list, and a **Test drive** to see sample replies before saving. **Match how I actually text** sets the sliders from how you really text.
- **Train → About you**: a few facts Rizzio can use (job, city, hobbies). **Fill in from what Rizzio knows** drafts it from your own messages; edit it, then Save.
- **Train**: upload chat screenshots from Photos, or import almost any file from Files (up to 100 MB): WhatsApp (.txt/.zip/msgstore.db), iMessage chat.db, Instagram/Messenger (JSON or HTML), Telegram result.json, Snapchat chat_history.json, SMS Backup & Restore XML, Android SMS databases, Hinge/Tinder "Download my data", PDF, Word (.docx), Excel (.xlsx), OpenOffice (.odt), RTF, Markdown, CSV/TSV, JSON/JSONL, email (.eml/.mbox), HTML, and zip/tar/tar.gz/gz archives of any of these (opened recursively; media inside is skipped). If a chat has several people, Rizzio asks "Which one is you?" and learns only your messages; text with no names on it is offered as "unlabeled lines" and only learned if you pick it. Files are parsed without AI (free). Not readable: encrypted backups (WhatsApp .crypt14), RAR/7z, and video/audio. The learned-message list is paged and searchable instead of shown all at once.
- **Chats**: every set of replies, marked Sent or Not sent. Tap a set to mark which reply you sent (and your edit); Rizzio learns from what you send.

## It learns you

Rizzio is meant to act like you, not like a generic pickup-line bot. It keeps a memory of how you text and gets better the more you use it:

| What you do | What Rizzio learns |
|---|---|
| Add messages that worked, or teach it with chat screenshots | Your texting style: length, capitalization, emoji, humor |
| Tap a reply in the keyboard | Which style you prefer |
| Change a reply before sending | Your exact wording (strongest signal of your style) |
| 👎 a reply | What to avoid |
| Send a reply (Back Tap pick, keyboard, or marked in Chats) | What you go for: it ranks those kinds higher, and your recent sent replies guide new ones |
| A later chat screenshot shows she answered a Rizzio line | What actually works for you (weighted highest, detected automatically) |

**Write many, show the best.** On Premium and Plus, Rizzio writes 10 candidates, a judge scores each (misread prompt, generic, invented facts, not you, AI-sounding), and you see the best 5, with variety. A small **ranking model** learns from your picks, edits, 👎 and matches which kinds of replies you go for, and moves those up; its say grows to 60% as it learns (Train → What you go for, with a reset). **It learns what actually works:** when a later chat screenshot shows she answered a line Rizzio wrote (even if you tweaked it), that counts as a real result (a match for a profile comment, a reply in a chat) and outranks plain picks. **Instant answers:** the first request already writes candidates for every side option and the judge keeps the best for each, so the side you tap is ready right away with no extra AI cost. Your Back Tap picks count too: Rizzio shows the replies itself, copies the one you tap and notes it as your pick. The sides you pick and your "Type my own…" takes are remembered, so replies (and "Let Rizzio decide") lean the way you usually go. **Your best lines** (Train, or long-press any reply) are openers you know work; Rizzio offers one word for word when it fits.

Every few signals it rewrites a short **style profile** of you, which you can read (and correct) in the **Train** tab. Every reply is written with that profile plus your best real messages. You can delete anything it learned, or reset it.

> Why a screenshot? iOS doesn't let keyboards see the screen. Action Button / Back Tap + Shortcuts is the most seamless way Apple allows.

## Built-in reference library

At reply time Rizzio shows the model a few relevant examples from `backend/data/corpus/`:

- `rizzio-playbook.json`: Rizzio's own examples of comments on about 100 common Hinge prompts and photos.
- `rizzio-chat-moves.json`: Rizzio's own examples of chat moves: answering and handing it back, handling dry replies, reviving a chat, and asking someone out.

The reply model also gets a **texting playbook** (`backend/src/playbook.js`): reading interest, conversation stages, humor techniques, flirting, questions, what lands on common Hinge prompts, how texting reads, and what to avoid.

**Not used at reply time:** `backend/data/corpus-generic/` holds crowd-sourced conversation datasets (the-rizz-corpus, Synthetic-Persona-Chat, DailyDialog, Blended Skill Talk, EmpatheticDialogues, Cornell movie lines). They were tried as references, but they're stilted, off-topic everyday chat ("Thomas the tank is my favorite... How many friends do you have?") and made replies blander, so they're no longer loaded. Rebuild them with `node backend/scripts/build-corpus.mjs` / `build-corpus-hf.mjs`; several are non-commercial or have no clear license. Considered and never added: Hinglish-Everyday-Conversations (not wanted), Reddit/Tinder scrapes (real people's private messages, crude, mostly pickup lines), Relationship_Advice (Reddit advice posts, unknown license, not texting) and HinGE (formal sentence translations, not conversation).

For each request, the server picks the few exchanges most related to what's on screen and shows them to the AI as ideas for angle and flow (free mode gets them from `POST /v1/inspiration`). They're never treated as your voice: what you upload in **Train** decides how replies sound. To add another dataset, drop a JSON file in that folder shaped like `{ "source", "kind": "chat" | "prompt", "pairs": [["their message", "a good reply"], ...] }`.

## Repo layout

| Folder | What it is |
|---|---|
| `backend/` | Node server (Railway) that holds your Claude API key, writes replies, and stores what Rizzio learns about you |
| `ios/App/` | The Rizzio app: settings, setup guide, test screen, and the "Get Rizzio Replies" Shortcut action |
| `ios/Keyboard/` | The Rizzio keyboard extension |
| `ios/Shared/` | Code used by both (API client, shared storage) |

## Setup

### 1. Backend on Railway (next to StreamScout)

The backend is a small Node server (`backend/`) that holds your Claude API key, writes the replies, and keeps Rizzio's memory of you in SQLite.

1. In Railway, open the **same project as StreamScout** → **+ New** → **GitHub Repo** → `Rizzio`.
2. In the new service → **Settings** → **Root Directory**: `backend`.
3. **Variables**:
   - `ANTHROPIC_API_KEY` = `${{StreamScout.ANTHROPIC_API_KEY}}` (reuses StreamScout's key; replace `StreamScout` with that service's exact name in Railway, or just paste the key)
   - `APP_TOKEN` = a long random password (e.g. from `openssl rand -hex 24`)
   - `DB_PATH` = `/data/rizzio.sqlite`
4. Add a Volume to the service with mount path `/data` (right-click the service → **Attach Volume**, or ⌘K → "volume"; on a phone, use **+ Create** or Safari's desktop mode). This is where your learned texting style lives. **Without it, every deploy erases everything Rizzio learned.** Check it at `/health`: it must say `"persistent": true`.
5. **Settings → Networking → Generate Domain**. You get a URL like `https://rizzio-backend-production.up.railway.app`.

Check it works:

```bash
curl https://<your-domain>/health        # {"ok":true}
curl -X POST https://<your-domain>/v1/replies \
  -H "Authorization: Bearer <APP_TOKEN>" -H "X-Rizzio-User: test-user-123" -H "Content-Type: application/json" \
  -d '{"mode":"prompt","tone":"witty","text":"Prompt: My most irrational fear. Answer: geese. they know what they did."}'
```

Run it locally with `cd backend && npm install && cp .env.example .env && npm run dev`. Tests: `npm test`.

### 2. iOS app (on a Mac)

Requirements: a Mac with **the latest Xcode** (it must support your iPhone's iOS version, e.g. Xcode 27 for iOS 27), an iPhone on **iOS 16+**, and an Apple ID (free works for testing, but the app expires every 7 days; a $99/yr Developer account removes that).

```bash
brew install xcodegen
cd ios
# Edit project.yml: replace both "com.CHANGE_ME" with something unique, e.g. com.dion
xcodegen
open Rizzio.xcodeproj
```

In Xcode:
1. Select the **Rizzio** project → for both targets (**Rizzio** and **RizzioKeyboard**) → *Signing & Capabilities* → choose your Team.
2. Check that the **App Groups** capability on both targets shows `group.com.<you>.rizzio` with a checkmark. Click ↻ if it's red.
3. Plug in your iPhone, pick it as the run destination, and press ▶︎.
4. The first time, on the iPhone: Settings → General → VPN & Device Management → trust your developer certificate.

### 3. On the iPhone

1. Open **Rizzio**. The first screen asks for your server URL and APP_TOKEN, then who you're texting as. (Change them later in **You → Back Tap & server**.)
2. On the **You** tab, work through **Teach Rizzio**: About you, your voice guide, and upload screenshots or exports of your best conversations.
3. Follow **You → Back Tap & server → Setup guide**: add the keyboard and turn on Full Access, build the Shortcut (Take Screenshot → Copy to Clipboard → Get Rizzio Replies → Copy to Clipboard; Rizzio shows the replies, you tap one, and the last step copies it. iOS doesn't reliably let an app running in the background write the clipboard, so Shortcuts does the copying), and assign it to the Action Button (Settings → Action Button → Shortcut) or Back Tap (Settings → Accessibility → Touch → Back Tap). The same screen shows whether the server, Back Tap and keyboard are working.
4. Try it from **Home** with "Reply to a screenshot" first. After a Back Tap, Home shows what you sent; **Chats** has every set, marked Sent or Not sent.

## Cost

Each suggestion is one Claude API call with a compressed screenshot. To make it faster or cheaper, set the `RIZZIO_MODEL` variable in Railway (e.g. `claude-haiku-5-5`, about 20x cheaper but much weaker at reading prompts, or `claude-opus-5-5`).

## Privacy

Screenshots go only to your own backend and the Claude API. They aren't stored on the server; only the text replies, your feedback, and messages it learned from are kept, in your own Railway database. The latest screenshot is kept on your phone (App Group) so you can regenerate in a different tone.

## Signing (TestFlight uploads)

GitHub's Macs sign builds through the App Store Connect API (`ios/scripts/asc_signing.py`). With the `SIGNING_PASSWORD` repo secret set, the first upload creates one Apple Distribution certificate and stores it in `ios/signing/`, encrypted with that password; later uploads reuse it. Keep the password safe: without it the stored certificate can't be used, and a new one is made automatically.
