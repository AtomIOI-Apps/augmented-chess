# Augmented Chess

Native iOS chess with roguelike augment drafts. You play 8×8 chess and win by capturing the King. At set points both players draft an augment (Silver, Gold or Prismatic) that bends the rules for the rest of the game. Augment drafts are implemented in ChessCore and gated behind `AppFeatures.augmentDrafts`, which is currently off while plain chess (3D and 2D boards) ships first, so matches are plain King Capture chess for now. Everything runs on the device: a Ranked ladder of named bots with local ratings, Casual games against any bot, and Friend Duel pass-and-play.

It's built without a Mac. The rule engine and app logic are pure Swift and tested on Linux; GitHub Actions compiles the app, runs the UI tests and ships to TestFlight.

## Layout
```
ChessCore/              Rule engine (SwiftPM, imports nothing, not even Foundation). See ChessCore/README.md.
AppCore/                App logic without UI: live match controller, bots, ratings and ranks,
                        augment catalog copy, match history and persistence. See AppCore/README.md.
App/Sources/            SwiftUI app (iOS 26)
  DesignSystem/         Palette, type, buttons, surfaces, badges, ornaments, augment art
  Features/             Play, Lobby, Match, Augments, History, Profile, Settings
                        Match: 3D RealityKit board (ChessBoard3DView) and dedicated
                        2D top-down vector board (ChessBoard2DView), toggled in MatchView
App/Resources/          Fonts (OFL) and the 3D chess pieces (USDZ, CC0)
App/Assets.xcassets     Augment illustrations, rank badges, icons, app icon
App/UITests/            AugmentedChessUITests: screenshot tour of every screen (sample data via -demo);
                        LiveMatchUITests: live 3D match tour; LobbySmokeUITests
project.yml             XcodeGen spec (the .xcodeproj is generated, not committed)
ci/                     Export options, App Store Connect setup, simulator picker,
                        preflight.sh (local preflight) and api-map.py (public API signature map)
.github/workflows/      CI: tests → build → TestFlight; UI tests + screenshots
```

Dependencies run one way: `App → AppCore → ChessCore`. Game rules live only in ChessCore. Anything the UI needs that isn't drawing belongs in AppCore, so it can be tested on Linux.

## Develop
```bash
./ci/preflight.sh                       # one-command local preflight (see below)
swift test --package-path ChessCore     # engine: rules, drafts, perft, replay
swift test --package-path AppCore       # match controller, bots, ratings, store
```
- **Preflight:** `ci/preflight.sh` runs `swiftc -parse` on the App and `ci/*.swift` sources, static guard checks, then the ChessCore and AppCore unit tests (scratch build dir outside the repo). It needs `swift` on PATH or `SWIFT_BIN` set.
- **Toolchain:** Swift 6.4 is tested, on Linux or macOS. Older 6.x releases may crash on `@MainActor` XCTest cases in AppCore.
- **App target:** compiles only in CI, or on a Mac after `xcodegen generate`.
- **Launch arguments:** `-demo` loads sample profile and history data; `-startTab <play|augments|history|profile>` opens a tab.
- **Feature switches:** unfinished features hide behind `App/Sources/AppFeatures.swift`. `augmentDrafts` is currently off, so matches are plain chess (King Capture) and the lobby hides draft options.
- **Workflow:** develop on a feature branch. Logic goes into ChessCore/AppCore with tests (they run on Linux); views stay thin, because only CI compiles the app. Run the UI-test job on the branch by manual dispatch, review the screenshots, then merge to `main` to ship.

## CI → TestFlight
| Trigger | What runs |
|---|---|
| Push to `main` | ChessCore + AppCore tests → archive → TestFlight upload. Doc-only pushes don't build. |
| Pull request | UI tests + screenshots (artifact `screenshots`). No upload. |
| Manual dispatch on a branch (`ui_tests=true`, `testflight=false`) | Same as a pull request; the usual way to check a feature branch. |
| `[ui]` in a commit message on `main` | UI tests + screenshots too. |
| Manual dispatch | Choose `testflight` and/or `ui_tests`. |

- A push to any other branch runs nothing on its own. Dispatch the workflow on that branch (or open a pull request) to get builds and screenshots.
- Screenshots: the `screenshots` artifact holds the xcresult images plus `manifest.json`, which maps file names to screenshot names.
- Runner: `macos-15` with Xcode 26.
- **Signing:** the App Store Connect API key comes from secrets (`ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8` or `ASC_KEY_P8_BASE64`). CI registers the bundle ID and reads the Team ID from Apple. `APPLE_TEAM_ID` is optional. Without credentials, CI runs an unsigned compile check instead of uploading.
- **Build number:** `run_number * 10 + run_attempt`.
- **Bundle ID:** `com.juanbenavides.augmentedchess`.

## Credits
- 3D chess pieces: "Chess Set" by Riley Queen, Poly Haven (CC0 1.0).
- Fonts: Playfair Display and Cinzel (SIL Open Font License 1.1; license texts are in `App/Resources/Fonts/`).
- The app shows the full list under Settings → About & Licenses.
