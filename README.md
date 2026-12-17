# Augmented Chess

Native iOS chess with roguelike augment drafts: 8×8 chess, King Capture to win, and at set points both players draft an augment (Silver, Gold, Prismatic) that bends the rules for the rest of the game. Local pass-and-play for now.

Built without a Mac: the rule engine is pure Swift and tested on Linux, and GitHub Actions compiles, signs and ships the app to TestFlight.

## Layout
```
ChessCore/            Rule engine (SwiftPM, no Foundation). See ChessCore/README.md.
App/Sources/          SwiftUI app (shell: board, drafts, game over)
App/UITests/          Smoke test + screenshot tour
design/tokens.json    Design tokens (colours, type, spacing)
project.yml           XcodeGen spec (the .xcodeproj is generated, not committed)
ci/                   Export options, simulator picker
.github/workflows/    CI: engine tests → build → TestFlight; UI tests on demand
```

## Develop
```bash
swift test --package-path ChessCore     # engine tests (Linux or macOS)
```
The app target compiles only in CI (or on a Mac with `xcodegen generate`).

## CI → TestFlight
- **Push to `main`** → ChessCore tests → archive → TestFlight upload. Doc-only pushes don't build.
- **UI tests + screenshots** on pull requests, manual dispatch (`ui_tests`), or `[ui]` in the commit message.
- Without the App Store Connect secrets, CI does an unsigned Simulator build instead.
- Build number = `run_number * 10 + run_attempt`.

Repository secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` (App Store Connect API key, Admin role) and `APPLE_TEAM_ID`. Bundle ID `com.juanbenavides.augmentedchess`.
