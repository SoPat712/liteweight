import os.log
import SwiftUI
import UniformTypeIdentifiers
import WorkoutDataKit

struct RestoreBackupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) var managedObjectContext
    @EnvironmentObject var exerciseStore: ExerciseStore

    @ObservedObject var backupStore: BackupFileStore

    private struct BackupModal: Identifiable {
        enum Kind {
            case restoreConfirmation(URL)
            case deleteConfirmation(URL)
            case restoreResult(RestoreActionSheet.RestoreResult)
            case deleteError(Error)
        }

        let id = UUID()
        let kind: Kind
    }

    @State private var activeModal: BackupModal?
    @State private var modalAfterDismiss: BackupModal?
    @ObservedObject private var dataActions = SettingsDataActionCoordinator.shared
    @State private var isRestoring = false
    @State private var restoringURL: URL?
    @State private var pickedBackupURL: URL?
    @State private var isPreparingFile = false
    @State private var preparationFeedback = 0
    @State private var successFeedback = 0
    @State private var errorFeedback = 0
    @State private var isShowingFileImporter = false

    private static let backupFileTypes: [UTType] = LiteweightBackup.acceptedBackupTypeIdentifiers
        .compactMap { UTType($0) } + [.json]

    var body: some View {
        List {
            Section {
                Button { isShowingFileImporter = true } label: {
                    SettingsActionLabel("Choose Backup File", systemImage: "folder.fill", tint: LiteweightTheme.accent,
                                        trailingSymbol: "doc.badge.arrow.up",
                                        isPreparing: isPreparingFile || (isRestoring && restoringURL == pickedBackupURL))
                }
                .accessibilityLabel(isPreparingFile || (isRestoring && restoringURL == pickedBackupURL)
                                    ? "Preparing Choose Backup File"
                                    : "Choose Backup File, A .liteweightbackup file from Files or AirDrop")
            } header: {
                Text("From Files")
            } footer: {
                Text("Pick a backup you saved to Files or got by AirDrop.")
            }

            Section {
                switch backupStore.loadState {
                case .idle, .loading:
                    LabeledContent("Status") {
                        HStack(spacing: 8) {
                            Text("Checking iCloud Drive…")
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityHidden(true)
                        }
                    }

                case .unavailable:
                    LabeledContent("Status") {
                        Text(backupStore.backups.isEmpty ? "iCloud Drive Unavailable" : "Some Still Downloading")
                            .foregroundStyle(backupStore.backups.isEmpty ? LiteweightTheme.danger
                                             : LiteweightTheme.secondaryText)
                    }
                    Button("Try Again", action: backupStore.fetchBackups)
                    ForEach(backupStore.backups.indices, id: \.self) { index in
                        backupRow(backupStore.backups[index])
                    }

                case .loaded:
                    if backupStore.backups.isEmpty {
                        LabeledContent("Status", value: "No iCloud Backups")
                    } else {
                        ForEach(backupStore.backups.indices, id: \.self) { index in
                            backupRow(backupStore.backups[index])
                        }
                    }
                }
            } header: {
                Text("iCloud Backups")
            } footer: {
                if case .unavailable(let message) = backupStore.loadState {
                    Text(message)
                } else {
                    Text("Restoring replaces saved data and settings while keeping any workout in progress. New iCloud backups leave out body measurements and progress photos, and restoring one keeps yours. Older ones may still replace them.")
                }
            }
        }
        .disabled(dataActions.isBusy || isPreparingFile)
        .labeledContentStyle(SettingsValueStyle())
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: LiteweightTheme.floatingWorkoutBottomClearance - 36)
        }
        .navigationTitle("Restore liteweight Backup")
        .navigationBarTitleDisplayMode(.inline)
        .liteweightScreen()
        .sensoryFeedback(.impact(weight: .light), trigger: preparationFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .sensoryFeedback(.success, trigger: successFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .sensoryFeedback(.error, trigger: errorFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .onAppear(perform: backupStore.fetchBackups)
        .fileImporter(isPresented: $isShowingFileImporter, allowedContentTypes: Self.backupFileTypes) { result in
            if case .failure(let error) = result, (error as NSError).code == NSUserCancelledError { return }
            isPreparingFile = true
            Task { @MainActor in
                let modal: BackupModal
                do {
                    let url = try result.get()
                    let copy = try await Task.detached(priority: .userInitiated) {
                        try Self.localCopy(of: url)
                    }.value
                    pickedBackupURL = copy
                    modal = BackupModal(kind: .restoreConfirmation(copy))
                } catch {
                    errorFeedback += 1
                    modal = BackupModal(kind: .restoreResult(.failure(error)))
                }
                isPreparingFile = false
                // Let the picker finish dismissing before presenting the confirmation.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { activeModal = modal }
            }
        }
        .allowsHitTesting(!isRestoring)
        .overlay {
            if isRestoring {
                restoreProgressOverlay
                    .transition(.opacity)
            }
        }
        .sheet(item: $activeModal, onDismiss: presentQueuedModal) { modal in
            switch modal.kind {
            case .restoreConfirmation(let url):
                LiteweightConfirmationSheet(
                    title: RestoreActionSheet.confirmationTitle,
                    message: RestoreActionSheet.confirmationMessage,
                    confirmTitle: "Restore Backup",
                    systemImage: "arrow.counterclockwise.icloud.fill",
                    secondaryTitle: "Keep Current Data",
                    onCancel: { activeModal = nil },
                    onConfirm: { restoreBackup(at: url) }
                )
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)

            case .deleteConfirmation(let url):
                LiteweightConfirmationSheet(
                    title: "Delete this backup?",
                    message: "This removes only the selected iCloud backup. Other backups and your current liteweight data are not changed.",
                    confirmTitle: "Delete Backup",
                    systemImage: "trash.fill",
                    secondaryTitle: "Keep Backup",
                    onCancel: { activeModal = nil },
                    onConfirm: { deleteBackup(at: url) }
                )
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)

            case .restoreResult(let result):
                let details = RestoreActionSheet.restoreResultDetails(result)
                LiteweightStatusSheet(
                    headerTitle: "Restore",
                    title: details.title,
                    message: details.message,
                    systemImage: details.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tint: details.isSuccess ? LiteweightTheme.success : LiteweightTheme.danger
                )

            case .deleteError(let error):
                LiteweightStatusSheet(
                    headerTitle: "Backups",
                    title: "Could not delete backup",
                    message: error.localizedDescription,
                    systemImage: "trash.slash.fill",
                    tint: LiteweightTheme.danger
                )
            }
        }
    }

    private var restoreProgressOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Restoring Your Data")
                    .font(.headline)
                Text("Keep liteweight open while your data is replaced.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Restoring your liteweight data")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func backupRow(_ backup: BackupFile) -> some View {
        Button {
            activeModal = BackupModal(kind: .restoreConfirmation(backup.url))
        } label: {
            HStack(spacing: 12) {
                SettingsRowIcon(systemImage: "archivebox.fill", tint: LiteweightTheme.metricVolume)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isRestoring && restoringURL == backup.url
                         ? "Preparing…"
                         : DateFormatter.relativeDateAndTime.string(from: backup.creationDate))
                        .font(.body)
                        .foregroundStyle(isRestoring && restoringURL == backup.url ? LiteweightTheme.secondaryText : LiteweightTheme.primaryText)
                    if !(isRestoring && restoringURL == backup.url) {
                        Text("\(backup.deviceName) · \(BackupFile.byteCountFormatter.string(fromByteCount: Int64(backup.fileSize)))")
                            .font(.subheadline)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if isRestoring && restoringURL == backup.url {
                    ProgressView()
                        .controlSize(.small)
                        .tint(LiteweightTheme.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(isRestoring && restoringURL == backup.url
                            ? "Preparing Restore Backup, \(DateFormatter.relativeDateAndTime.string(from: backup.creationDate))"
                            : "\(DateFormatter.relativeDateAndTime.string(from: backup.creationDate)), \(backup.deviceName), \(BackupFile.byteCountFormatter.string(fromByteCount: Int64(backup.fileSize)))")
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                activeModal = BackupModal(kind: .deleteConfirmation(backup.url))
            }
        }
        .contextMenu {
            Button("Restore Backup", systemImage: "arrow.counterclockwise") {
                activeModal = BackupModal(kind: .restoreConfirmation(backup.url))
            }
            Button("Delete Backup", systemImage: "trash", role: .destructive) {
                activeModal = BackupModal(kind: .deleteConfirmation(backup.url))
            }
        }
    }

    /// A picked file is security-scoped, and the restore reads it later, so copy it while access lasts.
    private nonisolated static func localCopy(of url: URL) throws -> URL {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(LiteweightBackup.backupFilenameExtension)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }

    private func restoreBackup(at url: URL) {
        guard !isRestoring, dataActions.begin(.restore) else { return }
        preparationFeedback += 1
        restoringURL = url
        isRestoring = true
        activeModal = nil

        // Dismiss the confirmation and render progress before starting the replacement.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            Task { @MainActor in
                do {
                    let file = try await Task.detached(priority: .userInitiated) {
                        // A backup with videos may not fit into the memory, so it stays on the disk.
                        try Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                    finishRestoring(await RestoreActionSheet.restore(
                        file, from: url, context: managedObjectContext, exerciseStore: exerciseStore
                    ))
                } catch {
                    finishRestoring(.failure(error))
                }
            }
        }
    }

    private func finishRestoring(_ result: RestoreActionSheet.RestoreResult) {
        dataActions.finish()
        isRestoring = false
        restoringURL = nil
        switch result {
        case .success: successFeedback += 1
        case .failure: errorFeedback += 1
        }
        activeModal = BackupModal(kind: .restoreResult(result))
    }

    private func deleteBackup(at url: URL) {
        guard let index = backupStore.backups.firstIndex(where: { $0.url == url }) else {
            activeModal = nil
            return
        }
        do {
            try backupStore.delete(at: index)
        } catch {
            modalAfterDismiss = BackupModal(kind: .deleteError(error))
        }
        activeModal = nil
    }

    private func presentQueuedModal() {
        guard let nextModal = modalAfterDismiss else { return }
        modalAfterDismiss = nil
        DispatchQueue.main.async {
            activeModal = nextModal
        }
    }
}

import CoreData
enum RestoreActionSheet {
    typealias RestoreResult = Result<Summary, Error>

    struct Summary {
        /// Photos and videos in the file that couldn't be put back.
        var isMissingMedia = false
    }

    static let confirmationTitle = "Restore this backup?"
    static let confirmationMessage = "Completed workouts and their photos and videos, saved workouts, custom exercises, body measurements if the backup has them, and the settings saved with the backup will be replaced. Any workout in progress stays unchanged. This cannot be undone."

    /// `url` is where the backup is, if that is known: photos and videos of a backup in iCloud Drive are next to it.
    @MainActor
    static func restore(
        _ file: Data, from url: URL? = nil, context: NSManagedObjectContext, exerciseStore: ExerciseStore
    ) async -> RestoreResult {
        do {
            let (contents, archive) = try await Task.detached(priority: .userInitiated) {
                let contents = BackupFileMedia.read(file)
                return (contents, try BackupArchive.read(contents.archive))
            }.value
            try LiteweightBackup.restore(archive, managedObjectContext: context, exerciseStore: exerciseStore)
            BodyMetricsStore.shared.reload()
            BackupFileStore.noteRestore()
            ICloudWorkoutMedia.startRestoring(forBackup: url)

            let workouts = Set(archive.workouts.map(\.uuid))
            let failures = await Task.detached(priority: .userInitiated) {
                BackupFileMedia.install(contents, of: file, into: .shared, workouts: workouts)
            }.value
            return .success(Summary(isMissingMedia: contents.isListDamaged || failures > 0))
        } catch {
            return .failure(error)
        }
    }

    static func restoreResultDetails(_ restoreResult: RestoreResult) -> (title: String, message: String, isSuccess: Bool) {
        switch restoreResult {
        case .success(let summary):
            return (
                "Restore complete",
                "Your completed workouts, saved workouts, and custom exercises are ready."
                    + (summary.isMissingMedia ? " Some photos or videos of your workouts could not be read." : ""),
                true
            )
        case .failure(let error):
            let errorMessage: String
            if error is DecodingError {
                os_log("Backup can't be decoded: %@", log: .backup, type: .error, String(describing: error))
                errorMessage = "This file is damaged, or it isn’t a liteweight backup. Nothing was changed."
            } else {
                errorMessage = error.localizedDescription
            }
            return ("Restore failed", errorMessage, false)
        }
    }
}
