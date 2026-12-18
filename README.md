# GameDrop

**A free-to-keep PC game giveaway tracker for Android — works standalone.**

> **Current release: [v1.0.1](https://github.com/prr006/GameDrop/releases/tag/v1.0.1)** —
> the app retrieves real giveaways directly from the Epic Games Store,
> Steam and GOG on its own: no Supabase, no Firebase, no login, no server
> of yours required. Cloud features (cross-device sync, push) remain
> optional add-ons.

GameDrop automatically discovers limited-time free-to-keep PC games on the
**Epic Games Store**, **Steam** and **GOG** (with **GG.deals** as an extra
discovery source) and sends push notifications to your phone. Tapping a
notification opens the official store page — claiming is always done by
you, on the official store. GameDrop never signs in to accounts and never
claims games automatically.

---

## v1.0.1 — giveaway feed fix (root causes found and fixed)

v1.0.0 installed and launched but showed an empty dashboard. The failure
was real, and reproduced at three layers. What was wrong and what changed:

| # | Root cause (confirmed) | Fix |
| --- | --- | --- |
| 1 | Epic claim URLs were built only from `productSlug`/`urlSlug` — modern payloads leave both null (slugs live in `offerMappings`/`catalogNs.mappings`, and live payloads even send `productSlug: []`), so every Epic offer had an empty claim URL and was silently dropped | Slug resolution walks all four fields and only accepts real non-empty strings |
| 2 | Per-source HTTP/parse errors were swallowed (`catch (_) {}`), so any network or payload problem looked identical to "no giveaways" | Every source reports OK/failed with a reason ("network unreachable", "timed out", "response could not be parsed", "store unavailable (HTTP n)") and the dashboard shows labelled errors with Retry |
| 3 | There was no direct Steam adapter at all (Steam data only existed in the optional cloud feed) | Direct Steam discovery (search + specials) with per-candidate `appdetails` verification |
| 4 | A failed scan wiped the locally cached offers | Cache is preserved when live sources fail; the dashboard loads cache first, then refreshes |
| 5 | No manual refresh; empty state conflated "checked, none qualifying" with failures | Refresh button in the dashboard header; four distinct empty states (scanning / none qualifying / filtered / stores unreachable) |

**Live verification (CI run 50224807032, 2026-12-17 — real HTTP traffic from
the GitHub runner through the production parsers):**

```
RAW epic: HTTP 200, 2 elements
RAW epic element: "My Time at Sandrock" resolvedSlug="my-time-at-sandrock" …
                 windows= [active 2026-12-17T16:00Z..2026-12-18T16:00Z disc=0]
RAW epic element: "Mystery Game 3 - Holiday Sale 2026" … [upcoming …]
RAW steam-search: HTTP 200, 4 items (current {name, logo} vintage parsed)
RAW steam-featured: HTTP 200, 10 specials, 0 at 100%
RAW gog-free: HTTP 200, 0 products (filter answered; nothing free right now)
SCAN Epic Games Store: OK (2 qualifying)   ← claimable NOW at scan time
SCAN Steam: OK (0 qualifying)              ← checked, no 100%-off promos live
SCAN GOG: OK (0 qualifying)                ← checked, no free games live
SCAN RESULT: 2 qualifying giveaway(s)
```

The same probe (`app/test/live_probe_test.dart`, gated behind `LIVE_PROBE=1`)
runs on every CI push — direct scanning is verified against the live stores,
not asserted from unit tests. Two live-shape discoveries it forced into the
parsers: Epic zeroes `price.totalPrice.originalPrice` while a promo window
is open (so price cannot separate free-to-play there), and Steam search now
returns structured `items` (with appids only inside the logo URL) instead
of `results_html`.

**Honest limitations**

- **GG.deals is not queried by the app** — it has no public API and its
  terms restrict automated access. The optional Python backend adapter for
  it remains opt-in and default-off.
- **Steam/GOG offers have no official end date** — the app shows them as
  *unconfirmed* and never invents deadlines; stale entries stay until the
  next successful refresh removes/keeps them by store evidence.
- **Epic "Mystery Game" placeholders** (title not yet revealed, no price,
  window in `upcomingPromotionalOffers`) appear under *Upcoming* and become
  claimable after the reveal.
- **Free-to-play exclusion** is enforced where free listings include F2P
  titles (Steam `is_free`, GOG always-free filter via `isFree`/`baseAmount`);
  Epic's `freeGamesPromotions` only carries promotional campaigns, so its
  strictness comes from the 100%-discount rule, name-hint bans (demo/trial/
  free weekend/playtest/beta) and the DLC rules.
- **`engine-check.yml` cron can only run after this branch is merged to
  `main`** (GitHub does not schedule workflows from non-default branches) —
  its dry-run capability is already covered by the CI live probe above.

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
| `app/test/` (flutter_test) | Model JSON, formatting, direct store scanning against realistic Epic/Steam/GOG payload fixtures (incl. live-shape regressions), repository merge/cache/partial-failure semantics, dashboard (filters, search, countdowns, refresh, error banners, 4 empty states), details (claim button, unconfirmed dates), notification flow (history, dedupe, deep-link, permissions), golden screenshots, and a gated live-network probe |

Latest CI results (GitHub Actions run 50224807032; release run 50225768336):

- Backend: **97 tests passed**, 85% line coverage, all modules byte-compiled.
- App: `flutter analyze` clean; **70 tests** (69 passed + 1 CI-only live
  network probe, skipped locally): direct store parsing (11), repository
  (13), dashboard (12), models (8), formatting (12), details (4),
  notifications (4), golden screenshots (5).
- **Live store probe passed**: Epic/Steam/GOG endpoints answered and the
  production parsers returned 2 qualifying giveaways at scan time (evidence
  above).

Tests that require live credentials (real Supabase project, real FCM
project) are not silently skipped — they run against the REST/HTTP
interfaces with recorded fixtures, and the exact remaining live steps are
documented above.

## Release APK

- **Download:** <https://github.com/prr006/GameDrop/releases/download/v1.0.1/app-release.apk>
  (all assets: <https://github.com/prr006/GameDrop/releases/tag/v1.0.1>)
- **Package name:** `com.gamedrop.app`
- **Version:** 1.0.1 (versionCode 2)
- **Size:** 56,028,659 bytes (53 MiB)
- **SHA-256:** `f3b307cfeb0e6b2a5ed344a43744e9fb5d51b034527c8a6d4a57556cc58418c4`
  (also in [`SHA256SUMS.txt`](https://github.com/prr006/GameDrop/releases/download/v1.0.1/SHA256SUMS.txt)
  on the release; taken from release run 50225768336 annotations).
  v1.0.0 (previous): 55,864,543 bytes,
  `7a22e2aa80ea14379119b0b7155214d5986a5a7abbbee9c5bbb4d2995c78365d`.

The release APK is signed with the debug certificate so it can be
sideloaded for evaluation. For Play Store distribution, add your own
keystore (`android/app/build.gradle` has the TODO marker).

## What is operational today

| Part | State |
| --- | --- |
| Flutter app (all screens, claim hand-off, history, notification log, per-store prefs) | **Working** — built and tested end-to-end in CI, shipped as the release APK above |
| **Direct giveaway scanning in the app (Epic/Steam/GOG, no cloud, no login)** | **Working and live-verified** — CI probe run 50224807032 parsed 2 qualifying Epic giveaways from real store responses; Steam/GOG answered and were checked (0 qualifying at that moment); per-store failures surface as labelled errors |
| Python giveaway engine (Epic/Steam/GOG/GG.deals ingest, qualification, verification, dedupe, CLI) | **Working** — 97 pytest cases green (85% coverage), dry-run CLI verified against the live GitHub runner |
| Scheduled GitHub Actions (`engine-check.yml` every 6 h) | **Dormant until merged to `main`** (GitHub ignores schedules on non-default branches); its live-scan capability is proven by the CI live probe, which runs on every push |
| Supabase PostgreSQL + REST feed | **Optional** — not provisioned; the app is fully useful without it (direct scanning above). Migrations and code are ready (see above) |
| Firebase Cloud Messaging push | **Optional** — not provisioned; dispatch code, topic model and in-app subscription are ready. Without it the app uses an explicit local "disabled" service and never fakes notifications |
| Live notifications to a phone | Optional (needs the two rows above); the in-app notification history/dedupe already works locally with simulated messages |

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
| ![Dashboard](https://github.com/prr006/GameDrop/releases/download/v1.0.1/dashboard.png) | ![Details](https://github.com/prr006/GameDrop/releases/download/v1.0.1/details.png) | ![History](https://github.com/prr006/GameDrop/releases/download/v1.0.1/history.png) |

| Notifications | Settings |
| --- | --- |
| ![Notifications](https://github.com/prr006/GameDrop/releases/download/v1.0.1/notifications.png) | ![Settings](https://github.com/prr006/GameDrop/releases/download/v1.0.1/settings.png) |
