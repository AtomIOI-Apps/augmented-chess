// chess-sim — CLI for fuzzing, self-play and perft.
//
//   chess-sim fuzz --games 500 --seed 1 [--max-plies 300] [--standard-only] [--replay-every 10]
//   chess-sim selfplay --seed 7 [--max-plies 200]
//   chess-sim perft --depth 4 [--fen "<FEN>"]

import ChessCore
import ChessCoreTestSupport

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

func fail(_ msg: String) -> Never {
    print("error: \(msg)")
    exit(2)
}

let argv = Array(CommandLine.arguments.dropFirst())
guard let command = argv.first else {
    print("usage: chess-sim fuzz|selfplay|perft [options]")
    exit(2)
}
let args = Array(argv.dropFirst())

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func intOption(_ name: String, _ def: Int) -> Int {
    guard let s = option(name) else { return def }
    guard let v = Int(s) else { fail("\(name) needs an integer") }
    return v
}
func flag(_ name: String) -> Bool { args.contains(name) }

switch command {
case "fuzz":
    let games = intOption("--games", 500)
    let seed = UInt64(intOption("--seed", 1))
    let maxPlies = intOption("--max-plies", 300)
    let replayEvery = intOption("--replay-every", 10)
    let engine = flag("--standard-only") ? ChessEngine() : ChessEngine(catalog: TestAugments.fuzzCatalog())
    var violations: [String] = []
    var outcomes: [String: Int] = [:]
    var actionKinds: [String: Int] = [:]
    var totalTurns = 0
    var replays = 0
    var picked: [String: Int] = [:]
    var shieldBlocks = 0
    var tileTurns = 0
    var effects: [String: Int] = [:]
    for g in 0..<games {
        let gameSeed = seed &* 1_000_003 &+ UInt64(g)
        let report = RandomGame.play(engine: engine, seed: gameSeed, maxPlies: maxPlies)
        let s = report.state
        shieldBlocks += report.shieldBlocks
        for (kind, n) in report.effectCounts { effects[kind.rawValue, default: 0] += n }
        tileTurns += s.tiles.filter { $0.kind != .normal }.count
        for v in report.violations where violations.count < 50 { violations.append("game \(g) seed \(gameSeed): \(v)") }
        totalTurns += s.turnsTaken
        if let o = s.outcome {
            let key = "\(o.winner.map { "\($0)" } ?? "draw") by \(o.reason)"
            outcomes[key, default: 0] += 1
        }
        for e in s.log {
            switch e {
            case .action(_, let a, _):
                let k: String
                switch a {
                case .move(let m): k = m.origin == .classic ? "move" : "move(augment)"
                case .multiMove: k = "multiMove"
                case .ability: k = "ability"
                case .draftPick: k = "draftPick"
                case .draftReroll: k = "draftReroll"
                }
                actionKinds[k, default: 0] += 1
            case .timeout: actionKinds["timeout", default: 0] += 1
            }
        }
        for c in PlayerColor.allCases { for a in s[player: c].augments { picked[a.id.rawValue, default: 0] += 1 } }
        if replayEvery > 0, g % replayEvery == 0 {
            replays += 1
            do {
                let r = try engine.replay(config: s.config, log: s.log)
                if r != s { violations.append("game \(g) seed \(gameSeed): replay diverged") }
            } catch {
                violations.append("game \(g) seed \(gameSeed): replay threw \(error)")
            }
        }
    }
    print("fuzz: games=\(games) seed=\(seed) maxPlies=\(maxPlies) catalog=\(engine.catalog.ids.count) augments")
    print("player-turns total=\(totalTurns) avg=\(games > 0 ? totalTurns / games : 0); replay checks=\(replays)")
    print("shield absorptions=\(shieldBlocks); special tiles on final boards=\(tileTurns)")
    print("outcomes:")
    for (k, n) in outcomes.sorted(by: { $0.key < $1.key }) { print("  \(k): \(n)") }
    print("actions:")
    for (k, n) in actionKinds.sorted(by: { $0.key < $1.key }) { print("  \(k): \(n)") }
    print("effects reported:")
    for (k, n) in effects.sorted(by: { $0.key < $1.key }) { print("  \(k): \(n)") }
    print("augments owned at end:")
    for (k, n) in picked.sorted(by: { $0.key < $1.key }) { print("  \(k): \(n)") }
    if violations.isEmpty {
        print("RESULT: OK — 0 invariant violations, 0 crashes")
        exit(0)
    } else {
        print("RESULT: FAIL — \(violations.count) violation(s)")
        for v in violations { print("  - \(v)") }
        exit(1)
    }

case "selfplay":
    let seed = UInt64(intOption("--seed", 1))
    let engine = ChessEngine(catalog: TestAugments.fuzzCatalog())
    let report = RandomGame.play(engine: engine, seed: seed, maxPlies: intOption("--max-plies", 200))
    let s = report.state
    for v in report.violations { print("VIOLATION: \(v)") }
    for e in s.log {
        switch e {
        case .action(let c, let a, let ms): print("\(c): \(a) (\(ms) ms)")
        case .timeout(let c): print("\(c): TIMEOUT")
        }
    }
    print(s.position.ascii)
    print("FEN: \(s.position.fen)")
    print("augments: white=\(s[player: .white].augments.map(\.id)) black=\(s[player: .black].augments.map(\.id))")
    print("outcome: \(s.outcome.map { "\($0)" } ?? "none")")

case "perft":
    let depth = intOption("--depth", 3)
    let fen = option("--fen") ?? Position.startFEN
    let engine = ChessEngine()
    do {
        let s = try engine.newMatch(.classic(fen: fen))
        if flag("--divide") {
            var total = 0
            for (m, n) in engine.perftDivide(s, depth: depth).sorted(by: { $0.0.uci < $1.0.uci }) {
                print("\(m.uci): \(n)")
                total += n
            }
            print("total: \(total)")
        } else {
            print("perft(\(depth)) = \(engine.perft(s, depth: depth))")
        }
    } catch {
        fail("\(error)")
    }

default:
    fail("unknown command \(command)")
}
