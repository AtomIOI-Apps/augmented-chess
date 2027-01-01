import ChessCore
import Foundation

/// The player's choice in Settings. There is no "Off": cracks, ghosts and shields are information.
public enum EffectSetting: String, Codable, Sendable, CaseIterable {
    case full, calm
    public var title: String { self == .full ? "Full" : "Calm" }
}

/// The phone's temperature, as the system reports it.
public enum EffectHeat: Sendable, CaseIterable {
    case nominal, fair, serious, critical
}

/// How much the 3D effects may do.
public enum EffectLevel: Int, Comparable, Sendable, CaseIterable {
    /// The Reduce Motion set: nothing travels, looks fade in place.
    case still
    /// Half the swarm, no lamp, no dusk, only the short form of a repeated use.
    case calm
    case full

    public static func < (a: EffectLevel, b: EffectLevel) -> Bool { a.rawValue < b.rawValue }

    /// The calmest of everything that asks for calm.
    public static func of(setting: EffectSetting, lowPower: Bool, heat: EffectHeat, reduceMotion: Bool) -> EffectLevel {
        if reduceMotion || heat == .critical { return .still }
        if setting == .calm || lowPower || heat == .serious { return .calm }
        return .full
    }
}

/// What the effects remember during one match. It outlives a board that is built again (rejoin, change
/// of view, back from the background) and starts empty with the next match.
@MainActor
public final class EffectMemory {
    public static let shared = EffectMemory()

    struct Use: Hashable, Codable, Sendable { let card: AugmentID, owner: PlayerColor }
    private var match: UUID?
    private var used: Set<Use> = []
    /// Pieces the Recombobulator has changed.
    private(set) var changed: Set<PieceID> = []
    private var roughClips = 0
    private var frames = 0
    private var seconds: Double = 0

    /// False where frame times say nothing about a phone (the simulator): the match then never turns calm by itself.
    public var countsFrames = true

    public init() {}

    func enter(_ match: UUID) {
        guard match != self.match else { return }
        self.match = match
        used.removeAll()
        changed.removeAll()
        (roughClips, frames, seconds) = (0, 0, 0)
    }

    /// What a saved match keeps, so its clips stay as short or as calm as they were.
    struct Saved: Codable, Equatable, Sendable {
        var used: Set<Use>
        var changed: Set<PieceID>
        var roughClips: Int
    }

    /// Nil when the effects have seen nothing of this match.
    func saved(for match: UUID) -> Saved? {
        match == self.match ? Saved(used: used, changed: changed, roughClips: roughClips) : nil
    }

    func restore(_ saved: Saved, for match: UUID) {
        enter(match)
        (used, changed, roughClips) = (saved.used, saved.changed, saved.roughClips)
    }

    /// The cards of one action that have worked before in this match. From now on these have too.
    func repeats(in uses: [Use]) -> Set<Use> {
        defer { used.formUnion(uses) }
        return used.intersection(uses)
    }

    func note(_ effects: [GameEffect]) {
        for effect in effects where effect.kind == .pieceTransformed && effect.source == RecombobulatorEffects.id {
            if let piece = effect.piece { changed.insert(piece.id) }
        }
    }

    /// Two clips with frames of more than 20 ms on average: the rest of the match stays calm.
    public var isRough: Bool { roughClips >= 2 }

    /// One frame at the full level. A stretch of clips shorter than half a second says too little.
    func frame(_ length: Double, running: Bool) {
        guard countsFrames else { return }
        if running {
            frames += 1
            seconds += length
        } else if frames > 0 {
            if seconds >= 0.5, seconds / Double(frames) > 0.020 { roughClips += 1 }
            (frames, seconds) = (0, 0)
        }
    }
}

/// Who watches a match. This alone decides whose opening clips a board plays; what a card did is on the
/// board either way. Everything after the draft plays for both players.
public struct EffectAudience: Equatable, Sendable {
    /// Each player has a board of his own and sees only his own cards come in.
    public var isOnline: Bool
    /// The player this board belongs to; nil when two players share it.
    public var viewer: PlayerColor?

    public init(isOnline: Bool = false, viewer: PlayerColor? = nil) { (self.isOnline, self.viewer) = (isOnline, viewer) }

    /// `cues`: all that is new with this one. When both players took the same card, one clip does for both.
    func plays(_ cue: EffectCue, among cues: [EffectCue]) -> Bool {
        guard cue.isPick, cue.owner != viewer ?? .white else { return true }
        return !isOnline && !cues.contains { $0.isPick && $0.card == cue.card && $0.owner != cue.owner }
    }
}
