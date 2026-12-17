#!/bin/bash
# Build Writing Tools for macOS without an Apple Developer account.
#
#   ./build-local.sh            build macOS/build/Writing Tools.app
#   ./build-local.sh --install  also copy it to /Applications
#   ./build-local.sh --dmg      also make macOS/build/WritingTools.dmg
#
# The app is signed locally ("ad-hoc") and identified by its bundle ID, so
# macOS keeps its Accessibility permission across rebuilds. iCloud command
# sync is left out, because it needs a developer-team provisioning profile.
set -euo pipefail

cd "$(dirname "$0")"

INSTALL=false
DMG=false
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=true ;;
        --dmg) DMG=true ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

BUNDLE_ID="com.aryamirsepasi.writing-tools"
OUT="build"
DERIVED="$OUT/DerivedData"
APP_NAME="Writing Tools.app"
APP="$OUT/$APP_NAME"
ENTITLEMENTS="$OUT/local.entitlements"

mkdir -p "$OUT"

echo "==> Building (Release)…"
if ! xcodebuild -project WritingTools.xcodeproj -scheme WritingTools \
        -configuration Release -destination 'platform=macOS' \
        -derivedDataPath "$DERIVED" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
        build > "$OUT/build.log" 2>&1; then
    grep -E "error:" "$OUT/build.log" | sort -u | head -20 >&2 || true
    if grep -q "missing Metal Toolchain" "$OUT/build.log"; then
        echo "Missing Metal Toolchain. Run: xcodebuild -downloadComponent MetalToolchain" >&2
    fi
    echo "Build failed. Full log: macOS/$OUT/build.log" >&2
    exit 1
fi

rm -rf "$APP"
ditto "$DERIVED/Build/Products/Release/WritingTools.app" "$APP"

echo "==> Signing…"
cat > "$ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.files.bookmarks.app-scope</key>
	<true/>
</dict>
</plist>
EOF
# Sign everything inside the app first, then the app itself with a
# requirement based on the bundle ID instead of this build's hash.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
codesign --force --sign - --entitlements "$ENTITLEMENTS" \
    -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
codesign --verify --deep --strict "$APP"
echo "    $PWD/$APP"

if $DMG; then
    echo "==> Making DMG…"
    STAGE="$OUT/dmg"
    rm -rf "$STAGE" "$OUT/WritingTools.dmg"
    mkdir -p "$STAGE"
    ditto "$APP" "$STAGE/$APP_NAME"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "Writing Tools" -srcfolder "$STAGE" -ov -format UDZO \
        "$OUT/WritingTools.dmg" >/dev/null
    rm -rf "$STAGE"
    echo "    $PWD/$OUT/WritingTools.dmg"
fi

if $INSTALL; then
    echo "==> Installing to /Applications…"
    if pgrep -f "/Applications/$APP_NAME/Contents/MacOS/" >/dev/null; then
        echo "    Writing Tools is running: quit and reopen it to use the new build."
    fi
    rm -rf "/Applications/$APP_NAME"
    ditto "$APP" "/Applications/$APP_NAME"
    echo "    /Applications/$APP_NAME"
fi

echo "Done."
