#if DEBUG

import Combine
import MetricKit
import UIKit

/// Records dropped frames and unsteady scrolling into `BugRecorder` while the screen is being touched,
/// and marks the log when a screenshot is taken so a picture can be matched to what led up to it.
@MainActor
final class HitchRecorder: NSObject {
    static let shared = HitchRecorder()

    /// How long an animation may run on after the last touch.
    private static let tail: CFTimeInterval = 1.5

    private var link: CADisplayLink?
    private var subscriptions: Set<AnyCancellable> = []
    private var touching = false
    private var lastTouch: CFTimeInterval = 0
    private weak var scrollView: UIScrollView?

    private var began: CFTimeInterval = 0
    private var previousTarget: CFTimeInterval?
    private var frames = 0
    private var lateFrames = 0
    private var lateTime = 0.0
    private var worst = 0.0
    private var worstAt = 0.0
    private var lastOffset: CGFloat?
    private var lastDirection: CGFloat = 0
    private var turns: [CFTimeInterval] = []
    private var mostTurns = 0

    private override init() { super.init() }

    func start(window: UIWindow, sceneState: SceneState) {
        guard subscriptions.isEmpty else { return }
        BugLog.shared.begin()
        FreezeRecorder.shared.start(threshold: 0.05)
        MXMetricManager.shared.add(self)
        window.addGestureRecognizer(PassiveTouchRecognizer { [weak self] in self?.touch($0, view: $1, at: $2) })

        sceneState.$selectedTab.removeDuplicates()
            .sink { BugRecorder.note(.screen, "tab \($0)") }.store(in: &subscriptions)
        sceneState.$isCurrentWorkoutExpanded.removeDuplicates()
            .sink { BugRecorder.note(.screen, $0 ? "logger open" : "logger closed") }.store(in: &subscriptions)

        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ action: @escaping () -> Void) {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { _ in action() }.store(in: &subscriptions)
        }
        observe(UIApplication.didBecomeActiveNotification) { BugLog.shared.setOnScreen(true) }
        observe(UIApplication.willResignActiveNotification) { BugLog.shared.setOnScreen(false) }
        observe(UIApplication.didEnterBackgroundNotification) { [weak self] in
            FreezeRecorder.shared.isInBackground = true
            if self?.link != nil { self?.finish() }
        }
        observe(UIApplication.willEnterForegroundNotification) { FreezeRecorder.shared.isInBackground = false }
        observe(UIApplication.didReceiveMemoryWarningNotification) { BugRecorder.note(.error, "memory warning") }
        observe(UIApplication.userDidTakeScreenshotNotification) { [weak window] in
            BugRecorder.note(.mark, "SCREENSHOT, " + Self.conditions(window))
        }
        BugRecorder.note(.app, Self.conditions(window))
    }

    /// The settings that change how the app draws.
    private static func conditions(_ window: UIWindow?) -> String {
        let traits = window?.traitCollection
        let process = ProcessInfo.processInfo
        return [
            traits?.userInterfaceStyle == .dark ? "dark" : "light",
            "text \(traits?.preferredContentSizeCategory.rawValue.replacingOccurrences(of: "UICTContentSizeCategory", with: "") ?? "?")",
            UIAccessibility.isReduceMotionEnabled ? "reduce motion" : nil,
            UIAccessibility.isVoiceOverRunning ? "VoiceOver" : nil,
            process.isLowPowerModeEnabled ? "low power" : nil,
            process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? "device hot" : nil
        ].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Frames

    private func touch(_ isDown: Bool, view: UIView?, at point: CGPoint) {
        touching = isDown
        lastTouch = CACurrentMediaTime()
        guard isDown else { return }
        let inSheet = view?.window?.rootViewController?.presentedViewController != nil
        BugRecorder.note(.action, String(format: "touch at %.2f, %.2f of the screen", point.x, point.y)
                         + (inSheet ? ", sheet open" : ""))
        var ancestor = view
        while let current = ancestor, !(current is UIScrollView) { ancestor = current.superview }
        if let found = ancestor as? UIScrollView { follow(found) }
        startLink()
    }

    private func follow(_ found: UIScrollView) {
        guard found !== scrollView else { return }
        scrollView = found
        lastOffset = nil
        lastDirection = 0
        turns = []
    }

    private func startLink() {
        guard link == nil else { return }
        began = CACurrentMediaTime()
        previousTarget = nil
        (frames, lateFrames, lateTime, worst, worstAt, mostTurns) = (0, 0, 0, 0, 0, 0)
        lastOffset = nil
        turns = []
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        frames += 1
        let length = link.targetTimestamp - link.timestamp
        if let previousTarget, length > 0, link.timestamp > previousTarget + 0.25 * length {
            let late = link.timestamp - previousTarget
            lateFrames += 1
            lateTime += late
            if late > worst { (worst, worstAt) = (late, link.timestamp - began) }
        }
        previousTarget = link.targetTimestamp
        checkScroll(at: link.timestamp)

        let scrolling = scrollView.map { $0.isDragging || $0.isDecelerating } ?? false
        if !touching, !scrolling, CACurrentMediaTime() - lastTouch > Self.tail { finish() }
    }

    /// Letting go of a list, or scrolling it to the next set, moves it one way. A bounce turns back once.
    /// Turning back and forth within half a second is a jitter.
    private func checkScroll(at time: CFTimeInterval) {
        guard let scrollView, !scrollView.isTracking else {
            lastOffset = nil
            lastDirection = 0
            return
        }
        let offset = scrollView.contentOffset.y
        defer { lastOffset = offset }
        guard let lastOffset, abs(offset - lastOffset) >= 1.5 else { return }
        let direction: CGFloat = offset > lastOffset ? 1 : -1
        if lastDirection != 0, direction != lastDirection {
            turns = turns.filter { time - $0 < 0.5 } + [time]
            mostTurns = max(mostTurns, turns.count)
        }
        lastDirection = direction
    }

    private func finish() {
        link?.invalidate()
        link = nil
        let seconds = CACurrentMediaTime() - began
        // Under two frames at 60 Hz isn't visible.
        if worst >= 0.03 || lateTime / max(seconds, 0.1) > 0.01 {
            BugRecorder.note(.hitch, String(
                format: "%d of %d frames late in %.1f s, worst %.0f ms at +%.2f s, %.0f ms in all",
                lateFrames, frames, seconds, worst * 1_000, worstAt, lateTime * 1_000))
        }
        if mostTurns >= 2 {
            BugRecorder.note(.jitter, "list changed direction \(mostTurns) times within half a second")
        }
    }
}

/// Apple's own crash and hang reports, with call stacks. iOS hands them to the app on the device.
extension HitchRecorder: MXMetricManagerSubscriber {
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let crashes = payload.crashDiagnostics?.count ?? 0, hangs = payload.hangDiagnostics?.count ?? 0
            BugRecorder.note(.error, "system report: \(crashes) crashes, \(hangs) hangs")
            BugLog.shared.saveReport(payload.jsonRepresentation(),
                                     name: String(Int(payload.timeStampEnd.timeIntervalSince1970)))
        }
    }
}

/// Sees touches without ever recognizing, so it can't delay or cancel a real gesture.
private final class PassiveTouchRecognizer: UIGestureRecognizer {
    private let onTouch: (Bool, UIView?, CGPoint) -> Void

    init(onTouch: @escaping (Bool, UIView?, CGPoint) -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, let window = touch.window, window.bounds.width > 0 else { return }
        let point = touch.location(in: window)
        onTouch(true, touch.view, CGPoint(x: point.x / window.bounds.width, y: point.y / window.bounds.height))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { end(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { end(event) }

    private func end(_ event: UIEvent) {
        guard event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true else { return }
        onTouch(false, nil, .zero)
        state = .failed
    }
}

#endif
