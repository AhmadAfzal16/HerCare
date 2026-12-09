# M8 — Sleep Tracker & Digital Wellbeing Monitor

Software scope completion: 2026-10-11. No app/device launch or production deployment
was performed. Existing themes and the global English/Urdu control are retained.

## Delivered

- Record/correct one main sleep interval per wake-up date, with explicit timezone.
  Only bedtime and wake time are required in the UI. Optional interruption minutes
  adjust the estimate; skipped quality and awakening count are NULL, never 3 or 0.
- Retain the Android UsageStats connection, app totals, social minutes and midnight–5am
  usage. App labels/packages stay on the phone. No notification-content permission
  is needed by this screen. Inactivity is only a suggestion for the user to correct.
- Show 7/14/30-calendar-day recorded sleep comparisons, observed short/variable
  sleep patterns and a mother-only same-date sleep/mood association card. Reuse
  existing mood check-ins; no additional survey or manual ML input is required.
- Route a gentle next step to existing M9 body scan/box breathing, or to M10
  Immediate Help when an unresolved recorded crisis takes priority. Sleep patterns
  never trigger guardian alerts or silently create clinical diagnoses.
- Preserve Tier2-controlled aggregate guardian sleep reports and existing M4
  bounded sleep/recovery inputs. No model weights, forecast claims, research
  permissions, exports or real-user training data were changed.

## Calculations and missing data

Sleep estimate = (wake time − bedtime) in minutes − entered awake minutes. This is
self-report, not measured sleep; when interruptions are not entered, duration may
overestimate sleep. Multiple naps/sleep stages are not captured by the single-main-
period design. A wake-date upsert replaces the record, rather than duplicating it.

The backend reads at most 60 sleep dates and 30 mood dates. It rejects invalid,
future, out-of-range and duplicate observations. Missing days are not imputed;
optional quality/awakening means use only actually supplied values.

| Observation | Implementation rule |
| --- | --- |
| Period comparison | Last 7/14/30 calendar days versus immediately preceding equal period |
| Minimum coverage in each period | 5 / 10 / 14 recorded nights respectively |
| Freshness | Latest sleep/matched pair within two days of the selected local date |
| More/less recorded sleep | Mean difference at least ±60 minutes; otherwise similar |
| Sleep/mood association | Spearman correlation of duration and 1–5 mood, at least 14 unique same-date pairs in 30 days |
| Association labels | rho ≥ .3 positive; rho ≤ −.3 negative; otherwise no clear pattern |
| Under-6h versus 6+h mood averages | At least 14 fresh pairs overall and four in each displayed group |
| Repeated short estimates | At least three under-6h estimates among five or more recorded nights in the last week |
| Variable bed/wake timing | Circular standard deviation above 90 minutes; at least seven dates with consistent recorded timezone |
| Digital observations | Current Tier3 consent and actual usage-access aggregates; social ≥300 / night ≥30 recorded minutes |

Spearman is Pearson correlation of **average tied ranks**, avoiding the untied-only
shortcut. Constant data yields no coefficient. Midnight is handled circularly;
mixed-timezone timing comparisons are suppressed. No p-value, percentage recovery,
causal inference or future depression probability is produced. These coverage,
freshness and threshold choices are versioned **project engineering rules**, not
clinically validated cutoffs. Repeated observations and self-report bias limit
interpretation; the association must not be described as proof of treatment benefit.

Formula reference: [NIST Spearman rank correlation](https://www.itl.nist.gov/div898/software/dataplot/refman2/ch2/rankcorr.pdf).
General support wording follows [NHS sleep and tiredness after having a baby](https://www.nhs.uk/baby/support-and-services/sleep-and-tiredness-after-having-a-baby/),
not a new diagnostic or therapeutic claim.

## Structure and privacy

- Backend `sleep.logic.js`: request validation; `sleep.insights.js`: pure bounded
  calculations; `sleep.service.js`: owned queries, fresh authorization, caching,
  transactional saves and aggregate reports; `sleep.routes.js`: authenticated API.
- Flutter `sleep_models.dart`: bounded typed parsing, optional fields and cache
  serialization allowlist; `sleep_cache.dart`: encrypted private read snapshots;
  `sleep_account_guard.dart`: current account protection; `sleep_insights_panel.dart`:
  translated scrollable cards; `digital_wellbeing_screen.dart`: history/editor;
  `digital_wellbeing_service.dart`: shared authenticated client and timezone-safe saves.
- `GET /api/v1/sleep?as_of=YYYY-MM-DD&timezone_offset_minutes=-300` returns records,
  seven-day summary and insights. PUT accepts the existing sleep fields, with
  nullable/omittable quality/awakenings. Both routes are mother-only, active-account,
  Tier1-authorized and no-store. New clients bind requests with X-Sleep-Account-Id;
  mismatch returns409 before reads/writes. Private error bodies are redacted.
- Backend measurements have a 30-second/100-key process-local cache. Active role,
  consent and unresolved crisis state are checked on every read. Sleep/mood/telemetry
  saves invalidate this process's entries. Other server replicas may retain
  measurements for up to30 seconds; no authorization decisions are cached.
- Native snapshots use encrypted secure storage, account and API-origin binding,
  seven-day expiry and a64KB limit. They contain only allowlisted own sleep and
  aggregate cards, never journals/conversations/app names. Corrupt/incompatible
  copies are removed. Logout/access denial clears them; late previous-account
  responses cannot repopulate the cache. Web persistence is disabled.
- Offline access cannot discover a remote revocation until reconnecting. Saved
  cards show their date and an explicit not-live-safety warning. Saves require a
  connection, preserve failed form inputs and are never queued/replayed later.
- The M9 integration additionally filters completed screens (a draft with NULL
  completion time cannot hide a positive safety screen), uses fresh consented
  telemetry and checks unresolved crises before ordinary activity recommendations.

## Deployment and verification

Run the normal backend migration runner before serving the new release. NEW
`019_optional_sleep_details.sql` only relaxes two NOT NULL constraints; it is
already applied to the local development database. Existing001–018 were untouched.
Never edit019 after application. Restart/deploy/build later at the user's request,
using the existing HTTPS API configuration; no paid service or new package was added.

Verified: full Flutter126 tests; Python149 tests; backend82 default tests,14 opt-in
skipped then PostgreSQL integration14 passed separately; actual Node–Python
contracts2 passed. Full Flutter analysis and backend ESLint are clean. Database
fixtures were synthetic and rolled back; notification integration used fakes.
English/Urdu320×480/200%-text tests cover trends, history, optional save, offline
cache/expiry/corruption, account changes, denial and actual activity routing.

Remaining release acceptance: physical Android/OEM usage-access checks, staged
network/account switching, clinician/Urdu wording review and privacy/deployment
review. This M8 completion does not resolve unrelated previously audited app bugs
or clinically validate the wider ML model. Automatic Health Connect/wearables,
sleep stages, scheduled bedtime alarms, continuous background sync and iOS usage
access remain optional extensions, not features claimed by this implementation.
