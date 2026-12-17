# ChessCore

The deterministic rule engine for Augmented Chess. It is pure Swift and imports nothing, not even Foundation, so the same package builds on Linux (homelab CI, fuzzing) and on iOS.

```bash
# Swift 6 toolchain (6.4 tested); Linux or macOS
swift build && swift test                       # 70 XCTests incl. perft
swift build -c release --product chess-sim
.build/release/chess-sim fuzz --games 500 --seed 1   # random legal actions incl. drafts
.build/release/chess-sim selfplay --seed 7           # print one random game
.build/release/chess-sim perft --depth 5 [--fen "…"] [--divide]
```

## Targets

| Target | What |
|---|---|
| `ChessCore` | The engine library. The app and the bot use only this. |
| `ChessCoreTestSupport` | **Test-only** stub augments (draft fillers, multi-move, ability + cooldown, shield, ghost/void tiles) and the `RandomGame` driver. Never ship it. |
| `chess-sim` | CLI for fuzz, self-play and perft. |

## Using it (UI / bot)

```swift
let engine = ChessEngine()                       // catalog: .standard (the 3 proof augments)
var state = try engine.newMatch(MatchConfig(seed: MatchSeed(seed)))   // opens the stage-1 draft

engine.actors(state)                             // who may act now (both players during a draft)
let actions = engine.legalActions(state, for: .white)   // the uniform action space
try engine.apply(actions[0], by: .white, elapsedMs: 1200, to: &state)
engine.timeout(.black, state: &state)            // host timer expired (draft auto-pick / flag fall)

engine.projection(state, viewer: .white)         // board + badges + overlays + HUD + own draft view
engine.moveHints(state, from: Square.named("e2"))     // dots for a tapped piece, classic vs augment
engine.resolveMove(state, from: e2, to: e4)      // tap-tap / drag → Action
try engine.replay(config: state.config, log: state.log) // identical state
```

`Action` is `.move` | `.multiMove` (double turn, Twin Step) | `.ability` (Vanguard Swap etc.) | `.draftReroll(slot:)` | `.draftPick(slot:)`.

`MatchState` is a plain `Hashable & Codable & Sendable` value. Bots copy it and search on the copies. Clocks are pure data: the host sends `elapsedMs` with each action, and draft actions never touch the clocks.

## Rules and settings

Every ruling in `rule-gaps-v0.1.md` is one switch in `RuleConfig`. The defaults are the proposed rulings.

- `enforceCheckLegality`: false gives King Capture (the game default), true gives classic legality (perft, checkmate rooms).
- `maxPlies`: draw bound in player-turns.

`RuleConfig.classic` and `MatchConfig.classic(fen:)` give plain chess with no drafts and no clock.

## Writing an augment

1. Create a struct that conforms to `AugmentBehavior`. Put its data (tier, text, numeric `params`, `enabled`) in its `AugmentDefinition`, and implement only the hooks it needs:
   - `modifyMoves` (stage 2, piece modifiers)
   - `filterMoves` (stage 3, every augment in play)
   - `afterStep` / `afterAction` / `endOfTurn` / `environmentPhase` (stage 4, in tier order)
   - `multiMoveGrants`, `abilities` / `resolveAbility`, `onAcquire`
   - `pieceBadges` / `hudCounter` (UI)
2. Set `modifiesGeometry = true` if it adds captures, so check and attack detection see them.
3. Keep per-match state in `OwnedAugment`: `counters`, `cooldown` (the engine ticks it down at the end of the owner's turn) and `usesRemaining`. Use piece statuses (`shield`, `isHeir`, `tags`) and tiles (`void`, `ghost`, `sanctuary`, with expiry).
4. Draw randomness only from the `rng` passed to `onAcquire` or from `state.eventRNG(for:owner:)`. Never use `Hasher`, `.random()` or stdlib shuffles.
5. Register the augment in a catalog with `AugmentCatalog.standard.adding([...])`. You can tune or disable it without code changes using `.updating(id) { $0.params[...] = … }` and `.disabling([id])`.

The architecture, pipeline and priority tiers are documented at the top of `Sources/ChessCore/Augments/AugmentAPI.swift`.
