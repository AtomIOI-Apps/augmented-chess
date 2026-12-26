import SwiftUI
import AppCore
import ChessCore

/// Augment draft overlay (Phase 4): stage header, optional countdown, 1–3 offer cards with
/// pick / reroll / info. Mounted by `MatchView` only when `setup.augmentsEnabled`.
/// The draft as it looked when the human picked, kept on screen for the exit animation (7a2).
struct DraftLinger: Equatable {
    var view: DraftView
    var pick: AugmentID
    /// Who picked. In Same phone the next player is already active while the card flies.
    var picker: PlayerColor
    var flying = false
}

struct DraftOverlayView: View {
    let controller: MatchController
    /// False while the "You vs" card still covers the draft.
    var visible = true
    /// Set while the picked card lingers and flies to the HUD slots.
    var linger: DraftLinger? = nil
    /// Called before the pick reaches the controller, with the draft as the overlay should keep showing it.
    var onPicked: (DraftView, AugmentID) -> Void = { _, _ in }

    @Environment(\.hapticsOn) private var hapticsOn
    @State private var pickTick = 0
    @State private var flips: [Int: Double] = [:]
    @State private var detail: AugmentInfo?
    /// Whose cards have been dealt in (Same phone).
    @State private var dealtFor: PlayerColor?
    @State private var tapGuard = DraftTapGuard()
    @Environment(\.sound) private var sound
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whose cards are on screen. In Same phone this changes while the overlay stays up.
    private var picker: PlayerColor { linger?.picker ?? controller.activeHumanColor }
    private var cardsIn: Bool { dealtFor == picker }
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { tapGuard.tap(at: Self.now) }   // swallow board taps while drafting

            if let draft = linger?.view ?? controller.draftOnScreen {
                content(draft)
                    // Beside the buttons: these taps count too, but choose nothing.
                    .contentShape(Rectangle())
                    .onTapGesture { tapGuard.tap(at: Self.now) }
                    .padding(.horizontal, 18)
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
        .sheet(item: $detail) { info in
            AugmentDetailSheet(info: info)
                .preferredColorScheme(.light)
        }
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
            sound?.schedule([TimedCue(cue: .promote, delay: flourishDelay(slot: slot))], gain: 0.7)
        }
    }

    // MARK: - Layout

    private func content(_ draft: DraftView) -> some View {
        VStack(spacing: 16) {
            header(draft)
                .offset(y: cardsIn || reduceMotion ? 0 : -28)
                .opacity(cardsIn ? 1 : 0)
                .animation(reduceMotion ? Motion.fade : Motion.hero, value: cardsIn)
            if controller.setup.timeControl.minutes != nil {
                countdown(draft)
                    .opacity(linger == nil && !controller.waitingForFriendDraft ? 1 : 0)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(draft.offers, id: \.slot) { offer in
                    VStack(spacing: 8) {
                        card(offer, draft: draft)
                        if offer.canReroll, !draft.locked, linger == nil {
                            rerollButton(slot: offer.slot)
                        }
                    }
                    .frame(maxWidth: draft.offers.count == 1 ? 220 : .infinity)
                }
            }
            footer(draft)
        }
        .padding(18)
        .background(glass)
        .frame(maxWidth: 520)
    }

    private func header(_ draft: DraftView) -> some View {
        VStack(spacing: 8) {
            Text(title(draft))
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundStyle(Palette.titleInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("draftTitle")
            HStack(spacing: 8) {
                TierGem(tier: draft.tier, size: 16)
                TierBadge(tier: draft.tier)
            }
            Text(subtitle(draft))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink3)
        }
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
            let tint = urgent ? Palette.loss : Palette.sage600
            let pulse = reduceMotion ? 1 : DraftCountdown.pulse(remainingMs: remaining)
            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.track)
                        Capsule().fill(tint)
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
                Text("\(Int((Double(remaining) / 1000).rounded(.up)))s")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(urgent ? Palette.loss : Palette.ink2)
                    .frame(minWidth: 30, alignment: .trailing)
                    .scaleEffect(pulse, anchor: .trailing)
            }
            .accessibilityIdentifier("draftCountdown")
        }
    }

    @ViewBuilder
    private func footer(_ draft: DraftView) -> some View {
        if controller.waitingForFriendDraft && linger?.flying != true {
            OnlineDraftWait(controller: controller)
        } else if draft.locked && !draft.opponentLocked && linger == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for \(controller.playerName(for: controller.activeHumanColor.opponent))…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink2)
            }
            .accessibilityIdentifier("draftWaiting")
        }
    }

    // MARK: - Cards

    private func card(_ offer: DraftOfferView, draft: DraftView) -> some View {
        let def = offer.definition
        let info = AugmentLibrary.info(def.id)
        let picked = (linger?.pick ?? draft.myPick) == def.id
        let locked = draft.locked || linger != nil
        let dimmed = locked && !picked
        let lingering = linger != nil
        let flying = linger?.flying == true
        let tint = tierTint(def.tier)
        let entered = cardsIn || reduceMotion

        return Button {
            guard !locked, tapGuard.tap(at: Self.now) else { return }
            pickTick += 1
            sound?.play(.draftPick)
            var shown = draft
            shown.locked = true
            shown.myPick = def.id
            onPicked(shown, def.id)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                controller.pickDraft(slot: offer.slot)
            }
        } label: {
            VStack(spacing: 8) {
                Group {
                        if let info {
                            AugmentArt(info: info)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(tint.opacity(0.14))
                                TierGem(tier: def.tier, size: 34)
                            }
                        }
                }
                    .frame(height: 104)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                AugmentNameText(name: info?.name ?? def.name)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.titleInk)

                Text(info?.cardText ?? def.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)

                TierBadge(tier: def.tier, small: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Palette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint, lineWidth: picked ? 3 : 1.6)
            )
            .shadow(color: tint.opacity(picked ? 0.45 : 0.18), radius: picked ? 14 : 6, y: picked ? 8 : 3)
        }
        .buttonStyle(.pressable)
        .disabled(locked)
        .modifier(TierFlourish(tier: def.tier, offer: def.id, revealed: cardsIn, delay: flourishDelay(slot: offer.slot)))
        // The moving sheen would stretch the reported frame far over the neighbouring card.
        .contentShape(.accessibility, Rectangle())
        .accessibilityIdentifier("draftCard-\(offer.slot)")
        .overlay(alignment: .topTrailing) {
            if let info {
                Button {
                    tapGuard.tap(at: Self.now)
                    detail = info
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.ink2)
                        .padding(5)
                        .background(Circle().fill(.ultraThinMaterial))
                }
                .buttonStyle(.plain)
                .padding(14)
                .accessibilityIdentifier("draftInfo-\(offer.slot)")
            }
        }
        // Linger: the pick pops with a gold glow while the others fall away, then it flies to the HUD slots.
        .shadow(color: Palette.goldLight.opacity(lingering && picked && !flying ? 0.9 : 0), radius: 22)
        .scaleEffect(picked ? (flying ? 0.2 : (lingering ? 1.08 : 1.04)) : 1)
        .offset(y: picked ? (flying ? flight : -10) : (lingering && !reduceMotion ? 90 : 0))
        .opacity((lingering && !picked) || flying ? 0 : (dimmed ? 0.45 : 1))
        .rotation3DEffect(.degrees(flips[offer.slot] ?? 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: picked)
        .animation(.easeOut(duration: 0.2), value: dimmed)
        .animation(reduceMotion ? Motion.fade : (flying ? Motion.settle : Motion.pop), value: linger)
        // Entry: cards rise and flip in, 80 ms apart.
        .rotation3DEffect(.degrees(entered ? 0 : 90), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .offset(y: entered ? 0 : 70)
        .opacity(cardsIn ? 1 : 0)
        .animation(reduceMotion ? Motion.fade : Motion.pop.delay(0.06 + Double(offer.slot) * 0.08), value: cardsIn)
    }

    /// How far the picked card flies: down to your slots, or up when the board has already
    /// turned the picker's HUD to the top (Same phone).
    private var flight: CGFloat { linger?.picker == controller.topColor ? -460 : 460 }

    /// When the staggered flip-in of a card is done.
    private func flourishDelay(slot: Int) -> Double { 0.36 + Double(slot) * 0.08 }

    private func rerollButton(slot: Int) -> some View {
        Button {
            guard tapGuard.tap(at: Self.now) else { return }
            pickTick += 1
            withAnimation(.easeInOut(duration: 0.45)) {
                flips[slot, default: 0] += 360
            }
            sound?.play(.reroll)
            controller.rerollDraft(slot: slot)
        } label: {
            Label("Reroll", systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.sage700)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.sageTint))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("draftReroll-\(slot)")
    }

    // MARK: - Styling

    private func tierTint(_ tier: AugmentTier) -> Color {
        switch tier {
        case .silver: Palette.silverInk
        case .gold: Palette.gold
        case .prismatic: Palette.teal
        }
    }

    private var glass: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0xFAF6EA, opacity: 0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1)
            )
            .shadow(color: Palette.shadow.opacity(0.22), radius: 18, y: 8)
    }
}
