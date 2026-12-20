# Augmented Chess

Native iOS chess with roguelike augment drafts. You play 8×8 chess and win by capturing the King. At set points both players draft an augment (Silver, Gold or Prismatic) that bends the rules for the rest of the game. Everything runs on the device: a Ranked ladder of named bots with local ratings, Casual games against any bot, and Friend Duel pass-and-play.

It's built without a Mac. The rule engine and app logic are pure Swift and tested on Linux; GitHub Actions compiles the app, runs the UI tests and ships to TestFlight.

## Layout
```
ChessCore/              Rule engine (SwiftPM, imports nothing, not even Foundation). See ChessCore/README.md.
AppCore/                App logic without UI: live match controller, bots, ratings and ranks,
                        augment catalog copy, match history and persistence. See AppCore/README.md.
App/Sources/            SwiftUI app (iOS 26)
  DesignSystem/         Palette, type, buttons, surfaces, badges, ornaments, augment art
  Features/             Play, Lobby, Match, Augments, History, Profile, Settings
App/Resources/          Fonts (OFL) and the 3D chess pieces (USDZ, CC0)
App/Assets.xcassets     Augment illustrations, rank badges, icons, app icon
App/UITests/            Screenshot tour of every screen (sample data via -demo)
project.yml             XcodeGen spec (the .xcodeproj is generated, not committed)
ci/                     Export options, App Store Connect setup, simulator picker
.github/workflows/      CI: tests → build → TestFlight; UI tests + screenshots
```

Dependencies run one way: `App → AppCore → ChessCore`. Game rules live only in ChessCore. Anything the UI needs that isn't drawing belongs in AppCore, so it can be tested on Linux.

## Develop
```bash
swift test --package-path ChessCore     # engine: rules, drafts, perft, replay
swift test --package-path AppCore       # match controller, bots, ratings, store
```
- **Toolchain:** Swift 6.4 is tested, on Linux or macOS. Older 6.x releases may crash on `@MainActor` XCTest cases in AppCore.
- **App target:** compiles only in CI, or on a Mac after `xcodegen generate`.
- **Launch arguments:** `-demo` loads sample profile and history data; `-startTab <play|augments|history|profile>` opens a tab.

## CI → TestFlight
| Trigger | What runs |
|---|---|
| Push to `main` | ChessCore + AppCore tests → archive → TestFlight upload. Doc-only pushes don't build. |
| Pull request | UI tests + screenshots (artifact `screenshots`). No upload. |
| `[ui]` in a commit message on `main` | UI tests + screenshots too. |
| Manual dispatch | Choose `testflight` and/or `ui_tests`. |

- A push to any other branch runs nothing on its own. Open a pull request to get builds and screenshots.
- Runner: `macos-15` with Xcode 26.
- **Signing:** the App Store Connect API key comes from secrets (`ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_P8` or `ASC_KEY_P8_BASE64`). CI registers the bundle ID and reads the Team ID from Apple. `APPLE_TEAM_ID` is optional. Without credentials, CI runs an unsigned compile check instead of uploading.
- **Build number:** `run_number * 10 + run_attempt`.
- **Bundle ID:** `com.juanbenavides.augmentedchess`.

## Credits
- 3D chess pieces: "Chess Set" by Riley Queen, Poly Haven (CC0 1.0).
- Fonts: Playfair Display and Cinzel (SIL Open Font License 1.1; license texts are in `App/Resources/Fonts/`).
- The app shows the full list under Settings → About & Licenses.
