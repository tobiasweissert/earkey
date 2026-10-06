#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${EARKEY_UNIVERSAL:-0}" == "1" ]]; then
    # Build each architecture with native SwiftPM. Multi-arch SwiftPM uses
    # Xcode's build backend, which does not support this package configuration.
    swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/direct-arm64
    swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/direct-x86_64
    ARM64_DIR="$(swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/direct-arm64 --show-bin-path)"
    INTEL_DIR="$(swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/direct-x86_64 --show-bin-path)"
    BINARY_DIR=".build/direct-universal"
    mkdir -p "$BINARY_DIR"
    lipo -create "$ARM64_DIR/EarKey" "$INTEL_DIR/EarKey" -output "$BINARY_DIR/EarKey"
    lipo -verify_arch arm64 x86_64 "$BINARY_DIR/EarKey"
else
    swift build -c release
    BINARY_DIR=".build/release"
fi

APP="build/EarKey.app"
VERSION="${EARKEY_VERSION:-1.0.0}"
BUILD_NUMBER="${EARKEY_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${EARKEY_SIGN_IDENTITY:-EarKey Self-Signed}"
ENTITLEMENTS="EarKey.local.entitlements"

if [[ -n "${EARKEY_BUNDLE_IDENTIFIER:-}" ]]; then
    BUNDLE_IDENTIFIER="$EARKEY_BUNDLE_IDENTIFIER"
elif [[ "$SIGN_IDENTITY" == "EarKey Self-Signed" ]]; then
    BUNDLE_IDENTIFIER="ch.tobiasweissert.earkey.local"
else
    BUNDLE_IDENTIFIER="ch.tobiasweissert.earkey"
fi

if [[ "$APP" != "build/EarKey.app" ]]; then
    echo "Refusing unexpected app output path: $APP" >&2
    exit 1
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 "$BINARY_DIR/EarKey" "$APP/Contents/MacOS/EarKey"
install -m 644 "Info.plist" "$APP/Contents/Info.plist"
install -m 644 "Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Mac App Store validation requires a compiled asset catalog (Assets.car), not only
# an .icns resource. Build it from the checked-in iconset on macOS runners.
asset_catalog="$(mktemp -d)/EarKey.xcassets"
trap 'rm -rf "$asset_catalog"' EXIT
mkdir -p "$asset_catalog/AppIcon.appiconset"
cp Assets/AppIcon.iconset/*.png "$asset_catalog/AppIcon.appiconset/"
cat > "$asset_catalog/Contents.json" <<'EOF'
{"info":{"author":"xcode","version":1}}
EOF
cat > "$asset_catalog/AppIcon.appiconset/Contents.json" <<'EOF'
{"images":[
{"filename":"icon_16x16.png","idiom":"mac","scale":"1x","size":"16x16"},
{"filename":"icon_16x16@2x.png","idiom":"mac","scale":"2x","size":"16x16"},
{"filename":"icon_32x32.png","idiom":"mac","scale":"1x","size":"32x32"},
{"filename":"icon_32x32@2x.png","idiom":"mac","scale":"2x","size":"32x32"},
{"filename":"icon_128x128.png","idiom":"mac","scale":"1x","size":"128x128"},
{"filename":"icon_128x128@2x.png","idiom":"mac","scale":"2x","size":"128x128"},
{"filename":"icon_256x256.png","idiom":"mac","scale":"1x","size":"256x256"},
{"filename":"icon_256x256@2x.png","idiom":"mac","scale":"2x","size":"256x256"},
{"filename":"icon_512x512.png","idiom":"mac","scale":"1x","size":"512x512"},
{"filename":"icon_512x512@2x.png","idiom":"mac","scale":"2x","size":"512x512"}],"info":{"author":"xcode","version":1}}
EOF
asset_info="$asset_catalog/asset-info.plist"
xcrun actool --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist "$asset_info" "$asset_catalog"
test -f "$APP/Contents/Resources/Assets.car"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_IDENTIFIER" "$APP/Contents/Info.plist"
if [[ "$BUNDLE_IDENTIFIER" == "ch.tobiasweissert.earkey.local" ]]; then
    plutil -replace CFBundleDisplayName -string "EarKey Local" "$APP/Contents/Info.plist"
fi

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
        --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_IDENTIFIER" "$APP"
else
    if [[ "${EARKEY_REQUIRE_SIGNING:-0}" == "1" ]]; then
        echo "Required signing identity '$SIGN_IDENTITY' was not found." >&2
        exit 1
    fi
    echo "WARNING: '$SIGN_IDENTITY' not found; using ad-hoc signing." >&2
    echo "Run scripts/create-signing-cert.sh once to preserve privacy grants across rebuilds."
    codesign --force --deep --strict --options runtime --timestamp=none \
        --entitlements "$ENTITLEMENTS" \
        --sign - --identifier "$BUNDLE_IDENTIFIER" "$APP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP ($VERSION, build $BUILD_NUMBER)"
