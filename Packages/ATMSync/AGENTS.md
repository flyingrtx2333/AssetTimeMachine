# ATMSync Package Guidelines

- Zero-dependency Foundation-only Swift Package shared by iOS (`AssetTimeMachine`) and Native Mac (`AssetTimeMachineNativeMac`).
- Run tests in ~2s via `make test-sync` (`swift test --package-path Packages/ATMSync --scratch-path /tmp/atm-spm-sync-build`).
- To add a new cross-platform synced preference: add an optional field to `SyncedPreferences`, update `isEmpty`, `SyncedPreferencesMerge.merge`, and the store’s `currentPreferences` / `applySyncedPreferences`. Keep keys distinct from the top-level backup fields.
- Test old backups and round trips with `make test-regressions` in addition to package tests. The cloud header and full backup use the same flat preference keys.
- Never import SwiftUI, UIKit, AppKit, or SwiftData here; keep this module pure Foundation and strictly `Sendable`.
