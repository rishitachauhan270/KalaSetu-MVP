# KalaSetu (ArtisanX)

KalaSetu is a Hindi-first, voice-first marketplace for Indian artisans. Artisans
list handmade products by speaking in Hindi; AI writes the listing and helps
price it; customers browse, search and buy. It is a **Flutter** app
(`lib/`) with a **FastAPI + PostgreSQL** backend (`Backend/`), run locally with
Docker Compose.

> Status: working development build, transferred for continued development.
> See **Known limitations** for features that are UI-only demos.

---

## Repository layout

| Path | What it is |
|---|---|
| `lib/` | Flutter app source (artisan + customer UI, Hindi strings/narration, services) |
| `test/` | Flutter unit/widget tests |
| `android/`, `ios/`, `web/`, `windows/`, `linux/`, `macos/` | Flutter platform projects (Android is the tested target) |
| `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml` | Flutter dependencies and lints |
| `Backend/app/` | FastAPI application (`main.py`, `routes/`, `services/`, `models.py`, `schemas.py`, `data/`) |
| `Backend/app/requirements.txt` | Python dependencies |
| `Backend/app/data/government_schemes.json` | Local government-scheme knowledge base used by KalaSathi |
| `Backend/app/schema_upgrades.py` | Minimal additive column upgrades applied at startup (no migration framework) |
| `Backend/test_*.py` | Backend tests (plain Python scripts) |
| `Backend/scripts/reindex_search.py` | One-off semantic-search index backfill |
| `Backend/.env.example` | Template for `Backend/.env` (copy and fill in — **never commit `.env`**) |
| `Backend/API_KEYS_GUIDE.md` | How to obtain the external API keys |
| `Dockerfile`, `docker-compose.yml` | Backend image + `postgres` and `backend` services |
| `start_android_device.bat`, `start_backend.bat`, `start_all.bat`, `start_web.bat` | Windows helper scripts (read the warnings below first) |

`AI integrations` (root) is an older integrations overview note. `Frontend` and
the root `main.dart` are empty placeholder files (the app entry point is
`lib/main.dart`).

---

## Versions

| Tool | Version |
|---|---|
| Flutter | 3.47.5 (stable) — Dart SDK constraint `^3.13.3` in `pubspec.yaml` |
| Python (Docker image) | 3.12 (`python:3.12-slim` in `Dockerfile`) |
| PostgreSQL (Docker) | 16 (`postgres:16`) |
| Android | `applicationId com.example.artisanx`; min/target/compile SDK from Flutter defaults |

Backend tests were also run locally with Python 3.14.

---

## Environment variables (`Backend/.env`)

Copy the template and fill in your own keys:

```bash
cp Backend/.env.example Backend/.env
```

| Variable | Needed for |
|---|---|
| `GROQ_API_KEY` | **Required.** Primary LLM: Create with AI catalogue + pricing, KalaSathi assistant |
| `GROQ_MODEL` | Optional (default `openai/gpt-oss-120b`) |
| `GEMINI_API_KEY` | **Required.** Groq fallback for catalogue/pricing, semantic-search embeddings, older Gemini features |
| `GEMINI_MODEL` | Gemini model for the fallback (e.g. `gemini-3.8-flash`; must be available to your key) |
| `BHASHINI_USER_ID`, `BHASHINI_API_KEY`, `BHASHINI_INFERENCE_API_KEY`, `BHASHINI_LANG_DETECTION_SERVICE_ID` | Hindi speech-to-text, translation, language detection |
| `SECRET_KEY`, `ALGORITHM`, `ACCESS_TOKEN_EXPIRE_MINUTES` | JWT login tokens |
| `DATABASE_URL` | Only for running without Docker (SQLite or local Postgres). Docker Compose **overrides** it. |
| `GOOGLE_CLOUD_VISION_API_KEY`, `RAZORPAY_*`, `FAST2SMS_API_KEY`, `TWILIO_*` | Optional integrations |
| `DEFAULT_LABOUR_RATE_PER_HOUR` (180), `DEFAULT_MARGIN_PERCENT` (20), `B2B_BULK_DISCOUNT_PERCENT` (10) | Optional pricing settings |

---

## Running the backend

### With Docker (the setup used during development)

```bash
docker compose up -d
```

This starts `kalasetu_postgres` (data in the named volume `postgres_data`)
and `kalasetu_backend` on `http://127.0.0.1:8000`. Tables are created at
startup (`create_all` + `schema_upgrades.py`). Health check:

```bash
curl http://127.0.0.1:8000/api/health
```

After changing **backend source code**, rebuild the image:
`docker compose up -d --build backend` — but read the warnings below first.

### Without Docker

```bash
cd Backend
pip install -r app/requirements.txt
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000 --reload
```

(`start_backend.bat` does the same.) If PostgreSQL is not reachable, the
backend falls back to a local SQLite file (`kalasetu.db`).

### Optional: rebuild the semantic-search index

```bash
python scripts/reindex_search.py --dry-run   # report only
python scripts/reindex_search.py             # index what needs it (uses Gemini)
```

---

## ⚠️ Important warnings — Docker, uploads and the AI model cache

* **The backend container has no volumes for runtime data.** Uploaded images
  (`/app/uploads`) and the background-removal model cache
  (`/root/.rembg/models/u2net/u2net.onnx`, ~176 MB, downloaded on the first
  image enhancement) live **inside the container**. Recreating the container
  (`--build`, `--force-recreate`, `down`, or Compose detecting a config change)
  **deletes them**. Only the PostgreSQL volume survives.
* **Compose recreates the backend whenever `Backend/.env` changed** since the
  container was created (env values are copied in only at creation; a
  `docker restart` does **not** reload them). `start_android_device.bat`
  runs `docker compose up -d`, so after an `.env` change it recreates the
  backend. Back up `/app/uploads` and `/root/.rembg` first
  (`docker cp kalasetu_backend:/app/uploads ./backup_uploads`).
* After a recreate, the first image enhancement re-downloads `u2net.onnx` and
  blocks the backend for ~2 minutes; warm it up once before a demo.
* **Recommended next step:** add Docker volumes for `/app/uploads` and
  `/root/.rembg` in `docker-compose.yml` so this data persists.
* Uploaded images and the model are **runtime data, not source** — they are
  not in this repository. A new developer starts with an empty `uploads/`
  (products created on that machine get their own images); the model is
  downloaded automatically by `rembg` on first use.

---

## Running the Flutter app

```bash
flutter pub get
```

### How the app reaches the backend (`lib/services/api_service.dart`)

* Android **emulator** (default): `http://10.0.2.2:8000/api`
* Android **physical phone over USB**: build with
  `--dart-define=USE_ADB_REVERSE=true` (→ `http://127.0.0.1:8000/api`) and
  forward the port:

```bash
adb -s <DEVICE_ID> reverse tcp:8000 tcp:8000
flutter run -d <DEVICE_ID> --dart-define=USE_ADB_REVERSE=true
```

  The reverse tunnel disappears when the phone disconnects or the adb server
  restarts (the app then shows connection errors) — run the `adb reverse`
  command again.
* iOS simulator / desktop / web: `http://127.0.0.1:8000/api`

`start_android_device.bat <DEVICE_ID>` automates `docker compose up -d`,
the health wait, `adb reverse` and `flutter run` (see the Docker warning above).

### Android configuration

`AndroidManifest.xml` declares `INTERNET` and `RECORD_AUDIO` and enables
`usesCleartextTraffic` (the local backend is plain HTTP). Camera capture uses
`image_picker`. `android/local.properties` is machine-specific and not committed.

---

## Running tests

```bash
flutter test           # Flutter: 233 tests
flutter analyze        # baseline: 0 errors, 2 warnings, 25 infos (pre-existing)
```

Backend tests are standalone scripts (run from `Backend/` with the
requirements installed; they use fakes/in-memory SQLite, no network or keys):

```bash
cd Backend
python test_pricing_flow.py      # each script prints PASSED/FAILED and a summary
```

### Baseline at hand-over

| Suite | Result |
|---|---|
| `flutter test` | **233 passed** |
| `flutter analyze` | 0 errors · 2 warnings (`ai_product_upload_screen.dart`: unused `_labourTimeHours`, unused `_generateProductWithAi`) · 25 infos (deprecations/lints) |
| Backend (19 scripts) | **453 passed**, plus `test_order_customer_name.py` passing (own runner) |
| `Backend/test_b2b_http_smoke.py` | Not run: needs its own throwaway SQLite server (see its header) |
| `Backend/test_integration.py` | **Known failure, unrelated:** outdated — logs in without the `role` field the auth API now requires |

---

## Implemented features

**Artisan side (Hindi-first)**
* **Voice onboarding** — first screen is a centred microphone; speaking Hindi
  switches the app to Hindi (`hindi_onboarding_screen.dart`). Hindi/English UI
  strings in `lib/l10n/`.
* **Hindi narration** — speaker buttons read each artisan screen aloud
  (`artisan_narration.dart`): login, मेरी कार्यशाला dashboard, Create with AI.
* **Login / ID** — role choice (कारीगर / ग्राहक); the ID/Aadhaar camera icon opens
  the device camera directly and runs the existing upload/verification flow.
* **Create with AI (AI से बनाएँ)** — camera photo → background removal/image
  enhancement (`rembg`/u2net) → speak the product details → Bhashini ASR →
  AI catalogue (Hindi title, description, materials, category, origin,
  keywords) → voice pricing Q&A.
* **Pricing** — deterministic engine (`pricing_service.py`): material cost +
  labour hours × ₹180 + other cost, +20% fair margin, validated AI market
  range (capped at 1.5×). Spoken answers are parsed deterministically
  (`cost_answer_parser.py`, e.g. "शून्य" → ₹0); unreadable answers are re-asked.
  If the AI is unavailable mid-conversation, already-parsed answers are kept
  and the **last AI market estimate is carried forward**.
* **AI providers** — Groq is primary; **Gemini is the automatic fallback** for
  catalogue/pricing on Groq HTTP 429, 5xx or timeouts (`gemini_fallback.py`),
  with the same prompt/schema so responses are identical in shape.
* **B2B / bulk selling** — voice setup of available quantity, minimum order,
  production days and bulk price after the listing; saved as a separate
  listing and shown to customers as the "Bulk / Wholesale Available" card.
* **KalaSathi AI assistant** — Hindi voice assistant (Groq). Government-scheme
  questions are answered only from `government_schemes.json` (5 schemes,
  official sources cited in the file); other current-information questions
  can use live web research.
* **Dashboard** — products, orders, earnings and recent orders.

**Customer side**
* Product browsing and details, cart/checkout, likes.
* **Semantic search** — Gemini embeddings + cosine ranking with price filters
  and a keyword fallback (`product_search_service.py`).
* B2B card on products with an active listing (hidden if the bulk price is
  above retail).

## Known limitations (UI-only / demo features)

* **Offline queue** ("ऑफलाइन में सहेजे गए उत्पाद" on the dashboard) — static demo
  data; no offline storage or sync.
* **Multi-platform publishing** ("Publish करें": Amazon/ONDC/Flipkart/Meesho) —
  selection UI only; nothing is published.
* **WhatsApp contact** on product details — UI only; no number, does not open WhatsApp.
* **Geotag** ("मेरा स्थान जोड़ें" → "Jaipur, Rajasthan" → "Crafted in …") — fixed
  demo value kept in memory for the current app session; no GPS, not saved.
* **Bulk ordering** — customers see the B2B card, but ordering in bulk is
  marked "coming soon".
* **ID verification** — the scan flow uses a fixed demo document ID.
* Groq/Gemini free tiers rate-limit quickly; pricing degrades gracefully but
  AI text/market estimates may be missing on rate-limited turns.
* No database migration framework — `schema_upgrades.py` only adds columns.
