# GameDrop

**A cloud-powered free-to-keep PC game giveaway tracker for Android.**

GameDrop automatically discovers limited-time free-to-keep PC games on the
**Epic Games Store**, **Steam** and **GOG** (with **GG.deals** as an extra
discovery source) and sends push notifications to your phone. Tapping a
notification opens the official store page — claiming is always done by
you, on the official store. GameDrop never signs in to accounts and never
claims games automatically.

---

## Contents

| Path | What it is |
| --- | --- |
| [`app/`](app/) | Flutter (Material 3, dark theme) Android application |
| [`backend/`](backend/) | Python cloud giveaway engine (adapters, qualification, verification, Supabase, FCM) |
| [`backend/migrations/`](backend/migrations/) | Supabase PostgreSQL schema + RLS |
| [`.github/workflows/`](.github/workflows/) | CI, scheduled engine checks, release pipeline |
| [`.env.example`](.env.example) | Backend configuration template (no secrets in git) |

## Feature overview

- **Home dashboard** — active giveaways, newly discovered games, upcoming
  offers, store filter chips, search, live offer countdowns.
- **Game details** — cover art, store, offer window (never invented —
  unknown end dates are shown as *unconfirmed*), verification status and a
  **Claim** button that opens the official store page.
- **Notifications** — alerts for newly discovered, verified offers;
  duplicate suppression; per-store notification preferences; correct
  Android 13+ notification-permission handling; tapping a notification
  opens the official claim URL.
- **History** — previously discovered games, expired giveaways and
  notification history.
- **Qualification rules** — only full games that can be permanently added
  to an account for free. Free-to-play games, demos, trials, free weekends,
  ordinary discounts, subscription-only games, DLC/add-ons and expired
  offers are excluded. Every offer is cross-checked against official store
  information before it appears as active.

## Architecture

```
┌────────────────────────────┐        ┌───────────────────────────────┐
│  GitHub Actions (cron)     │        │  Flutter app (Android)        │
│  backend/gamedrop_engine   │        │  ┌─────────────────────────┐  │
│  ┌──────────┐ ┌─────────┐  │        │  │ Dashboard / Details /   │  │
│  │ Adapters │→│ Qualify │  │        │  │ History / Notifications │  │
│  │ epic     │ │ verify  │  │        │  └───────────┬─────────────┘  │
│  │ steam    │ │ dedupe  │  │        │              │                │
│  │ gog      │ └────┬────┘  │        │   Local cache + notification  │
│  │ ggdeals  │      │       │        │   history (shared_prefs)      │
│  └──────────┘      ▼       │        └──────────────┬────────────────┘
│              Supabase DB ──┼────── REST ───────────┘
│                     │      │
│                     ▼      │
│              FCM HTTP v1 ──┼──── push ─────────────► phone
└────────────────────────────┘
```

The app works **without any backend** too: when no Supabase project is
configured it scans the official public store APIs directly (Epic
free-games promotions and GOG free titles) and clearly labels the data
source. Nothing mock is ever presented as live data.

## Repository setup

### 1. Backend

```bash
cd backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
python -m pytest tests/ -v          # unit + integration tests (HTTP mocked)
```

Run one discovery cycle (dry run — fetch/qualify/verify only):

```bash
python -m gamedrop_engine run --dry-run --json-report run_report.json
```

Configuration is environment-driven — copy `.env.example` to `.env`
(never committed) and fill in real values. `python -m gamedrop_engine run`
persists to Supabase and dispatches FCM only when credentials are present;
without them it degrades to dry-run behaviour and says so in the logs.

### 2. Supabase database

1. Create a free project at [supabase.com](https://supabase.com).
2. Open **SQL Editor** and apply, in order:
   `backend/migrations/0001_init.sql`, `0002_rls.sql`, `0003_views.sql`
   (or `supabase db push` with the Supabase CLI).
3. Copy the **Project URL**, **anon key** (goes into the app) and
   **service-role key** (backend only) into `.env` / GitHub secrets.

Schema: `offers` (deduped giveaways), `devices`, `notification_preferences`,
`notifications_log` (unique `dedupe_key` prevents duplicate pushes),
`engine_runs` (execution history + failures).

### 3. Firebase Cloud Messaging

1. Create a free Firebase project, add an Android app with package name
   `com.gamedrop.app`, and download the service-account JSON
   (Project settings → Service accounts → *Generate new private key*) for
   the backend.
2. Backend: `FCM_PROJECT_ID` + `FCM_SERVICE_ACCOUNT_JSON` in `.env`.
3. App: build with `--dart-define=FCM_PROJECT_ID=... --dart-define=FCM_API_KEY=...
   --dart-define=FCM_APP_ID=... --dart-define=FCM_SENDER_ID=...`
   (values from *Your apps → SDK setup and configuration*). No
   `google-services.json` is required; Firebase is initialised from the
   build-time values.

Messages are sent to topics `offers-all` and `offers-<store>`; the app
subscribes/unsubscribes per store according to the in-app preferences.

### 4. Flutter app

```bash
cd app
flutter create --platforms=android --org com.gamedrop --project-name gamedrop /tmp/bootstrap
cp /tmp/bootstrap/android/gradlew /tmp/bootstrap/android/gradlew.bat android/
cp /tmp/bootstrap/android/gradle/wrapper/gradle-wrapper.jar android/gradle/wrapper/
flutter pub get
flutter analyze
flutter test                       # unit + widget tests
flutter test --update-goldens test/screenshots   # regenerate screenshots
flutter build apk --release        # → build/app/outputs/flutter-apk/app-release.apk
```

The `flutter create` step only fills in the Gradle wrapper binaries that
git intentionally does not store; it does not touch any existing file.

Build-time configuration (all optional — the app degrades honestly):

| `--dart-define` | Purpose |
| --- | --- |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | GameDrop cloud feed (else direct store scan) |
| `FCM_PROJECT_ID`, `FCM_API_KEY`, `FCM_APP_ID`, `FCM_SENDER_ID` | Push notifications (else disabled, clearly labelled) |

### 5. Scheduled cloud checks (GitHub Actions)

`backend/migrations` applied and secrets configured
(`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`,
`FCM_PROJECT_ID`, `FCM_SERVICE_ACCOUNT_JSON`), the
**Giveaway engine check** workflow (`engine-check.yml`) runs every 6 hours
via GitHub cron — no always-running server, all free tier. Each run:

1. fetches Epic / Steam / GOG / GG.deals with per-source retries & timeouts,
2. normalizes and qualifies candidates (free-to-keep rules),
3. verifies them against official store endpoints,
4. deduplicates (store-id and normalized-title keys),
5. upserts into Supabase and expires closed offers,
6. dispatches FCM notifications for **new, verified** offers only,
7. records the run in `engine_runs` and uploads a JSON run report.

Without secrets the workflow still runs the engine in **dry-run** mode
against the live store APIs, so the discovery pipeline stays verified.

## Testing

| Suite | What it covers |
| --- | --- |
| `backend/tests/` (pytest) | Qualification rules, all four source adapters (fixtures), verification verdicts, dedupe/merge, engine pipeline incl. duplicate-notification prevention, Supabase REST layer, FCM dispatch, config redaction, migration sanity |
| `app/test/` (flutter_test) | Model JSON, formatting, repository merge/cache, dashboard (filters, search, countdowns), details (claim button, unconfirmed dates), notification flow (history, dedupe, deep-link, permissions), golden screenshots |

Latest CI results (GitHub Actions, run 50194449817 (tests) and 50199416613 (release)):

- Backend: **97 tests passed**, 85% line coverage, all modules byte-compiled.
- App: `flutter analyze` clean; **50 tests passed** (models, formatting,
  repository, dashboard, details, notifications, 5 golden screenshots);
  release APK built and verified (manifest + classes.dex + aapt badging).

Tests that require live credentials (real Supabase project, real FCM
project) are not silently skipped — they run against the REST/HTTP
interfaces with recorded fixtures, and the exact remaining live steps are
documented above.

## Release APK

- **Download:** <https://github.com/prr006/GameDrop/releases/download/v1.0.0/app-release.apk>
  (all assets: <https://github.com/prr006/GameDrop/releases/tag/v1.0.0>)
- **Package name:** `com.gamedrop.app`
- **Version:** 1.0.0 (versionCode 1)
- **Size:** 55,864,543 bytes (53 MiB)
- **SHA-256:** `7a22e2aa80ea14379119b0b7155214d5986a5a7abbbee9c5bbb4d2995c78365d`
  (also in [`SHA256SUMS.txt`](https://github.com/prr006/GameDrop/releases/download/v1.0.0/SHA256SUMS.txt)
  on the release)

The release APK is signed with the debug certificate so it can be
sideloaded for evaluation. For Play Store distribution, add your own
keystore (`android/app/build.gradle` has the TODO marker).

## What is operational today

| Part | State |
| --- | --- |
| Flutter app (all screens, claim hand-off, history, notification log, per-store prefs) | **Working** — built and tested end-to-end in CI, shipped as the release APK above |
| Python giveaway engine (Epic/Steam/GOG/GG.deals ingest, qualification, verification, dedupe, CLI) | **Working** — 97 pytest cases green (85% coverage), dry-run CLI verified against the live GitHub runner |
| Scheduled GitHub Actions (`engine-check.yml` every 6 h) | **Working in dry-run** against the live store APIs; switches to live Supabase/FCM writes once the repo secrets below are set |
| Supabase PostgreSQL + REST feed | **Not yet provisioned** — migrations and code are ready (see above); needs a real project + secrets |
| Firebase Cloud Messaging push | **Not yet provisioned** — dispatch code, topic model and in-app subscription are ready; needs a real Firebase project + secrets |
| Live notifications to a phone | Depends on the two rows above; the in-app notification history/dedupe already works locally with simulated messages |

## Security notes

- No secrets are committed. `.env`, keystores and service-account JSONs
  are git-ignored; `.env.example` documents every variable.
- The Supabase **service-role key** and the FCM **service-account key**
  stay on the backend. The app only ever sees the anon key and public FCM
  client identifiers (both safe to ship).
- RLS policies expose only read access to offers/notification history and
  device registration; writes to `offers` go through the service role.

## Screenshots

Captured from the app itself (widget-rendered golden tests):

Rendered by the app's golden tests and published on the release:

| Dashboard | Details | History |
| --- | --- | --- |
| ![Dashboard](https://github.com/prr006/GameDrop/releases/download/v1.0.0/dashboard.png) | ![Details](https://github.com/prr006/GameDrop/releases/download/v1.0.0/details.png) | ![History](https://github.com/prr006/GameDrop/releases/download/v1.0.0/history.png) |

| Notifications | Settings |
| --- | --- |
| ![Notifications](https://github.com/prr006/GameDrop/releases/download/v1.0.0/notifications.png) | ![Settings](https://github.com/prr006/GameDrop/releases/download/v1.0.0/settings.png) |
