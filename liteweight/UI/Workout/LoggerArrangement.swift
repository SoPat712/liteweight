import CoreData
import Observation
import SwiftUI
import UIKit
import WorkoutDataKit

/// Where the rows stand while the exercises are put in order. Every row has the same height, so a place is plain
/// arithmetic. All values are in the window's coordinates.
struct LoggerArrangeLayout: Equatable {
    static let spacing: CGFloat = 8
    /// How far past the middle between two places a row has to be before it takes the other one, so a finger resting
    /// there doesn't flip it back and forth.
    static let threshold: CGFloat = 0.55

    var count = 0
    var rowHeight: CGFloat = 64
    /// The space the rows may fill.
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    var pitch: CGFloat { rowHeight + Self.spacing }
    var listHeight: CGFloat { max(0, CGFloat(count) * pitch - Self.spacing) }
    var overflows: Bool { listHeight > bottom - top }

    /// The first row's top. A list that fits stays inside the space; a longer one scrolls through it.
    func clampedOrigin(_ origin: CGFloat) -> CGFloat {
        let end = bottom - listHeight
        return min(max(origin, min(top, end)), max(top, end))
    }

    /// Keeps the row at `index` as near to `y` as the space allows: the others gather around the finger.
    func origin(keeping index: Int, at y: CGFloat) -> CGFloat {
        clampedOrigin(y - CGFloat(index) * pitch)
    }

    func place(of index: Int, origin: CGFloat) -> CGFloat { origin + CGFloat(index) * pitch }

    func index(from current: Int, rowTop: CGFloat, origin: CGFloat) -> Int {
        guard count > 0, abs(rowTop - place(of: current, origin: origin)) > pitch * Self.threshold else { return current }
        return min(max(Int(((rowTop - origin) / pitch).rounded()), 0), count - 1)
    }

    /// The row under a point, or nil between two rows.
    func index(at y: CGFloat, origin: CGFloat) -> Int? {
        let offset = y - origin
        guard offset >= 0, y >= top, y <= bottom else { return nil }
        let index = Int(offset / pitch)
        return index < count && offset - CGFloat(index) * pitch <= rowHeight ? index : nil
    }
}

/// Putting the exercises in order right in the logger. Holding one folds all of them into short rows, the same touch drags
/// it, and letting go saves the order and brings the cards back. The rows only stay, with Done, when nothing was dragged:
/// after a hold without a move, from the menu, and for VoiceOver's steps.
///
/// The rows are drawn over the logger's list, which waits behind them out of sight. Its cards have very different heights
/// and it scrolls, so folding the cards themselves would pull the held one away from the finger.
@MainActor @Observable
final class LoggerArrangement {
    typealias ID = NSManagedObjectID

    private(set) var isActive = false
    /// The rows are on their way back; the logger takes touches again right away.
    private(set) var isLeaving = false
    private(set) var showsRows = true
    /// The rows stand in their list. Before and after, each lies on its card's header.
    private(set) var isGathered = false
    private(set) var hidesList = false
    private(set) var order: [ID] = []
    private(set) var lifted: ID?
    private(set) var isRaised = false
    private(set) var liftedTop: CGFloat = 0
    /// Closes the gap to the finger when a card was held below the height of its row.
    private(set) var settle: CGFloat = 0
    private(set) var origin: CGFloat = 0
    private(set) var layout = LoggerArrangeLayout()
    private var cardTops: [ID: CGFloat] = [:]

    /// What it needs from the logger.
    struct Host {
        var viewport: () -> CGRect = { .zero }
        var order: () -> [ID] = { [] }
        var canBegin: () -> Bool = { false }
        var willBegin: () -> Void = {}
        var save: ([ID]) -> Bool = { _ in false }
        var showInList: (ID) -> Void = { _ in }
    }

    @ObservationIgnored var host = Host()
    @ObservationIgnored fileprivate(set) weak var page: UIView?

    @ObservationIgnored private var headers: [ID: WeakAnchor] = [:]
    @ObservationIgnored private var names: [ID: WeakAnchor] = [:]
    @ObservationIgnored private var grab: CGFloat = 0
    @ObservationIgnored private var fingerY: CGFloat = 0
    @ObservationIgnored private var startY: CGFloat = 0
    @ObservationIgnored private var hasMoved = false
    /// The touch that lifted a row also ends as a tap on it.
    @ObservationIgnored private var touchHasLifted = false
    @ObservationIgnored private var orderBeforeLift: [ID] = []
    @ObservationIgnored private var needsSave = false
    @ObservationIgnored private var edgeScroll: Task<Void, Never>?

    private var animation: Animation {
        LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: UIAccessibility.isReduceMotionEnabled)
    }

    /// The list's space down to the safe area, also while a number pad still covers a part of it.
    private var space: CGRect {
        var frame = host.viewport()
        if let window = page?.window {
            frame.size.height = max(0, window.bounds.maxY - window.safeAreaInsets.bottom - frame.minY)
        }
        return frame
    }

    // MARK: Cards

    struct WeakAnchor {
        weak var view: LoggerCardAnchor.AnchorView?
        @MainActor var frame: CGRect? {
            guard let view, view.window != nil else { return nil }
            return view.convert(view.bounds, to: nil)
        }
    }

    func register(_ view: LoggerCardAnchor.AnchorView, id: ID, part: LoggerCardAnchor.Part) {
        switch part {
        case .header: headers[id] = WeakAnchor(view: view)
        case .name: names[id] = WeakAnchor(view: view)
        }
    }

    var coversCards: Bool { isActive && !isLeaving }

    /// Not while an exercise is dragged: letting go of it is the way back then.
    var showsDone: Bool { isGathered && !isLeaving && lifted == nil }

    /// What a new touch would lift, and how long it has to be held for that.
    func hold(at point: CGPoint) -> (id: ID, duration: TimeInterval)? {
        let frame = space
        guard !isRaised else { return nil }
        touchHasLifted = false
        guard frame.contains(point) else { return nil }
        if coversCards {
            guard isGathered, let index = layout.index(at: point.y, origin: origin), order.indices.contains(index) else { return nil }
            // The handle is there to be dragged; the rest of a row can also be tapped.
            return (order[index], point.x > frame.maxX - 66 ? 0 : 0.2)
        }
        guard host.canBegin() else { return nil }
        for (id, anchor) in headers {
            guard let header = anchor.frame, header.contains(point) else { continue }
            if anchor.view?.isFolded == true { return (id, 0.35) }
            // On an open card only the picture and the name: the rest length has a menu of its own.
            let picture = CGRect(x: header.minX, y: header.minY, width: 54, height: 50)
            return picture.contains(point) || names[id]?.frame?.contains(point) == true ? (id, 0.35) : nil
        }
        return nil
    }

    /// The top a row needs to lie exactly on its card's header.
    private func cardTop(_ id: ID) -> CGFloat? {
        headers[id]?.frame.map { $0.minY - LoggerArrangeRow.padding }
    }

    /// Cards far outside the screen come from just outside it, or they would shoot through the picture.
    private func readCardTops() {
        let frame = space
        let range = (frame.minY - 2 * layout.pitch)...(frame.maxY + 2 * layout.pitch)
        cardTops = order.reduce(into: [:]) { tops, id in
            tops[id] = cardTop(id).map { min(max($0, range.lowerBound), range.upperBound) }
        }
    }

    // MARK: Opening and leaving

    /// Folds the exercises into rows, gathered around `id` when it's being held or its menu was used.
    func begin(around id: ID? = nil) {
        guard !isActive, host.canBegin() else { return }
        order = host.order()
        guard !order.isEmpty else { return }
        host.willBegin()
        let frame = space
        layout = LoggerArrangeLayout(
            count: order.count, rowHeight: UIFontMetrics(forTextStyle: .headline).scaledValue(for: 64).rounded(),
            top: frame.minY + LoggerArrangeLayout.spacing, bottom: frame.maxY - LoggerArrangeOverlay.doneHeight - 20
        )
        readCardTops()
        let index = id.flatMap(order.firstIndex(of:))
        origin = index.map { layout.origin(keeping: $0, at: cardTops[order[$0]] ?? layout.top) } ?? layout.top
        needsSave = false
        isGathered = false
        isActive = true
        hidesList = true
    }

    /// Called once the rows are on the screen, on top of their cards.
    func gather() {
        guard isActive, !isGathered, !isLeaving else { return }
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: UIAccessibility.isReduceMotionEnabled)) {
            isGathered = true
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Lays the rows back onto the cards. `id` is the exercise to show there.
    func finish(showing id: ID? = nil, feedback: Bool = true) {
        guard coversCards, !isRaised else { return }
        isLeaving = true
        lifted = nil
        saveIfNeeded()
        if let id { host.showInList(id) }
        if feedback { LiteweightHaptics.selection() }
        // The list behind takes the new order and scroll position first; then the cards' places are the real ones.
        DispatchQueue.main.async {
            DispatchQueue.main.async { [self] in
                guard isLeaving else { return }
                readCardTops()
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: UIAccessibility.isReduceMotionEnabled)) {
                    isGathered = false
                    hidesList = false
                }
                // They give way once they lie on their cards. Fading on the way there doubled every name.
                withAnimation(LiteweightMotion.fade.delay(0.28 * LiteweightMotion.debugScale)) {
                    showsRows = false
                } completion: { [weak self] in
                    guard let self, self.isLeaving else { return }
                    self.reset()
                }
            }
        }
    }

    func reset() {
        guard isActive else { return }
        saveIfNeeded()
        edgeScroll?.cancel()
        edgeScroll = nil
        isActive = false
        isGathered = false
        hidesList = false
        isLeaving = false
        showsRows = true
        lifted = nil
        isRaised = false
        cardTops = [:]
    }

    func tap(_ id: ID) {
        guard !touchHasLifted else { return }
        finish(showing: id)
    }

    // MARK: Dragging

    func lift(_ id: ID, at point: CGPoint) {
        if isLeaving { reset() }
        if !isActive { begin(around: id) }
        guard isActive, let index = order.firstIndex(of: id) else { return }
        let top = isGathered ? layout.place(of: index, origin: origin) : (cardTops[id] ?? layout.place(of: index, origin: origin))
        grab = min(max(point.y - top, 8), layout.rowHeight - 8)
        fingerY = point.y
        startY = point.y
        hasMoved = false
        orderBeforeLift = order
        lifted = id
        liftedTop = point.y - grab
        settle = top - liftedTop
        withAnimation(animation) {
            isRaised = true
            settle = 0
        }
        touchHasLifted = true
        LiteweightHaptics.impact()
    }

    func drag(to point: CGPoint) {
        guard let lifted, isRaised else { return }
        fingerY = point.y
        liftedTop = point.y - grab
        // The gathered rows can't always stand right under the finger. Only a real move may change the order.
        if abs(point.y - startY) > 8 { hasMoved = true }
        guard hasMoved else { return }
        takePlace(of: lifted)
        scrollAtEdge()
    }

    private func takePlace(of id: ID) {
        guard let current = order.firstIndex(of: id) else { return }
        let target = layout.index(from: current, rowTop: liftedTop, origin: origin)
        guard target != current else { return }
        withAnimation(animation) { order.insert(order.remove(at: current), at: target) }
        LiteweightHaptics.selection()
    }

    /// Lets go, which also leaves once an exercise was dragged. A cancelled touch, such as an incoming call, puts the
    /// exercise back and keeps the rows.
    func drop(cancelled: Bool = false) {
        guard let id = lifted, isRaised else { return }
        edgeScroll?.cancel()
        edgeScroll = nil
        if cancelled, Set(order) == Set(orderBeforeLift) {
            withAnimation(animation) { order = orderBeforeLift }
        }
        if order != orderBeforeLift { needsSave = true }
        let leaves = hasMoved && !cancelled
        withAnimation(animation) {
            isRaised = false
            settle = 0
            liftedTop = layout.place(of: order.firstIndex(of: id) ?? 0, origin: origin)
        } completion: { [weak self] in
            // Saving redraws the logger behind, so it waits until the row has settled.
            guard let self, self.lifted == id, !self.isRaised else { return }
            self.lifted = nil
            // Letting go was felt already.
            if leaves { self.finish(showing: id, feedback: false) } else { self.saveIfNeeded() }
        }
        LiteweightHaptics.selection()
    }

    /// The step for VoiceOver, which can't drag.
    func move(_ id: ID, by offset: Int) {
        guard lifted == nil, let index = order.firstIndex(of: id), order.indices.contains(index + offset) else { return }
        withAnimation(animation) { order.insert(order.remove(at: index), at: index + offset) }
        needsSave = true
        saveIfNeeded()
        LiteweightHaptics.selection()
        UIAccessibility.post(notification: .announcement, argument: "Number \(index + offset + 1) of \(order.count)")
    }

    private func saveIfNeeded() {
        guard needsSave else { return }
        needsSave = false
        if !host.save(order) { withAnimation(animation) { order = host.order() } }
    }

    /// An exercise came or went on the Watch while the rows were open.
    func adopt(_ ids: [ID]) {
        guard isActive, Set(ids) != Set(order) else { return }
        if let lifted, !ids.contains(lifted) {
            self.lifted = nil
            isRaised = false
        }
        withAnimation(animation) {
            order = order.filter(ids.contains) + ids.filter { !order.contains($0) }
            layout.count = order.count
            origin = layout.clampedOrigin(origin)
        }
        orderBeforeLift = order
        if order.isEmpty { reset() }
    }

    // MARK: A list longer than the screen

    func scroll(by distance: CGFloat) {
        guard lifted == nil, layout.overflows else { return }
        origin = layout.clampedOrigin(origin + distance)
    }

    /// Scrolls while the held row is near the top or the bottom.
    private func scrollAtEdge() {
        guard layout.overflows, edgeSpeed != 0 else {
            edgeScroll?.cancel()
            edgeScroll = nil
            return
        }
        guard edgeScroll == nil else { return }
        edgeScroll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                guard let self, !Task.isCancelled, let id = self.lifted, self.isRaised else { return }
                self.origin = self.layout.clampedOrigin(self.origin + self.edgeSpeed)
                self.takePlace(of: id)
            }
        }
    }

    /// Points per step, faster the nearer the finger is to the edge.
    private var edgeSpeed: CGFloat {
        let zone: CGFloat = 56
        if fingerY < layout.top + zone { return min(1, (layout.top + zone - fingerY) / zone) * 5 }
        if fingerY > layout.bottom - zone { return -min(1, (fingerY - layout.bottom + zone) / zone) * 5 }
        return 0
    }

    func top(of id: ID) -> CGFloat {
        if lifted == id { return liftedTop }
        let place = layout.place(of: order.firstIndex(of: id) ?? 0, origin: origin)
        return isGathered ? place : (cardTops[id] ?? place)
    }
}

// MARK: - Touches

/// Marks a card's header, so its place is only looked up when a touch or the rows need it, not on every scrolled frame.
struct LoggerCardAnchor: UIViewRepresentable {
    enum Part { case header, name }

    let arrangement: LoggerArrangement
    let id: NSManagedObjectID
    var part = Part.header
    var isFolded = false

    final class AnchorView: UIView {
        var isFolded = false
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.isFolded = isFolded
        arrangement.register(view, id: id, part: part)
    }
}

/// One long press for the whole logger. A SwiftUI gesture ends when its card changes under the finger; this one sits on the
/// page around the cards, so the hold that folds them goes straight on as the drag.
struct LoggerHoldGesture: UIViewRepresentable {
    let arrangement: LoggerArrangement

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.arrangement = arrangement
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.arrangement = arrangement }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    final class ProbeView: UIView, UIGestureRecognizerDelegate {
        var arrangement: LoggerArrangement?
        private var held: NSManagedObjectID?
        private lazy var press: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
            press.delegate = self
            return press
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            arrangement?.page = self
            var responder: UIResponder? = next
            while let current = responder, !(current is UIViewController) { responder = current.next }
            (responder as? UIViewController)?.view.addGestureRecognizer(press)
        }

        func detach() { press.view?.removeGestureRecognizer(press) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let hold = arrangement?.hold(at: touch.location(in: nil)) else { return false }
            held = hold.id
            press.minimumPressDuration = hold.duration
            return true
        }

        /// The exercise's name is a button, and a button under a finger would keep the hold from starting. Scrolling still
        /// excludes it: whichever starts first wins.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            !(other is UIPanGestureRecognizer)
        }

        @objc private func pressed() {
            let point = press.location(in: nil)
            switch press.state {
            case .began: if let held { arrangement?.lift(held, at: point) }
            case .changed: arrangement?.drag(to: point)
            case .ended: arrangement?.drop()
            case .cancelled, .failed: arrangement?.drop(cancelled: true)
            default: break
            }
        }
    }
}

// MARK: - Rows

struct LoggerArrangeItem: Identifiable {
    let id: NSManagedObjectID
    let exercise: Exercise?
    let title: String
    let detail: String
    let isFinished: Bool
    let supersetLetter: String?
}

/// The logger's list out of sight while the rows stand for it.
struct LoggerArrangeBackground: ViewModifier {
    let arrangement: LoggerArrangement

    func body(content: Content) -> some View {
        content
            .opacity(arrangement.hidesList ? 0 : 1)
            .animation(LiteweightMotion.fade, value: arrangement.hidesList)
            .allowsHitTesting(!arrangement.coversCards)
            .accessibilityHidden(arrangement.coversCards)
    }
}

/// Only this small view follows whether the rows are open, so opening them doesn't redraw the logger.
struct LoggerArrangeLayer: View {
    let arrangement: LoggerArrangement
    let items: () -> [LoggerArrangeItem]
    let horizontalInset: CGFloat

    var body: some View {
        if arrangement.isActive {
            LoggerArrangeOverlay(arrangement: arrangement, items: items(), horizontalInset: horizontalInset)
                .allowsHitTesting(!arrangement.isLeaving)
                .ignoresSafeArea(.keyboard)
        }
    }
}

struct LoggerArrangeOverlay: View {
    static let doneHeight: CGFloat = 52

    let arrangement: LoggerArrangement
    let items: [LoggerArrangeItem]
    let horizontalInset: CGFloat

    @State private var panned: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let containerTop = proxy.frame(in: .global).minY
            ZStack(alignment: .top) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { arrangement.finish() }
                    .accessibilityHidden(true)
                ForEach(items) { item in
                    LoggerArrangeRow(arrangement: arrangement, item: item)
                        .offset(y: -containerTop)
                        .zIndex(arrangement.lifted == item.id ? 1 : 0)
                }
                .padding(.horizontal, horizontalInset)
                .opacity(arrangement.showsRows ? 1 : 0)
                doneButton
                    .zIndex(2)
            }
            .gesture(pan)
        }
        .onAppear { arrangement.gather() }
        .accessibilityAction(.escape) { arrangement.finish() }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                arrangement.scroll(by: value.translation.height - panned)
                panned = value.translation.height
            }
            .onEnded { value in
                withAnimation(.easeOut(duration: 0.4)) {
                    arrangement.scroll(by: value.predictedEndTranslation.height - value.translation.height)
                }
                panned = 0
            }
    }

    private var doneButton: some View {
        Button { arrangement.finish() } label: {
            Text("Done")
                .font(.headline)
                .foregroundStyle(LiteweightTheme.onAccent)
                .frame(maxWidth: .infinity, minHeight: Self.doneHeight)
                .background(LiteweightTheme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, horizontalInset)
        .padding(.bottom, 8)
        .background(alignment: .bottom) {
            // A list longer than the screen goes on under the button.
            if arrangement.layout.overflows {
                LinearGradient(
                    colors: [Color(.systemGroupedBackground).opacity(0), Color(.systemGroupedBackground)],
                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4)
                )
                .frame(height: Self.doneHeight + 40)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
            }
        }
        .opacity(arrangement.showsDone ? 1 : 0)
        .animation(LiteweightMotion.fade, value: arrangement.showsDone)
        .allowsHitTesting(arrangement.showsDone)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// An exercise as one short row, drawn like the header of its card so the two pass into each other.
struct LoggerArrangeRow: View {
    static let padding: CGFloat = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let arrangement: LoggerArrangement
    let item: LoggerArrangeItem

    var body: some View {
        let isLifted = arrangement.lifted == item.id
        let isRaised = isLifted && arrangement.isRaised
        HStack(alignment: .top, spacing: 10) {
            LoggerExerciseThumbnail(exercise: item.exercise, isFinished: item.isFinished, supersetLetter: item.supersetLetter)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 0.6 : 1)
                    .frame(minHeight: 28, alignment: .leading)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .lineLimit(1)
                    .frame(minHeight: 20, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.semibold))
                .foregroundStyle(isRaised ? LiteweightTheme.accent : LiteweightTheme.secondaryText)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // Beyond that it outgrows its place in the row.
                .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
        }
        .padding(Self.padding)
        .frame(height: arrangement.layout.rowHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous)
                .fill(isRaised ? LiteweightTheme.raisedSurface : LiteweightTheme.surface)
        )
        .clipShape(RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { arrangement.tap(item.id) }
        .shadow(color: .black.opacity(isRaised ? 0.4 : 0), radius: 14, y: 6)
        .scaleEffect(isRaised && !reduceMotion ? 1.03 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows this exercise in the workout")
        .accessibilityAction { arrangement.finish(showing: item.id) }
        .accessibilityAction(named: Text("Move Up")) { arrangement.move(item.id, by: -1) }
        .accessibilityAction(named: Text("Move Down")) { arrangement.move(item.id, by: 1) }
        // Two offsets: the row follows the finger without a delay while it still closes the gap to it.
        .offset(y: isLifted ? arrangement.settle : 0)
        .offset(y: arrangement.top(of: item.id))
    }

    private var label: String {
        let place = (arrangement.order.firstIndex(of: item.id) ?? 0) + 1
        return [item.title, item.detail, "number \(place) of \(arrangement.order.count)"].joined(separator: ", ")
    }
}

/// The exercise's picture with its check or superset letter, on a card and on its row.
struct LoggerExerciseThumbnail: View {
    let exercise: Exercise?
    let isFinished: Bool
    let supersetLetter: String?

    var body: some View {
        Group {
            if let exercise {
                ExerciseDiagramThumbnail(exercise: exercise, size: 42)
            } else {
                Circle()
                    .fill(LiteweightTheme.tertiaryFill)
                    .overlay(Image(systemName: "dumbbell.fill").foregroundStyle(.secondary))
                    .frame(width: 42, height: 42)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // A finished exercise keeps its check whether the card is open or folded.
            if isFinished {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(LiteweightTheme.onAccent)
                    .frame(width: 20, height: 20)
                    .background(LiteweightTheme.accent, in: Circle())
                    .overlay(Circle().strokeBorder(LiteweightTheme.surface, lineWidth: 2))
                    .offset(x: 4, y: 4)
                    .accessibilityLabel(supersetLetter.map { "Finished, superset exercise \($0)" } ?? "Finished")
                    .transition(.scale.combined(with: .opacity))
            } else if let supersetLetter {
                Text(supersetLetter)
                    .font(.caption2.bold())
                    .foregroundStyle(LiteweightTheme.accent)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(LiteweightTheme.accentSoft, in: Circle())
                    .background(LiteweightTheme.surface, in: Circle())
                    .offset(x: 4, y: 4)
                    .accessibilityLabel("Superset exercise \(supersetLetter)")
            }
        }
        .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
    }
}
