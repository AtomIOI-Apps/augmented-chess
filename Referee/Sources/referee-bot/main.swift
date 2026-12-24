// The robot player. Exit code 0 only if every match it wanted ended and the fingerprints always
// matched; 1 otherwise, 2 for bad arguments.

import ChessCore
import Foundation
import RefereeKit

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

let usage = """
    usage: referee-bot --url ws://127.0.0.1:8787/v1/match (--create [SECONDS+INCREMENT] | --join CODE)
           [--delay MS] [--drop-chance 0..1] [--seed N] [--games N] [--accept-rematch] [--name TEXT]
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n" + usage + "\n").utf8))
    exit(2)
}

var url: String?
var entry: RobotOptions.Entry?
var delay = 100
var dropChance = 0.0
var seed = UInt64.random(in: .min ... .max)
var games = 1
var acceptRematch = false
var name = "Robot"

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func value(of flag: String) -> String {
    guard !arguments.isEmpty else { fail("\(flag) needs a value") }
    return arguments.removeFirst()
}

while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    switch flag {
    case "--url": url = value(of: flag)
    case "--create":
        var clock = ClockConfig()
        if let text = arguments.first, !text.hasPrefix("--") {
            arguments.removeFirst()
            let parts = text.split(separator: "+").map { Int($0) }
            guard parts.count == 2, let initial = parts[0], let increment = parts[1], (1...86_400).contains(initial),
                (0...600).contains(increment)
            else { fail("the clock is SECONDS+INCREMENT, e.g. 300+3") }
            clock = ClockConfig(initialMs: initial * 1_000, incrementMs: increment * 1_000)
        }
        entry = .create(clock)
    case "--join": entry = .join(code: value(of: flag))
    case "--delay":
        guard let ms = Int(value(of: flag)), ms >= 0 else { fail("bad --delay") }
        delay = ms
    case "--drop-chance":
        guard let p = Double(value(of: flag)), (0...1).contains(p) else { fail("bad --drop-chance") }
        dropChance = p
    case "--seed":
        guard let number = UInt64(value(of: flag)) else { fail("bad --seed") }
        seed = number
    case "--games":
        guard let count = Int(value(of: flag)), count > 0 else { fail("bad --games") }
        games = count
    case "--accept-rematch": acceptRematch = true
    case "--name": name = value(of: flag)
    case "--help", "-h":
        print(usage)
        exit(0)
    default: fail("unknown option \(flag)")
    }
}
guard let url, let entry else { fail("--url and one of --create or --join are needed") }

var options = RobotOptions(url: url, entry: entry)
options.delayMs = delay
options.dropChance = dropChance
options.seed = seed
options.games = games
options.acceptRematch = acceptRematch
options.name = name

let robot = Robot(options: options) { code in
    print("code \(code)")
    fflush(nil)
}
let report = await robot.run()
let finals = report.finals.sorted { $0.key < $1.key }.map { "\($0.key):\(String($0.value, radix: 16))" }
print(
    "done: games \(report.games)/\(report.wanted), mismatches \(report.mismatches), drops \(report.drops), "
        + "reconnects \(report.reconnects), refusals \(report.refusals)"
        + (report.failure.map { ", failed: \($0)" } ?? ""))
print("finals \(finals.joined(separator: " "))")
exit(report.succeeded ? 0 : 1)
