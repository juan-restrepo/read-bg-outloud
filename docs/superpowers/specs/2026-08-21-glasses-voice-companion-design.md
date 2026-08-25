# Ray-Ban Meta Glasses Voice Companion — Design

## Purpose

A personal-use iOS app that lets the user ask, hands-free, for Julian's current
blood sugar, carbs, or insulin while their hands are occupied (driving,
biking, cooking). The question is spoken aloud, the answer is fetched from
Nightscout, and the reply is spoken back — heard through whatever Bluetooth
audio accessory is connected (Ray-Ban Meta glasses, AirPods, or none).

This is single-user, personal-use software. No accounts, no multi-tenant
concerns, no App Store distribution.

## Background: why this isn't literally "Hey Meta"

The original idea was to hook a custom query into Meta's own "Hey Meta"
assistant. That isn't possible: Meta doesn't expose a public API for
registering third-party commands inside its own wake-word pipeline, and there
is no way for a third-party iOS app to intercept what was said to Meta AI (no
accessibility hook, no Shortcuts/App Intents surface for it, no transcript
export API). This was confirmed in the design discussion via Meta's developer
docs, the Wearables Device Access Toolkit (DAT) docs/changelog, and a working
reference project (`straff2002/OpenGlasses`) that hits the same wall and
works around it with a custom wake word instead of "Hey Meta."

Two other paths were evaluated and rejected:

- **Meta's Wearables Device Access Toolkit (DAT)**, which gives an app access
  to the glasses' camera/mic via a companion SDK. Rejected because DAT is a
  preview SDK requiring iOS 26+, and its background-execution behavior is
  unverified for audio-only sessions and has been actively tightened for
  video sessions as recently as three weeks before this design (v0.9.0,
  2026-08-03, made Camera Access end its session on backgrounding, reversing
  earlier versions that supported background streaming). Since background
  operation is the entire point of this app, depending on an unconfirmed and
  moving target here was judged too risky.
- **Apple Watch as the mic source** (to avoid a phone muffled in a pocket).
  Rejected on two independent technical blockers: `SFSpeechRecognizer` is not
  available on watchOS at all (no on-device recognition on the watch), and
  relaying a background-captured trigger from watch to phone via
  `WatchConnectivity` is documented by Apple's own developer forums as
  unreliable in exactly this scenario (watch in background audio mode →
  backgrounded iPhone).

## Architecture

Single iOS app. No backend server — the app talks to Nightscout directly.

```
[wake phrase] → [SFSpeechRecognizer, on-device, background audio session]
             → [keyword match: blood sugar / carbs / insulin]
             → [NightscoutClient GET]
             → [ResponseFormatter → sentence]
             → [AVSpeechSynthesizer]
             → [Bluetooth audio output: glasses / AirPods / phone speaker]
```

### Component 1: Trigger + dispatch

- `AVAudioSession` configured `.playAndRecord`, with the Bluetooth
  hands-free-input option enabled (`.allowBluetooth`, the classic symbol name
  — not the newer `.allowBluetoothHFP`, which was only introduced alongside
  iOS 26 and isn't present in earlier SDKs) so iOS routes microphone input to
  whatever Bluetooth accessory is connected
  (Ray-Ban Meta glasses' 5-6 mic array, or AirPods) rather than the phone's
  built-in mic, when available. Ray-Ban Meta glasses support standard
  hands-free calling through iOS's normal call UI, which is strong evidence
  they implement the standard Bluetooth Hands-Free Profile — meaning this
  routing works via public, documented iOS APIs, with no Meta SDK involved.
- The `audio` background mode keeps this session alive once started. Per
  standard iOS background-audio rules, the session must be started while the
  app is foregrounded (e.g. the user opens the app once before a bike ride,
  drive, or cooking session) but then persists in the background from then
  on.
- `SFSpeechRecognizer` runs continuously against that input with on-device
  recognition forced on (`requiresOnDeviceRecognition = true`) — no cloud STT
  dependency, no added network round-trip, and Julian's health data never
  needs to leave the device for transcription.
- A small two-stage state machine avoids false triggers from ambient
  conversation:
  `idle → (wake phrase heard) → armed (~5s window) → (query keyword heard) → dispatch → idle`.
  If the window times out with no keyword match, it drops back to `idle`
  silently.
- `QueryRegistry` is a small lookup table, not a general NLU/LLM layer:
  `"blood sugar" → .glucose`, `"carbs" → .carbs`, `"insulin" → .insulin`,
  each mapped to a handler. Extending to a new query later means adding one
  table entry, not new infrastructure.
- The wake phrase itself (e.g. "Hey Julian") is user-configurable in the same
  settings screen as the Nightscout credentials, not hardcoded — it's a
  personal choice, not an architectural decision.

### Component 2: Nightscout client + reply

- `NightscoutClient` — one method per query type against Nightscout's REST
  API:
  - Glucose: `GET /api/v1/entries.json?count=1`
  - Carbs: `GET /api/v1/treatments.json?find[carbs][$exists]=true&count=1`
  - Insulin: `GET /api/v1/treatments.json?find[insulin][$exists]=true&count=1`
- Site URL and API token are entered once via a simple settings screen and
  stored in Keychain — not hardcoded (the current stub in `ViewController.swift`
  hardcodes a placeholder URL and must be replaced).
- Request timeout is generous (15s), not the platform default short-fail
  assumption — the Nightscout instance runs on Azure and is known to be
  occasionally slow, so failing fast on a slow-but-working response would be
  a worse experience than a longer wait.
- `ResponseFormatter` turns the JSON into a short spoken sentence, e.g.
  "Julian's blood sugar is 118, checked 6 minutes ago."
- The formatted sentence goes to `AVSpeechSynthesizer`, exactly as in the
  existing stub. Output rides the same Bluetooth route already established
  for input — no DAT playback API needed, this is just normal Bluetooth audio
  output.

## Error handling

- **No recent data** (empty/stale Nightscout response) → speak "No recent
  reading available," not silence.
- **Network/Nightscout unreachable** (timeout, DNS failure, bad token) →
  speak a short fallback, e.g. "Sorry, I couldn't reach the server," so a
  failure is distinguishable from "didn't hear you."
- **Low-confidence or ambiguous keyword match** → do nothing. A misfire that
  reads out the wrong data point is worse than a silently ignored phrase.
- **Audio session interruption** (incoming call, Siri invoked, etc.) →
  resume listening automatically via `AVAudioSession` interruption
  notifications once the interruption ends; the app should not need to be
  reopened.

## Testing

- `NightscoutClient` — unit tested against a mocked `URLSession` with stub
  JSON matching Nightscout's real `entries.json`/`treatments.json` shapes:
  success, empty/stale data, timeout, and error-response cases.
- Wake-phrase/keyword state machine — unit tested with canned transcript
  strings fed directly into the dispatcher; no audio or device required for
  this part.
- Everything mic-routing/Bluetooth/background-session related cannot be
  meaningfully unit tested and needs hands-on verification on real hardware
  (phone + glasses, and ideally AirPods too) across the actual target
  scenarios: driving, biking, cooking. This includes confirming the wake
  phrase is reliably picked up, the background session survives realistically
  over time, and output correctly comes out of whichever accessory is
  connected.

## Open risks (to verify hands-on, not blocking the design)

- Whether the background audio session in practice stays alive as long as
  needed (minutes to hours) without being killed by iOS for battery/thermal
  reasons — standard background-audio apps are generally not time-limited
  the way other background modes are, but this should be confirmed with
  real-world use, not assumed.
- Recognition accuracy in genuinely noisy conditions (wind while biking,
  road noise while driving) even with a Bluetooth accessory mic — may need
  wake-phrase tuning after real-world testing.

## Out of scope

- No backend server.
- No general voice-query/LLM handling — three fixed query types only
  (glucose, carbs, insulin), extensible later by adding table entries.
- No multi-user support, accounts, or App Store distribution.
- No Dexcom Share or LibreLinkUp integration (Nightscout only).
