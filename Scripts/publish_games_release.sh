#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Publishes a signed MacSuite release (DMG, ARM64 ZIP, clean git source archive,
# SHA256SUMS.txt, and update feed metadata) atomically to VM2 (games.snumood.com).
#
# Usage:
#   Scripts/publish_games_release.sh [--notes-file path/to/notes.md] [--prerelease] [--allow-dirty]
#
# Prerequisites:
#   - Clean committed git tree matching the packaged release.
#   - ./build.sh --install --package has already built dist/MacSuite-<ver>.dmg,
#     dist/MacSuite-<ver>-arm64.zip, and dist/SHA256SUMS.txt.
#   - Passwordless Tailscale SSH to VM2 (ubuntu@100.68.91.10) with sudo -n.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

NOTES_FILE=""
IS_PRERELEASE="false"
ALLOW_DIRTY="false"
VM2_HOST="${MACSUITE_VM2_HOST:-ubuntu@100.68.91.10}"
REMOTE_ROOT="/opt/acquire/macsuite_releases"
BASE_URL="https://games.snumood.com"
EXPECTED_BUNDLE_ID="com.wmyung.macsuite"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes-file)
            NOTES_FILE="$2"
            shift 2
            ;;
        --prerelease)
            IS_PRERELEASE="true"
            shift
            ;;
        --allow-dirty)
            ALLOW_DIRTY="true"
            shift
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"

# Strict version & build validation to prevent path traversal or injection.
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?$ ]]; then
    echo "Invalid CFBundleShortVersionString: $VERSION" >&2
    exit 1
fi
if [[ ! "$BUILD" =~ ^[0-9]+$ ]]; then
    echo "Invalid CFBundleVersion: $BUILD" >&2
    exit 1
fi

if [[ "$ALLOW_DIRTY" != "true" ]]; then
    if ! git diff --quiet || ! git diff --cached --quiet; then
        echo "Tracked working tree has uncommitted changes. Commit before publishing so DMG and source archive match." >&2
        exit 1
    fi
fi

TAG="v${VERSION}"
DMG="dist/MacSuite-${VERSION}.dmg"
ZIP="dist/MacSuite-${VERSION}-arm64.zip"
SRC_TAR="dist/MacSuite-${VERSION}-source.tar.gz"
SUMS="dist/SHA256SUMS-${VERSION}.txt"

if [[ ! -s "$DMG" ]] || [[ ! -s "$ZIP" ]]; then
    echo "Missing packaged artifacts ($DMG / $ZIP). Run ./build.sh --install --package first." >&2
    exit 1
fi

TMP_WORK="$(mktemp -d)"
DMG_MNT=""
cleanup() {
    if [[ -n "$DMG_MNT" ]]; then
        hdiutil detach "$DMG_MNT" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_WORK"
}
trap cleanup EXIT

echo "▸ Verifying signed DMG & embedded MacSuite.app identity ($DMG)…"
codesign -v --strict "$DMG"
DMG_MNT="$TMP_WORK/mnt"
mkdir -p "$DMG_MNT"
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$DMG_MNT" >/dev/null

APP_IN_DMG="$DMG_MNT/MacSuite.app"
if [[ ! -d "$APP_IN_DMG" ]]; then
    echo "DMG does not contain MacSuite.app" >&2
    exit 1
fi
APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_IN_DMG/Contents/Info.plist")"
APP_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_IN_DMG/Contents/Info.plist")"
APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_IN_DMG/Contents/Info.plist")"
if [[ "$APP_ID" != "$EXPECTED_BUNDLE_ID" ]] || [[ "$APP_VER" != "$VERSION" ]] || [[ "$APP_BUILD" != "$BUILD" ]]; then
    echo "DMG app metadata mismatch: id=$APP_ID ver=$APP_VER build=$APP_BUILD (expected $EXPECTED_BUNDLE_ID $VERSION $BUILD)" >&2
    exit 1
fi
codesign -v --deep --strict "$APP_IN_DMG"
APP_SIGN_INFO="$(codesign -dvv "$APP_IN_DMG" 2>&1)"
if grep -q "Signature=adhoc" <<< "$APP_SIGN_INFO"; then
    echo "Refusing to publish ad-hoc signed MacSuite.app" >&2
    exit 1
fi
codesign -d --extract-certificates="$TMP_WORK/app-cert-" "$APP_IN_DMG" >/dev/null 2>&1
if [[ ! -s "$TMP_WORK/app-cert-0" ]]; then
    echo "Failed to extract signing leaf certificate from MacSuite.app" >&2
    exit 1
fi
LEAF_SHA1="$(openssl x509 -inform DER -in "$TMP_WORK/app-cert-0" -noout -fingerprint -sha1 | sed 's/.*=//;s/://g')"
codesign -v --strict -R="certificate leaf = H\"${LEAF_SHA1}\"" "$DMG"
hdiutil detach "$DMG_MNT" -force >/dev/null 2>&1 || true
DMG_MNT=""

echo "▸ Building clean git source archive ($SRC_TAR)…"
git archive --format=tar.gz --prefix="MacSuite-${VERSION}/" HEAD -o "$SRC_TAR"

echo "▸ Computing SHA-256 checksums ($SUMS)…"
(
    cd dist
    shasum -a 256 \
        "MacSuite-${VERSION}.dmg" \
        "MacSuite-${VERSION}-arm64.zip" \
        "MacSuite-${VERSION}-source.tar.gz" \
        > "SHA256SUMS-${VERSION}.txt"
)

DMG_BYTES="$(stat -f%z "$DMG")"
ZIP_BYTES="$(stat -f%z "$ZIP")"
SRC_BYTES="$(stat -f%z "$SRC_TAR")"
DMG_SHA="$(awk 'NR==1{print $1}' "$SUMS")"
ZIP_SHA="$(awk 'NR==2{print $1}' "$SUMS")"
SRC_SHA="$(awk 'NR==3{print $1}' "$SUMS")"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
GIT_SHA="$(git rev-parse --short HEAD)"

python3 - "$VERSION" "$BUILD" "$TAG" "$IS_PRERELEASE" "$PUBLISHED_AT" "$GIT_SHA" \
    "$DMG_BYTES" "$ZIP_BYTES" "$SRC_BYTES" "$DMG_SHA" "$ZIP_SHA" "$SRC_SHA" \
    "$BASE_URL" "$NOTES_FILE" "$TMP_WORK/release.json" <<'PY'
import json, pathlib, sys

(
    version, build, tag, prerelease_s, published_at, git_sha,
    dmg_b, zip_b, src_b, dmg_sha, zip_sha, src_sha,
    base_url, notes_file, out_path
) = sys.argv[1:]

if notes_file and pathlib.Path(notes_file).is_file():
    body = pathlib.Path(notes_file).read_text(encoding="utf-8").strip()
else:
    changelog = pathlib.Path("CHANGELOG.md").read_text(encoding="utf-8")
    marker = f"- MacSuite v{version}:"
    idx = changelog.find(marker)
    if idx >= 0:
        rest = changelog[idx:]
        lines = rest.splitlines()
        picked = [lines[0]]
        for ln in lines[1:]:
            if ln.startswith("- MacSuite v") or ln.startswith("## "):
                break
            picked.append(ln)
        body = "\n".join(picked).strip()
    else:
        body = f"MacSuite v{version} (build {build})"

entry = {
    "version": version,
    "build": build,
    "tag_name": tag,
    "name": f"MacSuite {tag}",
    "prerelease": prerelease_s == "true",
    "draft": False,
    "published_at": published_at,
    "commit": git_sha,
    "html_url": f"{base_url}/apps/macsuite/",
    "body": body,
    "assets": [
        {
            "name": f"MacSuite-{version}.dmg",
            "browser_download_url": f"{base_url}/api/macsuite-feed/dmg/{version}/MacSuite-{version}.dmg",
            "web_download_url": f"{base_url}/api/macsuite/files/{version}/MacSuite-{version}.dmg",
            "size": int(dmg_b),
            "sha256": dmg_sha,
            "kind": "dmg",
        },
        {
            "name": f"MacSuite-{version}-arm64.zip",
            "browser_download_url": f"{base_url}/api/macsuite/files/{version}/MacSuite-{version}-arm64.zip",
            "web_download_url": f"{base_url}/api/macsuite/files/{version}/MacSuite-{version}-arm64.zip",
            "size": int(zip_b),
            "sha256": zip_sha,
            "kind": "zip",
        },
        {
            "name": f"MacSuite-{version}-source.tar.gz",
            "browser_download_url": f"{base_url}/api/macsuite/files/{version}/MacSuite-{version}-source.tar.gz",
            "web_download_url": f"{base_url}/api/macsuite/files/{version}/MacSuite-{version}-source.tar.gz",
            "size": int(src_b),
            "sha256": src_sha,
            "kind": "source",
        },
        {
            "name": f"SHA256SUMS-{version}.txt",
            "browser_download_url": f"{base_url}/api/macsuite/files/{version}/SHA256SUMS-{version}.txt",
            "web_download_url": f"{base_url}/api/macsuite/files/{version}/SHA256SUMS-{version}.txt",
            "size": pathlib.Path(f"dist/SHA256SUMS-{version}.txt").stat().st_size,
            "kind": "checksums",
        },
    ],
}
pathlib.Path(out_path).write_text(json.dumps(entry, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY

echo "▸ Uploading MacSuite ${TAG} artifacts to VM2 (${VM2_HOST})…"
REMOTE_STAGE="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$VM2_HOST" 'mktemp -d /tmp/macsuite-stage.XXXXXX')"
if [[ ! "$REMOTE_STAGE" =~ ^/tmp/macsuite-stage\.[A-Za-z0-9]{6,}$ ]]; then
    echo "Unexpected remote staging path: $REMOTE_STAGE" >&2
    exit 1
fi
scp -o BatchMode=yes -o ConnectTimeout=10 \
    "$DMG" "$ZIP" "$SRC_TAR" "$SUMS" "$TMP_WORK/release.json" \
    "${VM2_HOST}:${REMOTE_STAGE}/"

# Pass staging directory as fixed validated positional arg; version is read and re-validated from release.json.
ssh -o BatchMode=yes -o ConnectTimeout=10 "$VM2_HOST" sudo -n python3 - "$REMOTE_STAGE" "$REMOTE_ROOT" <<'REMOTE_PY'
import json, os, pathlib, re, shutil, sys

stage_dir = pathlib.Path(sys.argv[1]).resolve()
root_dir = pathlib.Path(sys.argv[2]).resolve()

if not str(stage_dir).startswith("/tmp/macsuite-stage.") or not stage_dir.is_dir():
    raise SystemExit(f"Invalid stage_dir: {stage_dir}")
if root_dir != pathlib.Path("/opt/acquire/macsuite_releases"):
    raise SystemExit(f"Invalid root_dir: {root_dir}")

new_entry = json.loads((stage_dir / "release.json").read_text(encoding="utf-8"))
version = str(new_entry.get("version", ""))
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?", version):
    raise SystemExit(f"Invalid version in release.json: {version!r}")

root_dir.mkdir(parents=True, exist_ok=True)
ver_dir = (root_dir / version).resolve()
tmp_ver = (root_dir / f".{version}.tmp").resolve()
if ver_dir.parent != root_dir or tmp_ver.parent != root_dir:
    raise SystemExit("Resolved version directory escapes root_dir")

if tmp_ver.exists():
    shutil.rmtree(tmp_ver)
tmp_ver.mkdir(parents=True, exist_ok=True)

for fname in [
    f"MacSuite-{version}.dmg",
    f"MacSuite-{version}-arm64.zip",
    f"MacSuite-{version}-source.tar.gz",
    f"SHA256SUMS-{version}.txt",
]:
    shutil.copy2(stage_dir / fname, tmp_ver / fname)
    os.chmod(tmp_ver / fname, 0o644)

if ver_dir.exists():
    shutil.rmtree(ver_dir)
tmp_ver.rename(ver_dir)

index_path = root_dir / "releases.json"
releases = []
if index_path.is_file():
    try:
        loaded = json.loads(index_path.read_text(encoding="utf-8"))
        if isinstance(loaded, list):
            releases = loaded
    except Exception:
        releases = []

releases = [r for r in releases if r.get("version") != version]
releases.insert(0, new_entry)

stable = [r for r in releases if not r.get("prerelease") and not r.get("draft")]
latest_entry = stable[0] if stable else releases[0]

def write_atomic(path: pathlib.Path, obj):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.chmod(tmp, 0o644)
    tmp.replace(path)

# Public-feed safe views (DMG-only assets, never leaking source archive URLs!)
def feed_view(entry):
    dmg_assets = [
        {
            "name": a["name"],
            "browser_download_url": a["browser_download_url"],
            "size": a.get("size"),
        }
        for a in entry.get("assets", [])
        if a.get("kind") == "dmg" or str(a.get("name", "")).endswith(".dmg")
    ]
    return {
        "tag_name": entry["tag_name"],
        "name": entry.get("name", entry["tag_name"]),
        "prerelease": bool(entry.get("prerelease", False)),
        "draft": bool(entry.get("draft", False)),
        "published_at": entry.get("published_at"),
        "html_url": entry.get("html_url"),
        "body": entry.get("body", ""),
        "assets": dmg_assets,
    }

write_atomic(index_path, releases)
write_atomic(root_dir / "feed_releases.json", [feed_view(r) for r in releases[:15]])
write_atomic(root_dir / "feed_latest.json", feed_view(latest_entry))

shutil.rmtree(stage_dir, ignore_errors=True)
print(f"OK: published MacSuite v{version} to {root_dir} ({len(releases)} release(s) indexed)")
REMOTE_PY

echo "✓ Published MacSuite ${TAG} to games.snumood.com!"
