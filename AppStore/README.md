# Mac App Store submission materials

This directory contains source-controlled submission copy, App Review instructions,
and ready-to-upload Mac screenshots.

Before submitting:

1. Publish the support and privacy-policy URLs in `metadata/en-US.md`.
2. In App Store Connect, create the app with bundle ID `ch.tobiasweissert.earkey`, category **Utilities**, and the local privacy declaration described in `metadata/en-US.md`.
3. Complete the age-rating questionnaire. EarKey has no user-generated content, ads, web browsing, gambling, medical features, or sensitive content; do not override the calculated rating unless App Store Connect indicates otherwise.
4. Upload the three JPEGs in `screenshots/en-US/` in filename order. They are
   flattened (no alpha) and 1280×800, which meets the Mac App Store 16:10
   screenshot requirement.
5. Paste `review-notes.md` into App Review Notes.
6. Use `scripts/build-app-store-package.sh` with a valid Mac App Store provisioning profile and Apple Distribution identities.

## Store fields

| App Store Connect field | Value |
| --- | --- |
| Name | EarKey |
| Subtitle | Headset shortcuts for Mac |
| Primary category | Utilities |
| Age rating | Complete the questionnaire; no content declarations are expected for the current feature set. |
| Support URL | https://tobiasweissert.ch/earkey/ |
| Privacy Policy URL | https://tobiasweissert.ch/earkey/privacy/ |
| App privacy | Data Not Collected |

## Screenshot order and captions

The screenshots deliberately lead with the outcome, then explain depth:

1. `01-map-remote-buttons.jpg` — **Make every headset button useful**
2. `02-record-any-shortcut.jpg` — **Trigger any keyboard shortcut**
3. `03-app-specific-profiles.jpg` — **Use the right shortcut in every app**

Use these captions as the overlay copy if localized screenshot artwork is created later.

## App Privacy response

EarKey does not transmit data off the device. Its button mappings are stored locally in the app container. Declare **Data Not Collected**, provided no analytics, crash-reporting, or remote service is added before release.
