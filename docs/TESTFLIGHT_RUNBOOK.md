# TestFlight Release Runbook

> Extracted from root `AGENTS.md` so routine tasks do not load 180+ lines of manual release steps.
> Prefer `make release-ios` (`scripts/release_testflight.sh`) and `make release-mac` (`scripts/release_mac_testflight.sh`).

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

