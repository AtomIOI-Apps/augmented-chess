# Augmented Chess

Native iOS chess with roguelike augment drafts. You play 8×8 chess and win by capturing the King. At set points both players draft an augment (Silver, Gold or Prismatic) that bends the rules for the rest of the game. All 21 augments are playable. On the 3D board each has its own animations, and its page in the Augments tab plays them in a loop; the 2D board stays plain. The app opens on a painted garden, and Play flies the camera to the table where the match is played. Casual games against named bots and Friend Duel on the same phone run entirely on the device. Friend Duel can also be played online by two phones through a small referee server. The Ranked ladder is switched off for now.

The rule engine and app logic are pure Swift and tested on Linux. Compiling the app, UI tests and TestFlight uploads need a Mac: our own build machine, or GitHub Actions as the fallback.

## Layout
```
ChessCore/              Rule engine (SwiftPM, imports nothing, not even Foundation). See ChessCore/README.md.
MatchLink/              Online play: messages and the room logic shared by app and server
Referee/                The server for online duels, plus a robot player. See Referee/README.md.
AppCore/                App logic without UI: live match controller, bots, ratings and ranks,
                        augment catalog copy, match history and persistence. See AppCore/README.md.
App/Sources/            SwiftUI app (iOS 26)
  DesignSystem/         Palette, type, buttons, surfaces, badges, ornaments, augment art
  Features/             Play, Setup, Garden, Match, Augments, History, Profile, Settings
                        Garden: the drawn garden and its Metal shaders (GardenFloor.metal)
                        Match: 3D RealityKit board (ChessBoard3DView) and dedicated
                        2D top-down vector board (ChessBoard2DView), toggled in MatchView;
                        Match/Effects draws the augment animations on the 3D board
                        Online: create, join and rejoin a match
App/Resources/          Fonts (OFL), the 3D chess pieces (USDZ) and the generated sounds
App/Assets.xcassets     Augment illustrations, rank badges, icons, app icon
App/UITests/            AugmentedChessUITests: screenshot tour of every screen (sample data via -demo);
                        LiveMatchUITests: live 3D match tour; plus lobby, flow, draft,
                        big-moment, garden-flight, online, card-board, effect and
                        animation-player tests
project.yml             XcodeGen spec (the .xcodeproj is generated, not committed)
ci/                     Export options, App Store Connect setup, simulator picker,
                        preflight.sh (local preflight), api-map.py (public API signature map),
                        make-sounds.py and sounds/ (the sound engine), test-sounds.py (checks
                        the WAVs) and shader-check/ (garden shader on Linux)
.github/workflows/      CI: tests → build → TestFlight; UI tests + screenshots
```

Dependencies run one way: `App → AppCore → MatchLink → ChessCore`, and `Referee → MatchLink → ChessCore`. The app never depends on `Referee`. Game rules live only in ChessCore. Anything the UI needs that isn't drawing belongs in AppCore, so it can be tested on Linux.

## Develop
```bash
./ci/preflight.sh                       # one-command local preflight (see below)
swift test --package-path ChessCore     # engine: rules, drafts, perft, replay
swift test --package-path MatchLink     # online messages and rooms
swift test --package-path AppCore       # match controller, bots, ratings, store, effects
```
- **Preflight:** `ci/preflight.sh` runs `swiftc -parse` on the App and `ci/*.swift` sources, static guard checks, a C++ compile of the garden shader (skipped without `clang++`), then the ChessCore, MatchLink and AppCore unit tests (scratch build dir outside the repo). `--referee` adds the server. It needs `swift` on PATH or `SWIFT_BIN` set.
- **Toolchain:** Swift 6.4 is tested, on Linux or macOS. Older 6.x releases may crash on `@MainActor` XCTest cases in AppCore.
- **Shader check:** `python3 ci/shader-check/run.py out.jpg` draws the garden table with the app's own shader and camera. It is not the Metal compiler.
- **Match camera:** `AppCore/Sources/AppCore/GardenSeat.swift` is the one place for the camera angle. The drawn garden, the 3D board and the UI tests all use it. The UI test target compiles it and `GardenScene.swift` directly, so those two files must not depend on the rest of AppCore.
- **App target:** compiles only on a Mac (or in CI) after `xcodegen generate`.
- **Launch arguments:** `-demo` loads sample profile and history data; `-startTab <play|augments|history|profile>` opens a tab. For UI tests: `-uiTestMatch`, `-uiTestDraft`, `-uiTestMate`, `-uiTestFlight` (plays the flight, which automated launches skip) and `-flowTiming` (timing report). `-uiTestSignUp` with `-uiTestAccount` starts as a new player (add `-uiTestAccountReturning`, `-uiTestAccountOffline` or `-uiTestAccountSlow`). With `-uiTestPhoto` the photo tile of the profile uses a photo of its own instead of the system picker. `-fxGallery` steps through pictures of every augment animation (`-fxGallery 2/3` shows one share) and `-fxFreeze <card>:<moment>:<seconds>` shows one; `EffectGalleryUITests` photographs them all.
- **Feature switches:** unfinished features hide behind `App/Sources/AppFeatures.swift`. `augmentDrafts`, `onlineDuel` and `boardEffects` are on.
- **Workflow:** develop on a feature branch. Logic goes into ChessCore/AppCore with tests (they run on Linux); views stay thin, because only a Mac can compile the app. Run the UI tests on the branch (on a Mac, or by manual dispatch), review the screenshots, then merge to `main`. A merge ships nothing by itself; start the TestFlight build by hand.

## CI → TestFlight
| Trigger | What runs |
|---|---|
| Push to any branch, `main` included | Nothing. |
| Pull request | UI tests + screenshots (artifact `screenshots`). No upload. |
| Manual dispatch on a branch (`ui_tests=true`, `testflight=false`) | Same as a pull request; the usual way to check a feature branch. |
| Manual dispatch with `testflight=true` | Package tests → archive → TestFlight upload. |

- TestFlight builds normally come from our own Mac; the workflow is the fallback. Dispatch it on a branch (or open a pull request) to get builds and screenshots.
- Screenshots: the `screenshots` artifact holds the xcresult images plus `manifest.json`, which maps file names to screenshot names.
- Runner: `macos-15` by default; a manual dispatch can pick another. The default UI run leaves out the online, card-board, effect and animation-player tests; name them in `only_testing`.
- **Signing:** the App Store Connect API key comes from secrets (`ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8` or `ASC_KEY_P8_BASE64`). CI registers the bundle ID and reads the Team ID from Apple. `APPLE_TEAM_ID` is optional. Without credentials, CI runs an unsigned compile check instead of uploading.
- **Build number:** `run_number * 10 + run_attempt`.
- **Bundle ID:** `com.juanbenavides.augmentedchess`.

## Credits
- 3D chess pieces: original models, generated by our own scripts.
- Fonts: Playfair Display and Cinzel (SIL Open Font License 1.1; license texts are in `App/Resources/Fonts/`).
- The app shows the full list under Settings → About & Licenses.
