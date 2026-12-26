# Working on liteweight

Guidance for anyone, human or coding assistant, changing this repository. Start with `README.md` for what the app
does.

## Local notes first

If `docs/notes/AGENTS.md` exists on your machine, read it before anything else: it holds the maintainer's local
working notes and takes precedence over this file. The folder isn't part of the repository.

## Read this too

`CONTRIBUTING.md` has the setup, tests and debug launch arguments, `docs/ARCHITECTURE.md` explains how the code fits
together, and `docs/RELEASING.md` covers versions and releases. Add a line to **Unreleased** in `CHANGELOG.md` for every
change people would notice.

## What it is

liteweight is a SwiftUI strength-training app for iPhone and Apple Watch, licensed under the AGPL-3.0 with an additional
permission for app stores (`LICENSE-EXCEPTION.md`). It was inspired by [Iron](https://github.com/karimknaebel/Iron) and has
since been rewritten, so don't copy code from Iron. Workouts live in Core Data (`WorkoutDataKit`), sync
between phone and Watch over WatchConnectivity, and finished workouts can be saved to Apple Health. There is no
account, server or social feed.

## Layout

| Folder | What's in it |
| --- | --- |
| `liteweight/` | The iPhone app: `UI/` (Home, History, Workout, Exercises, Settings), `Data/` stores, `HealthKit/`, `WatchConnectivity/`, `Siri/` |
| `liteweight Watch Extension/`, `liteweight Watch App/` | The Watch app |
| `Shared/` | Code built into both apps: models, settings, sync payloads, theme, sounds |
| `WorkoutDataKit/` | The workout database, the bundled exercise catalog and its data files |
| `liteweightWidget/` | Widgets and Live Activities |
| `liteweightTests/` | Unit tests |
| `Packages/MuscleMap/` | Vendored body-map package, with its license and `LITEWEIGHT_CHANGES.md` |
| `scripts/` | Generators for the exercise catalog and the app's sounds, and the release archive check |
| `Config/` | Signing settings (see below) |
| `docs/` | Architecture and release guides |
| `website/` | The website at `projects.joshpatra.me/liteweight`. `build.py` makes its support and privacy pages from `SUPPORT.md` and `PRIVACY.md` |

## Build and test

- Toolchain: Xcode 27. The iPhone app and widgets need iOS 17 or later; the Watch app needs watchOS 10 or later.
- Open `liteweight.xcodeproj` and use the `liteweight` scheme. A simulator build needs no signing:

  ```sh
  xcodebuild -project liteweight.xcodeproj -scheme liteweight \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath /tmp/liteweight-dd build CODE_SIGNING_ALLOWED=NO
  ```

- Unit tests are in `liteweightTests`. Run the smallest set that proves a change
  (`-only-testing:liteweightTests/<TestClass>`), then the full suite once before you finish.
- DEBUG builds take launch arguments that open a screen or state directly, so a change can be checked without
  tapping through: `-liteweightSkipWelcome`, `-liteweightSeedSampleData`, `-liteweightSeedActiveWorkout`, and the
  `-liteweightInspect…` family (for example `-liteweightInspectSettings`, `-liteweightInspectWorkoutDuration`).
  Search the code for `"-liteweight` to see them all. Never seed sample data on a phone with real workouts.
- Check UI changes on screen, including the largest accessibility text size, dark mode and VoiceOver, before
  calling them done.

## Machine-specific settings

Nothing tied to one machine or person lives in the repository.

| Setting | Where |
| --- | --- |
| Apple development team | `Config/Signing.local.xcconfig` (git-ignored): copy `Signing.local.xcconfig.example` and set `DEVELOPMENT_TEAM` |
| Key for importing Hevy links | `LITEWEIGHT_HEVY_WEB_KEY` in the same file; without it the app doesn't offer the import |
| Device or simulator IDs, other local paths | environment variables or `~/.config/liteweight/local.env`, read by your own scripts |

## Code conventions

- Colors, type and motion come from the app's tokens: `LiteweightTheme` roles, `Font.liteweightMetric` and
  `LiteweightMotion`. No hard-coded colors and no rounded font design.
- Keep existing persistence, Watch sync, Live Activity and accessibility behavior intact when changing visuals.
  Every screen supports Dynamic Type up to the accessibility sizes, VoiceOver and Reduce Motion.
- Apple Health: only workouts completed in liteweight are exported. Imported workouts
  (`Workout.importSource != nil`) are never exported.
- No new package dependencies (today: only the vendored MuscleMap). Register new Swift files in
  `liteweight.xcodeproj/project.pbxproj`.
- Comments explain why the code is the way it is. Keep them about the code: no names, quotes or conversation dates.
- Keep `THIRD_PARTY_NOTICES.md` and the copyright notices of the projects listed there; the app icon, catalog text and
  artwork carry their own licenses.

## Words people read

The maintainer words the text people read: app screens, errors, notifications, the website, the README, the support and
privacy pages and the store listing. When a change adds or rewords such text, list it in the pull request so it can be
reviewed. Leave existing wording alone unless what it describes has changed.

## Commits and privacy

- Small commits with a [Conventional Commits](https://www.conventionalcommits.org) subject: `type(scope): summary`, the
  scope optional, the type one of `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `chore` or `revert`,
  and `!` before the colon for a breaking change. The body says why the change is needed.
- No assistant attribution or co-author trailers.
- Never commit personal information: device IDs or names, home-network addresses, Mac paths with a username,
  account IDs, signing team IDs, credentials, or real workout and health data. Use made-up values in tests and
  previews.
