# Tests hub and scheduled push reminders

Implemented 2 October 2026. Selected cadence: daily mood check-ins, weekly EPDS, PHQ-9 every 14 days. Neither questionnaire's recall wording was changed.

## User flow

- Mother bottom navigation now says **Tests**. Due questionnaires appear as cards; upcoming questionnaires display their next available date/time in the device's local time.
- Due cards open EPDS or PHQ-9 directly. An unfinished server draft can be resumed. Results provide a return-to-Tests action; history remains available separately.
- A daily mood entry opens the existing mood check-in. This is not a new daily PHQ-9 or a new daily mood push scheduler.
- Scheduling is server-owned. The first tests are due immediately; completed tests become due 7 or 14 elapsed days after completion. Overdue reminders do not create a backlog of questionnaires. Early testing through existing direct/history routes remains possible; the schedule is not a clinical access restriction.
- The hub refreshes when selected, on app resume, after returning from a test, on an in-app screening push, on pull-to-refresh and near the next due time. Network errors show a retry/stale-data message instead of claiming everything is complete.

## Backend and privacy

- `GET /api/v1/screening/schedule`: authenticated mother-only schedule, with server-derived due flags and draft references, no questionnaire responses or scores. Response uses `Cache-Control: no-store`.
- Migration **011_screening_reminder_push.sql** extends the existing notification outbox. It corrects scheduled PHQ-9 dates, seeds initial schedules and preserves previous assessment results/guardian notification records. It was applied to the local database.
- Onboarding and questionnaire completion maintain schedules. Due reminders use the existing Firebase worker, with one outbox row per reminder enforced by a unique constraint. The worker checks every 15 seconds when enabled; this is not a guarantee of instant handset delivery.
- Delivery rechecks that the recipient is an active, onboarded mother with basic monitoring consent and a still-due scheduled test. Completed/stale reminders are cancelled; no-device delivery attempts expire after 48 hours for this new reminder type.
- Notification text is generic, with no score, instrument result, mother's name or private journal/chat data. Android has a separate normal-importance reminder channel; existing urgent guardian notifications remain separate.
- Tapping a reminder opens Tests. Cold-start taps wait for session restoration/login, and destination checks reject mismatched accounts and guardian access to mother reminders. Foreground messages display the existing in-app banner.
- FCM messages can arrive late, and delivery/worker restarts can produce duplicates despite queue deduplication. Android tagging/collapse and APNs collapse reduce repeated visible reminders; they do not establish exactly-once delivery. This is not an emergency dispatch service.

## Deployment / next manual verification

1. Run `npm run migrate` on the deployment database **before** starting the updated backend release. Local migration 011 is already applied; deployment databases are independent.
2. Keep the backend/worker running with the existing Firebase credentials, encryption key and `FIREBASE_PUSH_ENABLED=true`. Keep service-account credentials exclusively on the server. No separate Cloud Functions service was added.
3. Build/install the updated mobile app when ready; existing installations will not acquire the new Tests screen/channel automatically. Use the deployed HTTPS API URL for use without USB/laptop connectivity.
4. Allow notifications in the phone's OS settings. Manufacturer battery controls, network access and platform push configuration affect delivery. iOS still requires its Firebase/APNs setup; this change does not provision it.
5. With dedicated test accounts, verify foreground, background and fully closed app taps, denial of notification permission, completion before delivery, and logout/account switching. Do not test by changing real patients' due dates or scores.

No app/server was launched and no real Firebase notification was sent during this change. Device delivery and the Android build were not executed. The existing server needs its normal restart/deployment to load the code; that was intentionally not performed.

## Automated verification

- Flutter analysis: no issues.
- Full Flutter suite: **75 passed**, including nine new hub/layout/navigation/destination tests. Hub layouts were exercised at 280, 320 and 600 pixels in English and Urdu at 2x text scale. This does not prove every possible device layout is overflow-free.
- Backend default suite: **41 passed**, four opt-in database suites skipped by default.
- New rollback-only PostgreSQL suite: passed against migration 011 with fake messaging only. Covers initial schedules, 7/14-day cadence, draft references, queue deduplication, recipient isolation, consent withdrawal and cancellation after completion.
- Existing rollback-only guardian/screening/mood/journal/chat/therapy integration suite: passed after migration 011.
- Backend lint passed. No model retraining or new clinical validation was performed.

Also corrected a pre-existing PostgreSQL parameter-type ambiguity in notification status updates found by the new delivery test, and serialized draft writes with submission to avoid changing responses after completion.
