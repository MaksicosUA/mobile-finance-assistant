# Mobile Finance Assistant

A mobile-first personal finance assistant built with Flutter and FastAPI. A
person says or writes a short sentence ("spent 12.50 on groceries yesterday");
the app turns it into an operation they check and confirm, and shows balances,
spending, budgets, goals and upcoming payments. This repository holds the
production source and both test suites. Product documents, architecture
decisions, project memory and agent instructions are intentionally kept outside
it.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/MaksicosUA/mobile-finance-assistant/main/docs/assets/operation-flow-dark.svg">
  <img alt="Operation flow: on the phone a sentence is spoken or typed, read by the server into a proposal, reviewed by the person, evaluated without writing anything, and encrypted in a local queue; refused microphone, missing connection and transient failures each have a recovery branch. On the server the command is committed with its audit row and event in one transaction, a single projector rebuilds Home from stored facts and publishes a new revision, and the phone reads Home with an ETag. A replayed command gets the same answer, changed content is a conflict, and an event that keeps failing is retried eight times and then dead-lettered." src="https://raw.githubusercontent.com/MaksicosUA/mobile-finance-assistant/main/docs/assets/operation-flow-light.svg">
</picture>

Nothing the phone hears or reads changes money. The sentence becomes a
*proposal* that fills a form; the person confirms it; Finance Core evaluates the
draft and only an explicitly confirmed command is committed, exactly once, by
its command id. Home is never updated in place: a separate projector rebuilds it
from PostgreSQL after each change, so Home can trail the stored facts by a
moment but never contradict them.

The picture is generated, never edited by hand. After changing the flow, a limit
or an event name, update `tool/diagrams/operation_flow.py` and run
`python3 tool/diagrams/operation_flow.py docs/assets`.

## Included

**On the phone**

- Home with the balance of the default wallet, the other wallets beneath it,
  a large microphone, entry by sentence, and up to three upcoming payments
- Analytics for 7 days, a month, a quarter, a year or any window, compared with
  the window before; Goals, Profile, a notification centre and in-app updates
- Voice through the phone's own recogniser, which hands back text only: no audio
  enters the app or reaches the server (Google's recogniser does send it to
  Google unless its offline language pack is used). It listens until Done, 15 s
  of silence or 3 min, and falls back to Android's voice input screen when the
  microphone is refused
- A phrase said without a connection waits encrypted on the phone (at most 50,
  for 30 days) until the server can read it
- Russian, Ukrainian, English and German; the app follows the phone until told
  otherwise
- Light and dark themes, four accent colours, privacy masking of every amount,
  Android secure-screen protection, 360–430 dp layouts and 200 % text scale
- Loading, ready, empty, refreshing, partial, offline, expired-session and
  fatal-error states on Home
- Riverpod state behind typed repositories; Dio with correlation IDs, bounded
  timeouts, typed failures, ETag and stale-while-revalidate
- AES-256-GCM Home snapshot cache and an account-scoped encrypted SQLite outbox
  for confirmed commands, with their keys in platform secure storage

**On the server**

- Self-hosted accounts: Argon2id, ten-minute access JWTs, rotating opaque
  refresh tokens with replay detection, and immediate session revocation
- A recovery code, shown once and stored only as a digest, that resets a
  forgotten password without any email
- A deterministic sentence parser for all four languages that reports what it
  cannot read as a gap instead of guessing
- Finance Core: evaluate, then commit a confirmed command; every write is
  idempotent and lands with an audit row and an identifier-only outbox event in
  one transaction
- A wallet per currency and transfers that record both amounts; no exchange
  rate is stored, fetched or derived
- Corrections and removals as append-only reversals, never edits
- Categories with keywords, monthly budgets, savings goals with a contribution
  ledger, planned and monthly recurring costs
- A single-leader Home projector that rebuilds immutable revisions from
  PostgreSQL, with bounded retries, dead letters and per-account isolation
- Self-service data export (JSON and CSV) and account erasure scheduled seven
  days out
- Per-request rate limits and per-account list limits
- `GET /api/v1/health`, open to anyone, saying only whether a request that needs
  the database would be served; a host timer asks it every five minutes and
  tells a watcher outside, and each nightly dump leaves the host sealed to a
  key the host does not hold (see `infra/docker/README.md`)
- Alembic migrations for every table, and Docker Compose for one host behind
  automatic TLS in `infra/docker/`

The repository contains no production credential or real user financial data.
The default Flutter build uses synthetic Home fixtures and does not require an
account; network builds enable the real authentication gate. Bank
synchronization, model-based extraction, full chat and investments are not part
of the product yet.

## Project layout

- `lib/app/` — application shell, themes, language, settings and privacy bridge
- `lib/core/` — money formatting, the HTTP client and native platform channels
- `lib/features/` — one folder per feature: `auth`, `home`, `finance_entry`,
  `voice_entry`, `wallets`, `transfers`, `budgets`, `timezone`, `profile`,
  `notifications`, `app_update` and `account_data`
- `lib/l10n/` — ARB sources for four languages and generated delegates
- `contracts/home/v1/` — frozen original Home compatibility schema
- `contracts/home/v2/` — current Home schema with authoritative date-only and
  nullable operation facts
- `contracts/finance/v1/` — versioned Finance account and operation schemas
- `services/api/` — FastAPI service, PostgreSQL adapters, and Alembic migrations
- `infra/docker/` — the deployed stack: Compose, Caddy, backups and the watcher
- `tool/` — build, version, publish and download-link scripts;
  `tool/diagrams/` generates the README picture into `docs/assets/`
- `test/` — Flutter unit, widget, golden, and contract tests
- `services/api/tests/` — backend tests; `*_postgres_e2e.py` scripts need a
  live database and are not collected by default
- `android/` and `ios/` — native Flutter hosts

## Run the fixture app

```bash
flutter pub get
flutter gen-l10n
flutter analyze
flutter run
```

Deterministic Home scenarios remain available for UI development:

```bash
flutter run --dart-define=HOME_FIXTURE=empty
flutter run --dart-define=HOME_SCENARIO=partial
flutter run --dart-define=HOME_SCENARIO=offline
flutter run --dart-define=HOME_SCENARIO=auth
flutter run --dart-define=HOME_SCENARIO=fatal
flutter run --dart-define=HOME_SCENARIO=refresh_failure
```

## Run the authenticated API

Requirements: Python 3.12, `uv`, and PostgreSQL 16 or newer. Create an empty
database and supply all credentials through the environment. Never commit the
values.

```bash
export MFA_DATABASE_URL='postgresql+asyncpg://USER:PASSWORD@127.0.0.1:5432/DATABASE'
export MFA_AUTH_JWT_SECRET="$(openssl rand -hex 32)"

uv sync --frozen --project services/api
uv run --project services/api \
  alembic -c services/api/alembic.ini upgrade head
uv run --project services/api \
  uvicorn mobile_finance_api.runtime:app --host 127.0.0.1 --port 8000
```

`mobile_finance_api.runtime:app` refuses to start without both required
environment variables. Registration is open while
`MFA_AUTH_REGISTRATION_ALLOWLIST` is unset or `*`; a comma-separated list admits
only those addresses, and an empty value admits nobody. The library entrypoint `mobile_finance_api.main:app`
remains deliberately fail-closed for adapter-based tests and embedding.

Run the projector as a separate process; do not attach it to the FastAPI
lifespan. It needs only `MFA_DATABASE_URL`, recalculates each affected Home from
authoritative rows, and publishes the revision plus outbox acknowledgements in
one transaction.

```bash
PYTHONPATH=services/api/src uv run --project services/api \
  python -m mobile_finance_api.projector_runtime --once

# Or poll continuously under a process supervisor:
PYTHONPATH=services/api/src uv run --project services/api \
  python -m mobile_finance_api.projector_runtime

# Privacy-safe process health: 0 healthy, 1 degraded, 2 unavailable.
PYTHONPATH=services/api/src uv run --project services/api \
  python -m mobile_finance_api.projector_runtime --check-health
```

The reconciliation pass creates at most one revision per canonical local day,
so the seven-day trend and month boundary advance without a new operation.
Outbox payloads remain identifier-only; the projector reloads all money and
dates from PostgreSQL rather than applying event deltas.

Only one projector becomes leader through a PostgreSQL advisory lease. A
background heartbeat guards long work and cancels it if leadership is lost.
Strictly invalid outbox contracts use durable `2, 4, 8, ...` second retries,
capped at five minutes, and enter an in-place dead-letter state on the eighth
failure. The dedicated validation counter starts at zero during migration and
never reinterprets legacy delivery attempts. A failed user stream stays
fail-closed without preventing ready streams for other users. There is no
operator requeue API yet.

The worker also removes at most 100 eligible Home snapshot roots per cleanup
cycle while retaining every revision younger than 30 days and the newest two
per user/timezone/month series. Authoritative accounts, operations, audit, and
outbox rows are never retention targets. A deployment process manager is still
required to restart the worker and call `--check-health`.

Migration `0006_projector_supervision` is intentionally not rolling-compatible
with the old writers. For an existing local database, first stop both the API
and projector, take and verify a PostgreSQL backup, run `alembic upgrade head`,
and only then start the new API and projector. Do not run old application
processes against the upgraded outbox constraints.

An authenticated user first creates a Finance account through an explicit
review-and-confirm flow:

- `GET /api/v1/accounts` returns the authoritative setup state;
- `POST /api/v1/accounts/evaluate` validates a strict account draft and returns
  `REJECT` or a canonical `NEEDS_CONFIRMATION` draft hash;
- `POST /api/v1/accounts/commit` atomically stores the account, the user's
  canonical timezone, a hash-only audit event, and a minimal outbox event. An
  exact retry returns the same account with `idempotentReplay: true`.

The first account becomes the default, in the currency the person chose, and
settles the canonical timezone and the starting category catalogue. Later
accounts are further wallets opened through the same pair, one currency each,
inheriting the timezone. An account's signed decimal-string `openingBalance` is the account stock at the start of
`openingBalanceOn` in `canonicalTimezone`; it is immutable and is never treated
as income, expense, or a recent operation. Registration remains identity-only.
The checked-in account contract is regenerated with:

```bash
PYTHONPATH=services/api/src uv run --project services/api \
  python services/api/tool/generate_account_contract.py
```

Authenticated operation writes then use two endpoints:

- `POST /api/v1/operations/evaluate` returns `REJECT` or a canonical
  `NEEDS_CONFIRMATION` draft hash without writing financial state;
- `POST /api/v1/operations/commit` revalidates the confirmed draft and returns
  `ACCEPT`, with `idempotentReplay: true` for an identical retry;
- `POST /api/v1/operations/correction` and `/removal` withdraw an operation by
  an append-only reversal, writing the replacement in the same transaction.

`POST /api/v1/operations/parse/v2` reads a sentence into a proposal that fills
the form and writes nothing; a sentence that names two amounts in two
currencies is offered as a transfer through `POST /api/v1/transfers/parse`.

After explicit confirmation, Flutter encrypts and persists the exact commit
command before the first HTTP request. A transient failure, lost response, or
process restart keeps the command pending and retries the same `commandId`,
draft hash, fields, and confirmation time. A pending command never changes the
displayed balance. Only a strict server `ACCEPT` marks it synced and triggers a
separate Home convergence. The first version of this outbox does not evaluate
new commands without a network connection and does not run an OS background
worker while the application is suspended. A phrase said offline waits as
words, never parsed on the phone, until the server can read it.

Operation v1 accepts only positive decimal-string `expense` and `income`
amounts, in the currency of the wallet they are recorded into. Money moves
between wallets only as a transfer that records the amount on each side, so no
exchange rate is stored anywhere. It resolves `today`/`yesterday` from the
captured UTC instant and captured IANA timezone, which remains distinct from
the user's canonical timezone while travelling. Every new operation requires
an explicit active `accountId` owned by the authenticated user; the server
never substitutes a default implicitly. Legacy unallocated rows remain
auditable and replayable but are excluded from authoritative balances.

The mobile client obtains the UTC instant, current OS IANA timezone, its local
date, and the canonical reporting-zone date atomically through a narrow native
Android/iOS bridge. If the platform cannot provide a strict portable timezone
context, the client sends no Finance command and never falls back to the
canonical reporting timezone.

The checked-in operation contract is regenerated with:

```bash
PYTHONPATH=services/api/src uv run --project services/api \
  python services/api/tool/generate_operation_contract.py
```

An intended future payment is a *planned cost*, a separate forecast entity that
never moves the authoritative balance (ADR 0018):

- `POST /api/v1/planned-costs` records one plan, idempotent on `commandId`;
- `POST /api/v1/planned-costs/{id}/transition` moves it once to `confirmed`,
  `skipped`, or `cancelled`;
- `GET /api/v1/planned-costs` lists plans and reports the local `evaluatedOn`
  date used to derive `isDue`.

A planned amount is excluded from balance, monthly income and expense, net
flow, and the trend series. `isDue` is derived at read time from the account's
canonical timezone and is never stored. A plan may not precede the account
baseline, because such a plan could never be confirmed into a legal operation.

Confirming a plan does not create money on this path. The client first commits
a normal operation through `/api/v1/operations/*`, then reports that
`operationCommandId` on the transition; the server resolves it to the stored
operation and fails closed with `CONFIRMING_OPERATION_MISSING` when none
exists. Committing the operation first is deliberate: a lost transition leaves
a visible outstanding plan, while the reverse order could hide a real payment.

Planned-cost changes write an identifier-only event to a separate
`planned_cost_outbox_events` table, which the Home projector consumes to draw
upcoming payments. A monthly rule generates ordinary planned instances, clamping
its anchor day into short months. The checked-in planned cost contract is
regenerated with:

```bash
PYTHONPATH=services/api/src uv run --project services/api \
  python services/api/tool/generate_planned_cost_contract.py
```

Then run the mobile network build against an HTTPS endpoint:

```bash
flutter run \
  --dart-define=API_BASE_URL=https://api.example.com \
  --dart-define=HOME_API_TIMEZONE=Europe/Berlin
```

For a USB-connected Android test device or emulator, debug builds can use
loopback through ADB. Release builds still require HTTPS.

```bash
adb reverse tcp:8000 tcp:8000
MFA_ANDROID_KEY_PROPERTIES=<path outside this repository> \
  tool/build_android_network_release.sh --install
```

The script requires a clean, non-shallow Git worktree, always supplies the
authenticated API defines, and writes the distinct artifact
`build/app/outputs/flutter-apk/mobile-finance-assistant-network-release.apk`.
Running a plain `flutter build apk` intentionally creates the fixture build and
must not be installed over an account-testing build.

The deliverable is a **release** build signed with the stable key. A debug build
hands anyone with USB debugging the app's own storage through `run-as`, which is
not something to give a person to install.

To reproduce both deliverable variants from one committed revision, run:

```bash
tool/build_android_apks.sh
```

The Android SDK `apkanalyzer` must be available through `PATH`,
`ANDROID_SDK_ROOT`/`ANDROID_HOME`, or `APKANALYZER_BIN`. The build stops unless
both APK manifests contain the resolved version.

## Android APK versioning

Deliverable APK versions are derived from committed source and are never
written back to Git by a build. The numeric component after `+` in
`pubspec.yaml` is a version-code epoch. The resolver calculates:

```text
versionCode = pubspec epoch * 1,000,000 + reachable Git commit count
versionName = pubspec x.y.z + "." + versionCode
```

Each deliverable commit must descend from the previous deliverable commit.
Consequently its reachable commit count, `versionCode`, and `versionName` are
higher. Rebuilding the same SHA produces the same version, including in local
and GitHub builds. Fixture and network APKs are resolved once and receive the
same version. Concurrent sibling-branch artifacts are previews and do not form
one ordered Android upgrade chain.

`tool/resolve_android_build_version.sh` rejects shallow history, an uncommitted
worktree, malformed source versions, a build-epoch decrease anywhere in the
reachable history, and Android version-code overflow. Push builds also require
the new revision to descend from the preceding revision of that branch. Commit
the intended source before producing a deliverable APK; do not replace the
resolver with timestamps or local counters.

## GitHub Actions APKs

Every push runs the locked dependency, localization, formatting, and analysis
checks, then both test suites. `flutter test` and `pytest` are mandatory gates.
That is the whole run for ordinary work, and it takes about three minutes.

**The APK is built on demand, not on every push.** Trigger it by running the
workflow manually, or by pushing a `v*` tag for a delivery. The build costs
roughly 7.5 of the 10.5 minutes a full run takes, and a CI APK is signed with an
ephemeral key — it
cannot be installed over a locally built one without an uninstall that clears
the session and the encrypted operation outbox. Building it on every push
therefore paid for an artifact nobody could use.

When it does run, the build produces the **fixture APK only** and verifies its
manifest, and publishes nothing. The artifact this workflow used to upload was
signed with an ephemeral CI key, so it could never update an installed copy: it
was undeliverable by construction. The signing key lives outside every
repository and deliberately not in GitHub secrets, where anyone with repository
administration could sign as us. CI proves the Android build still compiles;
delivery happens where the key is.

Because dispatch and tag builds have no push predecessor, the ADR 0013
descendant check is skipped in CI and monotonic delivery versions are enforced
by passing the previous delivered revision to
`tool/resolve_android_build_version.sh` explicitly. Every other resolver
rejection — dirty or shallow checkout, malformed or regressing epoch, overflow —
still applies.

### Publishing an update devices can install

Once a signed build exists, publish it so installed apps can offer it:

```bash
MFA_RELEASE_HOST=<user@host> MFA_RELEASE_PATH=/mnt/mfa-data/releases \
  tool/publish_android_release.sh --notes "what changed"
```

The APK is uploaded first and the manifest second, each through a temporary
name, so a manifest never names a file that is not fully there. The API serves
both behind the same bearer token as everything else, from a directory mounted
read-only: the host distributes what it is given and can build or sign nothing.

In the app the check is a button in Profile, plus a quiet check at start-up at
most once every seven days while signed in. The app verifies the download
against the published digest and hands it to Android's installer, which refuses
anything not signed with the installed app's key.

For device testing and for delivery use `tool/build_android_network_release.sh`,
which signs with the stable key and upgrades in place. A release build without
`MFA_ANDROID_KEY_PROPERTIES` is refused rather than falling back to the debug
key — falling back is exactly what issue 0005 was.

CI passes the non-secret repository variables `ANDROID_DEBUG_API_BASE_URL` and
`HOME_API_TIMEZONE` to its fixture build, defaulting to `http://127.0.0.1:8000`
and `Europe/Berlin`. Never put credentials, tokens, or other secrets in these
variables or Dart defines: their values are compiled into the APK.

Access and refresh tokens, their expiry metadata, the opaque account cache
scope, and a session revision are stored as one versioned value in platform
secure storage. SharedPreferences stores only theme mode, accent, and the
privacy preference.

## Authentication security boundary

- Passwords use Argon2id with explicit memory/time/parallelism parameters.
- Access JWT verification pins algorithm, issuer, audience, token type, user,
  session, token ID, issued-at, not-before, and expiry claims.
- Refresh tokens contain 256 bits of randomness; PostgreSQL stores only their
  SHA-256 digests.
- A refresh token is single-use. Reuse revokes its whole server-side session,
  including any successor produced by a concurrent request.
- Logout is idempotent and invalidates both refresh and otherwise unexpired
  access tokens through the server-side session check.
- Authentication responses are marked `no-store`; API code has no payload or
  credential logging interceptor.

- Sign-in, registration and recovery are limited per email and per network
  address, and every signed-in account has a read and a write rate; over a
  limit the answer is `429` with `Retry-After`. At most two Argon2 hashes run at
  once. The counts live in the process, which is correct for the single
  uvicorn worker the deployment runs.
- Ended sessions are pruned.

The deployed service sits behind automatic TLS with only Caddy publishing
ports. Email verification, MFA and signing-key rotation are not built.

## Runtime dependencies

Mobile dependencies are open source and require no paid service: Riverpod,
Dio, `flutter_secure_storage`, `cryptography`, `sqflite`, `path`,
`path_provider`, and `shared_preferences`. Speech recognition and the package
installer are reached through small native channels, not packages. Backend
dependencies are FastAPI, Pydantic, SQLAlchemy, asyncpg, Alembic, argon2-cffi,
PyJWT, email-validator, Uvicorn, and tzdata.

The minimum supported mobile platform versions are Android 24 and iOS 13.

## License

[MIT](LICENSE). The launcher icon (`ic_launcher*` under
`android/app/src/main/res`) is its designer's work and is not covered by it.
