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
            ZStack {
                TierGem(tier: info.tier, size: 64).opacity(0.9)
                Image(systemName: info.archetype.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            }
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

/// Grid card in the Augments catalog (mockup 03).
struct AugmentCard: View {
    let info: AugmentInfo

    var body: some View {
        VStack(spacing: 6) {
            AugmentArt(info: info)
                .frame(height: 96)
                .padding(.top, 18)
            Text(info.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(info.cardText)
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: 0x3D392F))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, minHeight: 212, alignment: .top)
        .overlay(alignment: .topTrailing) { TierBadge(tier: info.tier, small: true).padding(10) }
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
}
