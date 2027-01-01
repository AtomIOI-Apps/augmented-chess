import ChessCore
import Foundation

/// The mark of one King in check.
public struct CheckMark: Equatable, Sendable {
    public let view: CheckView
    public let isMate: Bool
    /// When the checking piece landed.
    var began: Double
    /// When it starts to go.
    public var ends: Double?
}

/// Decides which check marks stand, since when, and when they go. It reads only who is in check now, so
/// it is right after a resume, a rejoin and any step of a review.
public struct CheckMarks: Equatable, Sendable {
    /// How long a mark grows and how long it takes to go.
    static let growth = 1.30, mateGrowth = 3.80, fading = 0.45
    /// From here on the vine has reached the King and the bot may answer.
    static let reached = 0.90
    /// The sixth check opens its own flower: the briar makes room for it.
    static let sixthEnds = 1.05
    private static let sixth = OutcomeReason.augmentWin(SixfoldCheck.id)

    public private(set) var shown: [CheckMark] = []
    private var match: UUID?
    private var sequence: Int?
    /// What the marks were last begun for.
    private var latest: [CheckView] = []
    /// Checks of a move that has not landed, and its last step.
    private var waiting: (checks: [CheckView], outcome: OutcomeReason?, step: Int)?

    public init() {}

    public static func == (a: CheckMarks, b: CheckMarks) -> Bool { a.shown == b.shown && a.sequence == b.sequence }

    /// A new snapshot, before the pieces move.
    public mutating func update(match: UUID, batch: MoveAnimationBatch, checks: [CheckView], outcome: OutcomeReason?, at now: Double) {
        let follows = self.match == match && sequence.map { batch.sequence == $0 + 1 } ?? false
        let same = self.match == match && sequence == batch.sequence
        (self.match, sequence) = (match, batch.sequence)
        if same {
            if waiting != nil {
                waiting?.checks = checks
                waiting?.outcome = outcome
            } else if checks != latest {
                begin(checks, outcome, at: now)
            }
        } else if follows {
            waiting = (checks, outcome, max(0, batch.events.count - 1))
            if batch.events.isEmpty { settled(at: now) }
        } else {
            // Another match or a jump: what stands there now is shown, not replayed.
            waiting = nil
            shown = []
            begin(checks, outcome, at: now)
            standStill(at: now)
            sequence = batch.sequence
        }
    }

    /// True when a new mark began or an old one started to go.
    @discardableResult
    public mutating func landed(step: Int, at now: Double) -> Bool {
        guard let waiting, step >= waiting.step else { return false }
        settled(at: now)
        return true
    }

    /// The board rests: a cancelled move never lands.
    public mutating func settled(at now: Double) {
        guard let next = waiting else { return }
        waiting = nil
        begin(next.checks, next.outcome, at: now)
    }

    private mutating func begin(_ checks: [CheckView], _ outcome: OutcomeReason?, at now: Double) {
        let isMate = outcome == .checkmate
        latest = checks
        for i in shown.indices where shown[i].ends == nil && !(checks.contains(shown[i].view) && shown[i].isMate == isMate) {
            shown[i].ends = now
        }
        shown.removeAll { $0.ends.map { now >= $0 + Self.fading } ?? false }
        for view in checks where !shown.contains(where: { $0.view == view && $0.isMate == isMate && ($0.ends ?? .infinity) > now }) {
            shown.append(CheckMark(view: view, isMate: isMate, began: now, ends: outcome == Self.sixth ? now + Self.sixthEnds : nil))
        }
    }

    /// Everything stands fully grown, and so does whatever the next snapshot brings.
    mutating func standStill(at now: Double) {
        settled(at: now)
        shown.removeAll { $0.ends != nil }
        for i in shown.indices { shown[i].began = min(shown[i].began, now - Self.mateGrowth) }
        sequence = nil
    }

    /// A tap finishes the growth of a check, but not the roses of a mate.
    mutating func skip(at now: Double) -> Bool {
        var changed = false
        for i in shown.indices where !shown[i].isMate && shown[i].ends == nil && now - shown[i].began < Self.growth {
            shown[i].began = now - Self.growth
            changed = true
        }
        return changed
    }

    /// The vine is still on its way to a King.
    func isGrowing(at now: Double) -> Bool {
        waiting.map { !$0.checks.isEmpty && $0.outcome == nil } ?? false
            || shown.contains { !$0.isMate && $0.ends == nil && now - $0.began < Self.reached }
    }

    /// Frames are needed.
    func isMoving(at now: Double) -> Bool {
        shown.contains { mark in
            if let ends = mark.ends { return now < ends + Self.fading }
            return now - mark.began < (mark.isMate ? Self.mateGrowth : Self.growth)
        }
    }

    // MARK: Drawing

    struct Drawn {
        let name: String
        /// The King while he trembles.
        var trembling: EffectPiece?
    }

    /// Draws all marks. `fall`: where the mated King lies or falls.
    func draw(on canvas: inout EffectCanvas, stage: EffectStage, fall: EffectPlace?, at now: Double) -> [Drawn] {
        var drawn: [Drawn] = []
        for mark in shown {
            let t = Float(now - mark.began), leaving = mark.ends.map { Float(now - $0) } ?? -1
            guard leaving < Float(Self.fading) else { continue }
            let king = stage.index(at: mark.view.king)
            var briar = CheckBriar(mark.view, isMate: mark.isMate, stage: stage)
            briar.fall = mark.isMate ? fall : nil
            if canvas.reduceMotion {
                // Nothing grows: the finished briar fades in and out.
                canvas.fade = Fx.seg(t, 0, 0.25) * (1 - Fx.seg(leaving, 0, 0.25))
                briar.draw(on: &canvas, t: .infinity, gone: 1)
                canvas.fade = 1
            } else {
                briar.draw(on: &canvas, t: t, gone: Fx.io(1 - Fx.seg(leaving, 0, Float(Self.fading))))
            }
            guard mark.ends.map({ now < $0 }) ?? true else { continue }
            var one = Drawn(name: mark.isMate ? "checkmate" : "check")
            let shiver = Fx.seg(t, 0.30, 0.80)
            // He may be about to move himself: from then on he belongs to the board.
            if !mark.isMate, waiting == nil, !canvas.reduceMotion, shiver > 0, shiver < 1, let king, stage.pieces[king].lift == 0 {
                one.trembling = stage.pieces[king]
                one.trembling?.rz = 0.05 * Fx.sine(14 * shiver) * (1 - shiver)
            }
            drawn.append(one)
        }
        return drawn
    }
}
