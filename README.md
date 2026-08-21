# PressPilot

A production-grade Flutter client for [Frappe Press](https://github.com/frappe/press) /
[Frappe Cloud](https://frappecloud.com) — your sites, benches, deploys and
notifications, from your pocket.

Built against the Press API surface mapped in [docs/API_MAP.md](docs/API_MAP.md)
(every repository method cites the Python function it calls). The full build
specification lives in [SPEC.md](SPEC.md).

## Signing in

### Email + password (primary)

1. Open the app → **Sign in**.
2. **Choose server** — Frappe Cloud is pre-selected; just Continue.
3. Enter the **same email + password** you use on the Frappe Cloud dashboard.
4. If your account has two-factor auth, enter the 6-digit code from your
   authenticator app (it auto-submits).
5. If you belong to more than one team, pick the one to work in (you can
   switch anytime from the **Settings** page).

After sign-in a brief "Setting up your workspace" screen warms the main tabs'
data in the background so the first tap on each tab is instant.

Under the hood the app uses your password **once** to establish a session,
immediately exchanges it for an API key + secret (the same "Create secret"
the dashboard's Settings → API Access uses), stores only that token in
platform secure storage, and forgets the password. Note: the exchange
**resets any API secret you created earlier** on that server.

### Self-hosted Press

On the server step, tap **Advanced** and enter your Press URL
(e.g. `https://press.example.com`). The app validates it with
`/api/method/ping` and follows permanent redirects. HTTPS is required
(plain HTTP is allowed only for localhost/private IPs in debug builds).
Very old Press instances without the token-exchange endpoint fall back to
cookie-session mode automatically.

### API key fallback

Accounts that sign in with Google/GitHub (no password) can use
**Sign in with API key** on the login screen: create a key from the web
dashboard → Settings → API Access, then paste the key + secret.

## Building & running

Requirements: Flutter ≥ 3.44 (stable), Dart ≥ 3.12, Android SDK.

```bash
flutter pub get
dart run build_runner build          # codegen (freezed/riverpod)
flutter analyze                       # must be clean
flutter test                          # full suite
flutter run                           # debug on connected device/emulator
```

Release APK (direct device install):

```bash
flutter build apk --release --obfuscate --split-debug-info=./debug-info/
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Without an `android/key.properties`, release builds fall back to debug signing
— fine for direct installs. For **Play Store** distribution, create an upload
keystore, copy `android/key.properties.example` → `android/key.properties`, and
build an App Bundle:

```bash
flutter build appbundle --release   # → build/app/outputs/bundle/release/app-release.aab
```

Full step-by-step (keystore, versioning, Play Console checklist) is in
[PLAYSTORE.md](PLAYSTORE.md). Signing secrets (`key.properties`, `*.jks`) are
git-ignored and must never be committed.

## Navigation

A left drawer hosts the top-level destinations: Home, Sites, Benches, Servers,
Notifications, Billing, Partner, **Team** (members + roles) and **Settings**
(app preferences + account details). "The Tiny Apps Company" branding appears
in onboarding, the Settings → About block, and a slim strip at the bottom of
every page.

## Architecture

- **State:** Riverpod 3 with `riverpod_annotation` codegen; async reads are
  `AsyncValue`, flows (auth, deploy progress, site actions) are sealed state
  machines.
- **Layers (feature-first):** presentation → application (controllers) →
  domain (freezed models) → data (Dio repositories). See `lib/`.
- **Networking:** one Dio instance with token + `X-Press-Team` injection,
  manual 307/308 redirect handling (frappecloud.com permanently redirects),
  tagged-read retries with backoff, and a debug logger that redacts
  credentials — `usr`/`pwd`/OTP values never reach any log.
- **Offline:** connectivity banner, cached list snapshots with
  "last updated" labels, actions disabled while offline.
- **Polling instead of sockets:** 30s on detail screens (toggleable),
  10s on running jobs, 2s/10s during deploys — paused in background..
