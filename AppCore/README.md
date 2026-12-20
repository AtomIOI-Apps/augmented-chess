# AppCore

App logic that needs no UI. It covers the live match controller, bots, ratings and ranks, augment display copy, match history and persistence, and formatting. It depends only on `ChessCore` and Foundation (no SwiftUI or UIKit), so everything here builds and tests on Linux.

```bash
swift test --package-path AppCore      # Swift 6.4 tested
```

## Files

| File | What |
|---|---|
| `MatchController.swift` | `@MainActor @Observable` live match. It owns the `MatchState`, turns taps into actions, runs drafts, clocks, bot turns, pass-and-play handoffs, promotion and confirm-move flows, resign and draw, and records the result. |
| `BotPlayer.swift` | Tiered search with augment-aware evaluation. `BotPlayer(strength: 1...5)` or `BotPlayer(profile:)`, then `chooseAction(in:for:salt:)`. |
| `Bots.swift` | `BotProfile` and the `BotRoster` ladder (name, rating, level, strength, persona, portrait). |
| `Models.swift` | `GameMode`, `MatchResult`, `EndReason`, `TimeControl`, `DraftStyle` (+ `draftConfig`), `MatchSetup`, `MatchRecord`, `BoardView`, `GameSettings`, `PlayerProfile`, `BoardTheme`, `PieceTheme`. |
| `AppStore.swift` | `@Observable` store for the profile and match history; JSON persistence; `.live()` and `.demo()`. |
| `Elo.swift`, `Rank.swift` | Rating updates; rank tiers, divisions and progress. |
| `CareerStats.swift` | Win rate, streaks and similar stats from match history. |
| `AugmentInfo.swift` | `AugmentLibrary`: display name, tier, archetype, card text, rules and art asset for every Set 1 augment. Ids match ChessCore's `AugmentID`s. |
| `Format.swift` | Clocks, durations, rating deltas, relative dates. |
| `DemoData.swift` | Sample profile and history for `-demo` and UI tests. |

## Live match: how the UI drives it

```swift
let controller = MatchController(setup: setup, settings: store.profile.settings)

// Render from:
controller.projection            // board squares, overlays, HUDs (ChessCore MatchProjection)
controller.moveHints             // legal targets for the selected piece
controller.activeDraftView       // non-nil → show the draft overlay
controller.passAndPlayCurtainFor // non-nil → hide the board, "Pass to …"
controller.animationBatch        // new `sequence` → animate its StepEvents
controller.isFinished            // → result screen

// Forward input:
controller.tapSquare(square)
controller.pickDraft(slot: 0); controller.rerollDraft(slot: 0)
controller.choosePromotion(.queen); controller.confirmPendingMove()
controller.activateAbility(ability); controller.revealCurtain()
controller.resign(); controller.agreeDraw()

// Host loop (about every 100 ms):
controller.tick(elapsedMs: ms)
if controller.needsBotAction && !controller.botThinking {
    controller.setBotThinking(true)
    // short natural delay, then:
    controller.performBotActionIfNeeded()
    controller.setBotThinking(false)
}

// When finished:
controller.recordIfFinished(into: store)   // once; updates rating, XP and history
```

Orientation: `viewerColor` / `bottomColor` / `topColor` say which side sits at the bottom of the screen. In pass-and-play this follows the player to move.

## Rules for adding code here
- No UI frameworks. If a view needs a decision (what to show, whether an action is allowed), compute it here and test it.
- Keep `MatchController` the only writer of match state; views read and call methods.
- Every new public behaviour gets a test in `Tests/AppCoreTests/`.
