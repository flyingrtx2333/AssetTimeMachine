#!/usr/bin/env bash
set -euo pipefail

# Native Mac TestFlight one-command publisher (App ID 6842266199 / com.flyingrtx.AssetTimeMachine.mac).
# Acquires host-wide publisher.lock BEFORE touching any directory, checks App Store Connect for existing
# builds/uploads, refuses to overwrite existing local archives/receipts, archives from clean git snapshot,
# verifies exact Apple ASSET MD5/size, polls VALID, writes 3 localized notes, links flyingrtx, and writes receipt.

# Serialize all AssetTimeMachine releases on this Mac before any filesystem or ASC actions.
if [[ "${ATM_RELEASE_LOCK_HELD:-0}" != 1 ]]; then
    exec python3 - "$0" "$@" <<'LOCK'
import fcntl, os, pathlib, subprocess, sys
folder = pathlib.Path.home() / "Library/Caches/AssetTimeMachineRelease"
folder.mkdir(parents=True, exist_ok=True)
with (folder / "publisher.lock").open("a+") as handle:
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit("Another AssetTimeMachine release is active on this Mac. Wait for it to finish.")
    os.environ["ATM_RELEASE_LOCK_HELD"] = "1"
    result = subprocess.run(["/bin/bash", sys.argv[1], *sys.argv[2:]], pass_fds=(handle.fileno(),))
    raise SystemExit(result.returncode)
LOCK
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ASC_ENV="${ASC_ENV:-$HOME/.appstoreconnect/assettimemachine.env}"
TEAM_ID="8BPSC5L74V"
MAC_APP_ID="6842266199"
REV="$(git -C "$REPO_ROOT" rev-parse HEAD)"
VERSION=""
BUILD=""
NOTE_ZH=""
NOTE_HANT=""
NOTE_EN=""
FORCE_CLEAN_LOCAL_DIR=0

usage() {
    cat <<'USAGE'
Usage:
  scripts/release_mac_testflight.sh [--version 1.15] [--build 254] [--rev <sha>] \
      [--notes-zh "..."] [--notes-hant "..."] [--notes-en "..."] \
      [--force-clean-local-dir]

Defaults:
  --version / --build read from AssetTimeMachine.xcodeproj/project.pbxproj
  --rev defaults to HEAD
  --force-clean-local-dir allows replacing an UNPUBLISHED local retry dir (never deletes a dir with release-receipt.json)
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --build) BUILD="$2"; shift 2 ;;
        --rev) REV="$2"; shift 2 ;;
        --notes-zh) NOTE_ZH="$2"; shift 2 ;;
        --notes-hant) NOTE_HANT="$2"; shift 2 ;;
        --notes-en) NOTE_EN="$2"; shift 2 ;;
        --force-clean-local-dir) FORCE_CLEAN_LOCAL_DIR=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; usage >&2; exit 64 ;;
    esac
done

if [[ -z "$VERSION" || -z "$BUILD" ]]; then
    read -r DETECTED_BUILD DETECTED_VERSION < <(python3 - "$REPO_ROOT/AssetTimeMachine.xcodeproj/project.pbxproj" <<'PY'
from pathlib import Path
import re, sys
text = Path(sys.argv[1]).read_text()
builds = sorted(set(re.findall(r"CURRENT_PROJECT_VERSION = ([^;]+);", text)))
versions = sorted(set(re.findall(r"MARKETING_VERSION = ([^;]+);", text)))
assert len(builds) == 1 and len(versions) == 1, f"Inconsistent versions: {builds}, {versions}"
print(builds[0], versions[0])
PY
)
    BUILD="${BUILD:-$DETECTED_BUILD}"
    VERSION="${VERSION:-$DETECTED_VERSION}"
fi

NOTE_ZH="${NOTE_ZH:-$VERSION ($BUILD)：原生 Mac 内部测试版本更新。}"
NOTE_HANT="${NOTE_HANT:-$VERSION ($BUILD)：原生 Mac 內部測試版本更新。}"
NOTE_EN="${NOTE_EN:-$VERSION ($BUILD): Native Mac internal TestFlight build update.}"

set -a
# shellcheck disable=SC1090
source "$ASC_ENV"
set +a

if [[ ! -f "${ASC_KEY_PATH:-}" && -f "$HOME/.appstoreconnect/AuthKey_${ASC_KEY_ID}.p8" ]]; then
    export ASC_KEY_PATH="$HOME/.appstoreconnect/AuthKey_${ASC_KEY_ID}.p8"
fi
[[ -f "$ASC_KEY_PATH" ]] || { echo "Missing ASC_KEY_PATH: ${ASC_KEY_PATH:-}" >&2; exit 66; }

REL_DIR="$HOME/Library/Application Support/AssetTimeMachineReleases/Mac-TestFlight-${VERSION}-${BUILD}"

# Guard 1: Never delete an existing published archive or overwrite an existing dir unexpectedly.
if [[ -e "$REL_DIR" ]]; then
    if [[ -f "$REL_DIR/release-receipt.json" ]]; then
        echo "Refusing to overwrite published release archive (release-receipt.json exists): $REL_DIR" >&2
        echo "Bump CURRENT_PROJECT_VERSION / pass a new --build number." >&2
        exit 73
    fi
    if [[ "$FORCE_CLEAN_LOCAL_DIR" -ne 1 ]]; then
        echo "Refusing to overwrite existing local release dir: $REL_DIR" >&2
        echo "Inspect it first, or pass --force-clean-local-dir for an unpublished retry." >&2
        exit 73
    fi
fi

# Guard 2: Verify App Store Connect does NOT already have this build or a started upload BEFORE touching local dirs.
echo "[0/5] Preflight: checking App Store Connect for existing Mac build $VERSION ($BUILD)"
MAC_APP_ID="$MAC_APP_ID" BUILD="$BUILD" python3 - <<'PY'
import base64, json, os, pathlib, sys, time, urllib.parse, urllib.request
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils

app_id = os.environ["MAC_APP_ID"]
number = os.environ["BUILD"]

def make_token():
    key = serialization.load_pem_private_key(pathlib.Path(os.environ["ASC_KEY_PATH"]).read_bytes(), password=None)
    now = int(time.time())
    b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
    head = b64(json.dumps({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}, separators=(",", ":")).encode())
    pay = b64(json.dumps({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}, separators=(",", ":")).encode())
    sig_der = key.sign(f"{head}.{pay}".encode(), ec.ECDSA(hashes.SHA256()))
    r, s = utils.decode_dss_signature(sig_der)
    return f"{head}.{pay}.{b64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"

def asc_get(resource, **params):
    url = "https://api.appstoreconnect.apple.com/v1/" + resource.lstrip("/")
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + make_token()})
    with urllib.request.urlopen(req, timeout=45) as resp:
        return json.loads(resp.read().decode())["data"]

existing_builds = asc_get("builds", **{"filter[app]": app_id, "filter[version]": number, "fields[builds]": "version,processingState"})
if existing_builds:
    sys.exit(f"Refusing to publish: Apple already has Mac build {number}: {existing_builds[0]['id']} ({existing_builds[0]['attributes']})")

uploads = asc_get(f"apps/{app_id}/buildUploads", **{"filter[cfBundleVersion]": number, "filter[platform]": "MAC_OS"})
for upload in uploads:
    attrs = upload["attributes"]
    if attrs["state"]["state"] != "AWAITING_UPLOAD" or attrs["uploadedDate"]:
        sys.exit(f"Refusing to publish: Apple already has an active/completed upload for build {number}: {upload['id']} ({attrs['state']})")
    assets = asc_get(f"buildUploads/{upload['id']}/buildUploadFiles")
    if any(item["attributes"]["assetType"] == "ASSET" for item in assets):
        sys.exit(f"Refusing to publish: Apple already has a main ASSET package for build {number}: {upload['id']}")
print(f"ASC preflight OK: build {number} is free on App Store Connect.")
PY

if [[ -e "$REL_DIR" && "$FORCE_CLEAN_LOCAL_DIR" -eq 1 ]]; then
    rm -rf "$REL_DIR"
fi
mkdir -p "$REL_DIR/source" "$REL_DIR/export" "$REL_DIR/upload"
printf '%s\n' "$REV" > "$REL_DIR/source-revision.txt"

cat > "$REL_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>destination</key>
    <string>export</string>
    <key>method</key>
    <string>app-store-connect</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
</dict>
</plist>
PLIST

cat > "$REL_DIR/UploadOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>destination</key>
    <string>upload</string>
    <key>method</key>
    <string>app-store-connect</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
</dict>
</plist>
PLIST

echo "[1/5] Exporting clean git archive $REV -> $REL_DIR/source"
git -C "$REPO_ROOT" archive "$REV" | tar -x -C "$REL_DIR/source"

echo "[2/5] Archiving AssetTimeMachineNativeMac $VERSION ($BUILD)"
xcodebuild archive \
    -project "$REL_DIR/source/AssetTimeMachineNativeMac/AssetTimeMachineNativeMac.xcodeproj" \
    -scheme AssetTimeMachineNativeMac \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$REL_DIR/DerivedData" \
    -archivePath "$REL_DIR/AssetTimeMachine.xcarchive" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD" \
    INFOPLIST_KEY_ATMSourceRevision="$REV" \
    INFOPLIST_KEY_ITSAppUsesNonExemptEncryption=NO \
    > "$REL_DIR/archive.log" 2>&1 || { tail -n 120 "$REL_DIR/archive.log"; exit 1; }

echo "[3/5] Exporting signed Mac App Store .pkg"
xcodebuild -exportArchive \
    -archivePath "$REL_DIR/AssetTimeMachine.xcarchive" \
    -exportPath "$REL_DIR/export" \
    -exportOptionsPlist "$REL_DIR/ExportOptions.plist" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    > "$REL_DIR/export.log" 2>&1 || { tail -n 120 "$REL_DIR/export.log"; exit 1; }

echo "[4/5] Uploading & verifying MD5/size + TestFlight distribution"
REPO_ROOT="$REPO_ROOT" VERSION="$VERSION" BUILD="$BUILD" REV="$REV" REL_DIR="$REL_DIR" \
MAC_APP_ID="$MAC_APP_ID" \
NOTE_ZH="$NOTE_ZH" NOTE_HANT="$NOTE_HANT" NOTE_EN="$NOTE_EN" \
python3 - <<'PY'
import base64, datetime, hashlib, json, os, pathlib, shutil, subprocess, sys, threading, time, urllib.parse, urllib.request
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils

sys.path.insert(0, str(pathlib.Path(os.environ["REPO_ROOT"]) / "scripts"))
from mac_testflight_verification import group_contains_build, records, verify_distribution

rel = pathlib.Path(os.environ["REL_DIR"])
version = os.environ["VERSION"]
number = os.environ["BUILD"]
app_id = os.environ["MAC_APP_ID"]
notes = {
    "zh-Hans": os.environ["NOTE_ZH"],
    "zh-Hant": os.environ["NOTE_HANT"],
    "en-US": os.environ["NOTE_EN"],
}

def make_token():
    key = serialization.load_pem_private_key(pathlib.Path(os.environ["ASC_KEY_PATH"]).read_bytes(), password=None)
    now = int(time.time())
    b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
    head = b64(json.dumps({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}, separators=(",", ":")).encode())
    pay = b64(json.dumps({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}, separators=(",", ":")).encode())
    sig_der = key.sign(f"{head}.{pay}".encode(), ec.ECDSA(hashes.SHA256()))
    r, s = utils.decode_dss_signature(sig_der)
    return f"{head}.{pay}.{b64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"

def asc_req(method, resource, params=None, body=None):
    url = "https://api.appstoreconnect.apple.com/v1/" + resource.lstrip("/")
    if params:
        url += "?" + urllib.parse.urlencode(params)
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": "Bearer " + make_token()}
    if data is not None:
        headers["Content-Type"] = "application/json"
    for attempt in range(4):
        try:
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            with urllib.request.urlopen(req, timeout=45) as resp:
                raw = resp.read().decode()
                return json.loads(raw) if raw else {}
        except Exception as exc:
            if attempt == 3:
                raise
            print(f"Transient ASC error ({exc}), retrying...", flush=True)
            time.sleep(5)

def asc_get(resource, **params):
    return asc_req("GET", resource, params=params)["data"]

tmp = rel / "upload-tmp"
capture = rel / "uploaded-assets"
tmp.mkdir(exist_ok=True)
capture.mkdir(exist_ok=True)
sys_tmp = pathlib.Path(os.environ.get("TMPDIR", "/tmp")).resolve()
env = {**os.environ, "TMPDIR": str(tmp) + "/"}
started_at = time.time()
finished = threading.Event()
def retain():
    seen = set()
    while True:
        cands = list(tmp.rglob("*.pkg")) + list(sys_tmp.glob("XcodeDistPipeline.*/Packages/AssetTimeMachine.pkg"))
        for bundle in sys_tmp.glob("*AssetTimeMachine*.itmsp"):
            cands.extend(bundle.rglob("*.pkg"))
        for item in cands:
            try:
                if not item.is_file():
                    continue
                st = item.stat()
                if st.st_mtime < started_at - 2:
                    continue
                ident = (st.st_dev, st.st_ino)
                if ident in seen:
                    continue
                dst = capture / f"{len(seen):02d}-{item.name}"
                try:
                    os.link(item, dst)
                except OSError:
                    shutil.copy2(item, dst)
                seen.add(ident)
            except OSError:
                continue
        if finished.wait(0.15):
            return
t = threading.Thread(target=retain, daemon=True)
t.start()
try:
    cmd = [
        "xcodebuild", "-exportArchive",
        "-archivePath", str(rel / "AssetTimeMachine.xcarchive"),
        "-exportPath", str(rel / "upload"),
        "-exportOptionsPlist", str(rel / "UploadOptions.plist"),
        "-allowProvisioningUpdates",
        "-authenticationKeyPath", os.environ["ASC_KEY_PATH"],
        "-authenticationKeyID", os.environ["ASC_KEY_ID"],
        "-authenticationKeyIssuerID", os.environ["ASC_ISSUER_ID"],
    ]
    with (rel / "upload.log").open("w") as log:
        res = subprocess.run(cmd, env=env, stdout=log, stderr=subprocess.STDOUT)
finally:
    finished.set()
    t.join()
if res.returncode != 0:
    print((rel / "upload.log").read_text()[-2000:], flush=True)
    sys.exit(res.returncode)

query = {"filter[cfBundleShortVersionString]": version, "filter[cfBundleVersion]": number, "filter[platform]": "MAC_OS"}
for poll in range(1, 31):
    uploads = asc_get(f"apps/{app_id}/buildUploads", **query)
    complete = []
    for u in uploads:
        for f in asc_get(f"buildUploads/{u['id']}/buildUploadFiles"):
            if f["attributes"]["assetType"] == "ASSET" and f["attributes"]["assetDeliveryState"]["state"] == "COMPLETE":
                complete.append((u, f))
    if not complete:
        print(f"[poll {poll}] Waiting for Apple COMPLETE ASSET...", flush=True)
        time.sleep(20)
        continue
    upload, asset = complete[-1]
    attrs = asset["attributes"]
    checksum = attrs["sourceFileChecksums"]["file"]
    assert checksum["algorithm"] == "MD5"
    cands = sorted((rel / "uploaded-assets").glob("*.pkg")) + sorted((rel / "export").glob("*.pkg"))
    matched = None
    for p in cands:
        if p.stat().st_size == attrs["fileSize"]:
            raw = p.read_bytes()
            if hashlib.md5(raw).hexdigest().lower() == checksum["hash"].lower():
                matched = (p, hashlib.sha256(raw).hexdigest())
                break
    assert matched is not None, f"ARTIFACT_MATCH failed: size={attrs['fileSize']} MD5={checksum['hash']}"
    pkg, sha256 = matched
    print(f"[poll {poll}] ARTIFACT_MATCH: {pkg.name} size={attrs['fileSize']} MD5={checksum['hash']}", flush=True)

    builds = asc_get("builds", **{"filter[app]": app_id, "filter[version]": number, "fields[builds]": "version,processingState,buildAudienceType,minOsVersion"})
    if not builds:
        time.sleep(20)
        continue
    build = builds[0]
    build_id = build["id"]
    battrs = build["attributes"]
    if battrs["processingState"] == "PROCESSING":
        time.sleep(20)
        continue
    assert battrs["processingState"] == "VALID", f"Unexpected state: {battrs['processingState']}"

    groups = records(asc_req, f"apps/{app_id}/betaGroups")
    flying = next(g for g in groups if g["attributes"]["name"] == "flyingrtx" and g["attributes"]["isInternalGroup"])
    group_id = flying["id"]

    existing = {r["attributes"]["locale"]: r for r in records(asc_req, f"builds/{build_id}/betaBuildLocalizations")}
    for loc, txt in notes.items():
        if loc in existing:
            asc_req("PATCH", f"betaBuildLocalizations/{existing[loc]['id']}", body={"data": {"type": "betaBuildLocalizations", "id": existing[loc]["id"], "attributes": {"whatsNew": txt}}})
        else:
            asc_req("POST", "betaBuildLocalizations", body={"data": {"type": "betaBuildLocalizations", "attributes": {"locale": loc, "whatsNew": txt}, "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})

    link = {"type": "builds", "id": build_id}
    if not group_contains_build(asc_req, group_id, build_id):
        asc_req("POST", f"betaGroups/{group_id}/relationships/builds", body={"data": [link]})

    verified_notes, internal_state = verify_distribution(asc_req, build_id, group_id, notes)
    receipt = {
        "version": version,
        "build": number,
        "platform": "MAC_OS",
        "bundleId": "com.flyingrtx.AssetTimeMachine.mac",
        "source": os.environ["REV"],
        "appId": app_id,
        "buildId": build_id,
        "deliveryId": upload["id"],
        "buildProcessingState": battrs["processingState"],
        "internalBuildState": internal_state,
        "internalGroup": "flyingrtx",
        "internalGroupId": group_id,
        "pkg": pkg.name,
        "pkgSize": attrs["fileSize"],
        "pkgAppleMD5": checksum["hash"],
        "pkgSHA256": sha256,
        "serverArtifactMatched": True,
        "localizedTestNotes": verified_notes,
        "checkedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    }
    (rel / "release-receipt.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    print("MAC_TESTFLIGHT_OK", build_id, flush=True)
    sys.exit(0)
sys.exit("Timed out waiting for Apple to process Mac build")
PY