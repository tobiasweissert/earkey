# App Review notes

EarKey is a local macOS menu-bar utility that maps the three consumer-control buttons on a compatible wired headset to keyboard shortcuts.

## Permission rationale

EarKey requests **Accessibility** only to post the keyboard shortcuts selected by the user. It requests **Input Monitoring** to intercept configured wired-headset media buttons before macOS routes them to a media application. It does not read ordinary keyboard input.

## Hardware required to exercise the primary feature

- Apple USB-C EarPods, or
- an Apple-compatible CTIA three-button headset connected through the Mac's 3.5 mm jack.

## Review steps

1. Launch EarKey and enable **Send your shortcuts**, then **Handle headset buttons**.
2. Enable EarKey in the corresponding System Settings → Privacy & Security pages for Accessibility and Input Monitoring.
3. Return to EarKey and choose a starter mapping (for example, **Apple Dictation**) or record a custom shortcut.
4. Connect one of the compatible wired headsets listed above.
5. Press the chosen remote button and verify that the selected shortcut is sent.

The settings interface, privacy disclosure, and mapping controls can be reviewed without a headset. The app has no login, account, network service, in-app purchases, or external content.
