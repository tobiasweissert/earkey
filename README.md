# EarKey

EarKey is a focused macOS menu-bar utility for Apple USB-C EarPods and compatible
three-button headsets connected to a Mac's 3.5 mm jack. It maps the remote's
volume-up, center, and volume-down controls to keyboard shortcuts.

## Requirements

- macOS 14 or newer
- Apple USB-C EarPods or an Apple-compatible CTIA three-button headset
- Accessibility permission for posting the configured shortcuts

EarKey reads the wired remote's consumer-control interface directly. It does not need
Input Monitoring and does not inspect normal keyboard input.

## Build and run

```bash
./scripts/create-signing-cert.sh # first local build only
./scripts/build-app.sh
open build/EarKey.app
```

The stable local certificate prevents Accessibility approval from becoming
invalid after every development build. It is only for local use.

For a distributable release, provide an Apple-issued identity and monotonically
increasing build number:

```bash
EARKEY_SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
EARKEY_REQUIRE_SIGNING=1 \
EARKEY_VERSION=1.0.0 \
EARKEY_BUILD_NUMBER=1 \
./scripts/build-app.sh
```

A public distribution must also be notarized and stapled after signing.

## Setup

1. Click the remote icon in the menu bar.
2. Open Accessibility Settings and enable EarKey. The onboarding window checks
   permission automatically.
3. Record a shortcut for any of the three buttons, then connect USB-C EarPods or
   a compatible headset to the 3.5 mm jack.
4. Choose **Tap** for a single key press or **While Held** for push-to-talk and
   other press-and-hold workflows.

Each remote button has an action menu with starter mappings for Wispr Flow,
Apple Dictation, Teams, Google Meet, Cursor / VS Code voice prompts, and a
Keynote presentation clicker. Choose **Custom…** to record any keyboard
shortcut. Unmapped controls are re-emitted as normal media controls.

## Verification

```bash
swift test -Xswiftc -warnings-as-errors
codesign --verify --deep --strict --verbose=2 build/EarKey.app
```
