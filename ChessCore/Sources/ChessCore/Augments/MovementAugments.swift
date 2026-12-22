// Move-geometry augments: Flank Guard (Silver) and Ricochet Bishops (Gold).

/// Silver — Your Rooks can jump over one friendly piece along a rank or file.
public struct FlankGuard: AugmentBehavior {
    public static let id: AugmentID = "flankGuard"
    public var definition = AugmentDefinition(
        id: FlankGuard.id, name: "Flank Guard", tier: .silver, archetype: .pieceEvolution,
        summary: "Your Rooks can jump over one friendly piece along a rank or file.",
        badgeIcon: "arrow.up.and.down.and.arrow.left.and.right")

    public init() {}

    public var modifiesGeometry: Bool { true }

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard piece.kind == .rook, piece.color == owner else { return }
        let origin = MoveOrigin.augment(Self.id)
        for (df, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            var cur = square
            var hopped = false
            while let next = cur.offset(df, dr) {
                cur = next
                if state.tiles[cur.index].blocksMovement { break }
                if let occupant = state.position[cur] {
                    if !hopped {
                        if occupant.color == owner {
                            hopped = true
                            continue
                        } else {
                            break
                        }
                    } else {
                        if occupant.color != owner {
                            moves.append(Move(from: square, to: cur, motion: .jump, origin: origin))
                        }
                        break
                    }
                } else if hopped {
                    moves.append(Move(from: square, to: cur, motion: .jump, origin: origin))
                }
            }
        }
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        state.position.pieces(of: owner).filter { $0.piece.kind == .rook }.map {
            PieceBadge(pieceID: $0.piece.id, source: Self.id, icon: definition.badgeIcon)
        }
    }
}

/// Gold — Your Bishops can bounce once off the a-file or h-file edge in a single move.
public struct RicochetBishops: AugmentBehavior {
    public static let id: AugmentID = "ricochetBishops"
    public var definition = AugmentDefinition(
        id: RicochetBishops.id, name: "Ricochet Bishops", tier: .gold, archetype: .pieceEvolution,
        summary: "Your Bishops can bounce once off the a-file or h-file edge in a single move.",
        badgeIcon: "arrow.uturn.right")

    public init() {}

    public var modifiesGeometry: Bool { true }

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard piece.kind == .bishop, piece.color == owner else { return }
        let origin = MoveOrigin.augment(Self.id)
        for (initDF, initDR) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
            var cur = square
            var df = initDF
            let dr = initDR
            var bounced = false
            while true {
                if let next = cur.offset(df, dr) {
                    cur = next
                } else if !bounced {
                    let nextFile = cur.file + df
                    let nextRank = cur.rank + dr
                    // Bounce only off the a-file or h-file edge (file out of bounds, rank still in bounds).
                    // Corners and rank edges never bounce.
                    guard (nextFile < 0 || nextFile > 7), (0...7).contains(nextRank) else { break }
                    df = -df
                    bounced = true
                    guard let next = cur.offset(df, dr) else { break }
                    cur = next
                } else {
                    break
                }

                if state.tiles[cur.index].blocksMovement { break }
                if let occupant = state.position[cur] {
                    if bounced && occupant.color != owner {
                        moves.append(Move(from: square, to: cur, motion: .jump, origin: origin))
                    }
                    break
                } else if bounced {
                    moves.append(Move(from: square, to: cur, motion: .jump, origin: origin))
                }
            }
        }
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        state.position.pieces(of: owner).filter { $0.piece.kind == .bishop }.map {
            PieceBadge(pieceID: $0.piece.id, source: Self.id, icon: definition.badgeIcon)
        }
    }
}
