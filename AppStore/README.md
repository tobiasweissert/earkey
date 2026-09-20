# Mac App Store submission materials

This directory contains source-controlled submission copy and reviewer instructions.

Before submitting:

1. Publish the support and privacy-policy URLs in `metadata/en-US.md`.
2. In App Store Connect, create the app with bundle ID `ch.tobiasweissert.earkey`, category **Utilities**, and the local privacy declaration described in `metadata/en-US.md`.
3. Complete the age-rating questionnaire. EarKey has no user-generated content, ads, web browsing, gambling, medical features, or sensitive content; do not override the calculated rating unless App Store Connect indicates otherwise.
4. Add at least one PNG or JPEG Mac screenshot with no alpha channel and a 16:10 resolution: 1280×800, 1440×900, 2560×1600, or 2880×1800.
5. Paste `review-notes.md` into App Review Notes.
6. Use `scripts/build-app-store-package.sh` with a valid Mac App Store provisioning profile and Apple Distribution identities.

## App Privacy response

EarKey does not transmit data off the device. Its button mappings are stored locally in the app container. Declare **Data Not Collected**, provided no analytics, crash-reporting, or remote service is added before release.
