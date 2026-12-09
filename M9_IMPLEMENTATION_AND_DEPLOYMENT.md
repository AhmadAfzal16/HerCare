# M9 — Guided activities completion

Updated 2026-10-12. Scope reference: section6.9 of the HerCare scope document.
Software features are implemented; this is not clinical validation or proof of
successful deployment on every phone.

## What the mother does

Open Calm & Activities. Choose a suggestion or an activity. No new onboarding
questions are required. CBT typing is optional; completion needs no mood ratings.
An expandable optional before/after rating describes remembered mood, not a
measured clinical baseline. Stop-early records are separate from completed ones.

The 14 activities are:

- Breathing: 4-7-8, box breathing, diaphragmatic.
- Meditation: body scan, gentle muscle relaxation, mindfulness; 3/5/10/15 minutes.
- CBT: thought challenging, behavior planning, worry time, 5-4-3-2-1 grounding.
- Games: four-pair memory, paced breathing bubbles, named calming colors, a
  three-item household sorting puzzle. No game engine or downloaded game assets.

The posture photograph and three comfort checks remain. Android breathing and
meditation setup also offer an optional front-camera check. It uses on-device
shoulder landmarks for framing and tilt guidance. Frames and posture results
stay out of activity records. The camera closes when the user leaves the check.
Meditation completion explicitly asks whether the mother practised.

Breathing plays eight bundled English and Urdu cues with the existing
activity audio player. Visible cues remain available when sound is off.
The clips are generated from fixed public phrases with
`python -m scripts.breathing_audio` from `hercare_ml`. The
optional breathing participation answer is saved separately from timer
completion and appears in the mother's activity history. Apply migration
`023_breathing_participation.sql` before deploying the updated API. Neither
timer completion nor the posture check measures breath timing or treatment effect.

## Offline narration

24 original English/Urdu cues are shipped as mono AAC/M4A assets, totalling
1,876,791bytes (~1.79MiB). A selected session has four spoken steps spaced across
its duration, with quiet practice intervals. There are no15-minute silent files,
phone TTS models, provider credentials or network audio requests.

Narration follows the app language. Audio can be turned off; captions remain.
Pause/resume retains the current cue. Backgrounding, a covered route, audio-focus
interruption or removed headphones pauses the session; there is no automatic
resume after a call. Account changes dispose the active screen and audio.
Playback failures show text guidance and a retry option, not a false success.
Reduced-motion settings suppress breathing/caption animation where applicable.
Focus operations between bundled meditation players are serialized and owned:
an old/disposed player cannot release a newer meditation player's lease. Five
regressions cover delayed activation, stale queued requests, old releases,
native operation failures and denied activation. This gate does not manage
unrelated audio players; real-phone cross-feature audio acceptance is still needed.

The bundled voice is **synthetic and not human-reviewed**. It was generated
locally with eSpeak NG 1.52.0/espeakng-loader 0.2.4 at 125 words/minute, then compressed
to mono 24kHz AAC 40kbps. Clips last 11.194–16.568 seconds. eSpeak uses compact formant
synthesis, which is less natural than recorded speech; see its
[official project](https://github.com/espeak-ng/espeak-ng). The GPL-licensed build
engine and dictionaries are not embedded in Flutter. Provenance is in the audio
NOTICE and manifest. Obtain explicit speaker/distribution permission before
replacing clips with human narration and update hashes/provenance accordingly.

Captions and generated narration share `assets/meditation_guides.json`. The
manifest records both text and audio SHA256, duration, language and activity.
Changing captions requires rebuilding and reviewing the corresponding audio.
These commands generate/check public assets only; they do not start the app,
server, ML inference service or speaker playback:

```powershell
cd C:\Users\WSPL\Downloads\HerCare\hercare_ml
.venv\Scripts\python.exe -m pip install -r requirements-meditation-assets.txt
.venv\Scripts\python.exe scripts/meditation_audio.py
.venv\Scripts\python.exe scripts/meditation_audio.py --verify
```

The isolated environment now contains the optional build-only speech loader.
Production servers do not need this package to serve M9. Flutter already used
just_audio 0.10.6; audio_session 0.2.4 was declared directly from its existing lock.
No unrelated package upgrade or operating-system installation was performed.

## Private storage and reliable saves

Only activity ID/type, active duration, completion state, optional paired ratings,
request UUID and completion time are uploaded. CBT worksheet text stays transient
on the screen, is disposed on leaving/account change and is never uploaded.
Keyboard personalized learning/suggestions are disabled on worksheet fields.

Server reads recheck active database mother role and Tier1 consent. Writes hold
owner/consent locks. All M9 responses are no-store; account headers stop stale
cross-account requests, and error logs redact request bodies. Unknown fields,
arbitrary activity names, invalid numbers and booleans are rejected. Writes are
limited to 100 per 15 minutes per mother, alongside existing application limits.

Stable UUID, ratings and device completion time are retained across retries.
An identical request returns its original record; changed details return409.
An optional timezone-aware `client_completed_at` preserves offline practice time,
bounded to 90 days past/5 minutes future. Device time is not independently verified;
API sessions explicitly return `practice_verified:false`.

Native offline saves use encrypted secure storage, bound to mother and API origin,
capped at 100 records/64KiB. Unknown legacy ownerless records are not assigned to
the next person signing in. Mutation serialization and UUID acknowledgements
protect newly queued records during concurrent sync. Late responses are discarded
after account changes. No private plaintext web queue is created.

Reconnect replay occurs when Activities loads, refreshes, becomes the current
resumed page, or returns from a practice. This is not an OS background-sync
guarantee. An explicit banner distinguishes older offline suggestions/summaries.
Failed records are never silently discarded. Terminal 400/409/422 rejections retain
individual markers but do not block later valid records. Review pending records
provides same-owner Retry and confirmation-before-Discard. Discard deletes only
the selected rejected phone record, never server history. Access denial stops
replay and clears private views; transient server errors preserve progress.
Structurally corrupt secure-storage queues are retained and reported; they are
not silently overwritten. Recovering such corrupted bytes requires operator/user
support rather than claiming the original records were restored.

Session-history memory is capped at 100; request-time/identity caches at 200.
The hub refreshes after returning from practice. No new schema migration is
needed; existing migration 007 and the already-applied 001–020 remain unchanged.

## Suggestions and interpretation

Existing M8 integration supplies fresh recorded sleep, actual mood and currently
consented usage aggregates. Completed screening safety and unresolved crisis
state override ordinary suggestions and open M10, not engagement content.
Low mood prioritizes grounding; recent poor/short sleep and late-night usage
suggest a gentle wind-down; excessive usage suggests a short low-stimulation
activity. These are transparent engineering rules, not medical prescriptions.
Within the context-selected activity category, at least three completed paired
ratings in the last 30 days and a positive mean allow a preference for a previously
well-rated activity. Exact ties can avoid the most recent activity. Safety and
low-mood grounding are never overridden by these ratings. Empty, sparse or
negative observations keep the context default. The API exposes versioned rule,
selection source, count and mean, with explicit nonclinical/unverified labels.

History summaries cover 30 days and only compute a mood difference for completed
sessions with both optional ratings. Missing ratings remain unknown. The mean
is an immediate self-report on the 1–5 scale, **not depression recovery percentage**
or proof that the exercise caused improvement. Sparse history cannot justify a
claim of effective personalized treatment. M4 weights, training labels,
prediction targets and research enablement were not changed.

Meditation can be uncomfortable for some people and must not substitute for
professional care; see [NCCIH guidance and safety limits](https://www.nccih.nih.gov/health/meditation-and-mindfulness-effectiveness-and-safety).
The app offers comfort-based alternatives, no forced breath holding or abdominal
tensing, and stop/partial controls. Clinical review remains necessary.

## Verification and release checklist

Headless checks verified packaged audio paths, all 24 checksums/decodes, EN/UR
320×480 layouts at 200% text, keyboard layouts, reduced-motion behavior,
pause/background/covered-route handling, language changes, optional mood saves,
partial completion, puzzle/grounding rules, account switching, queue bounds,
concurrent acknowledgements, stable retries and recovery confirmations.

Full regression at completion: 233 Flutter tests, 159 Python tests and 94 backend
tests passed; 16 optional backend tests were skipped in the default suite. Three
targeted PostgreSQL rollback tests passed separately (M9, M8, adjacent modules).
Final narration/recovery changes also passed 49 focused Flutter tests. Full
Flutter analysis, backend lint, pip check and whitespace checks pass.
The five new focus-ownership regressions are included in the final 233-test
Flutter run, which passed after the refinement; static analysis is clean.
Existing Python dependency deprecation/solver warnings are not new M9 failures.

Before public release, review Urdu pronunciation and guidance with fluent Urdu
speakers and qualified clinicians; test airplane-mode AAC playback, phone calls,
headphone removal, TalkBack, app lifecycle/account switching and deployed HTTPS
saves on real Android/iOS devices. The phone player/focus behavior was exercised
through test abstractions, not a launched physical device. No app, APK build,
installation, persistent server, real user export/training, phone call or push
notification was started during this work. Previously documented unrelated
security/privacy and clinical-validation limitations remain open.

## Session monitoring update (migration 028)

Research-based changes to breathing and meditation, all optional for the mother:

- **New breathing patterns:** *Calming Sigh* (`cyclic_sighing`: 2 s inhale, 1 s top-up inhale, 6 s exhale; Balban et al. 2023) and *Slow Steady Breathing* (`resonance_breathing`: 5 s in, 5 s out, 6 breaths a minute; Lehrer & Gevirtz 2014). These are now listed first. Cyclic sighing is the daily default suggestion and the safety-moment exercise; 4-7-8, with its 7-second hold, is no longer the default.
- **Before/after measures**, stored in new nullable columns on `therapeutic_sessions` and sent as an optional `measures` object:
  - `tension_before` / `tension_after` (0–10), asked before she starts rather than recalled afterwards
  - `distress_reported` ("Did anything feel distressing?")
  - `hr_before` / `hr_after` (bpm), `hrv_before` / `hrv_after` (RMSSD in ms) and `physio_source` (`camera` or `band`)
- **Heart check:** 30 seconds, with her fingertip over the back camera and flash, or a connected Bluetooth heart-rate band. The band bridge now forwards the beat-to-beat intervals the band sends. The analysis runs on the phone in `pulse_analysis.dart`: it resamples the signal, removes drift, detects peaks and rejects intervals more than 25% from the median. HRV is reported only when at least 85% of beats are clean, and noisy readings are refused rather than guessed. Camera readings are labelled approximate. Before and after are only compared when both come from the same source. Raw frames and beat data never leave the phone.
- **Safety:** distress, a tension rise of 3 or more, or a mood drop of 2 or more opens a support sheet (eyes-open 5-4-3-2-1 grounding, or immediate support). A distress answer in the last 7 days makes the next recommendation grounding instead of an inward-focused practice, and practice-rating history can't override that (Farias et al. 2020).
- **Summary:** `GET /therapy/summary` now includes `monitoring` with paired counts, average tension, heart-rate and HRV changes, and the number of sessions where distress was reported, all over 30 days.
- **iOS:** `NSCameraUsageDescription` was added for the heart check.

Deploy: run `npm run migrate` before the updated API. Older app versions keep working, because `measures` is optional.
