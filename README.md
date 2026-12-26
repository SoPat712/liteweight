<div align="center">

<img src="docs/images/icon.png" width="112" alt="">

# liteweight

**A private strength-training log for iPhone and Apple Watch.**

[Website](https://projects.joshpatra.me/liteweight/) · [Features](#features) · [Building](#building) · [Support](SUPPORT.md) · [Privacy](PRIVACY.md) · [Changelog](CHANGELOG.md)

[![CI](https://github.com/SoPat712/liteweight/actions/workflows/ci.yml/badge.svg)](https://github.com/SoPat712/liteweight/actions/workflows/ci.yml)
![iOS 17+](https://img.shields.io/badge/iOS-17%2B-000000?logo=apple)
![watchOS 10+](https://img.shields.io/badge/watchOS-10%2B-000000?logo=apple)
[![License: AGPL v3](https://img.shields.io/badge/license-AGPL--3.0-green)](LICENSE)

</div>

<p align="center">
  <img src="docs/images/home.png" width="23%" alt="Home: a body map showing which muscles are rested, above this week's training">
  <img src="docs/images/logger.png" width="23%" alt="Logging a workout: finished exercises folded up, and the next set with big weight and reps fields">
  <img src="docs/images/history.png" width="23%" alt="History: workouts grouped by week">
  <img src="docs/images/exercise.png" width="23%" alt="An exercise's progress chart and records">
</p>

liteweight keeps your workouts on your own devices. There's no account, no feed, no ads and no tracking. It works
offline, on the iPhone and on the Watch.

> **Status:** in active development, and not on the App Store yet. You can build it from source today.

## Features

**Logging**
- Sets are logged right in the list, with big weight and reps fields and values filled in from last time
- A rest timer you set by dragging a ruler, on the Lock Screen and in the Dynamic Island too
- A plate calculator that shows the closest weight your plates can make, and a warm-up calculator
- Warm-up, drop and failure sets, RPE, supersets, notes, and sets by time or distance
- Finished exercises fold up to one line, so the next set stays in view

**Reviewing**
- Home shows a body map of which muscles are rested and which are still recovering
- History by week, with records and what each workout trained
- Charts for estimated one-rep max, weight and volume, and body measurements with progress photos

**Apple Watch**
- Log a whole workout without your iPhone: it syncs when the phone is back
- Live heart rate and calories, and the scroll wheel for weights and reps

**Your data**
- Import your history from Hevy, and export workouts and measurements as CSV
- Turn a routine someone shared from Hevy into a saved workout, with your own weights
- Full backups to a file, and backups without body measurements to your own iCloud Drive
- Finished workouts are saved to Apple Health if you allow it. Imported ones never are

There are also widgets, Siri, starter plans for three, four or six days a week, and more than 5,000 exercises with instructions.
Every screen supports Dynamic Type, VoiceOver and Reduce Motion.

## Building

You need Xcode 27. Open `liteweight.xcodeproj` and run the `liteweight` scheme on a simulator. That needs no signing setup.
To run it on your own iPhone, see [CONTRIBUTING.md](CONTRIBUTING.md#setting-up).

```sh
xcodebuild -project liteweight.xcodeproj -scheme liteweight \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

## Documentation

- [Help and support](SUPPORT.md): common questions, and how to get in touch
- [Contributing](CONTRIBUTING.md): setup, tests, debug launch arguments, pull requests
- [Architecture](docs/ARCHITECTURE.md): how the code fits together
- [Releasing](docs/RELEASING.md): versions, archives and the release checklist
- [Security](SECURITY.md): reporting a vulnerability

## Credits and license

liteweight is licensed under the [GNU Affero General Public License v3.0](LICENSE), with an
[additional permission](LICENSE-EXCEPTION.md) that lets it ship through app stores as long as the source stays available.

It was inspired by [Iron](https://github.com/karimknaebel/Iron) by **Karim Abou Zeid**, the app it grew out of. The code has
since been rewritten.

The app icon, exercise text, pictures and the body map come from other projects with their own licenses, listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Hevy is a trademark of its owner, and liteweight isn't affiliated with it.
