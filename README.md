<div align="center">

<img src="docs/images/icon.png" width="128" alt="EarKey icon">

# EarKey

**Turn the buttons on your wired EarPods into keyboard shortcuts.**<br>
Push-to-talk, dictation, mute, slide clicker — one tap on the cable.

[![Release](https://img.shields.io/github/v/release/tobiasweissert/earkey?display_name=tag&sort=semver)](https://github.com/tobiasweissert/earkey/releases/latest)
[![CI](https://github.com/tobiasweissert/earkey/actions/workflows/ci.yml/badge.svg)](https://github.com/tobiasweissert/earkey/actions/workflows/ci.yml)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)](#requirements)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

### [⬇️ Download the latest release](https://github.com/tobiasweissert/earkey/releases/latest)

Universal app for Apple Silicon and Intel · macOS 14 Sonoma or newer

<img src="docs/images/controls.jpg" width="720" alt="EarKey settings window mapping the three remote buttons">

</div>

## What it does

EarKey is a small macOS menu-bar app for Apple USB-C EarPods and compatible
three-button CTIA headsets on the 3.5 mm jack. It maps the remote's
**volume up**, **center** and **volume down** buttons to any keyboard shortcut.

- **Tap or While Held.** Fire a single key press, or hold the shortcut down for
  as long as you hold the button (push-to-talk).
- **Starter mappings.** Wispr Flow, Apple Dictation, Microsoft Teams, Google Meet,
  Cursor / VS Code voice prompts and a Keynote presentation clicker.
- **Record any shortcut.** Choose **Custom…** and press the keys you want.
- **Per-app routing.** Give Teams its own mute shortcut while Zoom or Chrome
  keep theirs. Overrides apply only while that app is frontmost.
- **No double actions.** Mapped buttons are captured exclusively, so they never
  also reach Music or YouTube. Unmapped buttons keep working as normal media controls.
- **Private.** No accounts, no analytics, no network access. Nothing leaves your Mac.

## Screenshots

<table>
  <tr>
    <td><img src="docs/images/record-shortcut.jpg" alt="Recording a custom shortcut"></td>
    <td><img src="docs/images/per-app.jpg" alt="Per-application shortcuts in Advanced"></td>
  </tr>
  <tr>
    <td align="center">Record any shortcut</td>
    <td align="center">Per-app shortcuts</td>
  </tr>
</table>

## Install

**Homebrew**

```bash
brew install --cask tobiasweissert/tap/earkey
```

**Manual**

1. Download `EarKey-<version>-macOS.zip` from the
   [latest release](https://github.com/tobiasweissert/earkey/releases/latest).
2. Unzip it and drag **EarKey.app** into `/Applications`.
3. Open EarKey and follow the onboarding. The icon appears in your menu bar.

Optional: verify the download with `shasum -a 256 -c SHA256SUMS.txt`.

> **If macOS says it can't verify the app** (only for unsigned builds): open
> **System Settings → Privacy & Security** and click **Open Anyway**.
> Notarized releases open without this step.

## First run & permissions

EarKey asks for two permissions, one at a time, and checks them automatically:

| Permission | Why |
| --- | --- |
| **Accessibility** | To send the keyboard shortcuts you configure. |
| **Input Monitoring** | To catch headset buttons that macOS exposes as media keys before it handles them. EarKey does not read your typing. |

Then pick an action for each button, plug in your EarPods, and you're done.
Changes are saved automatically.

## Requirements

- macOS 14 or newer
- Apple USB-C EarPods, or an Apple-compatible CTIA three-button headset on the 3.5 mm jack

If macOS handles a media-key press before EarKey can intercept it, EarKey reports
that remote as unsupported instead of firing twice.

## Build from source

Requires Xcode 16+ / Swift 6 toolchain. There is no Xcode project; it is a Swift package.

```bash
./scripts/create-signing-cert.sh   # once: stable local cert, so Accessibility approval survives rebuilds
./scripts/build-app.sh             # builds build/EarKey.app
open build/EarKey.app

swift test -Xswiftc -warnings-as-errors
```

<details>
<summary>Release builds (maintainers)</summary>

**Direct download (Developer ID).** Sign, notarize and staple:

```bash
EARKEY_SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
EARKEY_REQUIRE_SIGNING=1 EARKEY_VERSION=1.0.0 EARKEY_BUILD_NUMBER=1 \
./scripts/build-app.sh
```

In CI, run the **Build EarKey direct download** workflow (`notarized` or
`unsigned`). It produces a universal ZIP plus `SHA256SUMS.txt`. Tick
`draft_release` to attach them to a draft GitHub Release `v<version>`; nothing is
published automatically. Required secrets: `EARKEY_DEVELOPER_ID_P12_BASE64`,
`EARKEY_DEVELOPER_ID_P12_PASSWORD`, `APP_STORE_CONNECT_KEY_ID`,
`APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_KEY_P8`.

When you publish the draft release, the **Update Homebrew tap** workflow bumps
`Casks/earkey.rb` in [`tobiasweissert/homebrew-tap`](https://github.com/tobiasweissert/homebrew-tap)
(version and SHA-256). It authenticates with the `HOMEBREW_TAP_DEPLOY_KEY` secret,
a write-enabled deploy key on the tap repo.

**Mac App Store.** See [`AppStore/`](AppStore/README.md) and
`scripts/build-app-store-package.sh`.

</details>

## Contributing

Issues and pull requests are welcome. Please run `swift test` before opening a PR.

## License

[MIT](LICENSE) © Tobias Weissert
