# EarKey

EarKey is a focused macOS menu-bar utility for Apple USB-C EarPods and compatible
three-button headsets connected to a Mac's 3.5 mm jack. It maps the remote's
volume-up, center, and volume-down controls to keyboard shortcuts.

## Requirements

- macOS 14 or newer
- Apple USB-C EarPods or an Apple-compatible CTIA three-button headset
- Accessibility permission for posting the configured shortcuts
- Input Monitoring permission for intercepting configured media buttons

EarKey captures supported USB consumer-control interfaces exclusively so mapped
button presses do not also reach media apps. Input Monitoring is used only for
headset controls that macOS exposes as system media-key events; EarKey does not
inspect normal keyboard input. If macOS handles a media-key press before EarKey can
intercept it, EarKey reports that remote as unsupported instead of firing twice.

## Build and run

```bash
./scripts/create-signing-cert.sh # first local build only
./scripts/build-app.sh
open build/EarKey.app
```

The stable local certificate prevents Accessibility approval from becoming
invalid after every development build. It is only for local use.

For a direct-distribution release, provide an Apple-issued Developer ID identity
and a monotonically increasing build number:

```bash
EARKEY_SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
EARKEY_REQUIRE_SIGNING=1 \
EARKEY_VERSION=1.0.0 \
EARKEY_BUILD_NUMBER=1 \
./scripts/build-app.sh
```

For a normal Gatekeeper-compatible distribution, notarize and staple after signing.

## Free website download

The **Build EarKey direct download** workflow produces one universal ZIP for Apple
Silicon and Intel Macs (macOS 14+), a checksum, and release metadata. It never
uploads to TestFlight or publishes automatically. Run it only after release
approval, with a `notarized` or explicitly selected `unsigned` distribution.
Choose an increasing build number; the latest TestFlight build is 14, so the
first direct release defaults to 15. Do not use workflow run numbers across
different workflows as a shared version counter.

For notarized builds configure `EARKEY_DEVELOPER_ID_P12_BASE64` and
`EARKEY_DEVELOPER_ID_P12_PASSWORD` using a Developer ID Application certificate.
The existing App Store Connect key secrets are used by Apple's notarization
service. Mac App Store certificates cannot replace Developer ID certificates.

Unsigned builds use ad-hoc signing, not an Apple Developer ID identity. They are
not notarized, and macOS may require the user to allow EarKey in Privacy &
Security before it can run. Explain this on the download page; do not tell users
to disable Gatekeeper globally.

Publish the verified ZIP and checksum as assets in the public binary-only
`tobiasweissert/earkey-downloads` repository; keep this source repository private.
The website links straight to the public release asset. GitHub's release asset
`download_count` supplies aggregate counts (requests, not unique users or
completed installations) without adding app telemetry or website tracking code.
Counts are summed across ZIP assets/versions, excluding checksum files. Run
`python3 scripts/download-count.py` for the total and per-version breakdown.


## Mac App Store release

EarKey uses the Mac App Store bundle identifier `ch.tobiasweissert.earkey` and
is sandboxed with USB device access. Before the first App Store upload, create
that App ID in Apple Developer, enable App Sandbox and USB hardware access, and
create a Mac App Store provisioning profile for it.

Build a signed installer package with the profile and the two Apple-issued
distribution identities:

```bash
EARKEY_APP_SIGN_IDENTITY="Apple Distribution: Tobias Weissert (TEAMID)" \
EARKEY_INSTALLER_SIGN_IDENTITY="3rd Party Mac Developer Installer: Tobias Weissert (TEAMID)" \
EARKEY_PROVISIONING_PROFILE="/path/to/EarKey_Mac_App_Store.provisionprofile" \
EARKEY_VERSION=1.0.0 \
EARKEY_BUILD_NUMBER=1 \
./scripts/build-app-store-package.sh
```

Upload the resulting package with Transporter or Xcode. Do not notarize an App
Store package. Submission copy, review notes, and the release checklist are in
[`AppStore/`](AppStore/README.md).

## Setup

1. Click the remote icon in the menu bar.
2. Allow EarKey in Accessibility to send the shortcuts you choose, then in Input
   Monitoring to handle configured media buttons before macOS does. EarKey does
   not capture normal typing. The onboarding window guides these permissions one
   at a time and checks them automatically.
3. Record a shortcut for any of the three buttons, then connect USB-C EarPods or
   a compatible headset to the 3.5 mm jack.
4. Choose **Tap** for a single key press or **While Held** for push-to-talk and
   other press-and-hold workflows.

Each remote button has an action menu with starter mappings for Wispr Flow,
Apple Dictation, Teams, Google Meet, Cursor / VS Code voice prompts, and a
Keynote presentation clicker. Choose **Custom…** to record any keyboard
shortcut. Unmapped controls are re-emitted as normal media controls.

For application-specific shortcuts, open **Advanced**, enable frontmost-app
routing, and add an application. A per-application action overrides the normal
control only while that application is frontmost; actions left on **Use
Default** continue using the mapping from **Controls**.

## Verification

```bash
swift test -Xswiftc -warnings-as-errors
codesign --verify --deep --strict --verbose=2 build/EarKey.app
```

### Cloud-managed Developer ID fallback

`Build EarKey with cloud Developer ID signing` tries Xcode automatic
`developer-id` export with the existing App Store Connect API key. It requires
the key's team to permit cloud-managed Developer ID signing, plus the
`EARKEY_APPLE_TEAM_ID` secret. It does not grant Account Holder privileges or
bypass Apple's access rules. A successful export must prove a Developer ID
Application signature, then pass notarization, stapling and Gatekeeper checks
before uploading the download artifact. The workflow never publishes a release
or changes the website. If Apple denies cloud signing, supply a Developer ID
Application certificate and use the normal notarized workflow instead.
