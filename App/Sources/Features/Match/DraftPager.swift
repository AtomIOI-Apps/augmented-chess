import SwiftUI
import AppCore
import ChessCore

/// The offers of a draft: one large card in the middle, its neighbours peeking in at the sides, and
/// the buttons for the card in view. Swipes and taps only turn the page; "Choose" picks.
struct DraftPager: View {
    let controller: MatchController
    /// Shown as passed in: in Same phone the controller may already hold the next player's draft.
    let draft: DraftView
    let linger: DraftLinger?
    let layout: MatchLayout
    let cardsIn: Bool
    @Binding var tapGuard: DraftTapGuard
    let onPick: (DraftOfferView) -> Void
    let onReroll: (Int) -> Void

    @State private var pages: DraftPages
    @State private var scrolled: Int?
    /// Cards that have been in the middle: a glint must not be spent on a card nobody sees.
    @State private var seen: Set<Int>
    @State private var flips: [Int: Double] = [:]
    /// The card in the middle, on the screen.
    @State private var rowFrame: CGRect = .zero

    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gap: CGFloat = 14
    private static let radius: CGFloat = 26
    /// A UI test can only tap fast in the middle of the screen, so there it needs the button there.
    private static let choosesInMiddle = ProcessInfo.processInfo.arguments.contains("-uiTestChooseInMiddle")
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// When the staggered flip-in of a card is done.
    static func dealtAfter(slot: Int) -> Double { 0.36 + Double(slot) * 0.08 }

    init(controller: MatchController, draft: DraftView, linger: DraftLinger?, layout: MatchLayout, cardsIn: Bool,
         tapGuard: Binding<DraftTapGuard>, onPick: @escaping (DraftOfferView) -> Void, onReroll: @escaping (Int) -> Void) {
        self.controller = controller
        self.draft = draft
        self.linger = linger
        self.layout = layout
        self.cardsIn = cardsIn
        _tapGuard = tapGuard
        self.onPick = onPick
        self.onReroll = onReroll
        // A draft that comes back with a pick locked in opens on it.
        let pages = DraftPages(slots: draft.offers.map(\.slot),
                               first: draft.offers.first { $0.definition.id == draft.myPick }?.slot)
        _pages = State(initialValue: pages)
        _scrolled = State(initialValue: pages.current)
        _seen = State(initialValue: Set([pages.current].compactMap { $0 }))
    }

    private var width: CGFloat { layout.bar.maxX + layout.bar.minX }
    private var cardWidth: CGFloat { min(width - 104, 420) }
    /// The height of the whole screen is not at hand; the lowest control says enough.
    private var isShort: Bool { layout.menuButton.maxY < 700 }
    private var locked: Bool { draft.locked || linger != nil }
    private var current: DraftOfferView? { draft.offers.first { $0.slot == pages.current } }

    var body: some View {
        VStack(spacing: 0) {
            row
                .zIndex(1)
            ZStack {
                if locked {
                    waiting
                } else {
                    VStack(spacing: 0) {
                        dots
                        buttons
                    }
                    .opacity(cardsIn ? 1 : 0)
                    .transition(.opacity)
                }
            }
            .frame(height: 100, alignment: .bottom)
            .animation(.easeOut(duration: 0.2), value: locked)
        }
        .overlay {
            if Self.choosesInMiddle, !locked {
                GeometryReader { geo in
                    let frame = geo.frame(in: .global), screen = UIScreen.main.bounds
                    chooseButton
                        .frame(width: 220)
                        .position(x: screen.midX - frame.minX, y: screen.midY - frame.minY)
                }
            }
        }
    }

    // MARK: - Row

    private var row: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Self.gap) {
                ForEach(Array(draft.offers.enumerated()), id: \.element.slot) { index, offer in
                    card(offer, index: index)
                        .frame(width: cardWidth)
                        .id(offer.slot)
                        .zIndex(isPicked(offer) ? 1 : 0)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .contentMargins(.horizontal, (width - cardWidth) / 2, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $scrolled, anchor: .center)
        .scrollDisabled(locked || draft.offers.count < 2)
        // The position changes in the middle of a swipe; only a row at rest says which card is meant.
        .onScrollPhaseChange { _, phase in
            if phase == .idle { settle() } else { pages.move() }
        }
        .onChange(of: scrolled) { _, _ in
            if !pages.isMoving { settle() }
        }
        .onChange(of: pages.current) { _, _ in
            if let current { AccessibilityNotification.Announcement(spoken(current)).post() }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rowFrame = $0 }
    }

    private func settle() {
        pages.settled(on: scrolled)
        if let current = pages.current { seen.insert(current) }
    }

    private func show(_ slot: Int) {
        tapGuard.tap(at: Self.now)
        guard !locked, slot != pages.current else { return }
        withAnimation(reduceMotion ? nil : Motion.settle) { scrolled = slot }
        pages.show(slot: slot)
        seen.insert(slot)
    }

    private func isPicked(_ offer: DraftOfferView) -> Bool {
        (linger?.pick ?? draft.myPick) == offer.definition.id
    }

    // MARK: - Card

    private func name(_ offer: DraftOfferView) -> String {
        AugmentLibrary.info(offer.definition.id)?.name ?? offer.definition.name
    }

    private func rules(_ offer: DraftOfferView) -> String {
        AugmentLibrary.info(offer.definition.id)?.rules ?? offer.definition.summary
    }

    private func spoken(_ offer: DraftOfferView) -> String {
        let place = (draft.offers.firstIndex { $0.slot == offer.slot } ?? 0) + 1
        return "\(name(offer)), \(offer.definition.tier.description). \(rules(offer)) Card \(place) of \(draft.offers.count)"
    }

    private func card(_ offer: DraftOfferView, index: Int) -> some View {
        let tier = offer.definition.tier
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let picked = locked && isPicked(offer)
        let flying = picked && linger?.flying == true
        let flight = flying && !reduceMotion ? self.flight : .zero
        let entered = cardsIn || reduceMotion

        return ViewThatFits(in: .vertical) {
            face(offer, scrolls: false)
            face(offer, scrolls: true)
        }
        .padding(.top, 14)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(LinearGradient(colors: [Color(hex: 0xFFFDF8), Color(hex: 0xF8F1E1)], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color(hex: 0x1B180F, opacity: 0.35), radius: 15, y: 12)
        }
        .overlay { shape.strokeBorder(border(tier), lineWidth: 2) }
        .modifier(TierFlourish(tier: tier, offer: offer.definition.id, revealed: cardsIn && seen.contains(offer.slot),
                               delay: index == 0 ? Self.dealtAfter(slot: 0) : 0.1, radius: Self.radius))
        .rotation3DEffect(.degrees(flips[offer.slot] ?? 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .contentShape(shape)
        .onTapGesture { show(offer.slot) }
        .accessibilityElement(children: .ignore)
        // The moving sheen would stretch the reported frame far over the neighbouring card.
        .contentShape(.accessibility, Rectangle())
        .accessibilityLabel(spoken(offer))
        .accessibilityAddTraits(pages.current == offer.slot ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { show(offer.slot) }
        .accessibilityIdentifier("draftCard-\(offer.slot)")
        .scrollTransition(.interactive, axis: .horizontal) { [reduceMotion] content, phase in
            content
                .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.94)
                .opacity(phase.isIdentity ? 1 : 0.72)
        }
        // The pick grows with a gold glow while the others go, then it flies to the player's cards.
        .shadow(color: Palette.goldLight.opacity(picked && linger != nil && !flying ? 0.9 : 0), radius: 22)
        .scaleEffect(flying && !reduceMotion ? 0.2 : picked && !reduceMotion ? 1.04 : 1)
        .offset(flight)
        .opacity(flying ? (reduceMotion ? 0 : 0.2) : locked && !picked ? 0 : 1)
        .animation(reduceMotion ? Motion.fade : Motion.pop, value: locked)
        // Entry: cards rise and flip in, 80 ms apart.
        .rotation3DEffect(.degrees(entered ? 0 : 90), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .offset(y: entered ? 0 : 70)
        .opacity(cardsIn ? 1 : 0)
        .animation(reduceMotion ? Motion.fade : Motion.pop.delay(0.06 + Double(index) * 0.08), value: cardsIn)
    }

    /// From the middle of the row to the new card's place under the board. In Same phone that row
    /// already belongs to the other player, so the card goes to its middle.
    private var flight: CGSize {
        let count = controller.ownedAugments(of: controller.bottomColor)
        let place = controller.isPassAndPlay ? layout.cards : layout.card(count - 1, of: count)
        return CGSize(width: place.midX - rowFrame.midX, height: place.midY - rowFrame.midY)
    }

    /// The art takes the height that is left. Where name and rules leave too little of it, the rules scroll.
    private func face(_ offer: DraftOfferView, scrolls: Bool) -> some View {
        let info = AugmentLibrary.info(offer.definition.id)
        return VStack(spacing: 0) {
            Group {
                if let info {
                    AugmentArt(info: info)
                } else {
                    TierGem(tier: offer.definition.tier, size: 64)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90, idealHeight: 90, maxHeight: scrolls ? 90 : .infinity)
            AugmentNameText(name: name(offer))
                .font(.custom("PlayfairDisplay-Bold", fixedSize: (isShort ? 23 : 27) * min(textScale, 1.5)))
                .foregroundStyle(Palette.titleInk)
                .padding(.vertical, isShort ? 5 : 8)
            TierBadge(tier: offer.definition.tier)
            if scrolls {
                ScrollView(.vertical) { text(offer) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                text(offer).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func text(_ offer: DraftOfferView) -> some View {
        let size = (isShort ? 15.5 : 16.5) * textScale
        return Text(rules(offer))
            .font(.system(size: size))
            // 1.42 of the size, of which the font's own line takes about 1.19.
            .lineSpacing(size * 0.23)
            .foregroundStyle(Color(hex: 0x474236))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, isShort ? 9 : 11)
    }

    private func border(_ tier: AugmentTier) -> AnyShapeStyle {
        switch tier {
        case .silver: AnyShapeStyle(Color(hex: 0xB9BEC4))
        case .gold: AnyShapeStyle(Color(hex: 0xCFA349))
        case .prismatic:
            AnyShapeStyle(LinearGradient(colors: [0xF09CC6, 0xA9B4F5, 0x86DCC0, 0xF4CF74].map { Color(hex: $0) },
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    // MARK: - Below the row

    @ViewBuilder
    private var dots: some View {
        HStack(spacing: 0) {
            if draft.offers.count > 1 {
                ForEach(Array(draft.offers.enumerated()), id: \.element.slot) { index, offer in
                    let on = pages.current == offer.slot
                    Button { show(offer.slot) } label: {
                        Capsule()
                            .fill(on ? Palette.draftText : Color.white.opacity(0.44))
                            .frame(width: on ? 24 : 9, height: 9)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Card \(index + 1) of \(draft.offers.count)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("draftDot-\(offer.slot)")
                }
            }
        }
        .frame(height: 44)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: pages.current)
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if let current { rerollButton(current) }
            if Self.choosesInMiddle { Spacer() } else { chooseButton }
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
    }

    private var chooseButton: some View {
        Button {
            guard let slot = pages.pickable(at: Self.now, guard: &tapGuard), !locked,
                  let offer = draft.offers.first(where: { $0.slot == slot }) else { return }
            onPick(offer)
        } label: {
            Text("Choose")
                .font(.system(size: 18 * textScale, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background {
                    Capsule().fill(Gradients.sageButton)
                        .overlay(Capsule().strokeBorder(Color(hex: 0xE4C784), lineWidth: 1.5))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(current.map { "Choose \(name($0))" } ?? "Choose")
        .accessibilityIdentifier("draftChoose")
    }

    private func rerollButton(_ offer: DraftOfferView) -> some View {
        let fresh = offer.canReroll
        return Button {
            guard let slot = pages.pickable(at: Self.now, guard: &tapGuard), slot == offer.slot, !locked else { return }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.45)) { flips[slot, default: 0] += 360 }
            }
            onReroll(slot)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.2.circlepath")
                if !typeSize.isAccessibilitySize {
                    Text(fresh ? "Reroll" : "Rerolled").lineLimit(1)
                }
            }
            .font(.system(size: 15 * min(textScale, 1.4), weight: .semibold))
            .foregroundStyle(fresh ? Palette.sage700 : Palette.draftText)
            .padding(.horizontal, 17)
            .frame(height: 56)
            .background {
                Capsule().fill(fresh ? Color(hex: 0xFFFDF6) : Color.white.opacity(0.15))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(fresh ? 0.44 : 0.25), lineWidth: 1))
            }
            .contentShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.pressable)
        .disabled(!fresh)
        .accessibilityLabel(fresh ? "Reroll \(name(offer))" : "\(name(offer)) was rerolled")
        .accessibilityIdentifier("draftReroll-\(offer.slot)")
    }

    @ViewBuilder
    private var waiting: some View {
        if controller.waitingForFriendDraft && linger?.flying != true {
            OnlineDraftWait(controller: controller)
                .padding(.horizontal, 20)
        } else if draft.locked && !draft.opponentLocked && linger == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Palette.draftText)
                Text("Waiting for \(controller.playerName(for: controller.activeHumanColor.opponent))…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.draftText)
            }
            .accessibilityIdentifier("draftWaiting")
        }
    }
}
