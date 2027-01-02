#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swift-cache"
VERSION="$(tr -d '[:space:]' < VERSION)"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "VERSION must look like 1.2.0" >&2; exit 1; }
swift build --disable-sandbox -c release --product VideoEditeur
APP="$PWD/dist/VideoEditeur.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Fresh copy of the skill, without Python caches or Finder files.
rm -rf "$APP/Contents/Resources/SubtitleSkill"
ditto Assets/Skills/video-generate-multilingual-subtitles "$APP/Contents/Resources/SubtitleSkill"
find "$APP/Contents/Resources/SubtitleSkill" \( -name __pycache__ -o -name .DS_Store \) -prune -exec rm -rf {} +
cp .build/release/VideoEditeur "$APP/Contents/MacOS/VideoEditeur"
ICON_SOURCE="$PWD/Assets/Brand/video-editeur-logo-v1.png"
ICON_SET="$PWD/.build/AppIcon.iconset"
mkdir -p "$ICON_SET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SOURCE" --out "$ICON_SET/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" "$ICON_SOURCE" --out "$ICON_SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_SET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>视频工坊</string>
<key>CFBundleDisplayName</key><string>视频工坊</string>
<key>CFBundleIdentifier</key><string>local.videoediteur.studio</string>
<key>CFBundleExecutable</key><string>VideoEditeur</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>@VERSION@</string>
<key>CFBundleVersion</key><string>@VERSION@</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>local.videoediteur.project</string>
<key>UTTypeDescription</key><string>法中字幕工程</string>
<key>UTTypeConformsTo</key><array><string>public.json</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>frzh</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>法中字幕工程</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSItemContentTypes</key><array><string>local.videoediteur.project</string></array>
</dict></array>
</dict></plist>
PLIST
sed -i '' "s/@VERSION@/$VERSION/g" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
# Files are replaced inside the existing bundle; refresh its own date so Finder shows this build.
touch "$APP"
printf 'Built: %s (%s)\n' "$APP" "$VERSION"
