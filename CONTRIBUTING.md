# Contributing to liteweight

Bug reports, ideas and pull requests are welcome. Everyone here follows the [code of conduct](CODE_OF_CONDUCT.md).

## Bugs and feature ideas

Open an issue with the matching template. Please leave out anything personal, such as real workout or health data.
Security problems go through [SECURITY.md](SECURITY.md).

## Setting up

You need Xcode 27. Open `liteweight.xcodeproj` and run the `liteweight` scheme on a simulator: it needs no signing setup.

For your own iPhone and Watch:

1. Copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and set `DEVELOPMENT_TEAM`. The file is
   git-ignored.
2. The bundle identifiers, app group and iCloud container start with `me.joshpatra.liteweight`. Change them to your own
   locally, and leave that change out of your commits.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the code fits together.

## Testing

Unit tests are in `liteweightTests`:

```sh
xcodebuild test -project liteweight.xcodeproj -scheme liteweight \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO
```

Add `-only-testing:liteweightTests/<TestClass>` while you work, and run everything once before you open a pull request.

Debug builds open a screen or state directly with launch arguments, so you can check a change without tapping through:

| Argument | What it does |
| --- | --- |
| `-liteweightSkipWelcome` | Skips the welcome pages |
| `-liteweightSeedSampleData` | Fills the app with made-up workouts |
| `-liteweightSeedActiveWorkout` | Starts a made-up workout |
| `-liteweightHideExerciseArt` | Leaves out the downloaded exercise pictures |
| `-liteweightInspect…` | Opens one screen, for example `-liteweightInspectSettings` |
| `-liteweightPlaySounds` | Turns sounds on in the simulator, where they're off |

Search the code for `"-liteweight` to see them all. Never use the sample data on a phone with real workouts.

## Pull requests

- One change per pull request, with what it does and how you checked it. Add before and after screenshots for anything
  you can see, in light and dark mode.
- Colors, type and motion come from the app's tokens: `LiteweightTheme`, `Font.liteweightMetric` and `LiteweightMotion`.
- Every screen supports Dynamic Type up to the accessibility sizes, VoiceOver and Reduce Motion.
- Imported workouts are never written to Apple Health.
- No new package dependencies without talking about it first.
- Register new Swift files in `liteweight.xcodeproj/project.pbxproj`.
- No personal data in code, tests or screenshots: device IDs, signing teams, accounts, real workouts.

By contributing, you agree that your contribution is licensed under the project's license, the [AGPL-3.0](LICENSE) with the
additional permission in [LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md).
