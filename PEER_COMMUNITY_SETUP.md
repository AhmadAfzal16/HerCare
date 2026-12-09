# M12 — moderated peer community

**2026-10-15 update:** actual CPU-only multilingual AI weights, fail-closed production publication checks, account-bound screens/requests, private error logs and completed moderator/Q&A controls are now implemented. See [M12_IMPLEMENTATION_AND_DEPLOYMENT.md](M12_IMPLEMENTATION_AND_DEPLOYMENT.md) for the current provisioning, evaluation and release requirements. Newer details below supersede the original optional-weights notes.

## Implementation

The mother dashboard now opens **Peer community**. Mothers must finish onboarding and accept versioned community guidelines. Existing administrator accounts open the community interface from the role-aware home screen; the menu includes the moderation queue and scheduled expert Q&A. No account has been granted administrator privileges automatically.

The module uses the existing Flutter theme, authenticated Node API and PostgreSQL database. No Firebase database, subscription service, video SDK or additional mobile dependency is required. It includes:

- Random aliases and community-only member identifiers (not real user identifiers).
- Coping, recovery, family support, bonding and medication-experience topics.
- English/Urdu posts and replies in one community; supportive reactions and solidarity counts.
- Guideline acceptance, reporting, bilateral blocking/unblocking, personal post history and deletion.
- Mandatory review before publication, moderator decisions with reasons, optimistic version checks and audit records. Moderators can suspend/restore a member from their queue item; restoration of an account without a queue item is available through the authenticated administrator suspension API.
- Scheduled text Q&A with identified professionals, host answer badges and server-enforced session closing. This is not live video or a replacement for medical care. The session host is the administrator who schedules it; verify their professional credentials operationally before scheduling.
- Bounded 20-item cursor pages, database indexes, shared per-account write quotas and idempotent post/reaction requests.

Post bodies use existing AES-GCM encryption at rest. Titles, aliases and moderation metadata are not encrypted. TLS, database access controls and protected backups are still required. Moderators can review submitted community content; pseudonymity is not anonymity from the service operator. Journals, private chats and clinical records are not imported into this module or exposed to peers/guardians.

## Required before public launch

1. Use the existing production deployment with Node **22+**, PostgreSQL, HTTPS API and stable `JOURNAL_ENCRYPTION_KEY`. Keep encryption keys in a secret manager and back them up securely. The development machine currently has Node 20; tests passing there does not change the production engine requirement.
2. Run `npm run migrate` from `hercare_backend` on the deployment database. Migration `010_peer_community.sql` was applied to the local database during implementation. Do not edit applied migrations.
3. Build Flutter with `--dart-define=API_BASE_URL=https://YOUR-HOST/api/v1`. Localhost is not a deployment endpoint.
4. An authorised operator must provision a dedicated, existing `admin` account with onboarding completed. There is intentionally no public endpoint for assigning this role. Use a strong unique password, protect the account, and arrange staffing, review response targets, escalation procedures and a real support contact. All content remains pending until reviewed. Do not advertise 24/7 monitoring unless you actually provide it.
5. Publish privacy/community policies, establish report handling and retention/deletion policies, verify professional credentials and test real accounts on staging. Operational load tests, penetration testing and clinical review have not been performed by these automated checks.
6. Q&A cancellation is supported by `DELETE /api/v1/community/sessions/:id` (administrator only). Member restoration uses `PUT /api/v1/community/members/:communityMemberId/suspension` with `{ "suspended": false, "reason": "Documented reason" }`. Use authenticated operator tooling; never put admin credentials in the app package.

## Self-hosted AI triage

Multilingual rule triage **plus mandatory human review** remains the safety foundation. A pinned MIT multilingual MiniLMv2-L6 ONNX model is now provisioned and tested locally. Production requires successful AI triage before publication by default; outages leave submissions pending. No hosted AI-provider bill is required. Hosting, storage, CPU and human moderation can still cost money.

The scope's AI filtering component is implemented in `hercare_ml/app/community_moderation.py`. Deploy alongside the owned ML service with adequate measured CPU/RAM. Install `requirements-community.txt` and run `scripts/community_download.py` for the pinned [model author's MiniLMv2-L6 model](https://huggingface.co/MoritzLaurer/multilingual-MiniLMv2-L6-mnli-xnli). ONNX/tokenizer hashes and revision are checked; remote custom code, pickle weights and request-time downloads are disabled. Mount the ignored weights read-only on deployment; they are not in the mobile package or Docker build context.

Python environment:

```text
ENVIRONMENT=production
ML_SERVICE_TOKEN=<secret shared with Node>
COMMUNITY_MODEL_PATH=<absolute directory containing vetted model files>
COMMUNITY_CPU_THREADS=2
```

Node environment:

```text
COMMUNITY_MODERATION_URL=https://YOUR-PRIVATE-ML-HOST/v1/community/moderate
COMMUNITY_AI_REQUIRED=true
ML_SERVICE_TOKEN=<same secret>
```

Protect the ML endpoint with network controls, its required internal token and TLS. It receives submitted community text, not journals. One inference per worker is allowed at a time; Node times out after six seconds and keeps content pending if required AI is missing, overloaded or returns invalid scores. Scores are uncalibrated NLI topic hints, not clinical probabilities. Weights have been downloaded and actual three-language inference/contract checks run without starting a service. Forty-two authored engineering examples and a long-post case expose weaknesses; independently reviewed representative moderation evaluation remains required. See the new deployment document for measurements and limitations.

## Verification and boundaries

- `npm run lint` and `npm test` cover backend regression and community input/triage validation.
- `RUN_COMMUNITY_DB_TEST=1 node -r dotenv/config --test test/community.integration.test.js` uses rollback-only fixtures on a migrated PostgreSQL database. It covers role restrictions, encryption, publication privacy, duplicate handling, review conflicts, blocking, pagination, deletion, suspension, Q&A and quotas.
- `flutter analyze` and `flutter test` include narrow 320×480 English/Urdu community screens, keyboard space, 1.5× text and a 280px/2× post-card test. These are automated layout checks, not a guarantee for every possible device/font combination.
- Python `python -m pytest -q` checks optional model failure, bounded inference and chunk handling without downloading model weights.

Feeds refresh on opening, explicit refresh, pull-to-refresh and completed actions; no polling, WebSocket or reply push notifications are implemented. All submissions are reviewed rather than automatically published. No fictitious members, public posts or expert sessions are seeded. No deployment or phone installation is performed as part of this implementation.
