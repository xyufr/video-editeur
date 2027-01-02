#!/bin/bash
# Publishes the version in VERSION as a GitHub release, which installed copies then offer as an update.
# Before running: raise VERSION, commit and push. Needs the GitHub CLI (gh), signed in.
#
#   scripts/release.sh             release notes from the commits since the last release
#   scripts/release.sh notes.md    release notes from a file
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
REPO="xyufr/video-editeur"
ZIP="dist/VideoEditeur.app.zip"
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first." >&2; exit 1; }
git fetch --quiet --tags origin
COMMIT="$(git rev-parse HEAD)"
[[ -n "$(git branch -r --contains "$COMMIT")" ]] || { echo "Push this commit first." >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then echo "$TAG already exists: raise VERSION." >&2; exit 1; fi
if [[ -n "${1:-}" ]]; then NOTES=(--notes-file "$1"); else NOTES=(--generate-notes); fi
./scripts/check.sh
./scripts/package-zip.sh
# The updater refuses a package whose version differs from its tag.
BUILT="$(plutil -extract CFBundleShortVersionString raw dist/VideoEditeur.app/Contents/Info.plist)"
[[ "$BUILT" == "$VERSION" ]] || { echo "Built $BUILT, expected $VERSION" >&2; exit 1; }
gh release create "$TAG" "$ZIP" --repo "$REPO" --target "$COMMIT" --title "$TAG" --latest "${NOTES[@]}"
