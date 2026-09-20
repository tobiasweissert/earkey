#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/EarKey.app"
VERSION="${EARKEY_VERSION:-1.0.0}"
BUILD_NUMBER="${EARKEY_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${EARKEY_SIGN_IDENTITY:-EarKey Self-Signed}"
ENTITLEMENTS="EarKey.entitlements"

if [[ "$APP" != "build/EarKey.app" ]]; then
    echo "Refusing unexpected app output path: $APP" >&2
    exit 1
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 ".build/release/EarKey" "$APP/Contents/MacOS/EarKey"
install -m 644 "Info.plist" "$APP/Contents/Info.plist"
install -m 644 "Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"

if [[ ! -f "$ENTITLEMENTS" ]]; then
    echo "Missing required entitlements file: $ENTITLEMENTS" >&2
    exit 1
fi

# EARKEY_SIGN_IDENTITY may be set to an Apple Developer ID Application identity
# for distributable builds. The stable local identity is the development default.
if security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1; then
    timestamp="--timestamp=none"
    if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
        timestamp="--timestamp"
    fi
    codesign --force --deep --strict --options runtime "$timestamp" \
        --entitlements "$ENTITLEMENTS" \
        --sign "$SIGN_IDENTITY" --identifier ch.tobiasweissert.earkey "$APP"
else
    if [[ "${EARKEY_REQUIRE_SIGNING:-0}" == "1" ]]; then
        echo "Required signing identity '$SIGN_IDENTITY' was not found." >&2
        exit 1
    fi
    echo "WARNING: '$SIGN_IDENTITY' not found; using ad-hoc signing." >&2
    echo "Run scripts/create-signing-cert.sh once to preserve privacy grants across rebuilds."
    codesign --force --deep --strict --options runtime --timestamp=none \
        --entitlements "$ENTITLEMENTS" \
        --sign - --identifier ch.tobiasweissert.earkey "$APP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP ($VERSION, build $BUILD_NUMBER)"
