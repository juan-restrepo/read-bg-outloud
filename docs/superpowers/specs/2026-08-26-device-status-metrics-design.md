# Device Status Metrics (IOB, COB, SAGE, CAGE, Summaries) — Design

## Purpose

Extends the existing BGGlasses voice app with six new query types, all derived
from Loop's own device status and treatment history rather than the raw CGM
feed the app already reads:

- **IOB** (insulin on board) and **COB** (carbs on board) — Loop's own
  live calculations, not derived from raw treatments.
- **SAGE** (sensor age) and **CAGE** (pod age) — how long Julian's current
  CGM sensor and Omnipod have been in place.
- **Short summary** and **full summary** — composite responses combining
  several of the above (plus glucose and Loop's predicted-BG forecast) into
  one spoken answer, so the caregiver doesn't have to ask four separate
  questions back to back.

This builds directly on the existing architecture (`NightscoutClient`,
`QueryDispatcher`, `ResponseFormatter`, `VoiceSession`) established in
`docs/superpowers/specs/2026-08-21-glasses-voice-companion-design.md` — no
new subsystems, but real extensions to each of those four components and one
genuinely new concept (concurrent multi-fetch composite queries) that didn't
exist before.

## Background: what the research found

Before designing this, the actual Nightscout data shape and a few sharp
edges were confirmed against Julian's real Nightscout instance (running
Loop 3.14.2.36 with an Omnipod DASH pump) and Loop's own source
(`LoopWorkspace`), rather than assumed:

- **IOB/COB live in `devicestatus`, not `treatments`.** A real sample from
  `/api/v1/devicestatus.json` confirmed `loop.iob.iob` /
  `loop.iob.timestamp` and `loop.cob.cob` / `loop.cob.timestamp` are
  populated directly by Loop every cycle — no averaging or derivation
  needed, matching exactly how LoopFollow itself reads these fields.
- **Loop's predicted-BG forecast is in the same document.**
  `loop.predicted.values` is an array of forecasted glucose values across
  Loop's prediction horizon. The last value is what Loop's own UI calls
  "Eventual" BG; the min/max of the array is the predicted range.
- **SAGE and CAGE come from treatment history, not devicestatus.** Loop
  writes a `"Sensor Start"` treatment when a new CGM session begins
  (confirmed directly in Loop's source — `LoopKit/NightscoutKit`'s
  `TreatmentType.sensorStart = "Sensor Start"`, wired end-to-end through
  `DeviceDataManager` → `RemoteDataServicesManager` →
  `NightscoutService.uploadCgmEventData`) and a `"Site Change"` treatment
  on a pod change. Omnipod combines cannula and reservoir into one
  disposable pod, and Loop only ever emits `"Site Change"` for a pod
  change — there is no separate reservoir-only event for Omnipod users, so
  CAGE needs only the one eventType, not the "Insulin Change"/IAGE concept
  tubed-pump users would also need (explicitly out of scope — see below).
- **Nightscout's `/treatments` API defaults to the last 2 days when no
  date range is given** (confirmed against Nightscout's own
  documentation, and reproduced live: a real `"Sensor Start"` treatment,
  confirmed present and exactly spelled `"Sensor Start"`, was invisible to
  `find[eventType]=Sensor Start&count=1` alone because it was 4+ days
  old, but appeared immediately once an explicit `find[created_at][$gte]`
  /`[$lte]` range was added). **This means both SAGE and CAGE queries
  must always include an explicit date range** — CAGE only appeared to
  work without one because pod changes happen every ~3 days, keeping the
  most recent one usually inside that default 2-day window by luck, not
  by design; it would fail intermittently the same way SAGE did whenever
  a pod change is running late. LoopFollow's own SAGE/CAGE queries
  already include a 60-day `$gte` bound for exactly this reason — this
  design does the same.

## Query dispatch: six new keywords, one real ordering hazard

New `QueryType` cases: `.iob`, `.cob`, `.sensorAge`, `.podAge`,
`.shortSummary`, `.fullSummary` (nine total, up from three).

New keyword-to-type entries:

| Phrase | Type |
|---|---|
| "insulin on board" | `.iob` |
| "carbs on board" | `.cob` |
| "sensor age" | `.sensorAge` |
| "pod age" | `.podAge` |
| "short summary" | `.shortSummary` |
| "full summary" | `.fullSummary` |

`QueryDispatcher` matches keywords with substring `.contains()`, and
"insulin on board" *contains* "insulin" (same for "carbs on board" /
"carbs") — so the keyword table's scan order must check the longer,
more specific phrases before the shorter ones they contain, or saying
"insulin on board" would incorrectly match the existing "insulin" entry
first and dispatch `.insulin` instead of `.iob`. The new table order
places "insulin on board" and "carbs on board" ahead of "insulin" and
"carbs" in the keyword array. "sensor age" / "pod age" / "short summary"
/ "full summary" don't collide with anything and can be ordered freely.

## Data layer

### `fetchDeviceStatus` (new) — backs IOB, COB, and the summaries' eventual/predicted-range figures

`GET /api/v1/devicestatus.json?count=1&token=...`. One request serves all
of IOB, COB, eventual BG, and predicted range — not four separate calls —
since they all live in the same document and represent the same moment in
Loop's cycle.

```swift
struct DeviceStatus {
    let iob: Double?
    let iobDate: Date?
    let cob: Double?
    let cobDate: Date?
    let predictedValues: [Double]?
}
```

Each field is independently optional: Loop's devicestatus doesn't
guarantee `iob`, `cob`, and `predicted` are all populated every cycle
(a failed forecast, for instance, can still leave `iob`/`cob` intact).
If the whole `loop` object is missing, the fetch fails with `.noData`;
if it's present but a specific sub-field is missing, that field is simply
`nil` in the returned `DeviceStatus` rather than failing the whole fetch —
callers (standalone IOB/COB queries, and the summary builder) each decide
what to do with a `nil` field on their own.

### `fetchSensorStartDate` / `fetchPodStartDate` (new) — back SAGE/CAGE

```
GET /api/v1/treatments.json?find[eventType]=Sensor%20Start&find[created_at][$gte]=<now-60d>&find[created_at][$lte]=<now>&count=1&token=...
GET /api/v1/treatments.json?find[eventType]=Site%20Change&find[created_at][$gte]=<now-60d>&find[created_at][$lte]=<now>&count=1&token=...
```

Both return a single `Date` (the matched treatment's `created_at`) or
`.noData` if nothing matches. Two things the existing query-building code
doesn't yet need to do, and must do here:

1. **Percent-encode the eventType value** — `"Sensor Start"`/`"Site
   Change"` contain a space, which must be encoded (`%20`) in the query
   string. The existing code only ever needed to encode the API token;
   eventType values need the same treatment now.
2. **Compute `$gte`/`$lte` as real ISO8601 UTC timestamps at request
   time** — `now` and `now` minus 60 days, formatted the same way the
   client already parses response dates (reusing/extending the existing
   `ISO8601DateFormatter` for formatting as well as parsing).

## Staleness

The existing 20-minute staleness rule (already used for glucose) extends
to devicestatus-derived data: if `iobDate`/`cobDate` is more than 20
minutes old, that value is treated as unavailable — consistent with "Loop
isn't actively running right now" being just as true for IOB/COB as it is
for a stale glucose reading. SAGE and CAGE have **no** staleness check —
"the pod's been on for 17 hours" is just as valid to say whenever asked;
it's a historical lookup, not a live reading that can go stale.

## Response formatting

- **IOB**: rounds to 2 decimals — "Julian has 0.75 units of insulin on
  board, checked 3 minutes ago." (reuses the existing "checked ago"
  time-description helper from the original design.)
- **COB**: rounds to whole grams — "Julian has 12 grams of carbs on
  board, checked 3 minutes ago."
- **SAGE**: new "D days and H hours" phrasing — "Julian's sensor has
  been on for 3 days and 2 hours." (Singular/plural handled the same way
  as the existing hour/minute formatter; no clock-time suffix, since this
  is a duration/age statement, not a "when did this happen" statement.)
- **CAGE**: new "H hours and M minutes" phrasing — "Julian's pod has
  been on for 17 hours and 15 minutes." (Same duration-framing as SAGE,
  different unit granularity since pods run ~3 days versus a sensor's
  ~10.)

### Summaries

`loop.predicted.values` entries are `Double`s (e.g. `210.35`), but the
app's existing glucose convention is always a whole number
(`GlucoseReading.mgdl: Int`) — eventual BG and the predicted min/max both
round to the nearest whole number for display, matching that convention,
the same way COB already rounds to whole grams.

Fixed metric order, per explicit request — no per-item "checked ago"
annotations (with seven data points in a full summary, that would make
the sentence unwieldy); values are stated plainly, with one combined
sentence.

**Short summary** (glucose, COB, IOB, eventual BG):
> "Julian's blood sugar is 118, carbs on board 12 grams, insulin on
> board 0.75 units, and an eventual blood sugar of 145."

**Full summary** (glucose, COB, IOB, CAGE, SAGE, predicted range,
eventual BG):
> "Julian's blood sugar is 118, carbs on board 12 grams, insulin on
> board 0.75 units, his pod's been on for 17 hours and 15 minutes, his
> sensor's been on for 3 days and 2 hours, predicted to range between
> 174 and 282, and an eventual blood sugar of 145."

**Partial failure**: each piece is fetched and evaluated independently.
If one fails (network error, no data, or — for glucose/IOB/COB — stale),
its clause is replaced with an explicit "couldn't get" phrase in the same
position, rather than silently dropping it or failing the whole summary:
> "Julian's blood sugar is 118, couldn't get his carbs on board,
> insulin on board 0.75 units, and an eventual blood sugar of 145."

Glucose within a summary uses the same 20-minute staleness rule as the
standalone glucose query.

## Summaries fetch concurrently

Short summary issues 2 requests in parallel (glucose + devicestatus);
full summary issues 4 (those two plus sensor-start and pod-start). All
results are collected — via a `DispatchGroup`, one `enter`/`leave` per
fetch — before the combined sentence is built, so a single slow fetch
doesn't serialize behind the others, and each fetch's own existing
15-second timeout still applies independently.

## Error handling

Standalone IOB/COB/SAGE/CAGE queries use the same shared fallback as
existing queries (`.noData` → "No recent reading available.",
network/decode errors → "Sorry, I couldn't reach the server.") — no new
per-metric error message, since in practice these would only fire if
Loop genuinely isn't running or the relevant treatment has never been
logged.

## Testing

Same pattern as the existing suite:

- `NightscoutClientTests` — devicestatus parsing (including partially-
  populated documents), the eventType percent-encoding, and the
  `$gte`/`$lte` date-range construction for SAGE/CAGE.
- `ResponseFormatterTests` — the new day/hour and hour/minute phrasing
  (including singular/plural boundaries), IOB rounding, and both summary
  sentences including the partial-failure substitution.
- `QueryDispatcherTests` — specifically covering "insulin on board" vs.
  "insulin" and "carbs on board" vs. "carbs" to guard the ordering fix.
- `VoiceSessionTests` — the concurrent multi-fetch wiring for both
  summary types, including a partial-failure case.

## Out of scope

- **Standalone "eventual BG" query.** Only appears inside the two
  summary commands for now; the data-fetching code already exists once
  built, so adding a standalone trigger later is small.
- **IAGE (insulin/reservoir age).** Only meaningful for tubed pumps that
  log a separate `"Insulin Change"` event from their site change; Omnipod
  doesn't need it. Adding it later means one more eventType-based fetch
  mirroring CAGE's — the same pattern, not a new one.
- **Non-Loop closed-loop systems** (AndroidAPS/Trio/OpenAPS). Their
  devicestatus documents have different shapes; this design is
  Loop-specific, matching what Julian actually uses.
