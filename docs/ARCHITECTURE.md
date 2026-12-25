# Architecture

How liteweight's code fits together. [CONTRIBUTING.md](../CONTRIBUTING.md) covers building and testing.

## Targets

| Target | What it is |
| --- | --- |
| `liteweight` | The iPhone app (SwiftUI, iOS 17 and later) |
| `liteweight Watch App`, `liteweight Watch Extension` | The Apple Watch app (watchOS 10 and later) |
| `liteweightWidgetExtension` | Home Screen and Lock Screen widgets, and the Live Activity |
| `WorkoutDataKit` | A framework with the workout database and the exercise catalog |
| `liteweightTests` | Unit tests |

`Shared/` is compiled into several of these targets rather than being a framework of its own.

One package: MuscleMap for the body maps, kept in `Packages/MuscleMap` with liteweight's own changes listed next to it.

## Data

**Workouts** are Core Data objects: a `Workout` has `WorkoutExercise`s, which have `WorkoutSet`s. Saved workouts are
`TrainingPlan` → `PlanExercise` → `PlanSet`, in one list ordered by `position`. The workout being logged is an ordinary
`Workout` with `isCurrentWorkout` set.

`WorkoutStore` opens the database, `TrainingLog.sqlite` in the app group, so the widgets read the same file. Never edit a
version of the model that has shipped: add a new one that Core Data can migrate to by itself, and a test for it.

Earlier builds kept workouts in `WorkoutData.sqlite` with another model. The first launch brings them over:
`OldWorkoutDatabase` reads a copy of the old file with SQLite, and `WorkoutImport` writes the new one, reads it back,
compares everything and only then puts it in place. The old file is never changed or removed.

`WorkoutRecord` and `PlanRecord` are the same data as plain values, for backups, exports and the import.

**Weights** are always stored in kilograms, and measurements in metric units. The unit only matters on screen.

**Exercises** come from JSON files in `WorkoutDataKit/everkinetic-data`, loaded by `ExerciseStore`, plus the custom ones
people add. An exercise's UUID links it to workouts, so IDs in the catalog never change. The scripts in `scripts/`
generate the catalog files. `generate_exercise_catalog.mjs` and `import_opengym_catalogue.py` read OpenGym's catalog, which
isn't in this repository.

**Settings** are in `UserDefaults`, through `SettingsStore`. Notes and set types are small JSON values next to
them. Body measurements and progress photos are a file in the app group, `BodyMeasurements.json`.

**Backups** (`Shared/Data/Model/LiteweightBackup.swift`, with the file format in `BackupArchive.swift`) are one JSON file
with all of it. The ones for iCloud Drive leave out body measurements and progress photos, since Apple doesn't allow
personal health information there. The version history is at the top of `BackupArchive`. Backups from Iron still restore.
The photo or video of a workout is a file (`WorkoutMediaStore`). Share Full Backup writes those into the JSON file, piece
by piece because videos can be large (`BackupFileMedia`). In iCloud Drive each is stored once, beside the daily backups
(`ICloudWorkoutMedia`).

## Logging a workout

`CurrentWorkoutView` is the logger. A set's stored weight and reps stay empty until it's logged: what you see before that
is filled in by `SetValuePrefill.resolve`, from the sets before it or the last workout. The logger, the Live Activity,
the floating bar and the Watch all have to use that one rule, or they show different numbers.

The list is long and updates often, so its rows are `Equatable` and get plain values instead of bindings. Actions go
through `LoggerActions`. Text fields only exist while you type in them.

`RestTimerStore` owns the rest timer. `WorkoutLiveActivityManager` keeps the Live Activity in step, and
`WorkoutLiveActivityIntentHandler` handles its buttons.

## Apple Watch

The Watch keeps its own copy of the current workout and can log without the phone. The two talk over
WatchConnectivity, with the payloads defined in `Shared/WatchConnectivity/PayloadKey.swift`:

- The phone sends **snapshots** of the current workout and a **library** of saved workouts and recent sessions.
- The Watch sends **events**, each with its own ID. They wait in a queue on the Watch until the phone confirms them, so
  nothing is lost while the phone is away, and nothing is applied twice.

`WatchConnectionManager` is the phone's side and `PhoneConnectionManager` the Watch's. During a workout the Watch runs an
`HKWorkoutSession`, which provides the heart rate and calories.

## Apple Health

`HealthManager` does all the reading and writing on the phone. Only workouts finished in liteweight are saved, and each
one remembers whether it has been, so none is saved twice. A workout with an `importSource` is never saved to Health.
A workout recorded by the Watch belongs to the Watch: after an edit on the phone it replaces its own Health workout
(`HealthWorkoutEditor`).
When the Watch recorded the workout, the Watch saves it.

## Pictures

`ExerciseMediaStore` downloads exercise pictures from ExerciseDB and keeps them on the iPhone: those of the exercises in
workouts and saved workouts ahead of time, the others when they're first shown. The Watch app loads the few it shows by
itself.

## Hevy links

`HevyRoutineLoader` asks Hevy for a shared routine the way Hevy's own website does, and `HevyRoutineImport` turns it into a
saved workout. It isn't an official interface, so it can stop working when Hevy changes it. The key it needs is a build
setting, `LITEWEIGHT_HEVY_WEB_KEY`; a build without one doesn't offer the import.

Pictures and Hevy links are the only uses of the network, apart from iCloud Drive for backups.

## Look and feel

Colors, type and motion are defined once: `LiteweightTheme` and `LiteweightMotion` in
`Shared/UI/SwiftUI/LiteweightStyle.swift`, and `Font.liteweightMetric` for numbers. Controls used on more than one screen
are in `liteweight/UI/SwiftUISupport.swift`.

## Debug builds

Debug builds have launch arguments that open a screen or fill in sample data, and a bug log that records freezes, dropped
frames and errors in a file on the device. Release builds contain neither, and `scripts/check-archive.sh` checks that.
