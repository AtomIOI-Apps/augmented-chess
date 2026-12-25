import ChessCore

// Adding a card's effects:
//  1. New file Cards/<Name>Effects.swift with `enum <Name>Effects { static let card = CardEffects(...) }`.
//     Draw with `EffectCanvas` (add, sprite, flat, ray, tube, ribbon, halo, light) and the shared looks in
//     EffectShapes.swift. Move pieces only through the `EffectStage` you are given.
//  2. One line in `cards` below.
//  3. When a cue comes: `EffectTracker` makes them; its tests show the fields. `before` keeps a lasting
//     look as it was until the cue's clip starts.
//  4. A clip that carries the moving piece itself sets `lands` and poses `stage.mover(cue)` from
//     `piece.x0/z0` to `stage.xz(cue.to!)`. A castling Rook is then the clip's job too; a captured
//     piece is knocked away by the board at `lands`.
//  5. Gallery: `demo.stills` lists (moment, second). They show up in `-fxGallery` in this order
//     (`-fxGallery 2/3` shows the second third of the cards), and any
//     other second opens with `-fxFreeze <card>:<moment>:<second>`.
// Write from the owner's seat, but turn steps along the ranks with `stage.forward`: the opponent's
// cards are seen from the other side. `EffectCardTests` checks every card in the list by itself.
public enum EffectRegistry {
    public static let cards: [AugmentID: CardEffects] = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })

    static let list: [CardEffects] = [
        SanctuaryEffects.card,
        MonarchEffects.card,
        ForwardMarchEffects.card,
        FlankGuardEffects.card,
        SidestepEffects.card,
        CrossoverEffects.card,
        BountyHunterEffects.card,
        QuickCastlingEffects.card,
        ReinforcementsEffects.card,
        TwinStepEffects.card,
        MajestyEffects.card,
        RicochetEffects.card,
        SixfoldEffects.card,
        PhantomCavalryEffects.card,
        HeirApparentEffects.card,
        NecromancersTollEffects.card,
        VanguardSwapEffects.card,
        RecombobulatorEffects.card,
        DoubleTimeEffects.card,
        ShatteredBoardEffects.card,
        GlassCannonEffects.card,
    ]

    /// False when the layer draws its own sign for everything this square's plain halo stands for.
    public static func keepsHalo(heir: Bool, badges: [AugmentID]) -> Bool {
        (heir && cards[HeirApparent.id] == nil) || badges.contains { cards[$0]?.owned == nil }
    }

    /// One share of the gallery, whole cards only: "2/3" is the second of three. Anything else is all of it.
    public static func gallery(part: String?) -> [EffectFreeze] {
        let numbers = (part ?? "").split(separator: "/").compactMap { Int($0) }
        guard numbers.count == 2, numbers[1] > 0, (1...numbers[1]).contains(numbers[0]) else { return gallery }
        // Whole cards, in order; a card belongs to the part its middle picture falls into.
        let all = gallery
        return list.flatMap { card -> [EffectFreeze] in
            let own = all.filter { $0.card == card.id }, first = all.firstIndex { $0.card == card.id } ?? 0
            return (2 * first + own.count) * numbers[1] / (2 * all.count) == numbers[0] - 1 ? own : []
        }
    }

    /// Every gallery picture, in order.
    public static var gallery: [EffectFreeze] {
        list.flatMap { card in card.demo.stills.map { EffectFreeze(card: card.id, moment: $0.0, seconds: $0.1) } }
    }
}

/// One exact picture of one card.
public struct EffectFreeze: Hashable, Sendable {
    public let card: AugmentID
    public let moment: EffectMoment
    public let seconds: Float
    public init(card: AugmentID, moment: EffectMoment, seconds: Float) { (self.card, self.moment, self.seconds) = (card, moment, seconds) }

    /// "ascendedMonarch:pick:0.8"
    public init?(_ text: String) {
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count == 3, let seconds = Float(parts[2]), EffectRegistry.cards[AugmentID(parts[0])] != nil else { return nil }
        self.init(card: AugmentID(parts[0]), moment: EffectMoment(name: parts[1]), seconds: seconds)
    }
    public var text: String { "\(card.rawValue):\(moment.name):\(seconds)" }

    /// Draws the picture on `canvas`; the returned stage holds the posed pieces.
    public func draw(on canvas: inout EffectCanvas, board: EffectStage) -> EffectStage {
        guard let card = EffectRegistry.cards[card] else { return board }
        let cue = card.demo.cue(moment)
        var stage = board
        stage.owner = cue.owner
        card.demo.facts(moment, &stage.facts)
        if card.id == GlassCannonEffects.id {
            // The rings and the rest of the armour, which the timeline draws in a match.
            let carried = moment == .owned ? [] : GlassCannonEffects.carried(cue, stage)
            GlassCannonEffects.lasting(&canvas, stage, except: carried, armour: moment != .owned)
        }
        if let clip = card.clips[moment] {
            clip.pose(&canvas, &stage, cue, min(seconds, clip.length))
        } else {
            // Moments without a clip are lasting looks; what fell before is gone.
            for fall in cue.falls {
                guard let i = stage.index(fall) else { continue }
                if let to = fall.to { stage.go(i, to: stage.xz(to), 1) } else { stage.pieces[i].show = false }
            }
            card.owned?.draw(&canvas, stage, seconds)
            // The picture's own position still has these squares.
            stage.openSquares.formUnion(canvas.holes)
        }
        return stage
    }
}
