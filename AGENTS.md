# Repository Guidelines

## Workspace & Branching
- Shared integration branch: `main` on GitHub (`origin/main`). Always fetch before comparing versions; branch features from current `origin/main`.
- Git sync does **not** update `/Applications/资产时光机.app`. Rebuild with `scripts/run_native_mac.sh` after source/resource updates, then verify `ATMSourceRevision`, build number, and icon.
- Sibling research workspace: `../FlyingrtxFast/research/asset-time-machine/workspace/` (or `ASSET_TIME_MACHINE_RESEARCH_WORKSPACE`). Never alter immutable historical artifacts.
- Never commit API keys, App Store Connect `.p8` keys, `FRK_TOKEN`, SSH/FRP secrets, real user exports, or private financial data. Never print secret values in logs or responses.

## Architecture & Directory Map
- `Packages/ATMSync/`: Local zero-dependency Swift Package for shared cross-platform sync primitives (`SyncedPreferences`, `MonthlyExpenseSyncStore`, `SyncedPreferencesMerge`) with fast `swift test` coverage.
- `Sources/AssetTimeMachineBacktestCore/`: Foundation-only shared backtest calculation core.
- `AssetTimeMachine/`: iOS SwiftUI + SwiftData app (Xcode 16 folder-synchronized root group).
  - Sync & data: `CloudSync*.swift`, `CloudDeltaSync.swift`, `ImportExport*.swift`, `Models.swift`, `RemoteMarket.swift`.
  - UI surfaces: `Views/Dashboard/`, `Views/Snapshots/`, `Views/TimeMachine/`, `Views/Settings/`, `Backtest/`.
  - Localization: `Localizable.xcstrings` (always route user-visible text through `AppLocalization` and run `scripts/audit_localizations.py`).
- `AssetTimeMachineNativeMac/`: Native macOS SwiftUI app (`com.flyingrtx.AssetTimeMachine.mac`, separate Xcode project — see `AssetTimeMachineNativeMac/AGENTS.md` for explicit pbxproj rules).
- `Server/`: Swift Package worker/CLI targets and `Server/Tests/CoreTests/`.
- `docs/`: Architecture & verification docs. Keep `AGENTS.md` lean (<160 lines); load deeper docs only when relevant:
  - TestFlight manual runbook & ASC details: `docs/TESTFLIGHT_RUNBOOK.md`
  - Backtest engine, ATM-SVP-2 & strategy research rules: `docs/BACKTEST_RESEARCH_RULES.md`
  - Historical build release log (Builds 152–253): `docs/RELEASE_LOG.md`

## Core Commands (Prefer `Makefile` & Cap Long Output)
- Fast sync unit tests (2–3s): `make test-sync`
- Localization audit: `make audit-i18n`
- Validate iOS Release build: `make build-ios`
- Validate Native Mac Release build: `make build-mac`
- Full pre-push check: `make check-all`
- Release iOS TestFlight: `make release-ios` (`scripts/release_testflight.sh`)
- Release Native Mac TestFlight: `make release-mac` (`scripts/release_mac_testflight.sh`)
- Cap noisy command output (`2>&1 | tail -n 100`) instead of dumping full build logs into context.

## Connected Backend & Security
- Production API: `https://api.flyingrtx.com` (cloud sync under `/api/v1/asset-time-machine/cloud/*`, public market history `/api/v1/money/public/history`).
- Backend repo: `~/Desktop/FlyingrtxFast` (server `1.14.58.29`, Docker containers `flyingrtx-nginx`, `flyingrtx-backend-1..3`).
- `FRK_TOKEN` lives in `~/.config/flyingrtx/asset-time-machine.env`; use only via `scripts/publish_factor_library_manifest.py` / `scripts/publish_strategy_library_manifest.py`.
- App Store Connect credentials live in `~/.appstoreconnect/assettimemachine.env` (note: active `.p8` key on this Mac is `~/.appstoreconnect/AuthKey_MTXR3H5L56.p8`).

## Release & Verification Hard Rules
- Serialize all TestFlight uploads with `~/Library/Caches/AssetTimeMachineRelease/publisher.lock`; check pending ASC uploads before picking a build number.
- Verify exact Apple `ASSET` file size and MD5 against the local exported IPA / `.pkg` (`scripts/verify_testflight_artifact.py` for iOS; `scripts/release_mac_testflight.sh` for Mac) before distributing.
- Keep `CURRENT_PROJECT_VERSION` identical across all configurations in `AssetTimeMachine.xcodeproj/project.pbxproj`.
- Never alter App Store production build selections during TestFlight releases.

## UI, Coding Style & Refactoring Discipline
- Swift 5/6 conventions, 4-space indent, prefer `@Observable` for new state containers and 250–500 line cohesive files over 1,000+ line monoliths.
- Keep SwiftData schemas migration-safe.
- Product-visible copy must never expose internal engineering excuses; avoid redundant subtitles.
- For non-trivial UI redesigns, capture the current screen first, explore materially different concepts before coding, then verify with real simulator/app screenshots.
- Follow Conventional Commits: `type(scope): concise imperative summary` (scopes: `ios`, `mac`, `sync`, `code`, `docs`, `marketing`).

## Current Active Releases
- Latest iOS TestFlight (2026-12-15): `1.15 (254)`, Delivery UUID `586e1bf8-de61-4662-ad8f-76f8e11b3fe6`, source `f9dfe8b9e7817932840fa1eecee1ee3ebce2cb7b`. `BUILD-STATUS: VALID` / `IN_BETA_TESTING` (`flyingrtx`), IPA size `17435014` & MD5 `d53a4c6cbe86654e3a9cf6f1ab517b98` matched, 3 localized notes verified. Archive: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-254`.
- Latest Native Mac TestFlight (2026-12-14): `1.15 (253)`, App ID `6842266199` (`com.flyingrtx.AssetTimeMachine.mac`), Delivery UUID `94ea0157-eeb7-4ddf-8baa-46f5407cd3fe`, source `dbd55e02e70d7c829c0edb36e60bc3e048ad6462`. `VALID` / `INTERNAL_ONLY` / `IN_BETA_TESTING` (`flyingrtx`), `.pkg` size `22027767` & MD5 `6F61216F80645DED4EE236FB590B2232` matched, 3 localized notes verified, requires macOS 15.0. Archive: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/Mac-TestFlight-1.15-253`.
- Historical builds (152–253): see `docs/RELEASE_LOG.md`.
