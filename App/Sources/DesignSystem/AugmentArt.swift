import SwiftUI
import UIKit
import AppCore
import ChessCore

/// Illustration for an augment, with a drawn fallback until painted art exists.
struct AugmentArt: View {
    let info: AugmentInfo

    var body: some View {
        if UIImage(named: info.artAsset) != nil {
            Image(info.artAsset)
                .resizable()
                .scaledToFit()
                .shadow(color: Palette.shadow.opacity(0.12), radius: 6, y: 4)
        } else {
            GeometryReader { g in
                let side = min(g.size.width, g.size.height)
                let gem = min(side * 0.85, 84)
                ZStack {
                    TierGem(tier: info.tier, size: gem).opacity(0.92)
                    if gem >= 28 {
                        ArchetypeIcon(archetype: info.archetype, size: gem * 0.36, weight: .semibold)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
        }
    }
}

/// Icon for an augment archetype (uses the chess pawn template asset for Piece Evolution).
struct ArchetypeIcon: View {
    let archetype: AugmentArchetype
    var size: CGFloat = 13
    var weight: Font.Weight = .medium

    var body: some View {
        if archetype == .pieceEvolution {
            Image("tab-pawn")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: archetype.symbol)
                .font(.system(size: size, weight: weight))
        }
    }
}

extension AugmentTier {
    var cardTone: CardTone {
        switch self {
        case .silver: .silver
        case .gold: .gold
        case .prismatic: .prismatic
        }
    }
}

/// An augment's name in a narrow place, never broken inside a word: one line where it fits, else one
/// line per word. Letters only get smaller when a single word is too wide.
struct AugmentNameText: View {
    let name: String

    var body: some View {
        let words = name.split(separator: " ")
        ViewThatFits(in: .horizontal) {
            Text(name)
                .lineLimit(1)
            // As many lines as words: a broken word would need one more, so the text shrinks instead.
            Text(words.joined(separator: "\n"))
                .lineLimit(words.count)
                .minimumScaleFactor(0.5)
                .accessibilityLabel(name)
        }
        .multilineTextAlignment(.center)
    }
}

/// Grid card in the Augments catalog (mockup 03).
struct AugmentCard: View {
    let info: AugmentInfo
    var comingSoon = false

    var body: some View {
        VStack(spacing: 5) {
            AugmentArt(info: info)
                .frame(height: 82)
                .padding(.top, 31)   // clears the tag row, so art never touches the tags
            Text(info.name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(info.cardText)
                .font(.system(size: 13))
                .foregroundStyle(Color(hex: 0x3D392F))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, minHeight: 192, alignment: .top)
        .overlay(alignment: .top) { tagRow }
        .background {
            if info.tier == .prismatic {
                PrismaticSheen().clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .cardSurface(info.tier.cardTone)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("card-\(info.id)")
    }

    private var tagRow: some View {
        HStack(spacing: 4) {
            Group {
                if comingSoon {
                    // Narrow phones have no room for the full tag beside the Prismatic badge.
                    ViewThatFits(in: .horizontal) {
                        ComingSoonTag()
                        ComingSoonTag(text: "Soon")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TierBadge(tier: info.tier, small: true).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)   // no tag: the badge stays on the right
        .padding(.top, 9)
        .padding(.horizontal, 9)
    }
}
