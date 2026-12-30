import SwiftUI
import AppCore
import ChessCore

/// Augments catalog (mockup 03).
struct AugmentsView: View {
    @State private var tiers = SwipeModel<AugmentTier?>([nil, .silver, .gold, .prismatic], selection: nil)
    @State private var archetype: AugmentArchetype?
    @State private var query = ""
    @State private var searching = false
    @State private var detail: OpenCard?
    @FocusState private var searchFocused: Bool

    /// The card that was tapped and the ones that stood around it.
    private struct OpenCard: Identifiable {
        let info: AugmentInfo
        let all: [AugmentInfo]
        var id: String { info.id }
    }

    private func items(_ tier: AugmentTier?) -> [AugmentInfo] {
        AugmentLibrary.filtered(tier: tier, archetype: archetype, query: query)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ZStack(alignment: .topLeading) {
                    ScreenTitle(title: "Augments", subtitle: "\(AugmentLibrary.setName): \(AugmentLibrary.all.count) Cards")
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("augmentsTitle")
                    GlassIconButton(systemImage: searching ? "xmark" : "magnifyingglass") {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            searching.toggle()
                            if !searching { query = "" }
                        }
                        searchFocused = searching
                    }
                    .padding(.top, 12)
                    .accessibilityLabel(searching ? "Close search" : "Search")
                }
                .padding(.horizontal, 18)

                if searching {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.ink3)
                        TextField("Search augments", text: $query)
                            .focused($searchFocused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .background(Capsule().fill(Palette.field))
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .padding(.horizontal, 18)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                TierFilter(model: tiers)
                    .padding(.horizontal, 18)

                FadingScrollRow(spacing: 7) {
                    ForEach(AugmentArchetype.chipOrder, id: \.self) { a in
                        Chip(title: a.title,
                             systemImage: a == .pieceEvolution ? nil : a.symbol,
                             assetImage: a == .pieceEvolution ? "tab-pawn" : nil,
                             selected: archetype == a) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                archetype = archetype == a ? nil : a
                            }
                        }
                    }
                }

                SwipePages(model: tiers) { page($0) }
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .entrance(0)
        .swipes(through: tiers)
        .rootScreen()
        .sheet(item: $detail) { AugmentDetailSheet(info: $0.info, among: $0.all, showsLoop: true) }
    }

    private func page(_ tier: AugmentTier?) -> some View {
        let items = items(tier)
        return VStack(spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(items) { info in
                    Button { detail = OpenCard(info: info, all: items) } label: {
                        AugmentCard(info: info, comingSoon: !AugmentLibrary.isPlayable(info.id))
                    }
                        .buttonStyle(.pressable)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: items.map(\.id))

            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass").font(.system(size: 34)).foregroundStyle(Palette.gold)
                    Text("No augments match").font(.headline).foregroundStyle(Palette.ink)
                    Text("Try another tier or category.").font(.subheadline).foregroundStyle(Palette.ink2)
                }
                .padding(.top, 40)
            }
        }
    }
}

/// All / Silver / Gold / Prismatic, each segment in its tier colour.
struct TierFilter: View {
    let model: SwipeModel<AugmentTier?>
    @Environment(\.hapticsOn) private var hapticsOn

    var body: some View {
        HStack(spacing: 0) {
            ForEach(model.options, id: \.self) { option in
                let on = option == model.aim
                Button { model.select(option) } label: {
                    label(option)
                        .foregroundStyle(ink(option))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tier-\(option?.description ?? "All")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background { SlidingCapsule(position: model.position, count: model.options.count) }
        .overlay {
            HStack(spacing: 0) { ForEach(model.options, id: \.self) { label($0) } }
                .litUnderCapsule(position: model.position, count: model.options.count)
        }
        .background {
            HStack(spacing: 0) {
                ForEach(model.options, id: \.self) { option in
                    Capsule().fill(Gradients.prismatic)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                        .opacity(option == .prismatic ? 0.85 : 0)
                }
            }
        }
        .padding(4)
        .background(Capsule().fill(Palette.track.shadow(.inner(color: Palette.shadow.opacity(0.14), radius: 2, y: 1))))
        .sensoryFeedback(.selection, trigger: model.aim) { _, _ in hapticsOn }
    }

    private func label(_ tier: AugmentTier?) -> some View {
        Text(tier?.description ?? "All")
            .font(.system(size: 15.5, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
    }

    private func ink(_ tier: AugmentTier?) -> Color {
        switch tier {
        case .silver?: Color(hex: 0x737880)
        case .gold?: Color(hex: 0x926D2A)
        case .prismatic?: Color(hex: 0x6B6284)
        case nil: Palette.ink2
        }
    }
}
