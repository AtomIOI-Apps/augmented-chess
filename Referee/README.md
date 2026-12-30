# Referee

The server for online duels: one WebSocket per phone, `MatchLink.Room` decides everything.
Linux and macOS only. The app never depends on this package.

- `referee`: the server. `GET /v1/match` upgrades to a WebSocket (one JSON message per text
  frame), `GET /healthz` answers `ok`.
- `referee-bot`: a robot player that picks random legal actions.
- `RefereeKit`: the logic behind both.

## Settings

| Variable | Default | |
|---|---|---|
| `REFEREE_HOST` | `127.0.0.1` | listen address |
| `REFEREE_PORT` | `8787` | |
| `REFEREE_DATA` | `referee-data` | data folder, created with mode 0700 |
| `REFEREE_APPLE_AUDIENCE` | empty | the app's bundle identifier; turns accounts on |
| `REFEREE_TRUSTED_PROXIES` | empty | comma-separated peers whose `CF-Connecting-IP` is believed |

Limits are in `Sources/RefereeKit/Settings.swift`. The data folder holds one JSON file per room
(display names, moves and the seat tokens) and a heartbeat. SIGTERM saves and closes. To remove
the server, stop it and delete the binary and the data folder.

## Accounts

Sign in with Apple, then the player's profile, history and the moves of the newest games follow
them to any phone. The routes are listed in `Sources/RefereeKit/AccountRoutes.swift`. The server
stores the data as the app sends it, in `accounts/<id>/` in the data folder, with only the hash of
each session token. The server needs to reach `appleid.apple.com` for Apple's public keys, and a
reverse proxy has to pass `/v1/account` on with its `Authorization` and `Account-*` headers. Back up
the `accounts` folder: unlike a room, it cannot be played again.

## Run it locally

    swift run -c release referee
    swift run -c release referee-bot --url ws://127.0.0.1:8787/v1/match --create 300+3
    swift run -c release referee-bot --url ws://127.0.0.1:8787/v1/match --join CODE

The first robot prints the code. Other options: `--delay MS`, `--drop-chance 0..1`, `--seed N`,
`--games N`, `--accept-rematch`, `--name TEXT`. Exit code 0 means every wanted match ended and the
fingerprints always matched. The server allows 20 messages a second per socket, so keep `--delay`
at 50 or more.

Tests: `ci/preflight.sh --referee`.
