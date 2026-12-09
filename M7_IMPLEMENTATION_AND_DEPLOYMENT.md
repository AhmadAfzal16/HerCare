# M7 — Secure mother/guardian chat reliability

Updated 12 October 2026. This is the existing human-to-human M7 chat, not the
separate M6 Hum-Raaz chatbot. The scope repeats chatbot wording under M7; the
project's established separation is preserved. No app/device was launched,
message sent to a real person, NLP model trained, or clinical efficacy claimed.

## Delivered behavior

- History uses exact PostgreSQL microseconds and message IDs, so tied timestamps
  do not skip records. Forward catch-up reads the oldest unseen records first,
  including bursts larger than one page and initially empty conversations.
- An uncertain send retains one immutable request ID, original text, account and
  conversation in memory. Explicit Retry reuses that attempt. Discard only
  removes the local retry; it cannot recall a server-accepted message. No
  automatic offline send queue or plaintext message/draft disk cache was added.
- A committed retry returns the original message without repeating sentiment
  analysis, safety events or guardian alerts. Reusing the ID with changed text
  or a different linked conversation is rejected. Legacy sends are also pinned
  before analysis and cannot move to a replacement guardian midway through it.
- Authentication/account changes clear private messages, retry attempts, draft
  text and safety dialogs; late responses cannot refill another user's screen.
  Access/link conflicts clear private views rather than triggering silent sends.
- Read acknowledgements cover a loaded message range while the relevant chat is
  visible, not older unloaded messages or later arrivals. They are not proof
  that a person read, understood or responded to every message. Receipt failures
  do not turn an accepted send into a failed send or fabricate local read times.
- Memory is capped at 500 messages. Loading older history uses a sliding window;
  Return to latest restores the recent window. Historical browsing pauses
  forward catch-up rather than silently losing range boundaries.
- The English/Urdu interface retains the existing theme, supports scrolling,
  keyboards and large text, and always offers Immediate Help independently of
  connection/send state. Incoming messages do not force a user away from an
  older message they are reading. The safety sheet is scrollable and
  account-bound; only the mother's own accepted safety-positive message invokes
  that maternal prompt.

## API and ordering

All endpoints below use `/api/v1/chat`, JWT authentication, account-bound
`X-Chat-Account-Id` requests and private `Cache-Control: no-store` responses.
Fresh active mother/guardian roles, completed onboarding, an active link and
the mother's Tier 1/2 consent are checked in PostgreSQL, not just a cached JWT.

- `GET /status`: current conversation, partner and unread count.
- `GET /messages/page`: required `conversation_id`, optional `before` **or**
  `after` cursor, and `limit` from 1 to 50. Returns `conversation_id`, chronological
  `messages`, `older_cursor`, `newer_cursor`, and direction-specific `has_more`.
- `POST /messages`: bounded text plus stable `client_request_id`; modern clients
  also send their exact `conversation_id`.
- `PATCH /read`: modern clients send `conversation_id`, `from_cursor` and
  `through_cursor` to acknowledge only the loaded tuple range.

The deployed legacy array `GET /messages` and older send/read forms remain
compatible, but the updated provider never falls back to timestamp-only paging.
Deploy the updated API before the updated Flutter client; a missing modern
endpoint must not silently become a gappy history.

Cursors are bounded canonical versioned base64url tokens containing the
conversation ID, exact UTC microsecond timestamp and UUID. Invalid/mixed/cross-
conversation cursors are rejected. They are pagination positions, not access
credentials or clinical data. An empty initial page provides an origin cursor,
never a fabricated message.

Shared link/user/consent row locks protect each authorized database operation.
Writes additionally serialize on the conversation row and assign a monotonic
database timestamp after acquiring it. The existing tuple index is reused.
Per-sender/request session advisory locks prevent simultaneous retries across
API instances from rerunning analysis; contention returns recoverable 503.
Analysis runs outside a transaction, is bounded by the existing NLP fallback,
and final access is checked again before insertion. Advisory locks and database
connections are released before any asynchronous notification-worker nudge.

## Privacy, sentiment and crisis behavior

Message bodies remain encrypted at rest with the existing chat key, transported
over the configured production HTTPS API, and excluded from guardian health
reports and private validation logs. This is **not end-to-end encryption**: the
authorized service decrypts messages for the linked participants and analysis.
No new ownership-bound encryption version or historical re-encryption was added.

Existing public-corpus sentiment estimates and independent multilingual safety
rules are preserved; negative sentiment alone is not self-harm or a diagnosis.
Model failure falls back to existing rules without preventing ordinary saves.
No sentiment/distress classifier became clinically validated through this task.
Only a mother's danger-positive new message creates a maternal crisis event;
a guardian's sentiment metadata is not a maternal diagnosis.

M10's exact-link, default-off safe-recipient confirmation and current consent
still gate urgent guardian alerts. A duplicate cannot retroactively disclose an
old event after permission is enabled. Durable outbox retries and final delivery
checks remain; a chat send, read receipt or Firebase acceptance does not prove
emergency response. Use direct Immediate Help for urgent danger.

## Polling and deployment

Receipt refreshes are throttled to 30 seconds and forward catch-up is capped at
five pages per cycle. Polling runs only on a visible foreground route, every ten
seconds when healthy, with 20/40/60-second failure backoff rather than automatic
message retries. Failed read acknowledgements also have a 30-second retry guard
to prevent notification/frame loops from repeatedly hitting the backend.
Chat has separate bounded quotas: 1,000 requests per 15 minutes per IP before
authentication, 600 reads per 15 minutes per account, and 30 sends per minute
per account. Read acknowledgements share the read budget. Chat polling does
not consume the global 200-request care allowance; M6/chatbot and other routes
retain their existing limits. These MemoryStore quotas are per API process;
horizontal deployments require a shared limiter store and trusted-proxy review.

No dependency or migration was added. Never edit applied migrations 001–020.
Keep the existing encryption secrets stable and deploy all API instances before
enabling cursor clients. Drain old server writers so every write follows the
new serialized clock. Old mobile clients may continue using legacy endpoints
on the upgraded server.

**Use direct PostgreSQL or a session-mode pooler. Transaction-mode/statement-mode
poolers are incompatible with session advisory locks.** Review the deployment
database endpoint (not merely its port), TLS, pool capacity, load and rate-limit
store. The existing node-pg pool is bounded; the NLP network timeout/fallback
remains in place. No paid chat service, Redis dependency, WebSocket server or
new hosted AI API was introduced.

## Verification and release acceptance

Headless tests cover same-microsecond paging, bursts, empty origin, stable-ID
timeout retries, exact replay, changed content/link/role/consent, second-session
lock contention, loaded-range receipts, released-resource notification nudges,
old-account responses, private cache boundaries and EN/UR compact layouts.
PostgreSQL fixtures are synthetic and rolled back; notification workers are
fake and NLP networking is disabled or replaced with deterministic fixtures.
Only `test/*.test.js` is selected, never the user-owned root `test-chat.js`.

Final verification: **317 full Flutter tests passed** (52 M7 client/screen tests),
full Flutter analysis reported no issues; **127 backend tests passed, 17 opt-in
database/contract suites skipped**, and full backend lint passed. Separately
enabled M7 + M10 source + adjacent-module synthetic PostgreSQL tests passed
**18 checks**, with all fixture data rolled back and no real push/model calls.
The existing shared-client adjacent-module fixture emitted a pg future-version
concurrent-query deprecation warning, not a production M7 failure.
`git diff --check` passed; existing LF/CRLF notices remain. No Python model/training
code was changed or retrained for this M7 task.
Before release, use two controlled staging accounts/devices to check real
network drops after commit, session expiry, repeated taps, permission withdrawal,
link replacement, app background/route changes, large Urdu text/keyboards and
production load. No production server restart, APK build/install, deployment,
live push or real-user chat was performed here. The rest of the project's
previously reported privacy/auth/ML/operational limitations remain separate.
