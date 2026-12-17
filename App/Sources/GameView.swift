import SwiftUI
import ChessCore

struct GameView: View {
    let game: GameController

    var body: some View {
        let p = game.projection
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 12) {
                PlayerStrip(hud: p.players[PlayerColor.black.rawValue], active: p.phase == .play && p.sideToMove == .black)
                BoardView(game: game, projection: p)
                PlayerStrip(hud: p.players[PlayerColor.white.rawValue], active: p.phase == .play && p.sideToMove == .white)
                Text(game.statusText)
                    .font(.headline)
                    .foregroundStyle(p.players[p.sideToMove.rawValue].kingCapturable && p.phase == .play ? Theme.danger : Theme.textPrimary)
                    .accessibilityIdentifier("status")
                if let err = game.errorText {
                    Text(err).font(.caption).foregroundStyle(Theme.danger)
                }
                Spacer(minLength: 0)
                Button("New game") { game.newGame(seed: UInt64.random(in: 1...UInt64.max)) }
                    .buttonStyle(.bordered)
                    .tint(Theme.textSecondary)
                    .accessibilityIdentifier("newGame")
            }
            .padding()

            if let drafter = game.drafter, let draft = game.draft(for: drafter) {
                DraftOverlay(color: drafter, draft: draft, game: game)
                    .transition(.opacity)
            }
            if p.phase == .over {
                GameOverOverlay(text: game.statusText) { game.newGame(seed: UInt64.random(in: 1...UInt64.max)) }
            }
        }
        .animation(.easeOut(duration: 0.2), value: game.drafter)
    }
}

struct BoardView: View {
    let game: GameController
    let projection: MatchProjection

    var body: some View {
        let hintTargets = Dictionary(game.hints.map { ($0.to, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            ForEach((0..<8).reversed(), id: \.self) { rank in
                HStack(spacing: 0) {
                    ForEach(0..<8, id: \.self) { file in
                        let sq = Square(file: file, rank: rank)!
                        SquareCell(
                            view: projection.squares[sq.index], isLight: (file + rank) % 2 == 1,
                            isSelected: game.selected == sq, hint: hintTargets[sq]
                        )
                        .onTapGesture { game.tap(sq) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(sq.name)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("sq-\(sq.name)")
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct SquareCell: View {
    let view: SquareView
    let isLight: Bool
    let isSelected: Bool
    let hint: MoveHint?

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack {
                Rectangle().fill(isLight ? Theme.boardLight : Theme.boardDark)
                if view.overlays.contains(.lastMoveFrom) || view.overlays.contains(.lastMoveTo) || isSelected {
                    Rectangle().fill(Theme.lastMove.opacity(isSelected ? 0.55 : 0.35))
                }
                if view.overlays.contains(.kingCapturable) {
                    Rectangle().strokeBorder(Theme.danger, lineWidth: 3)
                }
                if view.tile.kind != .normal {
                    Rectangle().fill(Color.black.opacity(0.45))
                }
                if let piece = view.piece {
                    Text(piece.kind.glyph)
                        .font(.system(size: s * 0.78))
                        .foregroundStyle(piece.color == .white ? Color.white : Color.black)
                        .shadow(color: piece.color == .white ? .black.opacity(0.9) : .white.opacity(0.5), radius: 0.8)
                }
                if !view.badges.isEmpty {
                    Circle().fill(Theme.ember)
                        .frame(width: s * 0.22, height: s * 0.22)
                        .position(x: s * 0.84, y: s * 0.16)
                }
                if let hint {
                    let tint: Color = hint.origin == .classic ? .black.opacity(0.35) : Theme.moveAugment
                    if hint.isCapture {
                        Circle().strokeBorder(tint, lineWidth: s * 0.08).padding(s * 0.04)
                    } else {
                        Circle().fill(tint).frame(width: s * 0.3, height: s * 0.3)
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
    }
}

struct PlayerStrip: View {
    let hud: PlayerHUD
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(hud.color == .white ? Color.white : Color.black)
                .overlay(Circle().stroke(Theme.textSecondary, lineWidth: 1))
                .frame(width: 14, height: 14)
            Text(GameController.name(hud.color)).font(.subheadline.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(hud.pills, id: \.id) { pill in
                        Text(pill.counterText.map { "\(pill.name) \($0)" } ?? pill.name)
                            .font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.tier(pill.tier).opacity(0.25)))
                            .overlay(Capsule().stroke(Theme.tier(pill.tier), lineWidth: 1))
                    }
                }
            }
            if !hud.captured.isEmpty {
                Text(hud.captured.map(\.glyph).joined())
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(active ? Theme.elevated : Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Theme.ember : .clear, lineWidth: 1.5))
    }
}

struct DraftOverlay: View {
    let color: PlayerColor
    let draft: DraftView
    let game: GameController

    var body: some View {
        ZStack {
            Color.black.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("\(GameController.name(color)): pick an augment")
                    .font(.title2.bold())
                    .accessibilityIdentifier("draftTitle")
                Text("Draft \(draft.stage + 1) · \(draft.tier.description). Pass the phone so your opponent can't peek.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                ForEach(draft.offers, id: \.slot) { offer in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(offer.definition.name).font(.headline)
                            Spacer()
                            Text(offer.definition.tier.description)
                                .font(.caption.bold())
                                .foregroundStyle(Theme.tier(offer.definition.tier))
                        }
                        Text(offer.definition.summary)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Pick") { game.draftPick(slot: offer.slot) }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.ember)
                                .accessibilityIdentifier("pick-\(offer.slot)")
                            if offer.canReroll {
                                Button("Reroll") { game.draftReroll(slot: offer.slot) }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("reroll-\(offer.slot)")
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.tier(offer.definition.tier).opacity(0.6), lineWidth: 1))
                }
            }
            .foregroundStyle(Theme.textPrimary)
            .padding()
        }
    }
}

struct GameOverOverlay: View {
    let text: String
    let onNewGame: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 16) {
                Text(text).font(.title2.bold()).multilineTextAlignment(.center)
                    .accessibilityIdentifier("gameOver")
                Button("Play again", action: onNewGame)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.ember)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.raised))
            .padding(32)
        }
    }
}
