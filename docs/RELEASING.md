# Releasing

## Versions

- `MARKETING_VERSION` in `liteweight.xcodeproj` is the version people see. It follows [semantic versioning](https://semver.org).
- `CURRENT_PROJECT_VERSION` is the build number. It goes up with every build that leaves the Mac, and never down.
- Both appear once per target and configuration, except in `WorkoutDataKit`, a framework whose version nobody sees. Change
  all of them together: App Store Connect rejects a Watch app or extension whose version differs from the app's.
- Every TestFlight or App Store build gets a tag, `v<version>`, or `v<version>-beta.<build>` before the release.

## Steps

1. Make sure CI passed on the commit you're releasing.
2. In `CHANGELOG.md`, rename **Unreleased** to the version and date, and start a new empty **Unreleased**.
3. Set the version and build number, and commit.
4. Archive and check it. `Config/Signing.local.xcconfig` needs your team and the key for Hevy links; the check fails without
   the key:

   ```sh
   xcodebuild archive -project liteweight.xcodeproj -scheme liteweight -configuration Release \
     -destination 'generic/platform=iOS' -archivePath build/liteweight.xcarchive -allowProvisioningUpdates
   scripts/check-archive.sh build/liteweight.xcarchive
   ```

5. Install that archive on a real iPhone and Watch. Update over the previous version, not a fresh install, and check that
   the old workouts are still there.
6. Upload it from Xcode's Organizer.
7. Once it's accepted, tag the commit and publish a GitHub release with the changelog's text.

## Before the first App Store release

- Set `LiteweightLinks.appStoreID` in `liteweight/UI/Settings/AboutView.swift` to the number App Store Connect gives the
  app. **Settings → Rate liteweight** stays hidden until then.
- The addresses in App Store Connect are `https://projects.joshpatra.me/liteweight/privacy/` for the privacy policy and
  `https://projects.joshpatra.me/liteweight/support/` for support. The website makes both pages from `PRIVACY.md` and
  `SUPPORT.md`.
