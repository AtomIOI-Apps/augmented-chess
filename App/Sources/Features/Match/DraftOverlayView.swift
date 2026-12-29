import SwiftUI
import AppCore
import ChessCore

/// The draft as it looked when the human picked, kept on screen for the exit animation (7a2).
struct DraftLinger: Equatable {
    var view: DraftView
    var pick: AugmentID
    /// Who picked. In Same phone the next player is already active while the card flies.
    var picker: PlayerColor
    var flying = false
}

/// Augment draft over the whole screen: title, optional countdown and the offers, one card at a
/// time (`DraftPager`). Mounted by `MatchView` only when `setup.augmentsEnabled`.
struct DraftOverlayView: View {
    let controller: MatchController
    /// False while the "You vs" card still covers the draft.
    var visible = true
    /// Set while the picked card lingers and flies to the player's card row.
    var linger: DraftLinger? = nil
    /// Called before the pick reaches the controller, with the draft as the overlay should keep showing it.
    var onPicked: (DraftView, AugmentID) -> Void = { _, _ in }

    @Environment(\.hapticsOn) private var hapticsOn
    @State private var pickTick = 0
    /// Whose cards have been dealt in (Same phone).
    @State private var dealtFor: PlayerColor?
    @State private var tapGuard = DraftTapGuard()
    @Environment(\.sound) private var sound
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whose cards are on screen. In Same phone this changes while the overlay stays up.
    private var picker: PlayerColor { linger?.picker ?? controller.activeHumanColor }
    private var cardsIn: Bool { dealtFor == picker }
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// The match shows again while the card flies, unless the next player's draft follows.
    private var groundGone: Bool { linger?.flying == true && controller.draftOnScreen == nil }

    var body: some View {
        ZStack {
            Color(hex: 0x2A2C1F, opacity: 0.66)
                .background { Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark) }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { tapGuard.tap(at: Self.now) }   // swallow board taps while drafting
                .opacity(groundGone ? 0 : 1)

            if let draft = linger?.view ?? controller.draftOnScreen {
                MatchLayoutReader { layout in
                    content(draft, layout: layout)
                        // Beside the buttons: these taps count too, but choose nothing.
                        .contentShape(Rectangle())
                        .onTapGesture { tapGuard.tap(at: Self.now) }
                }
                .onAppear {
                    deal()
                    if visible { tapGuard.show(at: Self.now) }
                }
                // A new picker gets a new set of cards, dealt in like the first.
                .id(picker)
            }
        }
        .onChange(of: visible) { _, visible in
            if visible { tapGuard.show(at: Self.now) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("draftOverlay")
        .sensoryFeedback(.selection, trigger: pickTick) { _, _ in hapticsOn }
    }

    private func deal() {
        withAnimation(reduceMotion ? Motion.fade : Motion.pop) { dealtFor = picker }
        // One rising reveal per card, in step with the flip-in stagger.
        let count = controller.activeDraftView?.offers.count ?? 0
        sound?.schedule((0..<count).map {
            TimedCue(cue: .draftReveal, delay: 0.08 + Double($0) * 0.08, pitch: 1 + Float($0) * 0.06)
        }, gain: 0.8)
        // One chord as the first Prismatic card turns to the front.
        if let slot = controller.activeDraftView?.offers.first(where: { $0.definition.tier == .prismatic })?.slot {
            sound?.schedule([TimedCue(cue: .promote, delay: DraftPager.dealtAfter(slot: slot))], gain: 0.7)
        }
    }

    // MARK: - Layout

    private func content(_ draft: DraftView, layout: MatchLayout) -> some View {
        let locked = draft.locked || linger != nil
        return VStack(spacing: 0) {
            Group {
                header(draft)
                if controller.setup.timeControl.minutes != nil {
                    countdown(draft)
                        .padding(.horizontal, 28)
                        .padding(.top, 12)
                        .opacity(locked ? 0 : 1)
                }
            }
            .offset(y: cardsIn || reduceMotion ? 0 : -28)
            .opacity(cardsIn && linger?.flying != true ? 1 : 0)
            .animation(reduceMotion ? Motion.fade : Motion.hero, value: cardsIn)

            DraftPager(
                controller: controller, draft: draft, linger: linger, layout: layout, cardsIn: cardsIn,
                tapGuard: $tapGuard,
                onPick: { pick($0, in: draft) },
                onReroll: { slot in
                    pickTick += 1
                    sound?.play(.reroll)
                    controller.rerollDraft(slot: slot)
                }
            )
            .padding(.top, 6)
            // The flying card passes over everything else.
            .zIndex(1)
        }
        .padding(.top, layout.bar.minY + 6)
        .frame(width: layout.bar.maxX + layout.bar.minX, height: layout.menuButton.maxY, alignment: .top)
    }

    /// The overlay must hold its copy before the controller has the pick: until then the active player
    /// is still the picker.
    private func pick(_ offer: DraftOfferView, in draft: DraftView) {
        let id = offer.definition.id
        pickTick += 1
        sound?.play(.draftPick)
        var shown = draft
        shown.locked = true
        shown.myPick = id
        onPicked(shown, id)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
            controller.pickDraft(slot: offer.slot)
        }
    }

    private func header(_ draft: DraftView) -> some View {
        VStack(spacing: 2) {
            Text(title(draft))
                .font(Typo.title(25))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("draftTitle")
            Text(subtitle(draft))
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(Palette.draftText)
        .padding(.horizontal, 18)
    }

    /// Both players see the same screen in Same phone, so the title says whose pick it is.
    private func title(_ draft: DraftView) -> String {
        controller.isPassAndPlay ? "\(controller.playerName(for: picker))'s Pick" : "Stage \(draft.stage + 1) Draft"
    }

    private func subtitle(_ draft: DraftView) -> String {
        let line = draft.locked ? "Augment locked in" : "Choose one augment"
        return controller.isPassAndPlay ? "Stage \(draft.stage + 1) Draft · \(line)" : line
    }

    private func countdown(_ draft: DraftView) -> some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let remaining = controller.liveDraftRemainingMs
            let total = max(draft.timeRemainingMs, remaining, 1)
            let fraction = min(1, max(0, Double(remaining) / Double(total)))
            let urgent = remaining < DraftCountdown.urgentMs
            let pulse = reduceMotion ? 1 : DraftCountdown.pulse(remainingMs: remaining)
            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.27))
                        Capsule().fill(urgent ? Color(hex: 0xFF9D8B) : Palette.draftText)
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
                Text("\(Int((Double(remaining) / 1000).rounded(.up)))s")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(urgent ? Color(hex: 0xFFC5BA) : Palette.draftText)
                    .frame(minWidth: 30, alignment: .trailing)
                    .scaleEffect(pulse, anchor: .trailing)
            }
            .frame(height: 18)
            .accessibilityIdentifier("draftCountdown")
        }
    }
}
