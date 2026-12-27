import XCTest
import ChessCore
@testable import AppCore

/// A folder with the files of one phone.
@MainActor
private struct Phone {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString)")
    var historyFile: URL { dir.appendingPathComponent("history.json") }
    var matchFile: URL { dir.appendingPathComponent("match.json") }
    var games: URL { dir.appendingPathComponent("games", isDirectory: true) }

    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    func store() -> AppStore { AppStore(fileURL: historyFile, games: games) }
    var gameFiles: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: games.path)) ?? []).sorted() }
    func remove() { try? FileManager.default.removeItem(at: dir) }
}

private func fileName(_ id: UUID) -> String { "\(id.uuidString).json" }

@MainActor
private func resigned() -> MatchController {
    let c = vsBot(rules: 3)
    c.resign()
    return c
}

@MainActor
final class GameArchiveTests: XCTestCase {
    func testAFinishedGameIsWrittenOnceAndComesBack() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let store = phone.store()
        let c = vsBot(fen: mateFEN, rules: 3)
        XCTAssertNil(c.recordIfFinished(into: store))
        XCTAssertEqual(phone.gameFiles, [], "nothing before the end")
        tapMove(c, "a1", "a8")
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        c.recordIfFinished(into: store)
        XCTAssertEqual(phone.gameFiles, [fileName(record.id)])
        XCTAssertEqual(record.id, c.setup.id)

        let again = phone.store()
        XCTAssertTrue(again.archive.has(record.id))
        XCTAssertNil(again.missingMoves(of: record))
        let game = try again.archive.file(for: record.id).read()
        XCTAssertEqual(game, c.archivedGame())
        XCTAssertEqual(game.format, 1)
        XCTAssertEqual(game.rulesNumber, 3)
        XCTAssertNil(game.online)
        let review = try ReviewGame(game, record: XCTUnwrap(again.matches.first))
        XCTAssertEqual(review.state(at: review.steps.count - 1), c.state)
        XCTAssertEqual(review.steps.map(\.text.text), ["Start", "Ra8#", "Checkmate"])
    }

    func testOnlyTheNewest200KeepTheirMoves() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let store = phone.store()
        try FileManager.default.createDirectory(at: phone.games, withIntermediateDirectories: true)
        // Not games of the archive, and one game without a record.
        let strangers = ["notes.txt", "backup.json", "\(UUID().uuidString.lowercased()).json", "\(UUID().uuidString).json.bak"]
        for name in strangers { try Data("x".utf8).write(to: phone.games.appendingPathComponent(name)) }
        let beside = phone.dir.appendingPathComponent(fileName(UUID()))
        try Data("x".utf8).write(to: beside)
        let orphan = UUID()
        try Data("x".utf8).write(to: phone.games.appendingPathComponent(fileName(orphan)))

        var ids: [UUID] = []
        for number in 1...GameArchive.limit + 3 {
            let c = resigned()
            c.recordIfFinished(into: store)
            ids.append(c.setup.id)
            if number == 1 { XCTAssertFalse(store.archive.has(orphan)) }
            if number == GameArchive.limit { XCTAssertTrue(ids.allSatisfy(store.archive.has), "all 200 are there") }
        }
        XCTAssertEqual(store.matches.count, GameArchive.limit + 3, "every result stays")
        XCTAssertEqual(Set(phone.gameFiles), Set(ids.dropFirst(3).map(fileName) + strangers))
        XCTAssertTrue(FileManager.default.fileExists(atPath: beside.path))
        XCTAssertEqual(store.missingMoves(of: try XCTUnwrap(store.matches.last)), .tooOld)
        XCTAssertNil(store.missingMoves(of: try XCTUnwrap(store.matches.first)))
    }

    func testAFailedWriteStillGivesARecord() throws {
        let phone = try Phone()
        defer { phone.remove() }
        // A file stands where the folder should be.
        try Data("x".utf8).write(to: phone.games)
        let store = phone.store()
        let c = resigned()
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertTrue(c.recordIsOnDisk)
        XCTAssertEqual(phone.store().matches.map(\.id), [record.id])
        XCTAssertEqual(store.missingMoves(of: record), .notKept)
        XCTAssertThrowsError(try store.archive.file(for: record.id).read()) { XCTAssertEqual($0 as? ReviewProblem, .notKept) }
        XCTAssertEqual(try Data(contentsOf: phone.games), Data("x".utf8))
    }

    func testAFailedRecordDeletesNothing() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let missing = phone.dir.appendingPathComponent("later")
        let store = AppStore(fileURL: missing.appendingPathComponent("history.json"), games: phone.games)
        let older = UUID(), c = resigned()
        store.archive.save(c.archivedGame(), id: older)
        c.recordIfFinished(into: store)
        XCTAssertFalse(c.recordIsOnDisk)
        XCTAssertEqual(Set(phone.gameFiles), [fileName(older), fileName(c.setup.id)])
    }

    /// Killed between the two files: the next launch records the match once, with its moves.
    func testKilledBetweenTheMovesAndTheRecord() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let c = resigned()
        try JSONEncoder().encode(c.savedMatch()).write(to: phone.matchFile)
        phone.store().archive.save(c.archivedGame(), id: c.setup.id)
        for _ in 0..<2 {
            let store = phone.store()
            _ = SavedMatchStore(fileURL: phone.matchFile, history: store)
            XCTAssertEqual(store.matches.map(\.id), [c.setup.id])
            XCTAssertEqual(phone.gameFiles, [fileName(c.setup.id)])
        }
    }

    /// A history this version cannot read is set aside; the moves of its games must outlive that.
    func testGamesOfAnUnreadableHistoryAreKept() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let first = resigned()
        first.recordIfFinished(into: phone.store())
        try Data("not a history".utf8).write(to: phone.historyFile)
        for _ in 0..<2 { resigned().recordIfFinished(into: phone.store()) }
        XCTAssertEqual(phone.gameFiles.count, 3)
        XCTAssertTrue(phone.gameFiles.contains(fileName(first.setup.id)))
    }

    func testFilesThatCannotBeShown() async throws {
        let phone = try Phone()
        defer { phone.remove() }
        let store = phone.store()
        let c = resigned()
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        let file = store.archive.file(for: record.id), url = phone.games.appendingPathComponent(fileName(record.id))
        let good = try Data(contentsOf: url)
        func problem(_ data: Data) async throws -> ReviewProblem? {
            try data.write(to: url)
            guard case .failure(let problem) = await ReviewGame.load(file, record: record) else { return nil }
            return problem
        }
        func changed(_ change: (inout [String: Any]) -> Void) throws -> Data {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any])
            change(&json)
            return try JSONSerialization.data(withJSONObject: json)
        }
        let none = try await problem(good)
        XCTAssertNil(none)
        for data in [Data(), Data("{}".utf8), good.prefix(good.count / 2), try changed { $0["log"] = nil }] {
            let found = try await problem(data)
            XCTAssertEqual(found, .unreadable)
        }
        for data in [try changed { $0["rulesNumber"] = 999 }, try changed { $0["format"] = 2; $0["log"] = "new shape" }] {
            let found = try await problem(data)
            XCTAssertEqual(found, .unknownRules)
        }
        try FileManager.default.removeItem(at: url)
        guard case .failure(.notKept) = await ReviewGame.load(file, record: record) else { return XCTFail("no file") }
        for problem in [ReviewProblem.notKept, .tooOld, .unreadable, .unknownRules] { XCTAssertFalse(problem.message.isEmpty) }
    }

    func testWithoutAFolderTheMovesStayInMemory() async throws {
        let store = AppStore(fileURL: nil)
        let c = resigned()
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertTrue(store.archive.has(record.id))
        guard case .success(let game) = await ReviewGame.load(store.archive.file(for: record.id), record: record) else {
            return XCTFail("no game")
        }
        XCTAssertEqual(game.steps.last?.text.text, "White resigned")
        XCTAssertFalse(AppStore(fileURL: nil).archive.has(record.id))
    }

    // MARK: Files of earlier versions. Never write these again: they stand for what is on phones.

    func testGamesOfEarlierVersionsStillOpen() throws {
        for (rules, steps, fen) in [(2, 45, "rnb2k1r/4q1pp/2Bp3n/1ppQ4/p1P2BP1/7P/P3PP1R/RN2bK2 w - - 2 21"),
                                    (3, 45, "rnbn1kr1/ppp5/7p/3p2p1/4PBPP/bP3N2/P1P2P2/qN1B1KR1 w - - 1 21")] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures/game-1-rules\(rules).json")
            let game = try GameArchive.File.disk(url).read()
            XCTAssertEqual(game.rulesNumber, rules)
            let review = try ReviewGame(game, record: makeRecord(.moveLimit))
            XCTAssertFalse(review.isCut)
            XCTAssertEqual(review.engine.catalog.ids, AugmentCatalog.forRules(rules)?.ids)
            XCTAssertEqual(review.steps.count, steps)
            XCTAssertEqual(review.state(at: steps - 1).position.fen, fen)
        }
    }
}
