import SwiftUI
import AppCore
import ChessCore

/// Augments catalog (mockup 03).
struct AugmentsView: View {
    @State private var tier: AugmentTier?
    @State private var archetype: AugmentArchetype?
    @State private var query = ""
    @State private var searching = false
    @State private var detail: AugmentInfo?
    @FocusState private var searchFocused: Bool

    private var items: [AugmentInfo] { AugmentLibrary.filtered(tier: tier, archetype: archetype, query: query) }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ZStack(alignment: .topTrailing) {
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
                    .padding(.top, 18)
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

                TierFilter(selection: $tier)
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

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(items) { info in
                        Button { detail = info } label: {
                            AugmentCard(info: info)
                                .overlay(alignment: .topLeading) {
                                    if !AugmentLibrary.isPlayable(info.id) { ComingSoonTag().padding(8) }
                                }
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
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .entrance(0)
        .rootScreen()
        .sheet(item: $detail) { AugmentDetailSheet(info: $0) }
    }
}

/// All / Silver / Gold / Prismatic, each segment in its tier colour.
struct TierFilter: View {
    @Binding var selection: AugmentTier?
    @Namespace private var ns
    @Environment(\.hapticsOn) private var hapticsOn

    private let options: [AugmentTier?] = [nil, .silver, .gold, .prismatic]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { selection = option }
                } label: {
                    Text(option?.description ?? "All")
                        .font(.system(size: 15.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.white : ink(option))
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            if on {
                                Capsule().fill(Gradients.sageButton)
                                    .shadow(color: Palette.sage700.opacity(0.3), radius: 4, y: 3)
                                    .matchedGeometryEffect(id: "tier", in: ns)
                            } else if option == .prismatic {
                                Capsule().fill(Gradients.prismatic).opacity(0.85)
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tier-\(option?.description ?? "All")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Palette.track.shadow(.inner(color: Palette.shadow.opacity(0.14), radius: 2, y: 1))))
        .sensoryFeedback(.selection, trigger: selection) { _, _ in hapticsOn }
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
