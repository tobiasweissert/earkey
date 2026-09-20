#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

: "${EARKEY_APP_SIGN_IDENTITY:?Set an Apple Distribution application identity.}"
: "${EARKEY_INSTALLER_SIGN_IDENTITY:?Set a 3rd Party Mac Developer Installer identity.}"
: "${EARKEY_PROVISIONING_PROFILE:?Set the path to the Mac App Store provisioning profile.}"

VERSION="${EARKEY_VERSION:-1.0.0}"
BUILD_NUMBER="${EARKEY_BUILD_NUMBER:-1}"
APP="build/EarKey.app"
PKG="build/EarKey-${VERSION}-${BUILD_NUMBER}.pkg"

if [[ ! -f "$EARKEY_PROVISIONING_PROFILE" ]]; then
    echo "Provisioning profile not found: $EARKEY_PROVISIONING_PROFILE" >&2
    exit 1
fi

EARKEY_SIGN_IDENTITY="$EARKEY_APP_SIGN_IDENTITY" \
EARKEY_REQUIRE_SIGNING=1 \
EARKEY_VERSION="$VERSION" \
EARKEY_BUILD_NUMBER="$BUILD_NUMBER" \
./scripts/build-app.sh

install -m 644 "$EARKEY_PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
codesign --force --deep --strict --options runtime --timestamp=none \
    --entitlements EarKey.entitlements \
    --sign "$EARKEY_APP_SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

rm -f "$PKG"
productbuild --component "$APP" /Applications \
    --sign "$EARKEY_INSTALLER_SIGN_IDENTITY" "$PKG"
pkgutil --check-signature "$PKG"
echo "Built Mac App Store package: $PKG"
