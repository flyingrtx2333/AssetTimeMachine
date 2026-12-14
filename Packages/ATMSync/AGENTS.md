# ATMSync Package Guidelines

- Zero-dependency Foundation-only Swift Package shared by iOS (`AssetTimeMachine`) and Native Mac (`AssetTimeMachineNativeMac`).
- Run tests in ~2s via `make test-sync` (`swift test --package-path Packages/ATMSync --scratch-path /tmp/atm-spm-sync-build`).
- To add a new cross-platform synced preference: add a `Codable, Sendable, Equatable` field to `SyncedPreferences`, wire its merge rule in `SyncedPreferencesMerge.merge`, and add a unit test in `ATMSyncTests`.
- Never import SwiftUI, UIKit, AppKit, or SwiftData here; keep this module pure Foundation and strictly `Sendable`.
