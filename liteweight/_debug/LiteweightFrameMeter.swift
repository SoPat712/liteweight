#if DEBUG

import UIKit
import QuartzCore

/// Measures the display cadence and main-thread delivery of a single animation.
@MainActor
final class LiteweightFrameMeter: NSObject {
    static let shared = LiteweightFrameMeter()

    private final class Window {
        let label: String
        let startDate = Date()
        let startMediaTime = CACurrentMediaTime()
        var frames = 0
        var lateFrames = 0
        var hitchTimeMS = 0.0
        var frameIntervalsMS: [Double] = []
        var nominalDurationsMS: [Double] = []
        var callbackLatenessSumMS = 0.0
        var maxCallbackLatenessMS = 0.0

        init(label: String) {
            self.label = label
            frameIntervalsMS.reserveCapacity(600)
            nominalDurationsMS.reserveCapacity(600)
        }
    }

    private struct Result: Encodable {
        let label: String
        let startDate: Date
        let endDate: Date
        let startMediaTime: Double
        let endMediaTime: Double
        let frames: Int
        let lateFrames: Int
        let hitchTimeMS: Double
        let worstFrameIntervalMS: Double
        let p95FrameIntervalMS: Double
        let nominalFrameDurationMS: Double
        let meanCallbackLatenessMS: Double
        let maxCallbackLatenessMS: Double
        let build: String
        let maxFPS: Int
        let device: String
    }

    private var displayLink: CADisplayLink?
    private var previousTimestamp: CFTimeInterval?
    private var previousTargetTimestamp: CFTimeInterval?
    private var window: Window?
    private var finishedWindows: [Result] = []

    var activeLabel: String? { window?.label }

    private override init() {
        super.init()
    }

    func start() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(recordFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func begin(_ label: String) {
        end()
        start()
        window = Window(label: label)
    }

    func end() {
        guard let window else { return }
        let endDate = Date()
        let endMediaTime = CACurrentMediaTime()
        self.window = nil
        let intervals = window.frameIntervalsMS.sorted()
        let nominal = window.nominalDurationsMS.sorted()
        let median: Double
        if nominal.isEmpty {
            median = 0
        } else if nominal.count.isMultiple(of: 2) {
            median = (nominal[nominal.count / 2 - 1] + nominal[nominal.count / 2]) / 2
        } else {
            median = nominal[nominal.count / 2]
        }
        let p95 = intervals.isEmpty ? 0 : intervals[Int(ceil(Double(intervals.count) * 0.95)) - 1]
        finishedWindows.append(Result(
            label: window.label,
            startDate: window.startDate,
            endDate: endDate,
            startMediaTime: window.startMediaTime,
            endMediaTime: endMediaTime,
            frames: window.frames,
            lateFrames: window.lateFrames,
            hitchTimeMS: window.hitchTimeMS,
            worstFrameIntervalMS: intervals.last ?? 0,
            p95FrameIntervalMS: p95,
            nominalFrameDurationMS: median,
            meanCallbackLatenessMS: window.frames == 0 ? 0 : window.callbackLatenessSumMS / Double(window.frames),
            maxCallbackLatenessMS: window.maxCallbackLatenessMS,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            maxFPS: UIScreen.main.maximumFramesPerSecond,
            device: UIDevice.current.model
        ))
    }

    func reset() {
        do {
            let url = try outputURL()
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            finishedWindows.removeAll()
        } catch {
            print("FRAMEMETER reset failed: \(error)")
        }
    }

    func flush() {
        guard !finishedWindows.isEmpty else { return }
        do {
            let url = try outputURL()
            if !FileManager.default.fileExists(atPath: url.path) {
                try Data().write(to: url)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            while let result = finishedWindows.first {
                let json = try encoder.encode(result)
                var line = json
                line.append(0x0A)
                try handle.write(contentsOf: line)
                print("FRAMEMETER " + String(decoding: json, as: UTF8.self))
                finishedWindows.removeFirst()
            }
        } catch {
            print("FRAMEMETER flush failed: \(error)")
        }
    }

    private func outputURL() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("frame-meter.jsonl")
    }

    @objc private func recordFrame(_ link: CADisplayLink) {
        let callbackLatenessMS = (CACurrentMediaTime() - link.timestamp) * 1_000
        let nominal = link.targetTimestamp - link.timestamp
        defer {
            previousTimestamp = link.timestamp
            previousTargetTimestamp = link.targetTimestamp
        }
        guard let window else { return }
        window.frames += 1
        window.callbackLatenessSumMS += callbackLatenessMS
        window.maxCallbackLatenessMS = max(window.maxCallbackLatenessMS, callbackLatenessMS)
        if let previousTimestamp {
            window.frameIntervalsMS.append(max(0, link.timestamp - previousTimestamp) * 1_000)
        }
        if nominal > 0 {
            window.nominalDurationsMS.append(nominal * 1_000)
            if let previousTargetTimestamp, link.timestamp > previousTargetTimestamp + 0.25 * nominal {
                window.lateFrames += 1
                window.hitchTimeMS += max(0, link.timestamp - previousTargetTimestamp) * 1_000
            }
        }
    }
}

/// `-liteweightScrollTour [passes]` scrolls the main list of whatever screen is on top down to its end and
/// back, one display frame at a time at a steady finger speed, as a drag moves it, with a frame-meter window
/// per direction (`scrollTourDown`, `scrollTourUp`). It needs no touch input, so it works on any screen an
/// inspect flag opens. Options: `-liteweightScrollTourDelay <seconds>` (default 8),
/// `-liteweightScrollTourSpeed <points per second>` (default 1500), `-liteweightScrollTourLimit <points>`
/// (each pass's distance; default to the end). Zero passes scrolls down once and stays there, so a screenshot
/// can show content below the first screen. Prints `SCROLL_TOUR_DONE`.
@MainActor
final class LiteweightScrollTour: NSObject {
    static let shared = LiteweightScrollTour()

    private weak var scrollView: UIScrollView?
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var direction: CGFloat = 1
    private var passesLeft = 0
    private var travelled: CGFloat = 0
    private var speed: CGFloat = 1_500
    private var limit: CGFloat = .greatestFiniteMagnitude

    static func startIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-liteweightScrollTour") else { return }
        func value(_ name: String) -> Double? {
            guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
            return Double(arguments[index + 1])
        }
        let passes = arguments.indices.contains(flag + 1) ? Int(arguments[flag + 1]) ?? 2 : 2
        shared.speed = CGFloat(value("-liteweightScrollTourSpeed") ?? 1_500)
        shared.limit = value("-liteweightScrollTourLimit").map { CGFloat($0) } ?? .greatestFiniteMagnitude
        let delay = value("-liteweightScrollTourDelay") ?? 8
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            shared.begin(passes: passes <= 0 ? 1 : passes * 2)
        }
    }

    private func begin(passes: Int) {
        guard let target = Self.mainScrollView() else {
            print("SCROLL_TOUR no scroll view")
            fflush(stdout)
            return
        }
        scrollView = target
        passesLeft = passes
        direction = 1
        startPass()
    }

    private func startPass() {
        travelled = 0
        lastTimestamp = nil
        LiteweightFrameMeter.shared.begin(direction > 0 ? "scrollTourDown" : "scrollTourUp")
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let scrollView else { return finish() }
        // Distance follows elapsed time, as a finger does, so a late frame jumps further.
        let elapsed = lastTimestamp.map { link.timestamp - $0 } ?? (link.targetTimestamp - link.timestamp)
        lastTimestamp = link.timestamp
        let delta = speed * CGFloat(max(elapsed, 0))
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom
                         - scrollView.bounds.height)
        let y = min(max(scrollView.contentOffset.y + direction * delta, top), bottom)
        scrollView.contentOffset.y = y
        travelled += delta
        if (direction > 0 ? y >= bottom : y <= top) || travelled >= limit { endPass() }
    }

    private func endPass() {
        link?.invalidate()
        link = nil
        LiteweightFrameMeter.shared.end()
        LiteweightFrameMeter.shared.flush()
        passesLeft -= 1
        guard passesLeft > 0 else { return finish() }
        direction = -direction
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            startPass()
        }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        print("SCROLL_TOUR_DONE")
        fflush(stdout)
    }

    /// The largest scrollable view on the topmost presented screen of the key window.
    private static func mainScrollView() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return nil }
        var controller = window.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        guard let root = controller?.view else { return nil }
        var best: UIScrollView?
        var bestArea: CGFloat = 0
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
               scroll.contentSize.height > scroll.bounds.height + 1,
               scroll.bounds.width * scroll.bounds.height > bestArea {
                best = scroll
                bestArea = scroll.bounds.width * scroll.bounds.height
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return best
    }
}

#endif
