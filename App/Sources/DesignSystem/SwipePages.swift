import SwiftUI
import UIKit

/// Options side by side that a swipe to the left or right goes through, such as the filters of a list.
///
/// A screen keeps one as `@State` and uses it in three places:
/// - `PillSegmented(pages: model) { … }` draws the switch, whose capsule follows the finger,
/// - `SwipePages(model: model) { option in … }` draws what belongs to an option,
/// - `.swipes(through: model)` on the vertical `ScrollView` around both takes the swipes.
@MainActor
@Observable
final class SwipeModel<Option: Hashable> {
    let options: [Option]
    /// The option at rest. During a swipe it is still the old one.
    private(set) var selection: Option
    /// The option that comes in beside it.
    private(set) var incoming: Option?
    /// How far `incoming` is in: 0 to 1 from the right, 0 to -1 from the left.
    private(set) var progress: CGFloat = 0
    /// Where `incoming` stands: 1 to the right of the selected page, -1 to the left.
    private(set) var side: CGFloat = 1
    /// The list is scrolled down by this much. The page that comes in starts at the top of the screen.
    private(set) var drop: CGFloat = 0
    /// After such a change the page fills the screen, or a short one would jump down.
    private(set) var fillsScreen = false

    /// Set by the views.
    @ObservationIgnored var width: CGFloat = 1
    /// Both on the whole screen.
    @ObservationIgnored var pagesTop: CGFloat = 0
    @ObservationIgnored var listTop: CGFloat = 0
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored var scrollToPages: () -> Void = {}
    /// Counts the slides, so that the end of an interrupted one is ignored.
    @ObservationIgnored private var slide = 0
    @ObservationIgnored private var isSliding = false

    init(_ options: [Option], selection: Option) {
        self.options = options
        self.selection = selection
    }

    /// The option the player would get by letting go now.
    var aim: Option { abs(progress) > 0.5 ? incoming ?? selection : selection }
    var isMoving: Bool { incoming != nil || progress != 0 }

    /// Place of the switch's capsule, in options from the left.
    var position: CGFloat {
        let from = CGFloat(index(selection))
        guard let incoming else { return from }
        return from + abs(progress) * (CGFloat(index(incoming)) - from)
    }

    var binding: Binding<Option> {
        Binding(get: { self.aim }, set: { self.select($0) })
    }

    /// A tap on the switch.
    func select(_ option: Option) {
        guard option != aim else { return }
        finish()
        guard option != selection else { return }
        guard !reduceMotion else {
            withAnimation(Motion.fade) { selection = option }
            return
        }
        // The page is built beside the screen first. Built during the slide, its cards would come in late.
        still {
            drop = hiddenPart
            side = index(option) > index(selection) ? 1 : -1
            incoming = option
        }
        slide += 1
        isSliding = true
        let slide = slide
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(34))
            if slide == self.slide, self.isSliding { self.settle(at: self.side) }
        }
    }

    func drag(_ x: CGFloat) {
        if isSliding { finish() }
        let next = index(selection) + (x < 0 ? 1 : -1)
        if options.indices.contains(next) {
            if incoming != options[next] {
                drop = hiddenPart
                side = x < 0 ? 1 : -1
                incoming = options[next]
            }
            progress = min(1, max(-1, -x / max(1, width)))
        } else {
            // Nothing there: the page gives way a little.
            incoming = nil
            progress = -x / max(1, width) * 0.22
        }
    }

    func endDrag(_ x: CGFloat, velocity: CGFloat) {
        let thrown = -(x + velocity * 0.18) / max(1, width) * side
        settle(at: incoming != nil && thrown > 0.4 ? side : 0)
    }

    func cancelDrag() { settle(at: 0) }

    private func settle(at end: CGFloat) {
        slide += 1
        isSliding = true
        let slide = slide
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) {
            progress = end
        } completion: {
            if slide == self.slide { self.finish() }
        }
    }

    /// The end of a slide, also of one that a new swipe or tap interrupts.
    private func finish() {
        slide += 1
        isSliding = false
        guard isMoving else { return }
        let changes = abs(progress) > 0.5 && incoming != nil
        let top = changes && drop > 0
        still {
            if changes, let incoming {
                selection = incoming
                fillsScreen = top
            }
            incoming = nil
            progress = 0
            drop = 0
            if top { scrollToPages() }
        }
    }

    private func still(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// How much of the page is scrolled off the screen.
    private var hiddenPart: CGFloat { max(0, listTop + swipePagesGap - pagesTop) }

    private func index(_ option: Option) -> Int { options.firstIndex(of: option) ?? 0 }
}

private let swipePagesID = "swipePages"
/// Between the top of the list and a page that starts there: the list fades out under the status bar.
private let swipePagesGap: CGFloat = 14

/// The page of the selected option and, during a change, the one that comes in beside it.
struct SwipePages<Option: Hashable, Page: View>: View {
    let model: SwipeModel<Option>
    @ViewBuilder let page: (Option) -> Page
    @State private var screen: CGFloat = 0

    private var shown: [Option] { [model.selection] + (model.incoming.map { [$0] } ?? []) }

    var body: some View {
        VStack(spacing: 0) {
            // In the layout, not an overlay: scrolling to a mark in an overlay goes to the page itself.
            Color.clear
                .frame(height: swipePagesGap)
                .id(swipePagesID)
                .accessibilityHidden(true)
            pages
        }
        .padding(.top, -swipePagesGap)
    }

    private var pages: some View {
        ZStack(alignment: .top) {
            ForEach(shown, id: \.self) { option in
                let comesIn = option == model.incoming
                page(option)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.top, comesIn ? model.drop : 0)
                    .offset(x: ((comesIn ? model.side : 0) - model.progress) * model.width)
                    .accessibilityHidden(comesIn)
            }
        }
        .frame(minHeight: model.fillsScreen ? screen : 0, alignment: .top)
        // A swipe that starts on a card must not open it.
        .allowsHitTesting(!model.isMoving)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { model.pagesTop = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.bounds(of: .scrollView(axis: .vertical))?.height ?? 0 } action: { screen = $0 }
    }
}

private struct SwipesModifier<Option: Hashable>: ViewModifier {
    let model: SwipeModel<Option>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .gesture(SidewaysPan(onMove: { model.drag($0) },
                                     onEnd: { model.endDrag($0, velocity: $1) },
                                     onCancel: { model.cancelDrag() }))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.width = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { model.listTop = $0 }
                .onAppear { model.scrollToPages = { proxy.scrollTo(swipePagesID, anchor: .top) } }
                .onChange(of: reduceMotion, initial: true) { _, reduce in model.reduceMotion = reduce }
        }
    }
}

extension View {
    /// Swipes to the left and right anywhere on this vertical scroll view go through the options.
    func swipes<Option: Hashable>(through model: SwipeModel<Option>) -> some View {
        modifier(SwipesModifier(model: model))
    }
}

/// A sideways drag that leaves up and down to the scroll view, and rows that scroll sideways to themselves.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let onMove: (CGFloat) -> Void
    let onEnd: (CGFloat, CGFloat) -> Void
    let onCancel: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.3
        }

        /// The list waits until it is clear that the finger does not go sideways.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: onMove(x)
        case .ended: onEnd(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: onCancel()
        default: break
        }
    }
}
