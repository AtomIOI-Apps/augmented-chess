# AppCore

App logic that needs no UI. It covers the live match controller, bots, ratings and ranks, augment display copy, match history and persistence, and formatting. It depends only on `ChessCore`, `MatchLink` and Foundation (no SwiftUI or UIKit), so everything here builds and tests on Linux.

```bash
swift test --package-path AppCore      # Swift 6.4 tested
```

## Files

| File | What |
|---|---|
| `MatchController.swift` | `@MainActor @Observable` live match. It owns the `MatchState`, turns taps into actions, runs drafts, clocks, bot turns, promotion and confirm-move flows, resign and draw, and records the result. |
| `BotPlayer.swift` | Tiered search with augment-aware evaluation. `BotPlayer(strength:engine:)` (strength is clamped to 1…5) or `BotPlayer(profile:)`, then `chooseAction(in:for:salt:)`. |
| `MoveJudge.swift` | For the review: the score of a position, the best action and what the played one was worth, from `BotSearch` without a bot's mistakes. Matches under rules 1 and 2 get a small search of their own. |
| `ReviewAnalysis.swift` | The evaluation bar and the move ratings of a `ReviewGame`, worked out in the background from the shown step outwards. |
| `Bots.swift` | `BotProfile` and the `BotRoster` ladder (name, rating, level, strength, persona, portrait, hue). |
| `Models.swift` | `GameMode`, `MatchResult`, `EndReason`, `TimeControl`, `DraftStyle` (+ `draftConfig`), `MatchSetup` (+ `augmentsEnabled`, `effectiveDraftConfig`, `rematch`, `.uiTest`), `MatchRecord`, `BoardView`, `GameSettings`, `PlayerProfile`, `BoardTheme`, `PieceTheme`. |
| `AppStore.swift` | `@Observable` store for the profile and match history; JSON persistence; `.live()` and `.demo()`. |
| `Elo.swift`, `Rank.swift` | Rating updates; rank tiers, divisions and progress. |
| `CareerStats.swift` | Win rate, streaks and similar stats from match history. |
| `AugmentInfo.swift` | `AugmentLibrary`: display name, tier, archetype, card text, rules and art asset for every Set 1 augment. Ids match ChessCore's `AugmentID`s. |
| `Format.swift` | Clocks, durations, rating deltas, relative dates. |
| `QuickStart.swift` | Remembered setup per mode and the next-match rules behind the one Play button. |
| `AugmentSlots.swift` | Owned, upcoming and skipped augment slots for the match HUD. |
| `GardenSeat.swift` | The one match camera (70 degrees) shared by the drawn garden, the 3D board and the UI tests; the checkmate close-up of the drawn table. |
| `GardenScene.swift`, `GardenAtlas.swift` | Garden layout, flight camera path, table size, and how the floor textures are packed. |
| `GardenArrival.swift` | Whether Play flies or cuts, skipping, and how long the "You vs" card stays. |
| `BigMoments.swift`, `SoundCues.swift` | Check, checkmate and result sequences; which sound plays when. |
| `Effects/` | The augment animations of the 3D board, without drawing: `EffectDirector` (what plays when, which pieces it moves or hides), `EffectRegistry` and `Cards/` (one file per card or group), `EffectPolicy` (full, calm, still; first use and echo), `EffectLoop` (order and timing when a card's page loops its animations). The app only renders the result. |
| `OnlineSession.swift`, `OnlineLink.swift`, `WebSocketLink.swift`, `SavedSeat.swift`, `MatchController+Remote.swift` | Online duels: the connection, rejoining, and a remote player in the live match. |
| `PhaseTimeline.swift` | Timing report behind `-flowTiming`. |
| `DemoData.swift` | Sample profile and history for `-demo` and UI tests. |

## Live match: how the UI drives it

```swift
let controller = MatchController(setup: setup, settings: store.profile.settings)

// Render from:
controller.projection            // board squares, overlays, HUDs (ChessCore MatchProjection)
controller.moveHints             // legal targets for the selected piece
controller.activeDraftView       // non-nil → show the draft overlay
controller.animationBatch        // new `sequence` → animate its StepEvents
controller.isFinished            // → result screen

// Forward input:
controller.tapSquare(square)
controller.pickDraft(slot: 0); controller.rerollDraft(slot: 0)
controller.choosePromotion(.queen); controller.confirmPendingMove()
controller.activateAbility(ability)
controller.resign(); controller.agreeDraw()

// Host loop (about every 100 ms):
controller.tick(elapsedMs: ms)                 // no-op while paused or finished
if controller.needsBotAction && !controller.botThinking {
    controller.setBotThinking(true)
    // short natural delay, then search off the main actor:
    if let request = controller.botSearchRequest() {
        let action = await Task.detached { MatchController.searchBotAction(request) }.value
        if let action { controller.applyBotAction(action, for: request) }   // ignored if the match moved on
    }
    controller.setBotThinking(false)
}
// (Tests and simple callers can use controller.performBotActionIfNeeded() instead.)

// App lifecycle:
controller.setPaused(scenePhase != .active)    // stops clocks, draft timers and bot turns

// When finished:
controller.recordIfFinished(into: store)   // once; updates rating, XP and history
```

Plain chess: `MatchSetup(..., augmentsEnabled: false)` starts with no drafts (`effectiveDraftConfig == .none`); `rematch` keeps the choice. `MatchSetup.uiTest` is a fixed-seed, untimed, plain-chess casual match for UI tests.

Bot speed (strength 5, release build, open middlegame): ~35 ms per move, 50 ms max (`LiveLoopTests.testStrongestBotMoveLatency`).

Orientation: `viewerColor` / `bottomColor` / `topColor` say which side sits at the bottom of the screen. In pass-and-play this follows the player to move.

## Rules for adding code here
- No UI frameworks. If a view needs a decision (what to show, whether an action is allowed), compute it here and test it.
- Keep `MatchController` the only writer of match state; views read and call methods.
- Every new public behaviour gets a test in `Tests/AppCoreTests/`.
