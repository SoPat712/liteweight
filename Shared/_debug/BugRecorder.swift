//
//  BugRecorder.swift
//  liteweight
//
//  A log of hitches, freezes and errors for test builds. It stays in the app's own folder: nothing
//  is uploaded, and the Watch only copies its log to its own iPhone. App Store builds compile all of
//  it out. Lines hold screens, actions and timings, never weights, health data or workout names.
//

import Foundation
import OSLog

enum BugRecorder {
    enum Category: String {
        case app, screen, action, wheel, freeze, hitch, jitter, error, mark
    }

    /// Costs nothing outside DEBUG: the message isn't even built.
    @inline(__always)
    static func note(_ category: Category, _ message: @autoclosure () -> String) {
        #if DEBUG
        BugLog.shared.append(category, message())
        #endif
    }
}

#if DEBUG
final class BugLog: @unchecked Sendable {
    static let shared = BugLog()
    /// Marks the Watch's log among the files it sends its iPhone.
    static let transferMarker = "liteweightBugLog"

    #if os(watchOS)
    private static let source = "WATCH"
    private static let limit = 400_000
    #else
    private static let source = "PHONE"
    private static let limit = 2_000_000
    #endif

    private let queue = DispatchQueue(label: "me.joshpatra.liteweight.bug-log", qos: .utility)
    private let directory: URL
    private var handle: FileHandle?
    private var size = 0
    /// The system log's own clock runs slightly behind `Date()`, so progress is kept in its dates.
    private var lastErrorSeen = Date.distantPast
    private var errorsCheckedAt: TimeInterval?
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // Local time, to match the clock in a screenshot.
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private var log: URL { directory.appendingPathComponent("events.log") }
    private var olderLog: URL { directory.appendingPathComponent("events-older.log") }
    private var watchLog: URL { directory.appendingPathComponent("watch.log") }
    private var onScreenMarker: URL { directory.appendingPathComponent("on-screen") }

    private init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BugRecorder", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    func append(_ category: BugRecorder.Category, _ message: String, at date: Date = Date()) {
        queue.async { self.write(category, message, at: date) }
    }

    /// Written straight away, so the lines before a crash survive it.
    private func write(_ category: BugRecorder.Category, _ message: String, at date: Date) {
        dispatchPrecondition(condition: .onQueue(queue))
        if size > Self.limit / 2 {
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: olderLog)
            try? FileManager.default.moveItem(at: log, to: olderLog)
        }
        if handle == nil {
            if !FileManager.default.fileExists(atPath: log.path) { try? Data().write(to: log) }
            handle = try? FileHandle(forWritingTo: log)
            size = Int((try? handle?.seekToEnd()) ?? 0)
        }
        let line = "\(formatter.string(from: date)) \(Self.source) [\(category.rawValue)] "
            + message.replacingOccurrences(of: "\n", with: " ") + "\n"
        let data = Data(line.utf8)
        try? handle?.write(contentsOf: data)
        size += data.count
    }

    // MARK: Session

    func begin() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        queue.async {
            // The marker is there only while the app is on screen.
            if FileManager.default.fileExists(atPath: self.onScreenMarker.path) {
                self.write(.error, "THE LAST RUN ENDED WHILE THE APP WAS ON SCREEN (crash, or replaced by an install)", at: Date())
                try? FileManager.default.removeItem(at: self.onScreenMarker)
            }
            self.write(.app, "launch, build \(build), \(system)", at: Date())
        }
    }

    func setOnScreen(_ isOnScreen: Bool, then finish: (() -> Void)? = nil) {
        let date = Date()
        queue.async {
            if isOnScreen {
                try? Data().write(to: self.onScreenMarker)
            } else {
                try? FileManager.default.removeItem(at: self.onScreenMarker)
            }
            self.write(.app, isOnScreen ? "on screen" : "off screen", at: date)
            finish?()
            #if !os(watchOS)
            // Reading the system log takes a couple of seconds of work, too much for every glance away
            // from the app and for a Watch battery. The Watch notes its own failures instead.
            let now = ProcessInfo.processInfo.systemUptime
            if !isOnScreen, self.errorsCheckedAt.map({ now - $0 > 300 }) ?? true { self.collectErrors() }
            #endif
        }
    }

    #if !os(watchOS)
    /// Copies the errors the app, and SwiftUI on its behalf, already sent to the system log.
    private func collectErrors() {
        errorsCheckedAt = ProcessInfo.processInfo.systemUptime
        let since = lastErrorSeen
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(
                at: store.position(date: since),
                matching: NSPredicate(format: "subsystem BEGINSWITH %@ OR subsystem IN %@", "me.joshpatra.liteweight",
                                      ["com.apple.runtime-issues", "com.apple.SwiftUI"])) else { return }
        var counts: [String: (first: Date, count: Int)] = [:]
        for case let entry as OSLogEntryLog in entries where entry.level == .error || entry.level == .fault {
            // An earlier position is allowed to return older entries.
            guard entry.date > since else { continue }
            lastErrorSeen = max(lastErrorSeen, entry.date)
            let message = "\(entry.category): \(entry.composedMessage)"
            counts[message, default: (entry.date, 0)].count += 1
        }
        for (message, seen) in counts.sorted(by: { $0.value.first < $1.value.first }).prefix(40) {
            write(.error, message + (seen.count > 1 ? " (×\(seen.count))" : ""), at: seen.first)
        }
    }
    #endif

    // MARK: Files

    /// A copy of the current log for the Watch to hand to its iPhone.
    func copyForTransfer(_ completion: @escaping (URL) -> Void) {
        queue.async {
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("bug-log-\(UUID().uuidString).log")
            let text = [self.olderLog, self.log].compactMap { try? Data(contentsOf: $0) }.reduce(Data(), +)
            guard !text.isEmpty, (try? text.write(to: copy)) != nil else { return }
            completion(copy)
        }
    }

    /// WatchConnectivity deletes the file when its callback returns, so read it before going async.
    func receiveWatchLog(_ file: URL) {
        guard let data = try? Data(contentsOf: file) else { return }
        queue.async { try? data.write(to: self.watchLog, options: .atomic) }
    }

    func saveReport(_ data: Data, name: String) {
        queue.async {
            try? data.write(to: self.directory.appendingPathComponent("report-\(name).json"))
            self.reports().dropLast(10).forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }

    private func reports() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("report-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Phone and Watch lines in one timeline, then Apple's crash and hang reports.
    func export() async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async {
                #if !os(watchOS)
                self.collectErrors()
                #endif
                let lines = [self.olderLog, self.log, self.watchLog]
                    .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
                    .flatMap { $0.split(separator: "\n") }
                    .sorted()
                var text = lines.joined(separator: "\n") + "\n"
                for report in self.reports() {
                    guard let body = try? String(contentsOf: report, encoding: .utf8) else { continue }
                    text += "\n===== \(report.lastPathComponent) =====\n\(body)\n"
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("liteweight-bug-log.txt")
                let saved = (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil
                continuation.resume(returning: saved && !lines.isEmpty ? url : nil)
            }
        }
    }

    func clear() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                try? self.handle?.close()
                self.handle = nil
                self.size = 0
                for url in [self.log, self.olderLog, self.watchLog] + self.reports() {
                    try? FileManager.default.removeItem(at: url)
                }
                continuation.resume()
            }
        }
    }
}

/// Times each pass of the main run loop, including the layout and drawing committed at its end.
/// It does nothing while the app is idle, so it can't cause the redraws it is looking for.
@MainActor
final class FreezeRecorder {
    static let shared = FreezeRecorder()
    private var observers: [CFRunLoopObserver] = []
    private var workBegan: TimeInterval?
    /// iOS stops the app in the background, sometimes in the middle of a pass. That time isn't a freeze.
    var isInBackground = false

    func start(threshold: TimeInterval) {
        guard observers.isEmpty else { return }
        // First to hear the loop wake, last to hear it sleep: Core Animation commits just before that.
        let wake = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.workBegan = ProcessInfo.processInfo.systemUptime }
        }
        let sleep = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let began = self.workBegan else { return }
                self.workBegan = nil
                let elapsed = ProcessInfo.processInfo.systemUptime - began
                guard elapsed >= threshold, !self.isInBackground else { return }
                BugRecorder.note(.freeze, (elapsed >= 0.25 ? "HANG " : "") + "main thread busy \(Int(elapsed * 1_000)) ms")
            }
        }
        observers = [wake, sleep].compactMap { $0 }
        observers.forEach { CFRunLoopAddObserver(CFRunLoopGetMain(), $0, .commonModes) }
    }
}
#endif
