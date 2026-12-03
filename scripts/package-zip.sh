#!/bin/bash
# Zips dist/VideoEditeur.app for sharing (for example as a GitHub release asset).
# ditto keeps Unix permissions, the code signature and extended attributes; zip tools that do not
# (Windows "Send to › Compressed folder", some third-party compressors) drop the executable bit,
# and the unzipped app then shows "can't be opened".
#
#   scripts/package-zip.sh                  build, then write dist/VideoEditeur.app.zip
#   scripts/package-zip.sh --no-build       zip the app already in dist
#   scripts/package-zip.sh [--no-build] out.zip
set -euo pipefail
cd "$(dirname "$0")/.."
build=1
if [[ "${1:-}" == "--no-build" ]]; then build=0; shift; fi
OUT="${1:-dist/VideoEditeur.app.zip}"
APP="$PWD/dist/VideoEditeur.app"
if (( build )); then ./scripts/build-app.sh; fi
[[ -x "$APP/Contents/MacOS/VideoEditeur" ]] || { echo "Missing or not executable: $APP/Contents/MacOS/VideoEditeur" >&2; exit 1; }
codesign --verify --deep --strict "$APP"
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT"

# Check what a recipient gets: unpack into a temporary folder.
CHECK="$(mktemp -d)"
trap 'rm -rf "$CHECK"' EXIT
ditto -x -k "$OUT" "$CHECK"
UNPACKED="$CHECK/VideoEditeur.app"
[[ -x "$UNPACKED/Contents/MacOS/VideoEditeur" ]] || { echo "Unzipped executable lost its permission" >&2; exit 1; }
codesign --verify --deep --strict "$UNPACKED" || { echo "Unzipped app fails its signature check" >&2; exit 1; }
if unzip -Z "$OUT" | grep -q -E '(__pycache__|\.DS_Store)'; then echo "Archive contains caches or Finder files" >&2; exit 1; fi
printf 'Packaged: %s (%s)\n' "$OUT" "$(du -h "$OUT" | cut -f1 | tr -d ' ')"
echo "Unzipped app is executable and its signature is valid."
echo "Ad-hoc signed, not notarized: on another Mac the first launch is blocked; open it once, then System Settings › Privacy & Security › Open Anyway."
