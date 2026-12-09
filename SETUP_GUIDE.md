# HerCare — setup guide for this shared copy

This package contains the full HerCare source code (Flutter app, Node.js API, Python ML service),
all 29 database migrations, tests, assets, the content catalogue, and the ML models that cannot be
downloaded. It deliberately does **not** contain anyone's passwords or keys — you create your own.

`README.md` (next to this file) has the detailed base steps. This guide tells you what to do in
addition, in order. Commands are for Windows PowerShell, run from the `HerCare` folder.

---

## 0. What you need installed

| Tool | Version |
|---|---|
| PostgreSQL | with the `pgcrypto` extension |
| Node.js + npm | 22 or later |
| Flutter SDK | 3.44 or later (Dart 3.12 or later) |
| Python + pip | 3.12 |
| Java | 17 (for Android builds) |
| Android Studio / Android SDK | for the Android emulator or a USB phone |

> Windows: turn on **Developer Mode** (Settings → System → For developers). Flutter needs it for plugins.

## 1. What is included and what you must add

| Part | In this zip? | What to do |
|---|---|---|
| All source code, migrations, tests, assets | Yes | Nothing |
| App font Nunito (`hercare_flutter/google_fonts/`, free SIL Open Font License) | Yes | Nothing — works offline |
| Depression risk model (`hercare_ml/artifacts/peri_dep_baseline.*`) | Yes | Nothing |
| Sentiment model (`artifacts/sentiment/public_v2`) | Yes | Nothing |
| Hum-Raaz chatbot retrieval (`artifacts/chatbot/retrieval_v1`) | Yes | Nothing |
| Community moderation model (≈425 MB) | No | Optional — step 3 |
| Voice transcription model (≈465 MB) | No | Optional — step 3 |
| Libraries (`node_modules`, Flutter packages, Python `.venv`) | No | Installed in steps 3–5 |
| `hercare_backend/.env` (passwords and keys) | **No — never share this file** | Create your own in step 4 |
| YouTube and Gemini API keys | **No** | Optional — get your own in steps 7 and 8 |
| Database contents (users, videos, etc.) | No | Recreated in steps 4 and 6 |

## 2. Create the database

Follow **README → "1. Create the local database"**. It creates the `hercare_user` role and the
`hercare_db` database with `pgcrypto`.

## 3. Start the Python ML service

Follow **README → "2. Start the Python service"**. Generate your own `ML_SERVICE_TOKEN`:

```powershell
node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"
```

Optional large models (only needed for those features):

```powershell
cd hercare_ml
.\.venv\Scripts\python.exe -m pip install -r requirements-voice.txt
.\.venv\Scripts\python.exe -m scripts.voice_download        # voice-journal transcription (~465 MB)
.\.venv\Scripts\python.exe -m pip install -r requirements-community.txt
.\.venv\Scripts\python.exe -m scripts.community_download    # community post moderation (~425 MB)
```

Without them the app still works: voice notes are saved without transcripts, and community posts
go to human review.

## 4. Configure and start the API

Follow **README → "3. Configure and start the API"** (`npm ci`, copy `.env.example` to `.env`,
`npm run migrate`, `npm start`). In your new `hercare_backend/.env`:

- **Database:** `DB_HOST=127.0.0.1`, `DB_NAME=hercare_db`, `DB_USER=hercare_user`, `DB_PASSWORD=` your password.
- **Secrets — generate your own, never copy someone else's:**
  ```powershell
  # Run once per value. Use hex for JWT secrets and ML_SERVICE_TOKEN:
  node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"
  # Use base64 for JOURNAL_ENCRYPTION_KEY (and optionally CHAT_/CHATBOT_/CRISIS_/PUSH_TOKEN_ENCRYPTION_KEY):
  node -e "console.log(require('node:crypto').randomBytes(32).toString('base64'))"
  ```
  Set `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` (different values), `JOURNAL_ENCRYPTION_KEY`,
  and `ML_SERVICE_TOKEN` (same value as the Python service). In development, the other encryption
  keys fall back to `JOURNAL_ENCRYPTION_KEY` if left empty. **Keep keys unchanged once you have data,
  or encrypted journals, chats and safety plans can no longer be read.**
- **ML service:** `ML_SERVICE_URL=http://127.0.0.1:8001`.
- **Turn off services you have not set up:** `FIREBASE_PUSH_ENABLED=false`, `VOICE_WORKER_ENABLED=false`,
  `COMMUNITY_AI_REQUIRED=false`, `CONTENT_LIVE_SEARCH=off` (until step 7). Leave `GEMINI_API_KEY`
  empty (until step 8). Keep research collection and export disabled.

`npm run migrate` applies all 29 migrations, including content recommendations (021, 024–027),
breathing/meditation monitoring (028) and the Hum-Raaz Gemini option (029). Check it is running:

```powershell
Invoke-RestMethod http://127.0.0.1:5000/health/ready
```

## 5. Run the Flutter app

Follow **README → "4. Start Flutter on Android"**:

```powershell
cd hercare_flutter
flutter pub get
flutter run --debug --dart-define=API_BASE_URL=http://10.0.2.2:5000/api/v1   # Android emulator
```

For a real phone on the same Wi-Fi, use your computer's IP address instead of `10.0.2.2`.

> `android/app/google-services.json` belongs to the original developer's Firebase project. The app
> builds and runs with it, but push notifications will only work for you after you create your own
> Firebase project, replace this file, and set the Firebase values in `.env`.

## 6. Load the starter content (videos, music, Quran verses)

The "For you" feed is empty until content is added. From `hercare_backend`:

```powershell
# 1) Check every video still exists on YouTube (changes nothing):
node -r dotenv/config scripts/content-import.js --file content-catalog/hercare-starter-v1.json
# 2) Load the 38 items as drafts:
node -r dotenv/config scripts/content-import.js --file content-catalog/hercare-starter-v1.json --db --apply
```

Drafts are only shown to mothers after an admin approves them. To create an admin:

1. Register a normal account in the app.
2. Make it an admin (replace the phone number), in `psql` connected to `hercare_db`:
   ```sql
   UPDATE users SET role = 'admin', onboarding_complete = TRUE WHERE phone = '03001234567';
   ```
3. Sign in as that account → **Content catalog → Drafts** → watch each item → **Approve & publish selected**.

## 7. Optional: live YouTube search

1. In Google Cloud Console: create a project → enable **YouTube Data API v3** → **Credentials → Create
   credentials → API key** → restrict it to YouTube Data API v3.
2. In `.env`: `YOUTUBE_API_KEY=` your key and `CONTENT_LIVE_SEARCH=on`. Restart the API.
3. Fill the trusted-channel library once (it then refreshes itself daily):
   ```powershell
   node scripts/content-live-refresh.js --force
   ```

Trusted channels and blocked videos are in `hercare_backend/content-catalog/live-sources.json`.

## 8. Optional: smarter Hum-Raaz replies with Google Gemini

Without this, Hum-Raaz uses its private built-in engine, which works fully offline from Google.

1. Open <https://aistudio.google.com/apikey>, sign in with **your own** Google account and click
   **Create API key**. Never share the key in chats, screenshots or zips.
2. In `hercare_backend/.env`:
   - `GEMINI_API_KEY=` your key
   - `GEMINI_DATA_TIER=free`
   - `GEMINI_TEST_PHONES=` the phone numbers of **your own test accounts**, comma-separated
   - `CHATBOT_GEMINI=on`

   Restart the API.
3. In the app, sign in as one of those test accounts (must be 18 or older) → **Hum-Raaz** →
   **Conversation & privacy** → turn on **Smarter replies with Google Gemini** → **I agree**.

> **Free tier = testing only.** Google may use free-tier messages to improve its products, and human
> reviewers may read them. Only type made-up test conversations. Before real mothers use it, add
> prepaid billing to the Google project and set `GEMINI_DATA_TIER=paid`. Google does not train on
> paid-tier data, and every adult mother can then opt in.

Safety messages are never sent to Gemini; they always get HerCare's own crisis guidance. If Gemini is
slow, fails or gives an unsuitable reply, the app falls back to the built-in engine.

## 9. Optional services

| Feature | What to set up |
|---|---|
| Push notifications | Your own Firebase project, `google-services.json`, `FIREBASE_*` and `GOOGLE_APPLICATION_CREDENTIALS` in `.env` (see `FIREBASE_PUSH_SETUP.md`) |
| Voice journal audio storage | Your own AWS S3 bucket and `AWS_*` / `JOURNAL_AUDIO_BUCKET` in `.env` |
| Live YouTube search | Step 7 |
| Gemini replies in Hum-Raaz | Step 8 |

## 10. Check everything works

```powershell
cd hercare_backend; npm run lint; npm test       # backend
cd ..\hercare_flutter; flutter test               # app
cd ..\hercare_ml; .\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt; .\.venv\Scripts\python.exe -m pytest
```

Some backend database tests are opt-in (see README → "5. Run tests"). Run them only against a test
database. Two of them (voice and transcription) upload test audio to the S3 bucket configured in `.env`.

## More documentation

- `README.md` — base setup and project layout
- `M9_IMPLEMENTATION_AND_DEPLOYMENT.md` — breathing, meditation and session monitoring
- `M11_IMPLEMENTATION_AND_DEPLOYMENT.md` — content recommendations, catalogue and live search
- `HUM_RAAZ_IMPLEMENTATION_AND_MODEL_CARD.md` — Hum-Raaz chatbot, including the Gemini option
- `FILE_INDEX.md` — what every file does
