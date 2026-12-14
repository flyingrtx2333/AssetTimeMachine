# Backtest & Strategy Research Rules

> Extracted from root `AGENTS.md`. Read this file before modifying backtest logic, running strategy research, or reporting strategy metrics.

### Factor/strategy-library research sync rule

- Every formal factor or strategy candidate that reaches a recorded result must be archived to the matching FlyingrtxFast library, regardless of PASS/FAIL. Rejected candidates are intentionally retained to prevent survivorship bias. Strategy-architecture candidates such as `HR-A/B/C` belong only in the strategy library and must not be uploaded as factors.
- A formal factor study is not operationally closed until its `factor-library-v1` manifest exists, remote validation succeeds, it is published, and the production import status is `completed` with `failed_count=0`.
- A formal strategy study is not operationally closed until every recorded PASS/FAIL candidate is included in a `strategy-library-v2` manifest, remote validation succeeds, it is published with `scripts/publish_strategy_library_manifest.py`, and `--status-only` reports `completed` with `failed_count=0`. A local `candidate-metrics` file by itself is never a completed strategy archive.
- After each completed factor- or strategy-research trial: generate/update the matching manifest, run remote `--validate-only`, publish with the matching maintained helper, run `--status-only`, and reconcile the expected candidate count against the research ledger.
- Preserve preregistration/result artifacts and the original lifecycle status; never promote or hide a failed factor or strategy merely to make either library look cleaner.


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

