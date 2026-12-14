# Repository Guidelines

## Current local workspace

The shared integration branch is `main` on GitHub and on both development Macs. Fetch before comparing versions; a cached remote-tracking branch is not proof of the latest remote state. Create feature branches from current `origin/main`, then integrate completed changes back into `main`. Historical release/research worktrees remain separate and must not be treated as the current application checkout.

Git synchronization does not update an installed Mac app. Rebuild with `scripts/run_native_mac.sh` after source/resource updates, then replace the installed app and verify its `ATMSourceRevision`, build number, and bundled icon. For icon changes, also inspect the actual Dock tile: system/running-app icon lookups can already be current while a Dock recent-app tile remains stale. If necessary, refresh the affected app registration and recent tile while preserving other Dock entries.

The research workspace is in the sibling FlyingrtxFast repository at `research/asset-time-machine/workspace/`. Resolve it relative to this checkout or use `ASSET_TIME_MACHINE_RESEARCH_WORKSPACE`; verify the sibling checkout before use. Do not alter immutable artifact paths inside historical results.

For new research, the user's later fee instruction and the research workspace `AGENTS.md` apply: 0.025% per fill, zero base slippage unless the specific study freezes another scenario. Historical 1% results and current App product defaults remain unchanged.

This repository is the **AssetTimeMachine** SwiftUI + SwiftData iPhone and Mac Catalyst app. It connects to the Flyingrtx backend for public market data and AssetTimeMachine cloud sync.

## Project Structure & Module Organization

- `AssetTimeMachine/` holds app source.
  - `AssetTimeMachineApp.swift`: app entry.
  - `ContentView.swift`: app shell and top-level routing.
  - `Models.swift`: SwiftData/user data models.
  - `Services.swift`: notification/export/service helpers.
  - `CloudSync.swift`: AssetTimeMachine cloud sync API client.
  - `RemoteMarket.swift`: market-data API client/cache store.
  - `ImportExport.swift`: local import/export.
  - `Backtest/`: backtest UI, strategy templates, strategy cards, result views, and App-facing backtest engine.
  - `Views/`: dashboard, settings, snapshots, time machine, and shared SwiftUI surfaces.
  - `Services/AssetRecordingOnboarding.swift` and `Views/Snapshots/AssetRecordingOnboardingViews.swift`: the current focused asset-recording onboarding flow. The former app-wide spotlight tutorial and anchor-preference plumbing have been removed.
- `Server/Tests/CoreTests/` contains the Swift Package XCTest coverage for the shared public backtest core.
- `AssetTimeMachine/Assets.xcassets/` stores app icons, accent colors, and asset category icons.
- `AssetTimeMachine/Localizable.xcstrings` and related string catalogs hold localized text. Route user-visible strings through `AppLocalization` / localization catalog style already used in the code.
- `demo/` contains sample import/history JSON files.
- `scripts/` contains helper conversion/demo/search scripts.
- `tools/` contains App-adjacent backtest parity and formal-governance utilities. Keep tools that must run against the committed App source here.
- The independent research workspace is the `../FlyingrtxFast/research/asset-time-machine/workspace/` directory. Put exploratory study briefs, strategy/factor working material, and reusable research-only utilities there; its `README.md` defines the layout. Formal ATM-SVP artifacts and executable code remain committed in this repository before a formal run.
- `marketing/` contains App Store copy, screenshots, icon prompts, and backups.
  - Final App Store poster exports should also be copied to the local OneDrive delivery folder:
    `/Users/xiangjunsheng/Library/CloudStorage/OneDrive-个人/作品合集/个人-IOSAPP资产时光机-2026`
  - App Store poster screenshots must use an accepted App Store Connect size such as `1242 × 2688px` for portrait uploads.
- `build/` contains generated archives/IPAs. Do not hand-edit or commit generated build artifacts unless explicitly asked.

## Connected Backend / Server Context

The app currently uses the Flyingrtx API:

- Base URL in code: `AssetTimeMachine/RemoteMarket.swift`
  - `RemoteMarketClient.baseURL = https://api.flyingrtx.com`
- Cloud sync client: `AssetTimeMachine/CloudSync.swift`
  - `/api/v1/asset-time-machine/cloud/history`
  - `/api/v1/asset-time-machine/cloud/upload`
  - `/api/v1/asset-time-machine/cloud/latest`
- Market data endpoint used by app/tools:
  - `/api/v1/money/public/history`
  - overview/exchange-rate endpoints are also in `RemoteMarket.swift`.

Known local/server project locations:

- iOS app repo: this repository
- Backend/local full-stack project: `~/Desktop/FlyingrtxFast`
- Server IP: `1.14.58.29`
- Server static roots under `/www/wwwroot`, with known dirs:
  - `/www/wwwroot/Flyingrtx`
  - `/www/wwwroot/www.flyingrtx.com`
  - `/www/wwwroot/api.flyingrtx.com`
- Production backend runs in Docker containers named like:
  - `flyingrtx-nginx`
  - `flyingrtx-backend-1`
  - `flyingrtx-backend-2`
  - `flyingrtx-backend-3`
- Local dev backend can be exposed at `http://127.0.0.1:59888` via the FlyingrtxFast dev docker compose setup.
- FRP/launchd setup exists on this Mac for local backend tunneling, but do **not** copy tokens into this repo. Check the private Hermes memory/config or ask the user if credentials are required.

Security rules:

- Do not commit API keys, App Store Connect private keys, SSH secrets, FRP tokens, real user exports, or private financial data.
- If a backend/server operation needs secrets, use existing local env/config files and never paste the secret into source-controlled files.

Local private credential configuration:

- `FRK_TOKEN` is stored outside the repository in `~/.config/flyingrtx/asset-time-machine.env`, with permissions restricted to the current user. Never copy its value into this file or another source-controlled file.
- Never print the value in logs, screenshots, test output, commits, pull requests, deployment artifacts, or user-facing responses.
- `FRK_TOKEN` is the FlyingrtxFast AssetTimeMachine factor/strategy-library import API key. Use it only for the scoped internal endpoints under `/api/v1/asset-time-machine/internal/factor-imports` and `/api/v1/asset-time-machine/internal/strategy-imports`, plus the related prospective-forward-snapshot read used by factor research; it is not a user login token, backend admin password, FRP token, or general-purpose API credential.
- Preferred production usage is `python3 scripts/publish_factor_library_manifest.py ...` for factors and `python3 scripts/publish_strategy_library_manifest.py ...` for strategies. The maintained helpers read `FRK_TOKEN` from the process environment first, then the private env file. Use `--token-file` only to select another local private env file.
- Never put the literal token on a shell/tool command line merely to test it. Load it through the maintained helper and verify access with `--status-only` or `--validate-only`.

### Factor/strategy-library research sync rule

- Every formal factor or strategy candidate that reaches a recorded result must be archived to the matching FlyingrtxFast library, regardless of PASS/FAIL. Rejected candidates are intentionally retained to prevent survivorship bias. Strategy-architecture candidates such as `HR-A/B/C` belong only in the strategy library and must not be uploaded as factors.
- A formal factor study is not operationally closed until its `factor-library-v1` manifest exists, remote validation succeeds, it is published, and the production import status is `completed` with `failed_count=0`.
- A formal strategy study is not operationally closed until every recorded PASS/FAIL candidate is included in a `strategy-library-v2` manifest, remote validation succeeds, it is published with `scripts/publish_strategy_library_manifest.py`, and `--status-only` reports `completed` with `failed_count=0`. A local `candidate-metrics` file by itself is never a completed strategy archive.
- After each completed factor- or strategy-research trial: generate/update the matching manifest, run remote `--validate-only`, publish with the matching maintained helper, run `--status-only`, and reconcile the expected candidate count against the research ledger.
- Preserve preregistration/result artifacts and the original lifecycle status; never promote or hide a failed factor or strategy merely to make either library look cleaner.

## Mac App

- Mac Catalyst is enabled in the existing AssetTimeMachine target. Keep iPhone device family settings independent of the Mac (`sdk=macosx*`) overrides.
- Mac-only UI is in `ContentView+Mac.swift` and `Views/Mac/`, behind `targetEnvironment(macCatalyst)`.
- Share existing SwiftData models, cloud clients and backtest engines. Mac bundle ID is `com.flyingrtx.AssetTimeMachine.mac`; never alter persisted schemas merely for layout.
- Default content window: 920 × 640; minimum: 820 × 560. Keep the compact Mac layout and respect restored window sizes after the one-time compact-size migration.
- Build/run locally with `scripts/run_mac.sh`; it uses Apple Development signing when available and falls back to an ad hoc preview build. The local build does not validate distribution signing.
- Local Mac builds must use the fixed outputs from `scripts/run_native_mac.sh` / `scripts/run_mac.sh`, retaining at most one `-Previous.app` per variant. Do not create timestamped App copies. Use `bash scripts/validate_xcode_build.sh ios|native|catalyst` for disposable compile checks; its temporary products are automatically removed. For cleanup, use `python3 scripts/mac_build_artifacts.py clean --apply`; explicit manual `clean --deep --apply` also removes known unused validation and compiler caches while retaining Release tools and baseline binaries. Preserve databases, cloud backups, research evidence and release archives, and skip running apps/builds.
- DEBUG `-macPreview` uses an in-memory model store and disables root market refresh, automatic cloud sync, widget writes and notification scheduling. Use `-importJSONPath` with repository demo data for captures. `-macCapturePath` captures native UIKit content at scale 1 after import. `-macPreviewTour <folder>` checks the five navigation routes.
- Validate Mac build, iPhone simulator build, localization audit and relevant tests. Keep generated concepts out of runtime assets.

## Build, Test, and Development Commands

Open in Xcode:

```bash
open AssetTimeMachine.xcodeproj
```

List project schemes:

```bash
xcodebuild -list -project AssetTimeMachine.xcodeproj
```

Debug build for simulator:

```bash
xcodebuild \
  -project AssetTimeMachine.xcodeproj \
  -scheme AssetTimeMachine \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  build
```

Release/archive validation uses the same scheme:

```bash
xcodebuild archive \
  -project AssetTimeMachine.xcodeproj \
  -scheme AssetTimeMachine \
  -configuration Release \
  -archivePath "$PWD/build/TestFlight-<version>-<build>/AssetTimeMachine.xcarchive" \
  -destination 'generic/platform=iOS' \
  -allowProvisioningUpdates
```

Recommended quick preflight before shipping:

```bash
git diff --check
swift build -c release --product AssetTimeMachineMetricDump
ATM_HISTORY_FIXTURE=tools/fixtures/backtest-history/public_history.json \
  .build/release/AssetTimeMachineMetricDump --verify-app-baseline
xcodebuild \
  -project AssetTimeMachine.xcodeproj \
  -scheme AssetTimeMachine \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  build
```

Backtest golden metrics use the pinned fixture at `tools/fixtures/backtest-history/public_history.json` through `ATM_HISTORY_FIXTURE`, so verification remains reproducible after a snapshot is taken. A pinned-fixture verification is a regression check, not proof of current production performance. Before formal strategy research or reporting App-comparable metrics, refresh the snapshot and all golden rows from the same `period=all`, 12-symbol, `include_ohlc=true` request used by the App metric dump:

```bash
python3 scripts/refresh_app_backtest_baseline.py
```

Review the fixture and full baseline diff after every refresh. Do not report stale fixture metrics as the App's current online result.

## Running on iOS Simulator

Current commonly used simulator on this Mac:

- `iPhone 17 Pro Max`
- UDID observed during development: `02E004D9-A5F0-401A-9023-0E8315F77C8B`

Boot/open Simulator:

```bash
xcrun simctl boot "iPhone 17 Pro Max" || true
open -a Simulator
```

Build, install, and launch the Debug app:

```bash
xcodebuild \
  -project AssetTimeMachine.xcodeproj \
  -scheme AssetTimeMachine \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  build

APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData \
  -path '*/Build/Products/Debug-iphonesimulator/AssetTimeMachine.app' \
  ! -path '*/Index.noindex/*' \
  -print -quit)

xcrun simctl install booted "$APP_PATH"
xcrun simctl launch booted com.flyingrtx.AssetTimeMachine
```

Take a screenshot:

```bash
xcrun simctl io booted screenshot /tmp/atm-screenshot.png
```

If you need a clean first-run state, uninstall first:

```bash
xcrun simctl uninstall booted com.flyingrtx.AssetTimeMachine || true
```

## TestFlight Release Procedure

- Multiple worktrees share one App Store build-number namespace. Serialize publishing with the maintained helper's host-wide lock, and check pending build uploads before selecting a build number.
- Before attributing or distributing a build, run `scripts/verify_testflight_artifact.py` against the exact exported IPA. Apple `ASSET` file size and MD5 must equal the local IPA. A matching version number or `VALID` state alone does not establish which source was published.

Bundle ID: `com.flyingrtx.AssetTimeMachine`

App Store Connect credentials are expected in the local private env file:

```bash
~/.appstoreconnect/assettimemachine.env
```

It should define at least:

- `ASC_KEY_ID`
- `ASC_ISSUER_ID`
- `ASC_KEY_PATH` if needed by the local setup

Do not commit this env file or key material.

### Recommended one-command release

Prefer the maintained release helper for normal TestFlight uploads:

```bash
scripts/release_testflight.sh --commit-message "chore(ios): release testflight build"
```

The script automatically:

- reads `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`;
- increments `CURRENT_PROJECT_VERSION` unless `--no-bump` is passed;
- runs `git diff --check`;
- runs the simulator Debug build unless `--skip-debug-build` is passed;
- optionally commits tracked changes plus the build bump when `--commit-message` is passed; untracked research files are intentionally left out;
- archives, exports, uploads the IPA, and polls App Store Connect until `BUILD-STATUS: VALID`.

To bump the user-visible version, pass `--version`:

```bash
scripts/release_testflight.sh --version 1.0.6 --commit-message "chore(ios): release 1.0.6"
```

The script expects App Store Connect credentials from `~/.appstoreconnect/assettimemachine.env` by default. Override with `ASC_ENV=/path/to/env` only for local private setups. Do not print or commit env contents.

Use the manual steps below only when debugging the release helper or when the user explicitly asks for a manual release.

### 1. Bump build number

Update `CURRENT_PROJECT_VERSION` in:

```text
AssetTimeMachine.xcodeproj/project.pbxproj
```

Use the next integer build number. Keep `MARKETING_VERSION` unless the user asks for a version bump.

Quick check:

```bash
python3 - <<'PY'
from pathlib import Path
import re
text = Path('AssetTimeMachine.xcodeproj/project.pbxproj').read_text()
print(sorted(set(re.findall(r'CURRENT_PROJECT_VERSION = ([^;]+);', text))))
print(sorted(set(re.findall(r'MARKETING_VERSION = ([^;]+);', text))))
PY
```

### 2. Archive

```bash
BUILD_DIR="$PWD/build/TestFlight-1.0.5-<build>"
ARCHIVE="$BUILD_DIR/AssetTimeMachine.xcarchive"
LOG="$BUILD_DIR/archive.log"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

git diff --check

xcodebuild archive \
  -project AssetTimeMachine.xcodeproj \
  -scheme AssetTimeMachine \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  -destination 'generic/platform=iOS' \
  -allowProvisioningUpdates \
  > "$LOG" 2>&1 || { tail -n 180 "$LOG"; exit 1; }
```

### 3. Export IPA

Create `ExportOptions.plist` inside the build dir:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store</string>
    <key>teamID</key>
    <string>8BPSC5L74V</string>
    <key>uploadBitcode</key>
    <false/>
    <key>uploadSymbols</key>
    <true/>
    <key>signingStyle</key>
    <string>automatic</string>
</dict>
</plist>
```

Then export:

```bash
EXPORT="$BUILD_DIR/export"
mkdir -p "$EXPORT"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  -allowProvisioningUpdates
```

Expected IPA:

```text
$BUILD_DIR/export/AssetTimeMachine.ipa
```

### 4. Upload to App Store Connect

```bash
source ~/.appstoreconnect/assettimemachine.env
IPA="$BUILD_DIR/export/AssetTimeMachine.ipa"
LOG="$BUILD_DIR/upload.log"

xcrun altool --upload-app \
  --type ios \
  --file "$IPA" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID" \
  > "$LOG" 2>&1 || { tail -n 180 "$LOG"; exit 1; }

tail -n 80 "$LOG"
```

Capture the `Delivery UUID` from upload output.

### 5. Poll build processing status

Use `--delivery-id` and check for `BUILD-STATUS: VALID`:

```bash
DELIVERY_ID="<delivery-uuid-from-upload>"
STATUS_LOG="$BUILD_DIR/build-status.log"
: > "$STATUS_LOG"

for attempt in $(seq 1 40); do
  echo "--- attempt $attempt $(date) ---" | tee -a "$STATUS_LOG"
  xcrun altool --build-status \
    --delivery-id "$DELIVERY_ID" \
    --apiKey "$ASC_KEY_ID" \
    --apiIssuer "$ASC_ISSUER_ID" \
    2>&1 | tee -a "$STATUS_LOG"

  if grep -q "BUILD-STATUS: VALID" "$STATUS_LOG"; then
    echo "ASC_VALID" | tee -a "$STATUS_LOG"
    break
  fi
  if grep -Eq "BUILD-STATUS: (FAILED|INVALID)" "$STATUS_LOG"; then
    echo "ASC_FAILED" | tee -a "$STATUS_LOG"
    exit 2
  fi
  sleep 30
done
```

Important pitfall: this `altool` output uses `BUILD-STATUS: VALID`, not `Status: VALID`.

## Backtest / Strategy Verification Rules

### Where the App backtest engine lives

The calculation source is the Foundation-only `Sources/AssetTimeMachineBacktestCore/` Swift Package library. Research configuration, evidence and legacy replay helpers live in `Sources/AssetTimeMachineResearchSupport/`. See `docs/architecture/backtest-core.md` and the migration report for ownership and release gates. App presentation and persistence remain in `AssetTimeMachine/Backtest/`:

- `AssetTimeMachine/Backtest/BacktestEngine.swift`: thin compatibility adapter to the shared calculation core; do not add strategy rules here.
- `AssetTimeMachine/Backtest/BacktestModels.swift`: presentation wrappers, colors and defaults; calculation types and registry are in the shared core.
- `BacktestEngine.runAdvancedStrategy(...)` handles single-asset rule based advanced backtests.
- `BacktestEngine.runAdvancedStrategies(...)` handles multi-asset advanced backtests.
- `BacktestEngine.runAdvancedRotationStrategy(...)` / `runAdvancedRotation(...)` handles rotation strategies.
- `BacktestEngine.advancedRotationRebalanceAdvice(...)` powers “今日调仓 / 提醒策略” target-weight advice.
- `BacktestRecordCodec` serializes/deserializes saved backtest records and detail payloads.

Do not present strategy performance from a separate research script as product truth unless it has been replayed through these App paths or a parity script proven equivalent to them.

### Current App-engine strategy metrics

The App exposes `AdvancedBacktestStrategyTemplate.productCatalog`; `AdvancedBacktestStrategyTemplate.all` remains the full research/diagnostic inventory. Do not add every parameter variant to the visible library. Keep a small product catalog with materially different risk tiers or signal families.

Current settlement-v4 public defaults are initial cash 100,000 CNY, fee 0.025%, and slippage 0.05%; this cost was frozen before the architecture migration. Historical 1.00% / 0.05% evidence and low-noise internal decision simulation costs stay unchanged. Do not tune costs during an architecture refactor. Formal strategies reject research parameter overrides; explicit research configurations use immutable parameters through the shared CLI.

The product Sharpe ratio must remain calculated and visible. The current implementation uses daily returns with a zero risk-free-rate assumption.

Current product regression results from the clock-v3 pinned fixture, refreshed on 2026-08-31 with data through 2026-08-07. They are historical regression baselines, not current online performance claims:

| Product strategy | Type | Full annualized | Full max drawdown | Last 10Y annualized | Last 10Y max drawdown | Full Sharpe |
|---|---|---:|---:|---:|---:|---:|
| 双趋势金纳杠铃 | selected / recommended | 9.26% | 17.34% | 11.18% | 17.24% | 0.83 |
| 进取风险预算 | selected | 6.74% | 16.16% | 2.81% | 16.16% | 0.72 |
| 均衡权益状态 | selected / default | 5.43% | 19.02% | 3.00% | 19.02% | 0.62 |
| 无杠杆低噪增强 | selected | 5.86% | 17.77% | 3.73% | 17.77% | 0.66 |
| 稳健锁盈防守 | selected | 4.22% | 14.90% | 2.16% | 14.56% | 0.55 |
| NFCI 双核心·简化 | selected / forward-validation | replay separately | replay separately | replay separately | replay separately | replay separately |

Clock-v3 removes optimistic execution semantics from the former baseline: target providers cannot observe execution-day portfolio moves, forward-filled prices remain valid only for valuation, closed-market targets wait for a real observation, and cross-venue sell/buy rotations settle sales before funding purchases. Cash accrual uses calendar time and return metrics annualize from the observed frequency. Consequently, pre-clock-v3 strategy claims are stale and must not appear in product copy or release notes. `双趋势金纳杠铃` is the recommended product strategy because it is the strongest validated gold/Nasdaq-focused candidate under the corrected engine; it does not satisfy a sub-10% drawdown target, so the App must continue to present drawdown and Sharpe without implying low risk. `均衡权益状态` remains the migration-safe default. `无杠杆低噪增强` remains selectable but is no longer recommended. NFCI prospective strategies require their own frozen prospective-validation evidence and must not borrow metrics from this baseline.

The backend fixture supplies price-change series; the engine does not inject equity dividend reinvestment. A future total-return-index migration requires a new baseline and must not be compared directly with these values.

If this table disagrees with a non-App script, trust `tools/strategy_metric_dump.swift` and rerun the Swift dump/verifier.


### Required App-engine strategy verification command

Use this command before reporting or updating product-facing strategy metrics:

```bash
swift build -c release --product AssetTimeMachineMetricDump

ATM_HISTORY_FIXTURE=tools/fixtures/backtest-history/public_history.json \
  .build/release/AssetTimeMachineMetricDump
```

The maintained dump requires an explicit `ATM_HISTORY_FIXTURE`; it retains historical diagnostic cost defaults. For stable golden verification, use `ATM_HISTORY_FIXTURE=tools/fixtures/backtest-history/public_history.json .build/release/AssetTimeMachineMetricDump --verify-app-baseline`. For current configured runs use `AssetTimeMachineResearch configuration` / `run` and retain their parameter/data/version evidence. Refresh public data through the maintained helper before making current performance claims.

### How to find / research strategies

Use `../FlyingrtxFast/research/asset-time-machine/workspace/` as the working home for new research:

- `strategies/` for strategy families and non-formal tests;
- `factors/` for factor research;
- `studies/` for study briefs keyed by research task;
- `tools/` for reusable research-only tools; and
- `archive/` for links to immutable Git refs and formal artifacts.

Before formal execution, copy or implement the approved executable code in this repository, commit it with the preregistration and required manifests, and retain the governed artifacts under `tools/research-results/strategy-validation/`. The external workspace is not a replacement for those immutable records.

Use this order when looking for a new strategy candidate:

1. Read the existing App strategy templates first:

   ```bash
   rg -n "AdvancedBacktestStrategyTemplate" AssetTimeMachine/Backtest/BacktestModels.swift
   rg -n "advancedRotationConfig" Sources/AssetTimeMachineBacktestCore/Strategies/Rotation/RotationParameters.swift
   rg -n 'symbol: ".*rotation' AssetTimeMachine/Backtest
   ```

2. Check the research workspace and reusable Swift dump/verifier before adding new strategy code:

   ```bash
   ls ../FlyingrtxFast/research/asset-time-machine/workspace
   ls tools
   sed -n '1,160p' tools/strategy_metric_dump.swift
   ```

3. If a new experiment is needed, implement it as a Swift `StrategyTargetProvider` or Swift CLI search path that calls the same `BacktestDailySimulator`. Do not add Python strategy searchers, app-equivalent simulators, replay scripts, or spike folders.

### Strategy acceptance rules

- Formal strategy research began under frozen `ATM-SVP-1`; the current governance protocol is `docs/strategies/validation/strategy-validation-protocol-v2.md` (`ATM-SVP-2`). V2 inherits V1 and changes only the G4 role-preserving generalization comparison frame to a same-common-window identity reference. It does **not** change V11 targets/parameters and does **not** restart the prospective OOS clock. Before executing any formal candidate family, parameter grid, factor screen, ablation, pristine holdout, or execution-stress test, append a schema-valid `PREREGISTER` record to `tools/research-results/strategy-validation/trial-ledger.jsonl` and commit the preregistration, dataset/holdout manifest, and executable Swift research code before looking at the formal result.
- ATM-SVP-1 remains independently frozen by `protocol-freeze-v1.json`; ATM-SVP-2 is independently frozen by `protocol-freeze-v2.json`. Never edit either frozen protocol document/policy in place. A further governance change requires ATM-SVP-3. Validate the selected manifest, its matching policy/freeze SHA, the ledger, gate bookkeeping, and recorded result artifacts with `python3 scripts/validate_strategy_protocol.py --manifest <protocol-manifest>`.
- Formal runs must pass `scripts/strategy_validation_run_guard.py`; prefer `scripts/strategy_validation_formal_run.py` so the exact command, Git commit, stdout/stderr, and run-authorization receipt are captured. Formal RESULT records must bind to the preregistration record hash and cover dataset/result evidence with SHA-256 manifests generated by `scripts/strategy_validation_artifact_manifest.py`.
- Never shrink the historical trial count to manufacture a retrospective DSR for V11; its pre-protocol total trial count is incomplete and must remain `NOT_CERTIFIED_LEGACY_TRIAL_COUNT` unless a genuinely complete census is reconstructed. For post-protocol candidate families, DSR is allowed only with the complete trial family and the explicit completeness certification flag.
- G3 / model-selection hard rule: **every formal research attempt counts**, including failed candidates, discarded parameter points, ablations, factor screens, alternative data transformations, and follow-up variants. Never report only the selected winner. Before execution, preregister the full candidate family/search budget and selection rule; after execution, preserve and report every candidate result. If the complete candidate family or historical trial count is unknown, G3 must stay `PARTIAL`/`NOT_CERTIFIED` and must never be relabeled PASS from PBO, parameter smoothness, or one favorable subset alone.
- Multiple-testing hard rule: do not open a new parameter grid, factor family, asset set, data transformation, or follow-up search merely because the previous formal result was weak. Any permitted follow-up must be explicitly allowed by the preregistration; otherwise it is a new research lineage/trial family and must be preregistered before results are viewed. Never keep searching until a Sharpe/DSR/PBO threshold passes.
- Evidence-retention hard rule: failures, `INCONCLUSIVE`, `INVALID`, and rejected candidates are durable evidence and must remain in the ledger/artifact history. Do not delete, overwrite, hide, or exclude them from trial-count / DSR / PBO accounting just because they are not product candidates.
- Product-claim hard rule: G0-G6 are project-defined validation gates, not an industry certification. App copy, README, release notes, and user-facing answers must state the exact gate status (`PASS` / `PARTIAL` / `PENDING` / `RUNNING` / `FAIL`) and must not compress `G3 PARTIAL`, `G4 PENDING`, or `G6 RUNNING` into claims such as “fully validated”, “institutional-grade validated”, or “generalization passed”.
- Pristine holdout data may be used only once. For current ATM-SVP-2 G4, use `scripts/strategy_validation_exposure_scan.py` and `scripts/strategy_validation_holdout.py`: select exact source series from metadata only, freeze the five-role manifest and mechanically derived common evaluation window, freeze the same-window identity reference, commit `HOLDOUT_BURNED` before fetching any full holdout history, and require `authorize-open` before first full-history access. A burned/opened holdout may not be replaced even if fetch or formal evaluation fails. Any target-path-changing logic or parameter change still requires a new strategy version and a new prospective clock.
- Do not trust one-off `/tmp` research scripts for App-facing strategy metrics.
- A user-requested current rerun must use the Flyingrtx production public-history endpoint without `refresh=true`, current App engine, and the current product cost regime. Label it `POST_HOC_CURRENT_REPLAY`; it is not a formal ATM-SVP result and cannot promote a strategy.
- Preserve online-replay provenance: endpoint and environment, query time, requested symbols, actual per-series date ends, currency/FX mapping, raw-response and normalized-input SHA-256, code HEAD, engine version, costs, and every reported window. USD assets require `usd_per_cny`; do not silently omit the FX series.
- Any NFCI/macro strategy rerun additionally requires `/api/v1/money/public/nfci-asof`. Decode and retain `release_date`, `reference_date`, and `available_at`; do not substitute revised values, infer availability from reference dates, or replace server as-of rows with local legacy CSVs.
- V11 historical frozen metrics are not current truth. The 2026-09-04 production online replay at current cost yielded full-history 6.03% CAGR, 15.86% MDD, and 0.686 Sharpe; its record is `../FlyingrtxFast/research/asset-time-machine/workspace/studies/v11-online-replay-2026-09-04/ONLINE_REPLAY.md`. V11 remains non-promotable: G3 `PARTIAL`, G4 `INVALID_SOURCE_UNAVAILABLE`, G6 `RUNNING`.
- New strategy candidates must be implemented as Swift target providers and replayed through the current unified App/backtest simulator before being presented as product results. Prefer `tools/strategy_metric_dump.swift` for current product metrics.
- Do not copy high-return/high-Sharpe values from non-App scripts into README, AGENTS, App cards, App subtitles, release notes, or user-facing answers unless a Swift App-engine run produces the same values.
- Keep App-coupled Swift comparison/search code under `tools/`; keep exploratory strategy/factor tools and study material in the `../FlyingrtxFast/research/asset-time-machine/workspace/`.
- For multi-asset backtests across gold/US equities/A-shares, use recent valid price forward-fill with enough holiday tolerance; do not accidentally delete dates because one market is closed.
- K-line charts must use real OHLC data. Do not fake OHLC from close-only series.
- User preference: no BTC in main AssetTimeMachine strategy line unless explicitly requested.
- User preference: use the product default 1.00% fee and 0.05% slippage for strategy research. Do not run multiple transaction-fee sensitivity tests unless the user explicitly requests them.
- **User hard rule — absolutely no leverage:** all new AssetTimeMachine strategy research must keep requested target gross exposure <=100%, marked-to-market actual gross exposure <=100%, financed exposure disabled, cash >=0 at all times, and no borrowing/margin/leveraged derivatives or synthetic leveraged payoff. Do not research, propose, preregister, rescue, or ship any strategy whose return target depends on leverage. Previously explored leveraged/risk-scale lines are dead ends for future product research and may remain only as historical evidence.
- **User hard rule — new strategy means a genuinely different economic/trading mechanism:** do not treat V11 parameter changes, asset/ETF substitutions, blend-weight changes, threshold tweaks, exposure scaling, or recombinations of existing V11/HighCore/C3L3 components as a new strategy research direction. New-strategy discovery should prioritize independent bottom-up mechanisms such as overnight close-to-next-open/next-close trades, intraday mean reversion, gap effects, short-horizon breakout/trend, volatility-compression breakout, calendar/session effects, cross-sectional short-horizon relative strength/reversal, or other causally distinct trading processes. V11 may be used as a benchmark/control, not as the mandatory scaffold for candidate construction.
- Mechanism-first research rule: define the economic mechanism, information set, holding period, entry/exit semantics, tradable instruments, transaction-cost model, and falsification test before looking at formal performance. Prefer one simple natural specification per mechanism over parameter grids. If a mechanism needs a parameter search to become profitable, treat that as model-selection debt and count the full family in G3.
- User preference: keep all strategy cash strictly as RMB demand deposits using the existing `CashYieldCNY` model. Do not research or propose term deposits, money-market funds, reverse repo, cash ladders, or other cash-yield enhancement unless the user explicitly requests them. Focus strategy research on asset allocation and rebalancing execution logic.
- Hard rule: external fund sleeves/proxies are unavailable and meaningless for this project. Do not use, recommend, rank, compare, or revive strategies that depend on `qmnix`, `qmnrx`, `ostix`, `vmnfx`, `bprrx`, or similar off-App fund/proxy sleeves.
- User explicitly rejected all external fund-sleeve/proxy-asset based strategy lines as unusable/no-value. Treat them as dead ends, not as candidates, benchmarks, fallbacks, or evidence that a Sharpe-2 product strategy exists.
- Treat all prior fund-sleeve/proxy-fund metrics as invalid for current product decisions. Old Sharpe-2 research lines such as `internal_budget_ensemble`, `internal_experience_ensemble`, sparse/internal ensembles, and any descendants of the `qmnrx/ostix` fixture path must not be presented as viable AssetTimeMachine candidates.
- Main product candidates should be checked on full history plus slices such as 2020+, recent 10Y, and stress periods; do not optimize only one pretty interval.
- Preferred direction is gold/Nasdaq-centered strategies with controlled drawdown. Avoid unrelated asset stories unless the user explicitly asks.

## UI / Copy Standards

- Keep iOS UI simple: grouped sections, shallow hierarchy, little repeated text.
- Product-visible copy must not expose implementation/performance excuses. Never show text like “为避免卡顿...” or other internal engineering explanations to users.
- Avoid redundant subtitles. Keep titles concise, ideally one line where practical.
- Do not add images if the asset folder lacks real matching material.
- For visible UI changes, verify with a real simulator/device screenshot, not just a mental mockup.

### UI Redesign Workflow

- For any non-trivial UI optimization or redesign, capture the current screen in the simulator first, then use ImageGen with that real screen as the reference to produce at least three materially different, polished concepts before changing SwiftUI code.
- Concepts must explore different information hierarchy, density, and interaction structure—not merely different colors. Prefer flat, concise, native iOS layouts; avoid nested cards, repeated borders, excessive explanatory copy, and ornamental whitespace.
- Present the numbered concepts with a short explanation of each direction and wait for the user to select or combine a direction before implementation, unless the user explicitly asks to implement immediately.
- Treat generated images as design references only. Implement the selected direction with native SwiftUI components, SF Symbols or existing code-native assets, localization, Dynamic Type, and accessibility; do not ship the raster concept as app UI.
- After implementation, capture the same screen again on a real simulator/device and compare it against the selected concept for hierarchy, spacing, truncation, dark/light appearance, and interaction clarity.
- Skip the concept round only for trivial copy, spacing, or bug fixes, or when the user has already provided an exact target design.

## Coding Style & Naming Conventions

Use Swift 5 conventions with 4-space indentation. Prefer small SwiftUI views and explicit domain names such as `AssetSnapshot`, `AssetEntry`, `PortfolioCalculator`, and `TrendAnalysisService`. Keep model fields stable and migration-aware because SwiftData persistence is user-facing.

When searching/reading code in this local repo, prefer terminal `rtk grep`, `rtk find`, and `rtk read` when available. Fall back to `python3` snippets for precise line ranges if `rtk read` cannot paginate the needed section.

## Testing Guidelines

Run the shared backtest-core XCTest target from the repository root with `swift test`. The iOS app itself does not currently have a separate XCTest target, so validate app changes with `scripts/audit_localizations.py`, `xcodebuild ... build`, and focused manual flows for record entry, charts, localization, import/export, cloud sync, notifications, backtests, onboarding, and persistence.

When adding formal tests, create XCTest files named after the unit under test, for example `PortfolioCalculatorTests.swift`, and cover calculations before UI behavior.

## Commit & Pull Request Guidelines

Recent commits use Conventional Commit style, for example `style(ios): polish record grid surfaces` and `chore(code): remove template file headers and inline note`. Follow `type(scope): concise imperative summary`, with scopes such as `ios`, `code`, `marketing`, or `demo`.

Pull requests should describe the user-facing change, list verification commands or devices used, note data-model or localization impacts, and include screenshots for visible UI changes.

## Current Known Operational Notes

- Latest iOS TestFlight release (2026-12-14): `1.15` build `253`, Delivery UUID `9850e7ea-4c17-4b39-a4dd-72d87ba1a6fd`, signed source `dbd55e02e70d7c829c0edb36e60bc3e048ad6462` on `main`. Adds cross-platform cloud sync for Monthly Expense Estimator (`月开支估算`, itemized lines + `updatedAt` three-way/LWW merge carried via `header:root` and full export/import payloads, with live UI refresh after sync while keeping other FIRE parameters local). Monthly expense sync tests, localization audit (`1828` keys), and iOS/Native Mac Release builds passed. Apple reported `BUILD-STATUS: VALID`, exact IPA size (`17419804`) and MD5 (`43cae6ceea4523b74af48852f6a2ae30`) matched, and the `flyingrtx` internal group (`hasAccessToAllBuilds=true`, 1 tester), `IN_BETA_TESTING`, and all three localized TestFlight notes were verified. Archive, IPA and receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-253`. Installation from TestFlight has not been verified.

- Latest native Mac internal TestFlight release (2026-12-14): `1.15` build `253` for the separate macOS record `6842266199` (`com.flyingrtx.AssetTimeMachine.mac`). Delivery UUID `94ea0157-eeb7-4ddf-8baa-46f5407cd3fe` and clean source revision `dbd55e02e70d7c829c0edb36e60bc3e048ad6462`. Adds cross-platform cloud sync for Monthly Expense Estimator alongside the redesigned Liquid Glass native Mac Home and Time Machine UI. Apple reported `BUILD-STATUS: VALID`, `INTERNAL_ONLY`, and `IN_BETA_TESTING`. The signed universal `.pkg` matched Apple's file size (`22027767`) and MD5 (`6F61216F80645DED4EE236FB590B2232`). The `flyingrtx` internal group membership and all three localized TestFlight notes were read back. Requires macOS 15.0. Installation from TestFlight has not been verified. Archive, package and receipt: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/Mac-TestFlight-1.15-253`.

- Previous native Mac internal TestFlight release (2026-12-14): `1.15` build `252` for the separate macOS record `6842266199` (`com.flyingrtx.AssetTimeMachine.mac`). Delivery UUID `19f50db9-2f3c-4ba2-bbe8-bcb27a590e63` and clean source revision `54cfe80e0c0f589a87aae83f1238623e89cc8298`. Redesigns the native Mac Home and Time Machine pages around a full-bleed cinema canvas, shared interactive area chart, bidirectional champagne-gold Donut inspector, macOS 26 Liquid Glass floating controls, and a dedicated full-stage change calendar mode. Apple reported `BUILD-STATUS: VALID`, `INTERNAL_ONLY`, and `IN_BETA_TESTING`. The signed universal `.pkg` matched Apple's file size (`21949825`) and MD5 (`FB4E35E7EB0CE3652AAE640E950EF60C`). The `flyingrtx` internal group membership and all three localized TestFlight notes were read back. Requires macOS 15.0. Installation from TestFlight has not been verified. Archive, package and receipt: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/Mac-TestFlight-1.15-252`.

- Previous iOS TestFlight release (2026-12-09): `1.15` build `251`, Delivery UUID `d0c0f8fd-0742-4d92-bc0d-4c5b640b5d0f`, signed source `b7e46ee337fd75f356e3a10355e5e51cf86d0416` on `main`. Includes the compact Time Machine calendar, annual surplus, backtest exposure redraw and history refresh fixes, and light mode borders. Calendar invariants, simulator screenshots, localization, signed archive and strict IPA signature checks passed. Apple reported `BUILD-STATUS: VALID`, the exact IPA size and MD5 matched, and the `flyingrtx` internal group, `IN_BETA_TESTING` and three localized notes were verified. The App Store draft still selects build 250. Archive, IPA and receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-251`. Installation from TestFlight has not been verified.

- Native Mac internal TestFlight release (2026-12-03): `1.15` build `251` for the separate macOS record `6842266199` (`com.flyingrtx.AssetTimeMachine.mac`). Delivery UUID `5c17a98a-6035-4ef6-9468-fde435eb184f` and clean source revision `aae208b951177891762874136472827782e10604`. Apple reported `BUILD-STATUS: VALID`, `INTERNAL_ONLY`, and `IN_BETA_TESTING`. The signed universal `.pkg` matched Apple's file size and MD5. The `flyingrtx` group has one existing internal tester, and all three localized TestFlight notes were read back. Requires macOS 15.0. Installation from TestFlight has not been verified. Archive, package and receipt: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/Mac-TestFlight-1.15-251`.

- Native Mac local follow-up (2026-11-17): installed source `2fd0848cd7cbcb5d9e9ce9e7b22b4a180a3e9584` adds Time Machine net-asset comparisons against the previous record and the first record in the visible period, with percentages beneath both amounts. Missing or zero baselines show an unavailable percentage; negative baselines use their absolute magnitude. Both values follow the privacy switch. Native/iOS Release compilation, localization1823 and12 calculation checks pass; Chinese, English and hidden-amount fixture captures at800pt were visually checked. An initial capture used the wrong preview flag and was stopped without edit/delete actions; successful captures explicitly use the native preview gate and an in-memory store. Verification: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineVerifications/time-machine-comparison-2fd0848`. Local version remains1.15(247); TestFlight247 remains signed source `88a33f9e58610cf7ad898109000493f32ce35491` and does not include this local follow-up.

- Previous iOS TestFlight release (2026-11-21): `1.15` build `250`, Delivery UUID `8278714f-3ac8-4eb3-8399-85380abf56c3`, signed source `84605872419796c35027971c49277afeee7e7ca9`. Today’s Position Advice opens the shared asset price trend sheet on iOS and Mac. Apple reported `BUILD-STATUS: VALID`. Exact IPA size and MD5, internal `flyingrtx` group membership, `IN_BETA_TESTING` and the three localized TestFlight notes were verified. Archive, IPA and receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-250`.

- Previous TestFlight release (2026-11-17): `1.15` build `247`, Delivery UUID `598e04a7-4308-4ec3-aecd-7dfccd5a3547`, signed source `88a33f9e58610cf7ad898109000493f32ce35491`. Redraws S&P500, Nasdaq, gold and cash as shared bundled vector artwork; these category icons no longer depend on remote logo loading. Apple `BUILD-STATUS: VALID`, exact IPA size/MD5, `flyingrtx`/`IN_BETA_TESTING`, three-locale notes and unchanged App Store build selections verified. iOS simulator and native Mac Release builds, localization1822, distribution signatures/entitlements, app/widget versions, archive/dSYM UUIDs and both packaged asset catalogs pass. All2066 tracked input files match the signing clone before and after builds. `/Applications/资产时光机.app` is signed247 with account/keychain access preserved and all four installed icons rendered and visually checked; previous246 is retained. No personal account/data, physical-phone installation or App Store submission was involved. Sync logic, schema and backend remain unchanged. Durable archive: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-247`.

- Previous TestFlight release (2026-11-17): `1.15` build `246`, Delivery UUID `e8f75308-483a-441d-84aa-decc121a0d1f`, signed source `4c82dbb253119b72cc3c162043d2265f3fd74f4d`. Apple `BUILD-STATUS: VALID`, exact uploaded IPA size/MD5, `flyingrtx`/`IN_BETA_TESTING`, three-locale notes and unchanged App Store build selections verified. Fixes opening Records before startup sync finishes: a later source update rebases proven automatic descendants and uploads their corrected dates. Shared full reconciliation, incremental imports and local upserts preserve manual confirmation/edits, explicit zero/nil, per-day market prices and multi-day copy chains. A once-per-replica-reset repair uses retained acknowledged source versions to correct already-stale245 copies; unproven copies remain untouched. Schema, backend and user account credentials are unchanged. Native126, iOS40, editor42, pure inheritance29, merge41, deletion5, user-edit/quote-clock and conflict-review checks plus localization1822 pass. Local edits and descendants commit atomically; dirty drafts/ownership/revision guards remain. All tests used isolated synthetic stores, without personal-account access or physical-phone validation. This host's installed `/Applications/资产时光机.app` is signed246 with unchanged account/keychain entitlements; daily app data was not opened for testing. Durable archive: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-246`.

- Previous TestFlight release (2026-11-16): `1.15` build `245`, Delivery UUID `2a624765-9bd5-4575-bb62-c860312b1549`, signed client source `137d9c2865777dc83cedce7cbef49e6918bb55c3`; backend `94c47e5e595446808710ab76b40e0dde2483d495`. Apple `BUILD-STATUS: VALID`, exact IPA size/MD5, `flyingrtx` membership/`IN_BETA_TESTING`, three-locale notes and unchanged App Store build selections verified. Shared iOS/native Mac now use versioned daily documents, durable idempotent requests and native history bookmarks, retaining old full-JSON APIs, three-way conflict review, ownership/reset fences and offline recovery. First upgrade performs a verified full reconciliation; rounded old baselines retire only the head shortcut before incremental adoption. MySQL payload columns retain exact JSON numbers in utf8mb4 LONGTEXT with old JSON-mapper compatibility; current reads protect against pre-auth repeatable-read snapshots. Background JSON checkpoints reconstruct outside the user mutex and update only an existing matching account generation; delayed retention keys cannot collide with a recreated account. Original cloud records/identities/revocations match pre-release content digests, and a private verified pre-migration backup is retained outside Git. Native107, iOS21, unchanged editor42, localization1822, scoped backend100 and actual MySQL38 HTTP+5 migration/interoperability checks passed; public8 old/new/replay/JSON-recovery checks passed using a removed disposable account. Public synthetic811-day/13787-entry test: full POST3536690bytes, changed-day POST4680-4681bytes; commit0.0883-0.3978s, immediate receiver0.4896-0.5297s, unchanged checks0.0341-0.4252s. These are public API component timings.. Initial full backend run had 1310 pass/50 skip/3 unrelated failures reproduced on unmodified baseline; those are recorded in validation-summary.json. Physical-phone end-to-end timing was not measured. This host's `/Applications/资产时光机.app` is signed245 with unchanged account/keychain entitlements; the daily app was not launched for tests. Durable archive: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-245`. Intermediate244 is preserved separately and superseded by245.

- Previous TestFlight release (2026-11-16): `1.15` build `243`, Delivery UUID `da05441f-28ef-4d00-b472-2b45c3b188cf`, signed source `9f646fc9e3096a982e4c81274ddfe1bcfeb56217`. Apple `BUILD-STATUS: VALID`, exact uploaded IPA size/MD5, `flyingrtx` membership, `IN_BETA_TESTING` and three-locale notes verified. Completes the seven audit follow-ups: foreground receiving checks every 5 seconds with actionable sync stages/retry; full quote dates on narrow screens; scalable iPhone typography/layout; global amount privacy, protected background previews and private-by-default test notifications; native English statuses, errors, dates and accessibility labels; selecting historical cloud backups with validated local recovery and retained before-image; help/support/privacy with diagnostics limited to version, OS and language. Historical recovery pauses automatic cloud sync until explicit account reassociation. Also preserves iPhone numeric input precision and fixes recursive native window-delegate forwarding discovered during validation; dirty-close Cancel preserves the draft. iOS simulator Debug and signed iOS/native Mac Release builds, localization (1818 keys), 86 isolated cloud/recovery and 42 editor/reminder/privacy/delegate checks passed. Synthetic native UI and 375pt iPhone SE simulator default/max-accessibility-font captures passed. Physical notification delivery, Files-picker interaction, complete VoiceOver navigation and real-network two-device timing were not exercised in this release. `/Applications/资产时光机.app` on this host (`macmini`) is signed 1.15 (243), source `9f646fc9`, with account/keychain access preserved. No personal account/data, phone installation or App Store submission was involved. Durable archive and receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-243`.

- Previous TestFlight release (2026-11-16): `1.15` build `242`, Delivery UUID `dd31d4af-a3dd-449d-a587-d87df6b35cd0`, signed source `92a1f4b2fae771f23be0e7ac87a6bf34d6bf862f`. Apple `BUILD-STATUS: VALID`, `flyingrtx` membership, `IN_BETA_TESTING`, exact uploaded IPA size/MD5 and three-locale notes verified. Native fields separate formatted display from raw input, preserve numeric precision and ignore equivalent edits; close/quit provide Save/Discard/Cancel and retain failed-save drafts. Repeating notifications now prompt users to open the app rather than replaying old balances/advice; explicit one-shot strategy tests retain the fresh-result path. iPhone and native Mac expose offline JSON export/recovery with validation, confirmation, a verified before-image and retained sync journals. Recovery replaces local records and persists a cloud hold across restart/relogin until explicit account association or cloud restore. iOS Debug, signed iOS/native Mac Release, localization, 74 sync/JSON and 31 editor/reminder checks passed; native close/quit and high-precision focus flows were exercised with synthetic records. iPhone SE recovery preview passed; physical notification delivery and iPhone file-picker interaction were not exercised. On this host (`macmini`), `/Applications/资产时光机.app` is signed 1.15 (242), source `92a1f4b2`, with unchanged account/keychain access. No personal account/data, phone installation or App Store submission was involved. Durable archive and receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-242`.

- Product audit follow-up: build 242 handled the four priority findings and first-save validation feedback. Build 243 completes the remaining seven findings; its physical-device and real-network verification limits are recorded above.

- Previous TestFlight release (2026-11-16): `1.15` build `241`, Delivery UUID `6f9b2781-9dda-49f8-9952-2e8039c66321`, signed source `2045031e2474c657a024c0fef5e89aa5c0bd14c4`. Apple `BUILD-STATUS: VALID`, `flyingrtx` internal-group membership, `IN_BETA_TESTING` and three-locale notes verified. Save debounce is reduced from 6 to 0.6 seconds; startup session checks run in parallel under one token refresh, and acknowledged cloud heads persist across restart while retaining ownership, baseline, pending-write and conflict guards. iOS/native Mac Release builds, localization and 64 isolated sync protection checks passed. A disposable ordinary account measured a real 2.7 MB public-API upload at 2.249 seconds and was removed afterward; these component timings are not physical-phone end-to-end measurements. Exact Apple IPA size/MD5, source manifest, strict signatures, distribution entitlements and archive/IPA/dSYM UUIDs passed. The local `/Applications/资产时光机.app` is signed build 241 with source `2045031e`; account/keychain access is unchanged and daily records were not used for testing. Mac mini was not updated in this release. No phone installation, App Store build replacement or external Beta submission was performed. Durable archive, IPA and verification receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-241`.

- Previous TestFlight release (2026-11-15): `1.15` build `240`, Delivery UUID `e7c2782f-69cf-43d7-bae3-bcc684c7fd79`, signed source `98499adff189959367b43f55d9292d613ce7c274`. Apple `BUILD-STATUS: VALID`, existing `flyingrtx` internal-group membership and `IN_BETA_TESTING` verified. Shows the quote market date in the record editor and keeps it after manual refresh; source changes relative to 239 are limited to this date fix and the build number. iOS/native Mac Release compilation, Catalyst Debug compilation, localization and two real-API editor refreshes passed before packaging. All 2056 source files matched the independent signing clone; archive/export strict signatures, distribution entitlements, app/widget versions and archive/IPA/dSYM UUIDs, exact Apple IPA size/MD5 and three-locale TestFlight notes passed verification. No phone installation, App Store build replacement or external Beta submission was performed. Durable archive, IPA and verification receipts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-240`. Temporary signing checkout and attributable build caches are removed after archival.

- Native Mac idle CPU fix (2026-11-09): both installed apps use source `d2176dc` (native 1.15 / build 238). Cooperative exports reuse one validated value snapshot only for the same ModelContainer and unchanged synchronous save revision. Live periodic CPU work fell from about 2.05 to 0.24 seconds; stationary Energy Impact read 0.0, but the reported 1111.7 peak was not reproduced. Native/iOS builds, localization and 42 focused cloud/cache checks passed. Existing TestFlight 238 remains signed source `cc843fd`; no new phone build was published for this Mac follow-up. See `docs/verification/mac-idle-export-20261109/`.

- Previous TestFlight release (2026-11-09): 1.15 build 239, Delivery UUID 97b4dffb-a16e-488c-b221-2d162e510679, signed source 2b370d6747a941ed3cce489536b20c5c00e826c6. Apple VALID, flyingrtx internal-group membership and IN_BETA_TESTING verified. Replaces the stale in-app black/gold brand resource with approved white/gold artwork and uses it in the native toolbar; also includes the previously verified idle export cache. Both installed native Mac apps updated and reopened as 1.15 (239). Native/iOS Release and localization passed; exact Apple artifact, package signatures/entitlements/UUIDs, compiled iOS brand resource and three-locale notes verified. Reuses the unchanged d2176dc cloud/cache code's 42 checks. No formal App Store/external Beta submission or agent phone installation. Durable artifacts: /Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-239; see docs/verification/unified-brand-239-20261109/.

### Historical releases and operational notes

- Previous TestFlight release (2026-11-09): `1.15` build `238`, Delivery UUID `7d48db86-f8e3-4ec8-a4b0-5bcb39a87dd8`, signed source `cc843fd697ae44cbca382241150dbaecc8eb467f`. Apple `VALID`, existing `flyingrtx` group membership and `IN_BETA_TESTING` verified. Reuses decoder-local date results (real-backup decoding 2.866 → 0.227 seconds, decoded bytes identical) and avoids full transfers after quote-only updates when the authenticated cloud head is unchanged; manual edits still upload. Focused cloud checks 37/37, parser checks, native/iOS builds, localization, exact Apple artifact and package checks passed; three-locale notes read back. Both installed native Mac apps updated and opened as 1.15 (238); the Mac mini device provisioning profile was corrected without changing the app/account identity. No App Store/external Beta submission or agent personal-phone installation; total phone sync speed remains unmeasured. Durable artifacts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-238`; see `docs/verification/cloud-sync-speed-238-20261109/`.

- Previous TestFlight release (2026-11-09): `1.15` build `237`, Delivery UUID `7624daa0-e03e-4383-9c96-2567ecd05fa8`, signed source `1ddaded08d3033af6de1266b9140791ba8bd6ff7`. Apple `VALID`, internal group `flyingrtx` membership and `IN_BETA_TESTING` verified. Fixes automatic same-account recovery and latest manual field edits versus quotes/copies. Focused cloud checks 34/34, reconciliation/deletion checks, native/iOS builds, localization, strict distribution package checks, exact Apple ASSET size/MD5 and three-locale notes passed. User confirmed successful automatic phone sync; speed remains a follow-up. No App Store/external Beta submission or agent personal-phone installation. Durable artifacts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.15-237`; see `docs/verification/automatic-cloud-sync-237-20261109/`.

- Previous TestFlight release (2026-11-04): `1.14` build `236`, Delivery UUID `705e1cdf-77a6-4735-9512-d8b689a9a261`, Apple `BUILD-STATUS: VALID`, internal group `flyingrtx` confirmed `IN_BETA_TESTING`. Signed source `85e50874abe44e0a60eae10df29b287a10c4216b` changes only the app icon and build number relative to released 235. The warm-white/champagne-gold icon matches the new master pixel for pixel in the exported IPA. Localization audit, iOS/macOS asset compilation, signed archive/export, strict signatures, distribution entitlements, binary/dSYM UUID matching and Apple IPA size/MD5 matching passed; three-locale TestFlight notes were read back. App Store review remains `WAITING_FOR_REVIEW` on build `235`. No personal-device installation was performed. Durable artifacts: `/Users/xiangjunsheng/Library/Application Support/AssetTimeMachineReleases/TestFlight-1.14-236`; see `docs/verification/white-gold-testflight-236-20261104/`.

- Previous TestFlight release: version `1.14` build `224`, Delivery UUID `0e15eb8d-1502-47b5-ac49-56c5ba7dbb8b`, Apple `BUILD-STATUS: VALID`, `flyingrtx` internal group `IN_BETA_TESTING` with membership confirmed. Signed source `0c5530d086c1cd0f1937cefcfb9a2263cf7ccf63` on `codex/settings-ledger-testflight-224`, based on released build 223 plus the settings ledger redesign. Reuses shared fonts/colors, retains the gain/loss color control and prior cloud/Time Machine fixes. Three native checks, localization, signed archive/export, strict package metadata/permissions, three-locale notes and independent Apple readbacks passed. No formal App Store or external Beta submission; physical-device acceptance remains unverified. Durable artifacts: `/Volumes/江波龙/Allprojects/AssetTimeMachine/build/TestFlight-1.14-224`; see `docs/verification/settings-ledger-224/receipt.json`.
- Previous TestFlight release: version `1.14` build `220`, Delivery UUID `32265fc2-59ac-4e91-8fa7-961e8f755f7b`, Apple `BUILD-STATUS: VALID`, existing `flyingrtx` internal group `IN_BETA_TESTING`. Signed source `a388ed545312f151551f7e8bff1f2ba26c52bd70` on `codex/testflight-settings-219` merges verified sync recovery while retaining the exact 219 settings page and strategy code. Adds field-level historical conflict review, durable confirmations and guarded retries; approved native Mac B/logo work remains merged. Localization, Debug simulator build, signed Release archive/export, strict signature/IPA metadata, Apple validation/upload, three-locale notes and independent internal-group readback passed. The source-identical recovery retains 50 isolated transport checks. One-time Aqua jobs exited successfully and were unloaded without changing keychain permissions. Durable artifacts: `/Volumes/小姐姐新家/策略研究数据/AssetTimeMachine/releases/TestFlight-1.14-220`. Physical-device upgrade/sync acceptance remains pending. See `docs/verification/sync-release-220/README.md`.

- Previous TestFlight release: version `1.14` build `219`, Delivery UUID `551709a2-52a9-4eb7-82cf-bbd6ab8375c1`, Apple `BUILD-STATUS: VALID`, existing `flyingrtx` internal group `IN_BETA_TESTING`. Signed source `7ff18372b3cf1d33b14d41c18a4c285d89ef8fe6` on `codex/testflight-settings-219` retains published 218 cloud-sync fixes and changes only settings alignment plus the build number. Debug simulator build, localization, signed Release archive/export, strict signature, Apple package validation/upload and three-locale notes passed. A one-time Aqua LaunchAgent from an independent internal-disk clone completed signing and upload automatically; no keychain permissions were changed. Durable artifacts: `/Volumes/小姐姐新家/策略研究数据/AssetTimeMachine/releases/TestFlight-1.14-219`. Physical-device visual acceptance remains pending. See `docs/verification/settings-release-219/receipt.json`.

- Native Mac local cloud repair (2026-10-24): installed `/Applications/资产时光机.app` from `4df733c`, retaining the existing app-group/keychain identity. Home and Settings use a dedicated cloud sheet; activation refreshes immediately and foreground-only polling runs every 60 seconds. Model-backed views rebuild after cloud import. Native builds now include version/build/source metadata. Release signing, 30 isolated sync checks, dark/light sheet captures and a live normal import/history refresh passed; personal runtime evidence stays outside Git. See `docs/verification/mac-cloud-20261024/README.md`.
- Previous TestFlight release: version `1.14` build `218`, Delivery UUID `d4fcc8dd-484f-4a3b-a677-8d964bce57c1`, Apple `VALID` and internal `IN_BETA_TESTING`. Signed source `b92c2a9b25434fef2a48d78ef63adfc0f248d01d` on `codex/macos-app` retains published 216 runtime updates and repairs derived-quote conflicts, multi-day inherited records, deletion aliases, reconnect retries and uncertain upload acknowledgments. The intermediate 217 was expired after a final offline-chain regression exposed a remaining case. Focused merge/deletion/inheritance checks, 42 isolated transport checks, actual old-store migration, native build and signed archive/export passed. Three-locale notes and the original internal group were verified. No external beta review; physical iPhone acceptance awaits installation. Mac 217 data matched a fresh read-only cloud archive; Mac 218 was subsequently installed and opened after the user confirmed quit, with its signature, executable and data-access entitlements verified. See `docs/verification/sync-release-218/`.
- Previous TestFlight release: version `1.14` build `216`, Delivery UUID `c00fbd66-d0df-47aa-90b6-ef91516b2b2e`, Apple `BUILD-STATUS: VALID` and internal `IN_BETA_TESTING`. Signed source `f521c61c232de0d388ca7ea29fc99f5583cf5089` was pushed on `codex/single-indicator-gold-nasdaq-20261008`. Retains the recent build-215 UI/sync work and ships the current-rule overlay/input corrections plus 23 exact full-history catalog metric triples through 2026-10-22, natural periods and the 0.025% fee / zero-slippage caption. Unqualified NFCI/QUAL headline scores and the obsolete high-score archive panel are absent. Forty-one focused core tests, iOS Simulator/Native Mac builds, localization and actual iPhone Simulator strategy-library display passed. Desktop-session signed archive/export, Apple validation/upload and three-locale notes passed; no external beta review was submitted. This remains a post-hoc historical replay, not PIT/OOS or physical-device acceptance. Artifacts: `build/TestFlight-1.14-216`; see `docs/verification/current-strategy-metrics-20261024/receipt.json`.

- Previous TestFlight release: version `1.14` build `215`, Delivery UUID `d8dcb900-d787-4a03-b203-03a9e08fd9f9`, Apple `VALID` and internal `IN_BETA_TESTING`. Signed source `d71f6e30da2a1a605a702bbeb2fb1b2dc7ce5e39` was pushed on `codex/macos-app` before archiving. Integrates the committed build-214 chart updates, consistent iOS actions/copy/adaptive layouts, chart-popover dismissal, and the completed deterministic V4 calculation fix imported with exact source bindings. Existing V4 evidence covers the pair strategy and matched parent, not every strategy or OOS/PIT certification. Final simulator compilation, localization audit, signed archive/export and three-locale TestFlight notes pass. macmini research working files are preserved. See `docs/verification/ui-polish-20261024/receipt.json`.
- Previous TestFlight release: version `1.14` build `211`, Delivery UUID `b0f37373-5dbc-4e74-ac52-77273541c200`, Apple `VALID` and internal `IN_BETA_TESTING`. Signed source `f8f5f269eddb4c42f5ac3bb35e0191c0efcaaa35` was pushed on `codex/macos-app` before archiving. Repairs the remaining build-210 legacy migration gap by matching the stored full fingerprint against current-account historical backups before three-way reconciliation; real conflicts remain blocked. Adds local JSON export to iOS cloud settings and distinguishes a missing historical baseline from verified divergent edits. Thirty isolated sync checks, native compilation, iOS compilation/archive and localization audit pass. Real phone synchronization remains unverified. See `docs/verification/cloud-sync-211-20261023/receipt.json`.
- Previous TestFlight release: version `1.14` build `210`, Delivery UUID `e274365e-2bc7-44b0-ac76-d9e38c4f0fd8`, Apple `VALID` and internal `IN_BETA_TESTING`. Signed source `dc1b327cae17121774f11d683a99ce2bd919f328` was pushed on `codex/macos-app` before archiving. Integrates the KVO/KE25 iOS release branch and the latest build-209 source, and fixes legacy account association with backup-first, conflict-preserving synchronization. iOS/native Mac compilation, three-locale audit and isolated sync checks passed; real phone financial-data synchronization is not claimed. Artifacts: `/Volumes/小姐姐新家/AssetTimeMachine-Sync-TestFlight-20261023/TestFlight-1.14-210`. See `docs/verification/cloud-sync-210-20261023/receipt.json`.
- Previous TestFlight release: version `1.14` build `207`, Delivery UUID `b7b1789c-11ca-45b4-b121-c0e5e3760af2`, App Store Connect `BUILD-STATUS: VALID` and internal `IN_BETA_TESTING`. Signed source commit `eb8acc64a1b91d10240117072ba971d0d5778351`, pushed on `codex/ios-kvo-testflight-20261022`; isolated checkout `/Volumes/江波龙/Allprojects/AssetTimeMachine-kvo-release`, physical artifacts `/Volumes/小姐姐新家/AssetTimeMachine-KVO-TestFlight-20261022/TestFlight-1.14-207`. See `docs/verification/kvo-ios-20261023/receipt.json`.
- Build 207 adds the KVO price–volume portfolio to experimental backtests and daily advice, reusing the shipped KE25 parent/75–25 mixture and original settlement engine. All5735 original research targets match key/Float64 bits, original account/fills and a real native/quantity prefix pass, the KE25 control remains unchanged, and the production API exercises both advice and backtest through2026-10-21. Simulator compilation, signed archive/export, Apple processing and three-locale TestFlight notes pass. It does not certify Sharpe>=1.3, supplier quantity units/PIT or physical-device UI acceptance. All73 bound original research Core sources remain unchanged.
- Previous TestFlight release: version `1.14` build `206`, Delivery UUID `aecc6d81-038f-4298-9b60-87acc0107e5f`, App Store Connect `BUILD-STATUS: VALID` and internal `IN_BETA_TESTING`, artifact directory `build/TestFlight-1.14-206` in the isolated release checkout `/Users/xiangjunsheng/.codex/worktrees/atm-testflight-206/AssetTimeMachine`. The signed archive was built from source commit `6844c72`, pushed on `codex/testflight-1-14-206-20261021`; the canonical research checkout remains unchanged.
- Build 206 ships the KE25 live strategy, historical backtest and latest-completed-period daily allocation advice from `d55d7d8`. This does not promote its historical control role, change the default recommendation, or certify future performance. Simulator Debug compilation, signed Release archive/export, Apple validation/upload and independent ASC processing/internal-testing readback passed. See `docs/verification/testflight-206-20261021/receipt.json`.
- Build 206 test evidence: the Release run executed 513 core tests with 2 existing skips and 27 failures caused by missing explicit frozen-input paths; supplying the exact hash-checked original files and rerunning only those 27 tests passed with zero failures. Other Release cases and worker tests passed. The separate Debug unit run exceeded a strategy-configuration thread stack and is retained as a failure, not a passing check.
- Signing session pitfall verified on 2026-10-21: an unlocked Login keychain was readable from the desktop Terminal session but the background tool session returned `User interaction is not allowed` and `codesign` returned `errSecInternalComponent`. Do not infer that the user has not unlocked it. Run the normal automatic archive and distribution export in the desktop login session; do not force `Apple Distribution` onto an automatically development-signed archive or change keychain permissions to work around the session. The desktop archive/export succeeded without password disclosure or keychain permission changes.
- Automated signing verified on 2026-10-27: a one-time user-owned LaunchAgent bootstrapped into the existing `gui/<uid>` Aqua session can run the maintained release helper with the already authorized signing identities. First use a read-only keychain probe; stage an independent clean clone on the internal disk because a GUI job may lack removable-volume access. Verify exact source HEAD and preserve failed output before retrying. Unload the one-time jobs after final Apple/internal-group readback. This completed 219 without Terminal interaction, password disclosure, new certificates or keychain access-control changes.
- Previous TestFlight release: version `1.14` build `205`, Delivery UUID `842b2a4d-c40d-4b0d-beda-5c544ee6a6dc`, App Store Connect `BUILD-STATUS: VALID` and internal `IN_BETA_TESTING`, artifact directory `build/TestFlight-1.14-205`. The archive was built from clean, pushed source commit `bdd0c5b`.
- Build 205 restores the complete Time Machine changes: two-decimal CNY for selected total/net assets and liabilities, a gold-equivalent gram row when gold is enabled, green positive surplus bars, exact daily net assets and change from start, and tap-to-dismiss chart selection. Simulator Debug build and three-locale audit passed before archive.
- Earlier TestFlight builds: `204` (Delivery UUID `75a089d6-ae0e-46e9-954b-c512582f113b`), `203` (Delivery UUID `884d8f27-6d14-4a23-87e8-4483df6a86ff`), `202` (Delivery UUID `7b63d6d5-0e90-4ae4-bb3e-6c43624932b3`), and `201` (Delivery UUID `b2283a01-2be6-42ff-9eea-280bced94ed2`). The prior note incorrectly attributed build 204's UUID to build 202.
- Before future TestFlight releases, check the highest build in App Store Connect, verify every intended UI change is committed and pushed in the checkout used for archiving, and record that exact source commit with the Delivery UUID. Multiple local checkouts exist and previously diverged.

- Earlier TestFlight release: version `1.14` build `201`, Delivery UUID `b2283a01-2be6-42ff-9eea-280bced94ed2`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.14-201`.
- Build 201 ships the clock-v3 backtest execution model: strict signal/execution separation, real-session execution checks, cross-venue sell-before-buy settlement, calendar-time cash accrual, observed-frequency metrics, refreshed App-engine baselines, and stale-data protection for current allocation advice. It moves the corrected gold–Nasdaq dual-trend strategy to the recommended catalog position while retaining the balanced strategy as the migration-safe default. It also includes the build-200 monthly-expense estimator and widget/appearance refinements.
- Previous TestFlight release: version `1.14` build `200`, Delivery UUID `4d659e37-4f51-438c-8d2a-07022bce64a9`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.14-200`.
- Build 200 adds the compact unified monthly-expense estimator in Settings, with monthly/annual filtering, inline entry, annual-to-monthly conversion, swipe deletion, local persistence, and Dashboard monthly-expense synchronization. It also packages the current app/widget appearance refinements and three-locale copy.
- Previous TestFlight release: version `1.13` build `198`, Delivery UUID `ed7fc6be-eb2b-4a3b-96de-57975a0b95d8`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.13-198`.
- Build 198 adds ratio/amount switching to Quant rebalance advice, makes record quick editors auto-focus without a redundant keyboard gap, compacts direct-amount editing, adds the Dashboard financial-freedom progress sweep, and makes manual market refreshes request fresh overview, FX, and history data.
- Previous TestFlight release: version `1.13` build `197`, Delivery UUID `f833711f-a997-4ef9-9f36-3dac85acfb94`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.13-197`.
- Build 197 expands the basic strategy selection, removes repeated curated badges from picker rows, and smooths Today Strategy staged progress.
- Previous TestFlight release: version `1.13` build `196`, Delivery UUID `a2da6fec-e0a2-43cc-b28f-2b1ce7696eb1`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.13-196`.
- Build 196 packages the unified today/history record editor, keyboard-aware Modal positioning, the Research Agent policy/workspace hardening, and the public strategy-catalog alignment fix.
- Previous TestFlight release: version `1.13` build `195`, Delivery UUID `a1c8613f-13c7-49af-bb4e-5647860ab8af`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.13-195`.
- Build 195 packages the record-page quantity-refresh fix, the Research Agent execution/preparation workers, and the public strategy-catalog alignment fix.
- Previous TestFlight release: version `1.13` build `192`, Delivery UUID `ed9d358f-7243-434a-ac26-0f3e154ca493`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.13-192`.
- Build 192 moves the TestFlight train from 1.12 to 1.13 because App Store Connect closed 1.12 after approval. It packages the current `main`, including recorded-holding mapping to strategy assets and the latest strategy-validation research alignment, without changing the recorded validation gate claims.
- Previous TestFlight release: version `1.12` build `191`, Delivery UUID `2824e09a-d7cc-440c-9de7-a6bdfba51da2`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.12-191`.
- Earlier TestFlight release: version `1.12` build `190`, Delivery UUID `7be5b75a-4941-4718-8899-082fbb29670c`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.12-190`.
- Build 190 refines the Quant result ruler controls with current-date alignment and pinch zoom, removes redundant Dashboard allocation and financial-independence copy, and standardizes the share poster on the unified brand logo. It also rebuilds Time Machine trend-video presentation around the generated background, moves the smaller app logo and title to the bottom, and adds a collapsible export surface for saving to Files or Photos and opening the video in other apps while preserving the pinned App-engine strategy baseline.
- Earlier TestFlight release: version `1.12` build `189`, Delivery UUID `ed4cb688-2f5f-4aad-bc58-bc690ea365f7`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.12-189`.
- Build 189 commits the focused asset-recording onboarding, settings overview, market-logo propagation, and three-year diversified simulator data refresh. It also fixes Quant result shared-date invalidation so the net-value and per-asset exposure guides remain synchronized, removes the duplicate bottom time axes, joins the two chart plots into one continuous selected-date guide, and moves the exposure title and average-position summary below the exposure chart while preserving the pinned App-engine strategy baseline.
- Earlier TestFlight release: version `1.12` build `188`, Delivery UUID `b8973fd1-024b-49e7-8096-689fee6b6d73`, App Store Connect status `BUILD-STATUS: VALID`, artifact directory `build/TestFlight-1.12-188`.
- Build 188 replaces the long first-run tutorial with a focused two-step asset-recording flow on the real Records screen. Users start from common asset categories or the full catalog, may save an explicit zero value, can resume or skip after cancellation, and see the saved real row highlighted without duplicating untouched seeded bank-card or property items. The flow is localized across all three supported locales and preserves the existing data model and pinned App-engine strategy baseline.
- Build 186 brings the Time Machine ruler and value-popover interaction to Quant result charts with shared multi-asset values, strengthens Financial Independence warning and projection presentation, and fixes backend-logo propagation plus manual market-price refresh across currencies, commodities, indices, ETFs, and A-shares. It also replaces the record quick editor with the selected flat private-banking bottom sheet, keeps units, live prices, and recorded market value visible without nested card chrome, and preserves the pinned App-engine strategy baseline.
- Build 185 replaces the Time Machine screen with a flatter date-ruler-led layout, aligns its selected ruler and chart guide into one continuous axis, compacts the daily net-assets hierarchy, unifies portfolio and benchmark hover values, and refines monthly and annual surplus visualization. It also ships the latest record swipe actions and Financial Independence projection controls while keeping the pinned App-engine strategy baseline unchanged.
- Build 184 redesigns the Dashboard as a flatter daily wealth overview with cloud backup in the top-right, a compact allocation summary, and a restored Financial Independence projection chart with consistent income/expense colors, privacy-aware values, and an explainable year-to-date surplus detail sheet. It also consolidates add/edit/delete asset recording, adds reusable backend market-logo caching, completes the related three-locale copy, and keeps the pinned App-engine strategy baseline unchanged.
- Build 183 unifies backend-driven A-share and ETF catalogs across Records and Quant, lets users choose any supported product strategy for daily rebalancing, and adds unit-aware portfolio recording with live CNY market-price and market-value previews. It preserves existing SwiftData records, expands cloud-sync cache invalidation for market-linked holdings, and keeps the pinned App-engine strategy baseline unchanged.
- Build 182 ships the refined NFCI prospective-validation record in Quant: each frozen forward strategy opens its own validation evidence, shows retrospective robustness, factor evidence, preregistered cross-asset results, and server-backed append-only OOS progress. OOS milestones are scoped to the selected frozen strategy, and freeze date is distinguished from the ledger baseline signal date.
- Build 181 commits and packages the finalized NFCI forward-watch workflow, server forward-snapshot execution path, multi-series backtest share poster, and Time Machine selected-point value popover. The changed screens were recaptured on iPhone 17 Pro Max and archived under OneDrive `Changed-Pages-2026-08-15-build181`.
- Build 179 restores accounting clarity to the unified Time Machine chart: total assets, net assets, and liabilities use their actual CNY values on the left axis, while enabled gold and market benchmarks use relative change on the right axis. It also adds explicit scale copy, professional compact amount labels, accurate accessibility values, and preserves independent legend toggles without changing the pinned App-engine strategy baseline.
- Build 178 ships the latest generalized backtest and market-data support changes from `main`, including the expanded remote market parsing path and localization compatibility updates.
- Build 177 adds a polished Quant backtest share poster with strategy curves and key metrics, and consolidates Time Machine portfolio values plus optional gold and market indices into one indexed trend chart. Total assets, net assets, and liabilities are enabled by default; market benchmarks start disabled, every legend item can be toggled independently, and the obsolete standalone comparison charts are removed.
- Build 176 replaces scattered language preferences with one app-wide language store, applies language changes after the Settings selector dismisses, removes double-localization paths, and adds runtime format safeguards plus a mandatory localization audit to prevent future language-switch crashes. It also unifies Quant chart legend/zoom placement and colors, compacts record and Time Machine layouts, restores symmetric comparison controls and year-axis padding, and adds the App Store rating entry without changing the pinned App-engine strategy baseline.
- Build 175 unifies newly completed and saved Quant backtests on one full-screen result page, combines value and per-asset exposure charts behind shared legend and zoom controls, compacts result metrics and Quant entry spacing, and makes the Dashboard Today Strategy action navigate directly to Quant while removing the duplicate strategy sheet and obsolete fallback code. The pinned App-engine strategy baseline remains unchanged.
- Build 174 replaces the aggregate-only exposure timeline with per-asset allocation histories, a high-contrast multi-series chart, and a dashed total-exposure reference. New saved backtests persist bounded extrema-aware asset series while older records retain aggregate fallback compatibility; the pinned App-engine strategy baseline remains unchanged.
- Build 173 professionalizes 196 English localizations across strategies, backtests, DCA, assets, and financial-independence surfaces; standardizes financial terminology such as Sharpe ratio, drawdown, volatility, and cash; and prevents compact paired backtest labels from truncating. English, Simplified Chinese, and Traditional Chinese cold launches, localization audit, simulator visual QA, and Debug/Release builds all pass.
- Build 172 adds an actual daily total-exposure timeline to live and newly saved Quant backtests, preserves exact average exposure alongside an extrema-retaining sampled curve, and keeps the static chart clear of vertical-scroll gestures. It also compacts recent-backtest rows, adds a persistent eye toggle for zero-balance record assets, lets long asset names wrap cleanly, and removes redundant asset-selector subtitles without changing the pinned product-strategy baseline.
- Build 171 replaces the record system's fixed gold/crypto choice with a backend-derived market asset catalog grouped into indices, commodities, precious metals, and crypto. Custom account names such as bank or broker Nasdaq holdings can now bind explicitly to the same symbol used by daily advice; DCA and strategy backtests reuse the same categorized selectors, load newly selected history on demand, and convert USD, HKD, JPY, and USDT series consistently into CNY. It also adds symbol-specific icons and preserves legacy record/import compatibility without changing the pinned product-strategy baseline.
- Build 170 removes English truncation from Quant backtest rows, strategy-library badges, position headers, and the Time Machine period selector by using adaptive multi-line layouts instead of compressed text. It also completes the three-locale catalog audit and live strategy relocalization, hardens App/server backtest parity for strict date parsing, stale FX rejection, USD OHLC conversion, stateful range slicing, and saved curve round-trips, and adds the shared Swift worker package plus nine regression tests without changing the pinned product-strategy baseline.
- Build 169 replaces the indefinite daily-strategy spinner with real staged progress for market-data preparation, strategy target calculation, and current-position matching across the Quant page and dashboard strategy sheet. It also groups rotation executions by rebalance event and uses explicit buy, reduce, and exit action labels so recent-trade rows describe the actual operation instead of repeating a generic rebalance name.
- Build 168 replaces the Quant page's simplified strategy picker with the same searchable, tiered `AdvancedStrategyLibrarySheet` used by advanced backtests, while limiting daily advice to strategies that can produce portfolio target weights. It also removes the redundant market-source and next-trading-day footer blocks from the daily position advice surface, retaining only signal and portfolio-record dates; strategy calculations and the pinned App-engine baseline are unchanged.
- Build 167 makes rebalance actions follow the computed position delta, so an inferred current weight of zero and a positive target now produces `买入` instead of `未记录` when it clears the existing trade threshold; a truly missing portfolio snapshot still remains target-only. It also centralizes the curated product registry and shows a consistent `精选` badge in the Quant strategy selector, strategy library, Settings reminder selector, and Today Strategy surface without changing the pinned App-engine baseline.
- Build 166 reduces the strategy library to `精选` and `基础`, groups product strategies into `稳健` / `均衡` / `进取` tiers and basic strategies into `趋势` / `反转` families, adds mechanism-specific strategy icons, and flattens nested row chrome. It also ships higher-contrast current/target allocation colors, a privacy-safe eye toggle that hides operation amounts by default, concise product strategy names, and migration away from superseded research entries without changing the pinned App-engine baseline.
- Build 165 lets users switch the active daily-advice strategy directly from the Quant page, promotes `无杠杆低噪增强` as the first recommended choice, unifies the product strategy registry, and shares advice computation/cache across Quant, Dashboard, and notification flows.
- Build 164 adds a flat, compact daily position-advice surface to the Quant tab with current/target allocation donuts, aligned action rows, and market-data provenance; removes redundant labels and nested card chrome; restores visible foreground test notifications with precise permission/error feedback; and makes the low-noise strategy's weight aggregation deterministic across processes without changing its pinned product baseline.
- Build 163 adds the independent product strategy `无杠杆低噪增强`. On the 2026-08-10 pinned App-engine fixture it records 14.45% annualized return, 7.93% maximum drawdown, and 1.509 Sharpe after 1% fee and 0.05% slippage; 2020+ annualized return is 16.87% and 2022+ is 20.39%. The strategy uses strict T−1 signals, caps both target and actual gross exposure at 100%, never permits financed exposure or negative cash, and reduces unnecessary same-leader rebalancing with volatility-tiered turnover bands while allowing faster gold reweighting in extreme volatility.
- Build 162 removes the multi-second tab-switch stalls by stabilizing feature-store lifetimes, bounding mounted tab trees, moving dashboard/time-machine projections and backtest preparation off the main actor, and serializing deferred saves with destructive cloud reconciliation so responsiveness no longer trades away edit/import consistency.
- Build 161 further reduces chart and vertical-scroll jank by avoiding per-render date-array allocation, caching sampled points, axes, domains, and summary metrics, lazily mounting detail charts, deferring refresh work during scrolling, and resolving horizontal gesture intent before chart scrubbing begins.
- Build 160 reduces chart interaction jank by deduplicating and sampling rendered points, using nearest-point binary lookup, bounding mounted tabs, and allowing horizontal chart scrubbing only after horizontal intent wins so vertical page scrolling remains responsive.
- Build 156 upgrades the existing `无融资置信度恢复` entry with strict-T−1 online calibration of leadership-transition reliability. After each gold, Nasdaq, S&P 500, or China-equity leadership handoff, the next 10 sessions update a Beta(2,2) posterior; future transitions execute at least 50% and approach full migration as realized reliability improves, while risk reductions and cash exits remain immediate. On the pinned App-engine fixture it records 11.18% annualized return, 7.24% maximum drawdown, and 1.499 Sharpe after 1% fee and 0.05% slippage; since-2020, recent-10Y, and since-2022 Sharpe are 1.494, 1.347, and 1.546, with gross exposure capped at 100% and no negative cash days.
- Build 155 replaces the existing `无融资置信度恢复` implementation under the same strategy ID and catalog entry. On the pinned App-engine fixture it records 11.30% annualized return, 7.25% maximum drawdown, and 1.489 Sharpe after 1% fee and 0.05% slippage; since-2020, recent-10Y, and since-2022 Sharpe are 1.480, 1.333, and 1.532. It also ships the neutral graphite / warm ivory visual-system refinement, calmer SF Pro hierarchy, simplified strategy-library rows, and keyboard-dismiss improvements.
- Build 154 fixes the strategy-library catalog so `无融资置信度恢复` is visible in `策略大全`; strategy logic and pinned metrics are unchanged from build 153.
- Build 153 refines `无融资置信度恢复` with low-confidence A-share pruning, a mature Nasdaq light brake, and low-gross Nasdaq residual cleanup. On the pinned App-engine fixture it records 11.01% annualized return, 7.41% maximum drawdown, and 1.341 Sharpe after 1% fee and 0.05% slippage; since-2020, recent-10Y, and since-2022 Sharpe are 1.347, 1.200, and 1.375 respectively, with executed gross exposure capped at 100% and no negative cash days.
- Build 152 unifies the app palette around neutral graphite / warm ivory surfaces with restrained champagne-gold accents, reduces card shadow weight, and replaces the rounded display type system with a calmer SF Pro hierarchy across shared typography, dashboard charts, snapshot metrics, and time-machine charts.
- The app base API should return from `https://api.flyingrtx.com`.
- If market-data freshness looks wrong, separate these layers before fixing:
  - app cache / `RemoteMarketStore.historySeries`
  - public history endpoint response
  - backend daily history table
  - latest price cache
  - upstream provider behavior
- Production server access and backend deployment details may use private credentials. Do not infer or expose secrets; use existing local config or ask the user.
