# Native macOS App Guidelines (`AssetTimeMachineNativeMac`)

## Project Structure & pbxproj Gotcha
- `AssetTimeMachineNativeMac/AssetTimeMachineNativeMac.xcodeproj` uses **explicit `PBXFileReference` / `PBXBuildFile` entries** (unlike the root iOS project's folder-synchronized group).
- Whenever you add, split, or rename a Swift file under `AssetTimeMachineNativeMac/Sources/` or a shared file under `AssetTimeMachine/` that the Mac target compiles, you **must** update `AssetTimeMachineNativeMac.xcodeproj/project.pbxproj` and run `make build-mac`.

## Build, Preview & Runtime Rules
- Bundle ID: `com.flyingrtx.AssetTimeMachine.mac` (App Store Connect App ID `6842266199`, min macOS 15.0).
- Local build & install: `scripts/run_native_mac.sh` (retains at most one `-Previous.app`; never create timestamped copies).
- Disposable Release compile check: `make build-mac` (`bash scripts/validate_xcode_build.sh native`).
- Preview / capture flags (DEBUG): `-macPreview` uses an in-memory SwiftData store and disables automatic cloud sync, market refresh, widget writes, and notification scheduling.
- Default window: `920 × 640`, minimum `820 × 560`. Share SwiftData models, `Packages/ATMSync`, and cloud sync clients with iOS.
