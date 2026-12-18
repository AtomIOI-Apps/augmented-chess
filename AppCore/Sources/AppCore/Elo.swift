import Foundation

/// Standard Elo with a provisional K for the first games.
public enum Elo {
    public static let startingRating = 1200

    /// Expected score of `player` against `opponent`, 0...1.
    public static func expected(_ player: Int, against opponent: Int) -> Double {
        1 / (1 + pow(10, Double(opponent - player) / 400))
    }

    public static func kFactor(gamesPlayed: Int) -> Double { gamesPlayed < 15 ? 40 : 24 }

    /// Rating change for one game. `score` is 1 win, 0.5 draw, 0 loss.
    public static func delta(player: Int, opponent: Int, score: Double, gamesPlayed: Int) -> Int {
        let change = kFactor(gamesPlayed: gamesPlayed) * (score - expected(player, against: opponent))
        return Int(change.rounded())
    }
}
