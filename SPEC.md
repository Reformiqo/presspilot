# PressPilot — Flutter Client for Frappe Press / Frappe Cloud
## Build Specification for Claude Code — v2.0 (password login)

**Document version:** 2.0 · July 2026 — auth model changed from manual API-key entry to email + password login
**Audience:** Claude Code (autonomous implementation) + human reviewer
**Repo being consumed (not modified):** https://github.com/frappe/press.git

---

## 1. What we are building (read this first)

A production-quality, cross-platform **Flutter mobile app (Android + iOS)** that acts as a **client/companion app for Frappe Press** — the open-source cloud hosting platform that powers Frappe Cloud (frappecloud.com).

**Critical framing:** We are NOT re-implementing Press. Press is the backend. The Vue.js dashboard inside the repo (`/dashboard`) is the web client. Our Flutter app is a **mobile equivalent of that dashboard**, talking to the same whitelisted REST API endpoints that the Vue dashboard uses.

**Who uses it:** Any Frappe Cloud user OR any company running self-hosted Press. The user:
1. Confirms the server URL (default `https://frappecloud.com`, editable for self-hosted Press)
2. Signs in with their **email + password** (the same credentials they use on the Press dashboard), completing a 2FA step if their account requires it
3. Picks their team if they belong to more than one

No API keys are ever shown to the user. Anyone with Frappe Cloud credentials can be inside the app in under 60 seconds.

**Feasibility:** Yes, fully possible. Press exposes all dashboard functionality via `frappe.whitelist()`-decorated Python methods reachable at `POST/GET https://<server>/api/method/press.api.<module>.<method>`. Login, 2FA, and API-secret generation are all existing dashboard functions — we reuse them.

---

## 2. Mandatory Phase 0 — Repo research (do this before writing any Flutter code)

Claude Code MUST ground the API layer in the actual repo source, because Press evolves fast and endpoint signatures drift. Do the following:

```bash
git clone --depth 1 https://github.com/frappe/press.git /tmp/press
```

Then extract the API surface:

1. List every whitelisted endpoint:
   ```bash
   grep -rn "@frappe.whitelist" /tmp/press/press/api/ -A 3
   ```
   Key modules to inventory: `press/api/account.py`, `press/api/site.py`, `press/api/bench.py`, `press/api/billing.py`, `press/api/notifications.py`, `press/api/server.py`, `press/api/marketplace.py`, `press/api/client.py`.

2. **Auth-specific research (new in v2 — highest priority):** In `press/api/account.py` and the dashboard login pages (`/tmp/press/dashboard/src/`), identify and document:
   - The **password login endpoint** the dashboard calls (expected: a guest-allowed `press.api.account.login` or similar taking email + password). Record its exact request/response shape, including how invalid credentials and social-login-only accounts are signaled.
   - The **2FA/OTP challenge flow**: how the login response indicates 2FA is required, and which endpoint verifies the code.
   - The **API secret creation endpoint** behind Dashboard → Settings → API Access → "Create secret" (expected in `press/api/account.py`). Record request/response, and confirm whether creating a new secret invalidates the previous one.
   - How the Vue dashboard obtains and sends `X-Frappe-CSRF-Token` on cookie-authenticated POSTs (needed only for the fallback path in §5.4).

3. Study how the Vue dashboard reads data: look for `createResource`, `createListResource`, and calls to `press.api.client.get_list` / `get_doc` / `run_doc_method`. **The modern dashboard funnels most reads through `press.api.client.*` generic methods with a `doctype` parameter (e.g., doctype `Site`, `Release Group`, `Bench`, `Server`, `Press Notification`).** Mirror the exact params (doctype, fields, filters, order_by, limit) the dashboard sends.

4. Write your findings into `docs/API_MAP.md` inside the Flutter project **before** implementing repositories. Every repository method must cite the Python function or `client.get_list` call it maps to. If an endpoint you expected doesn't exist or requires different params, update the spec — do not guess.

5. Verify the token contract against docs: https://docs.frappe.io/cloud/api/authentication
   Confirmed contract as of this spec:
   - Header `Authorization: Token <api-key>:<api-secret>`
   - Header `X-Press-Team: <team>` (required because a user can belong to multiple teams)
   - Smoke-test endpoint: `GET /api/method/press.api.account.me` → returns `{ "message": { "user": ..., "team": ... } }`

---

## 3. Goals and non-goals

### Goals
1. A Frappe Cloud user can sign in with the same email + password they use on the web dashboard and see all their sites within 60 seconds of install.
2. The 6 most common "away from desk" jobs are fully supported: check site status, view recent activity/updates, trigger a backup, restart/activate/deactivate a site, deploy pending updates, read notifications.
3. Error-free feel: zero unhandled exceptions surfaced to the user; every screen has designed loading / empty / error / offline states.
4. Works identically against frappecloud.com and self-hosted Press instances (configurable base URL).
5. Crash-free sessions ≥ 99.5%; cold start to Sites list < 2.5s on a mid-range Android device.

### Non-goals (v1)
- **No billing payments** in-app (Apple/Google IAP policy risk when charging for external SaaS; view-only billing info is fine).
- **No server provisioning / new site creation wizard** in v1 (long multi-step flows; view + manage existing resources first). Site creation is P2.
- **No marketplace publishing tools.**
- **No socket.io realtime.** Use pull-to-refresh + smart polling (30s on detail screens while foregrounded). Realtime is P2.
- **No signup / account creation** in-app — users create their Frappe Cloud account on the web first.
- **No web/desktop targets.** Phone-first, tablet tolerable.

---

## 4. Personas

1. **Agency owner / non-developer manager** (primary): manages 10–50 client sites on Frappe Cloud; wants status visibility, update approvals, and backup assurance from their phone.
2. **DevOps-ish developer** (secondary): wants deploy status, failed job logs, bench/app versions, quick site restart.

---

## 5. Authentication & account model (P0 — get this perfect)

**Design: password login on the surface, token auth underneath.** The user experiences a plain email + password sign-in. Internally, the app uses the password **once** to establish a session, immediately exchanges that session for an API key + secret via the same endpoint the dashboard's "Create secret" button uses, stores only the token, and drops the session. Every subsequent request uses stateless token auth. This gives login-simple UX with none of the cookie/CSRF/session-expiry fragility on mobile — and the user's password is **never persisted anywhere**.

### 5.1 Flow
1. **Welcome screen** → "Sign in".
2. **Server URL step**: pre-filled `https://frappecloud.com`; "Advanced" reveals an editable field for self-hosted Press URLs. Validate by hitting `/api/method/ping` before proceeding.
3. **Login screen**: email + password fields (email keyboard type, password obscured with visibility toggle, paste-friendly, no autocorrect). "Sign in" button with in-flight state. Submit to the login endpoint identified in Phase 0.
   - **Success** → session established (capture `sid` cookie via a Dio cookie jar scoped to this flow only).
   - **2FA challenge** → push an OTP entry screen (6-digit code field, auto-submit on 6th digit, resend affordance if the API supports it) → verify via the 2FA endpoint.
   - **Invalid credentials** → inline friendly error ("Email or password is incorrect"), no dialog, no crash.
   - **Social-login-only account** (signed up with Google/GitHub, no password set) → detect from the error response; show guidance: "This account uses Google/GitHub sign-in. Set a password from the Frappe Cloud dashboard, or sign in with an API key instead." with a link to the fallback (5.3).
4. **Token exchange (immediately after session established):** call the API-secret creation endpoint from Phase 0. Store server URL + api key + api secret in `flutter_secure_storage` ONLY. Discard the session cookie and the password from memory. **Note:** if secret creation invalidates a previous secret, surface a one-time notice ("Signing in here resets any API secret you created earlier").
5. **Team selection:** call `press.api.account.me` / the teams endpoint. Multiple teams → team picker screen; one team → auto-select. Persist selected team; send as `X-Press-Team` on every request.
6. **Multi-account support (P1):** model stored credentials as a list of connection profiles from day one; v1 ships single-profile.

### 5.2 Auth plumbing
- A Dio interceptor injects `Authorization: Token <key>:<secret>` + `X-Press-Team` on every request after onboarding.
- 401/403 with a stored token → the secret was likely revoked/reset elsewhere. Surface "Your session is no longer valid — please sign in again" and route to the login screen with the server URL preserved. Do NOT attempt silent re-login (we don't have the password — by design).
- Team switching = update header + wipe all cached lists + refetch.
- **Logout** = call the secret revoke/delete endpoint if one exists (check in Phase 0) + wipe secure storage for that profile + clear in-memory caches.

### 5.3 Fallback: "Sign in with API key" (advanced)
Keep a small link on the login screen for users who prefer or need direct API key + secret entry (e.g., social-login-only accounts, restricted users). Fields: API key, API secret (obscured), with a "How do I get these?" bottom sheet (Dashboard → Settings → API Access). Validated via `press.api.account.me`. Both paths converge on identical stored state.

### 5.4 Fallback: cookie-session mode (older self-hosted Press only)
If the token-exchange endpoint doesn't exist on an old self-hosted instance (404), feature-detect and fall back to full cookie-session operation: Dio `CookieManager`, `X-Frappe-CSRF-Token` handling as documented in Phase 0, and re-login prompt on session expiry. This mode is best-effort and hidden from frappecloud.com users entirely.

### 5.5 Security notes specific to this model
- Password: used transiently in memory during login, never written to storage, logs, or crash reports.
- Stored artifacts: server URL, API key, API secret, team — `flutter_secure_storage` only (Keychain / EncryptedSharedPreferences).
- OTP codes are never logged; the OTP screen disables screenshots is NOT required (ops app), but the password field must have autofill hints set correctly (`AutofillHints.email`, `AutofillHints.password`) so platform password managers work — that's a UX win for "ease".

---

## 6. Screen inventory & functionality

Navigation: **bottom tab bar with 4 tabs** — Sites, Benches, Notifications, Account. Push navigation for detail; bottom sheets for actions; confirmation dialogs for destructive ops.

### 6.1 Onboarding / Auth stack
| Screen | Purpose | Key elements |
|---|---|---|
| Welcome | Brand + value prop | 1 screen only, "Sign in" CTA, no feature carousel |
| Server URL | Choose FC vs self-hosted | Prefilled URL, ping validation, error inline; most users tap straight through |
| Login | Email + password | Autofill-enabled fields, inline errors, "Sign in with API key" link, "Forgot password?" opens the web reset page via `url_launcher` |
| 2FA code | OTP challenge | 6-digit field, auto-submit, resend if supported |
| Team picker | Choose active team | List of teams with role if available |

### 6.2 Sites tab (the heart of the app)
**Sites list**
- Search-as-you-type (client-side filter over fetched list), status filter chips (Active / Inactive / Broken / Trial / Updating).
- Each row: site name (subdomain.frappe.cloud or custom domain), status pill with semantic color, plan label, region flag, bench/group name, "update available" badge when applicable.
- Pull-to-refresh; skeleton rows on first load; empty state ("No sites yet — create one from the web dashboard"); error state with Retry.
- Data source: whatever the dashboard uses to list sites (likely `press.api.client.get_list` with doctype `Site` — confirm fields in Phase 0).

**Site detail** (segmented tabs or scrollable sections)
1. **Overview**: status, plan, region, bench/version, custom domains, quick stats (daily usage/requests/CPU if the API exposes site analytics — check `press.api.site` and `press.api.analytics`).
2. **Actions** (bottom sheet from FAB or action bar):
   - Activate / Deactivate
   - Restart
   - Migrate (run `bench migrate`) — destructive-style confirm
   - Clear cache
   - Schedule/trigger backup (with "with files" toggle if supported)
   - Update site (when update available) — show changed apps before confirming
   - "Open in browser" (site URL) and "Login as Administrator" IF the repo exposes the magic-login endpoint (`press.api.site.login` or equivalent returning an sid/URL — verify; if fragile, ship P1)
3. **Backups**: list with timestamp, size, offsite badge; trigger new backup; download links open in browser.
4. **Activity / Jobs**: recent Agent Jobs with status (Success/Failure/Running), tap → job detail with step-level output logs (monospace, selectable).
5. **Apps**: installed apps with branch/version/commit.
6. **Domains**: list custom domains + DNS/TLS status. Add domain = P2.

### 6.3 Benches tab (Release Groups)
- List of release groups: title, version (v14/v15/Nightly), status, sites count, "Deploy pending" badge.
- Detail: apps with tracked branch + current hash, deploys history (each deploy → status + duration + logs), sites on this bench.
- Action: **Deploy** (Show diff of app updates → confirm → poll deploy status). This is the single most valuable dev action; make its progress screen excellent (step list with live states, auto-poll every 10s while running).

### 6.4 Notifications tab
- Press Notifications list (doctype `Press Notification`): update available, job failures, payment issues.
- Read/unread visual state, mark-as-read on open, "mark all read" if endpoint exists.
- Deep-link rows to relevant site/bench detail.

### 6.5 Account tab
- Profile card (user, team, role), team switcher, server URL display.
- Billing (read-only P1): current plan usage, unpaid invoices amount, past invoices list.
- App settings: theme (system/light/dark), polling on/off, haptics toggle.
- Security: "Sign out" (revokes secret if endpoint exists, wipes credentials); note explaining that the app holds a token, not your password.
- About: version, licenses, link to Press repo.

### 6.6 Global states (every screen, non-negotiable)
- **Loading:** skeleton screens (never bare spinners on lists).
- **Empty:** icon + one sentence + one CTA.
- **Error:** human message + technical detail collapsible + Retry. Map Frappe error payloads (`exc_type`, `_server_messages`) to friendly text.
- **Offline:** connectivity banner + cached data shown with "Last updated Xm ago" timestamp; actions disabled with explanation.

---

## 7. API integration rules

1. Base pattern: `POST https://<server>/api/method/<dotted.path>` with JSON body; Frappe wraps responses in `{"message": ...}` — unwrap centrally.
2. Parse `_server_messages` (a JSON-encoded list of JSON strings — yes, double-encoded) for user-facing errors; fall back to `exception`/HTTP status.
3. All list reads should mirror the dashboard's `press.api.client.get_list` contract where applicable: `{doctype, fields, filters, order_by, start, limit}`. Paginate at 20.
4. Timeouts: connect 10s, receive 20s. Retries: idempotent GETs retry ×2 with backoff; **never auto-retry mutating actions** (deploy, migrate, backup) — and never auto-retry login or OTP verification.
5. Poll cadence: 30s on site detail, 10s on running deploy/job screens, none on lists (pull-to-refresh only). Pause all polling when app is backgrounded.
6. Every mutating action returns optimistic UI only where safe (e.g., mark-notification-read); everything else shows explicit in-flight → success/failure with the server as the source of truth.
7. Log requests in debug builds only, with `Authorization`, cookies, passwords, and OTP codes redacted. `usr`/`pwd` fields must never appear in any log line.

---

## 8. Architecture (follow exactly)

- **Flutter stable (latest), Dart 3+, Material 3** (`useMaterial3: true`).
- **State management: Riverpod** (`flutter_riverpod` + `riverpod_annotation` codegen). Model every async read as `AsyncValue`; model action flows as sealed classes — no `isLoading`/`hasError` boolean soup.
- **Feature-first structure:**
  ```
  lib/
    core/        # dio client, interceptors, secure storage, error mapper, router, theme, l10n
    features/
      auth/      # data / domain / application / presentation (login, 2FA, token exchange, team)
      sites/
      benches/
      notifications/
      account/
    shared/      # reusable widgets: StatusPill, SkeletonList, EmptyState, ErrorState, ConfirmSheet
  ```
- **Layers:** presentation → application (Riverpod controllers) → domain (pure Dart entities + failure sealed classes) → data (Dio repositories + freezed DTOs). Domain imports no Flutter, no Dio.
- **Packages:** `dio`, `dio_cookie_manager` + `cookie_jar` (login flow + §5.4 fallback only), `flutter_riverpod`, `riverpod_annotation`, `freezed` + `json_serializable`, `go_router`, `flutter_secure_storage`, `connectivity_plus`, `intl`, `url_launcher`, `shimmer` (or hand-rolled skeletons), `mocktail` + `flutter_test` for tests. Verify latest versions on pub.dev at build time.
- **Dart style (non-negotiable):** `final` by default, `const` aggressively, no `!` unless a null is a programmer bug, no bare `catch`, `if (!context.mounted) return;` after every await that touches context, no `_buildFoo()` helpers — extract widget classes, `ListView.builder` for all lists, colors/typography only via `Theme.of(context)`.
- **Routing:** `go_router` with auth redirect guard (no stored token → onboarding stack). Support deep-link shape `/sites/:name`, `/benches/:name`, `/notifications` for notification taps later.

---

## 9. Design system ("great UI & UX", concretely)

**Direction:** calm, technical, trustworthy — an ops console, not a consumer toy. Think Linear/Vercel dashboard energy translated to Material 3.

- **Color:** `ColorScheme.fromSeed(seedColor: Color(0xFF3B82F6))` (Press-adjacent blue) with full light + dark themes. Semantic status tokens (never raw colors in widgets):
  - Active/Success `#16A34A`, Pending/Updating `#D97706`, Broken/Failure `#DC2626`, Inactive/neutral `#64748B`. Provide dark-mode variants meeting WCAG AA (4.5:1 body, 3:1 large/status text). Status pills always pair color + label text — never color alone.
- **Typography:** default platform font (SF Pro / Roboto) via Material 3 type scale; `titleLarge` for screen titles, `bodyMedium` 14–16 for content, monospace (`JetBrains Mono` or `RobotoMono`) for logs/versions/hashes only.
- **Spacing:** 8pt grid; screen padding 16; card radius 12; list rows min height 56; tap targets ≥ 48dp.
- **Motion:** 200–250ms ease-out for pushes and sheets; skeleton shimmer subtle; respect Reduce Motion. Success actions get light haptic + brief inline check, not modal dialogs.
- **Components to build once in `shared/`:** `StatusPill`, `MetricTile`, `SectionCard`, `SkeletonList`, `EmptyState(illustration, message, cta)`, `ErrorState(message, detail, onRetry)`, `ConfirmActionSheet(title, consequences, destructive)`, `LogViewer` (monospace, wrap toggle, copy button).
- **Accessibility:** Dynamic Type / font scaling up to 1.3× without truncation on Sites list and Site detail; semantic labels on icon buttons; TalkBack/VoiceOver pass on the auth flow and Sites tab is part of Definition of Done. Login fields wired for platform autofill.
- **Platform respect:** iOS back-swipe works everywhere; Android predictive back enabled; bottom sheets use platform-appropriate drag handles.

---

## 10. Security checklist
- Password + OTP: transient in memory only; never in storage, logs, crash reports, or analytics.
- Derived token (API key/secret) + team only in `flutter_secure_storage` (Keychain / EncryptedSharedPreferences).
- HTTPS enforced; reject `http://` URLs except when host is `localhost`/private-IP AND a debug flag is on (for self-hosted testing).
- No secrets, tokens, or team names in logs, crash reports, or screenshots of error states.
- Release builds: `--obfuscate --split-debug-info=./debug-info/`.
- `android:exported="false"` for non-launcher components; iOS ATS left strict.
- Screen capture NOT blocked (ops app, screenshots are legitimate); API secret never displayed in the UI at all in the password-login path.

---

## 11. Testing & acceptance

**Pyramid:** unit tests on error mapper, `_server_messages` parser, repositories (mocked Dio), the full auth controller state machine (idle → loggingIn → twoFactorRequired → exchangingToken → authenticated / failure variants), and every Riverpod controller state transition. Widget tests for login + 2FA screens, Sites list states (loading/empty/error/data), and ConfirmActionSheet. One integration test: fake server → password login → token exchange → sites list → site detail → trigger backup (mocked 200) → success state.

**Acceptance criteria (must all pass):**
- [ ] Fresh install → email + password → Sites list, with team auto-selected for single-team accounts.
- [ ] Wrong password → friendly inline error, no crash, no stack trace shown; fields retain email, clear password.
- [ ] 2FA-enabled account path: login → OTP screen → verified → Sites list (test against mock if no 2FA test account available; state machine must be unit-tested regardless).
- [ ] Social-login-only account → guidance message + working "Sign in with API key" fallback.
- [ ] Password never appears in any log output in debug or release (grep test on captured logs).
- [ ] Airplane mode on Sites list → offline banner + cached data + disabled actions; restore network → auto-recovers.
- [ ] Deactivate site → confirm sheet → in-flight state → status pill updates from server truth.
- [ ] Deploy from bench detail → progress screen polls until Success/Failure; killing and reopening the app lands back on an accurate state.
- [ ] All list screens show skeletons, never blank frames or bare spinners.
- [ ] Dark mode: every screen audited, no hardcoded colors (`grep -rn "Colors\." lib/features` returns only theme files).
- [ ] `flutter analyze` clean; `dart format` clean; zero `print()` calls.
- [ ] Works against a self-hosted Press URL (mock or real) with only the URL changed.

---

## 12. Build phases (execute in order; commit per phase)

| Phase | Scope | Exit criteria |
|---|---|---|
| 0 | Repo research → `docs/API_MAP.md`, with the §2.2 auth research completed first | Every planned screen has verified endpoints; login/2FA/token-exchange contracts documented |
| 1 | Project scaffold: theme, router, core Dio + interceptors, secure storage, error mapper, shared widgets | App boots to Welcome; golden test on StatusPill/EmptyState |
| 2 | Auth end-to-end: server URL → login → 2FA → token exchange → team picker → persisted session; API-key fallback screen | Auth state machine fully unit-tested; `account.me` smoke test passes against frappecloud.com with tester's real credentials |
| 3 | Sites list + Site detail Overview + Actions (activate/deactivate/restart/backup/clear cache) | Acceptance items 1–2 + 6–7 pass |
| 4 | Site sub-tabs: Backups, Activity/Jobs + LogViewer, Apps, Domains (read) | Job logs render for a failed job |
| 5 | Benches tab + Deploy flow with polling progress | Deploy acceptance item passes |
| 6 | Notifications tab + deep links into details | Unread → read flow works |
| 7 | Account tab, settings, theme toggle, sign out (revoke + wipe) | Full sign-out wipes storage |
| 8 | Polish pass: haptics, animations, accessibility audit, empty-state illustrations, app icon + splash (`flutter_launcher_icons`, `flutter_native_splash`); release APK build | Full acceptance checklist green; APK produced |

P1 backlog (post-v1): billing read-only, multi-account switcher UI, "Login as Administrator", update-available push via a thin FCM relay, site analytics charts. P2: site creation wizard, realtime socket.io, marketplace, iPad/tablet layout, in-app signup.

---

## 13. Known risks & how to handle them
1. **API drift** — Press is actively developed; endpoints change. Mitigation: Phase 0 mapping is mandatory; repositories are thin so one endpoint change touches one file.
2. **Login endpoint variance** — the exact login/2FA endpoints and payloads must come from the repo, not assumptions. If frappecloud.com's production behavior differs from the repo (e.g., extra bot protection on login), document it and fall back to §5.3 API-key entry gracefully.
3. **Secret regeneration side-effect** — if the token exchange invalidates a previously created API secret, users with existing integrations could be surprised. Mitigation: one-time notice at first login (§5.1.4).
4. **`press.api.client` guards** — some generic client methods restrict doctypes/fields server-side. If a call 403s with valid auth, fall back to the specific `press.api.site.*` / `press.api.bench.*` methods the older dashboard used.
5. **Self-hosted variance** — older self-hosted Press may lack newer endpoints (including token exchange). Feature-detect: 404 → hide the affordance or use §5.4 cookie mode; never hard-error.
6. **Apple review** — the app manages an external paid service. Keep billing view-only, no purchase links; it's a standard "companion dashboard" category. Provide a demo/test account in App Review information.
7. **Long-running jobs vs. mobile lifecycle** — deploys outlive app sessions. All progress screens must rehydrate from server state on open; never rely on in-memory job state.

---

## 14. Definition of Done for the whole project
1. All Phase 8 exit criteria and the acceptance checklist pass.
2. README covers: signing in (password + 2FA), pointing at self-hosted Press, the API-key fallback, and build/run instructions.
3. `docs/API_MAP.md` documents every endpoint used and the repo file/line it was verified against.
4. CI-ready: `flutter analyze`, `flutter test`, and `flutter build apk --release --obfuscate --split-debug-info=./debug-info/` all succeed from a clean clone.
5. Final deliverable: `build/app/outputs/flutter-apk/app-release.apk` handed over with install instructions (default debug signing is acceptable for device testing; a proper keystore is required only before Play Store submission).
