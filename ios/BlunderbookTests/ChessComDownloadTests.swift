//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.


import XCTest
@testable import Blunderbook

final class ChessComDownloadTests: XCTestCase {
    private var database: SQLiteDatabase!
    private var players: PlayerRepository!
    private var games: GameRepository!
    private var archives: ArchiveRepository!
    private var sync: ArchiveSyncService!
    private var directory: URL!
    private var session: URLSession!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try SQLiteDatabase(path: ":memory:")
        try Schema.migrate(database)
        players = PlayerRepository(database: database)
        games = GameRepository(database: database)
        archives = ArchiveRepository(database: database)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeChessCom.self]
        session = URLSession(configuration: configuration)
        sync = ArchiveSyncService(client: ChessComClient(session: session, retryDelays: [0.01]),
                                  lichess: LichessClient(session: session),
                                  players: players, games: games, archives: archives)
        FakeChessCom.reset()
    }

    override func tearDownWithError() throws { FakeChessCom.reset() }

    private func follow() throws -> TrackedPlayer {
        let player = TrackedPlayer(username: "alice", displayUsername: "Alice")
        try players.save(player)
        return player
    }

    private func refresh(_ player: TrackedPlayer) async -> RefreshOutcome {
        FakeChessCom.requests = []
        return await sync.refresh(player: player, scope: .allDownloaded) { _ in }
    }

    /// The months whose game is stored.
    private func stored(_ player: TrackedPlayer) throws -> [String] {
        try database.query("SELECT game_key AS value FROM player_games WHERE player_id = ? ORDER BY game_key;",
                           [player.id.sqlValue]).compactMap { $0.string("value") }
    }

    // MARK: Months the site answers "not found" for

    func testAMissingMonthNeverHidesTheOlderOnes() async throws {
        let months = ["2025/01", "2025/02", "2025/03", "2025/04", "2025/05"]
        for (name, missing, code) in [("in the middle", ["2025/03"], 404),
                                      ("several in a row", ["2025/02", "2025/03", "2025/04"], 404),
                                      ("the oldest", ["2025/01"], 404), ("gone", ["2025/03"], 410)] {
            FakeChessCom.reset()
            FakeChessCom.months = months
            for month in missing { FakeChessCom.answers[month] = code }
            let player = TrackedPlayer(username: "alice", displayUsername: "Alice")
            try players.save(player)
            let outcome = await refresh(player)
            XCTAssertNil(outcome.error, name)
            XCTAssertEqual(outcome.status, .upToDate, name)
            XCTAssertTrue(outcome.boundedScopeComplete, name)
            XCTAssertEqual(outcome.missingMonths, missing.count, name)
            XCTAssertEqual(try stored(player), months.filter { !missing.contains($0) }, name)
            XCTAssertEqual(FakeChessCom.mostAtOnce, 1, "one request at a time")

            // Mended later, the month arrives; the months already in are left alone.
            FakeChessCom.answers = [:]
            let later = await refresh(player)
            XCTAssertNil(later.error, name)
            XCTAssertEqual(try stored(player), months, name)
            XCTAssertEqual(Set(FakeChessCom.requests), Set(missing), name)
            try players.delete(id: player.id)
        }
    }

    /// What earlier versions left behind: the newer months in, the refresh failed at the gap.
    func testAnImportThatStoppedAtAGapGoesOnAtTheNextRefresh() async throws {
        FakeChessCom.months = ["2025/01", "2025/02", "2025/03", "2025/04"]
        FakeChessCom.answers = ["2025/02": 500]
        var player = try follow()
        let stopped = await refresh(player)
        XCTAssertNotNil(stopped.error)
        XCTAssertEqual(try stored(player), ["2025/03", "2025/04"])
        player.status = .failed
        try players.save(player)

        FakeChessCom.answers = ["2025/02": 404]
        let outcome = await refresh(player)
        XCTAssertNil(outcome.error)
        XCTAssertEqual(try stored(player), ["2025/01", "2025/03", "2025/04"])
        XCTAssertEqual(FakeChessCom.requests, ["2025/02", "2025/01"], "what is in is not asked for again")
    }

    func testARealFailureStopsAndIsNeverSkipped() async throws {
        for (code, error) in [(500, ProviderError.serverError(500)), (503, .serverError(503)), (403, .serverError(403)),
                              (429, .rateLimited(retryAfter: 60)), (FakeChessCom.offline, .offline)] {
            FakeChessCom.reset()
            FakeChessCom.months = ["2025/01", "2025/02", "2025/03"]
            FakeChessCom.answers = ["2025/02": code]
            let service = ArchiveSyncService(client: ChessComClient(session: session, retryDelays: [0.01]),
                                             lichess: LichessClient(session: session),
                                             players: players, games: games, archives: archives)
            let player = try follow()
            let outcome = await service.refresh(player: player, scope: .allDownloaded) { _ in }
            XCTAssertEqual(outcome.error, error, "\(code)")
            XCTAssertFalse(outcome.boundedScopeComplete, "\(code)")
            XCTAssertEqual(try stored(player), ["2025/03"], "\(code)")
            XCTAssertFalse(FakeChessCom.requests.contains("2025/01"), "\(code) stops there")
            XCTAssertNil(try archives.record(playerID: player.id, year: 2025, month: 2), "\(code) is not taken for an empty month")

            FakeChessCom.answers = [:]
            let next = await refresh(player)
            // The service that was rate limited keeps its pause; this one was not.
            XCTAssertNil(next.error, "\(code)")
            XCTAssertEqual(try stored(player), ["2025/01", "2025/02", "2025/03"], "\(code) is made up for")
            try players.delete(id: player.id)
        }
    }

    func testWithoutTheNewestMonthTheOlderOnesArriveAndItIsNotUpToDate() async throws {
        FakeChessCom.months = ["2025/01", "2025/02", "2025/03", "2025/04"]
        for missing in [["2025/04"], ["2025/03", "2025/04"]] {
            for month in missing { FakeChessCom.answers[month] = 404 }
            let player = try follow()
            let outcome = await refresh(player)
            XCTAssertEqual(outcome.error, .newestGamesUnavailable)
            XCTAssertEqual(outcome.newGames, 4 - missing.count, "so the message must not say nothing changed")
            XCTAssertNotEqual(outcome.status, .upToDate)
            XCTAssertFalse(outcome.boundedScopeComplete)
            XCTAssertEqual(try stored(player), FakeChessCom.months.filter { !missing.contains($0) })
            XCTAssertEqual(outcome.windowCount, 4 - missing.count, "what arrived is there to use")

            FakeChessCom.answers = [:]
            let mended = await refresh(player)
            XCTAssertNil(mended.error)
            XCTAssertEqual(mended.status, .upToDate)
            XCTAssertEqual(try stored(player), FakeChessCom.months)
            try players.delete(id: player.id)
        }
    }

    func testWithNoMonthToReadTheFailureIsSaid() async throws {
        FakeChessCom.months = ["2025/01", "2025/02"]
        FakeChessCom.answers = ["2025/01": 404, "2025/02": 404]
        let outcome = await refresh(try follow())
        XCTAssertEqual(outcome.error, .archiveUnavailable)
        XCTAssertFalse(outcome.boundedScopeComplete)
    }

    // MARK: Interrupted by another player, or by being removed

    @MainActor
    private func model() throws -> AppModel {
        AppModel(directory: directory, session: session)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    @MainActor
    func testAPlayerRemovedDuringTheirDownloadStaysRemoved() async throws {
        let model = try model()
        FakeChessCom.months = ["2025/01", "2025/02", "2025/03"]
        FakeChessCom.held = ["2025/02"]
        let alice = TrackedPlayer(username: "alice", displayUsername: "Alice")
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        try model.players.save(alice)
        try model.players.save(bob)
        model.reloadPlayers()
        model.selectedPlayerID = alice.id
        let download = Task { await model.refreshSelectedPlayer() }
        try await waitUntil { FakeChessCom.requests.contains("2025/02") }
        XCTAssertEqual(try model.games.totalGameCount(playerID: alice.id), 1)

        try model.removePlayer(alice)
        XCTAssertEqual(model.trackedPlayers.map(\.id), [bob.id])
        await download.value
        XCTAssertFalse(model.refreshQueue.includes(alice.id), "stopped, and not taken up again")
        FakeChessCom.held = []
        // Another player's download is not held up by it.
        await model.refreshSelectedPlayer()
        XCTAssertNil(model.refreshError)
        XCTAssertEqual(try model.players.all().map(\.id), [bob.id], "nothing brings the player back")
        XCTAssertEqual(try model.games.totalGameCount(playerID: bob.id), 3)
        XCTAssertEqual(try model.games.totalGameCount(playerID: alice.id), 0)
        XCTAssertEqual(try model.database.queryOne("SELECT COUNT(*) AS n FROM games WHERE game_key NOT IN (SELECT game_key FROM player_games);")?.int("n"), 0)
        XCTAssertEqual(try model.database.queryOne("SELECT COUNT(*) AS n FROM archives WHERE player_id = ?;", [alice.id.sqlValue])?.int("n"), 0)
    }

    @MainActor
    func testAPlayerRemovedWhileWaitingIsNotDownloaded() async throws {
        let model = try model()
        FakeChessCom.months = ["2025/01", "2025/02"]
        FakeChessCom.held = ["2025/02"]
        let alice = TrackedPlayer(username: "alice", displayUsername: "Alice")
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        try model.players.save(alice)
        try model.players.save(bob)
        model.reloadPlayers()
        model.selectedPlayerID = alice.id
        let first = Task { await model.refreshSelectedPlayer() }
        try await waitUntil { FakeChessCom.requests.contains("2025/02") }
        // Bob takes over; Alice waits, and is removed.
        model.selectedPlayerID = bob.id
        let second = Task { await model.refreshSelectedPlayer() }
        try await waitUntil { model.refreshQueue.current == bob.id }
        try model.removePlayer(alice)
        await first.value
        FakeChessCom.release()
        await second.value
        XCTAssertNil(model.refreshQueue.current)
        XCTAssertEqual(try model.players.all().map(\.id), [bob.id])
        XCTAssertEqual(try model.games.totalGameCount(playerID: bob.id), 2)
    }

    /// Closed while Bob's games were downloading and Alice's waited, unfinished.
    @MainActor
    func testReopenedTheAppGoesOnWithEveryUnfinishedDownload() async throws {
        let closed = try model()
        FakeChessCom.months = ["2025/01", "2025/02", "2025/03"]
        FakeChessCom.held = ["2025/02"]
        let alice = TrackedPlayer(username: "alice", displayUsername: "Alice")
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        var carol = TrackedPlayer(username: "carol", displayUsername: "Carol")
        carol.status = .offline
        var dave = TrackedPlayer(username: "dave", displayUsername: "Dave")
        dave.status = .upToDate
        dave.lastSuccessfulRefresh = Date()
        for player in [alice, bob, carol, dave] { try closed.players.save(player) }
        closed.reloadPlayers()
        closed.selectedPlayerID = alice.id
        let first = Task { await closed.refreshSelectedPlayer() }
        try await waitUntil { FakeChessCom.asked.contains("alice/2025/02") }
        closed.selectedPlayerID = bob.id
        closed.persistSelection()
        let second = Task { await closed.refreshSelectedPlayer() }
        try await waitUntil { FakeChessCom.asked.contains("bob/2025/02") }
        XCTAssertEqual(closed.trackedPlayers.filter { $0.status == .downloading }.count, 2)

        // The first model never hears back: it stands for the app that was closed.
        FakeChessCom.held = []
        FakeChessCom.asked = []
        let reopened = try model()
        XCTAssertEqual(reopened.selectedPlayerID, bob.id)
        XCTAssertFalse(reopened.trackedPlayers.contains { $0.status == .downloading }, "nothing runs yet")
        reopened.resumeDownloads()
        try await waitUntil { reopened.refreshQueue.current == nil }
        XCTAssertEqual(FakeChessCom.asked.first, "bob/2025/02", "the player on screen first")
        XCTAssertEqual(Set(FakeChessCom.asked.dropFirst(2)), ["alice/2025/02", "alice/2025/01",
                                                               "carol/2025/03", "carol/2025/02", "carol/2025/01"])
        for player in [alice, bob, carol] {
            XCTAssertEqual(try reopened.games.totalGameCount(playerID: player.id), 3, player.username)
        }
        XCTAssertEqual(reopened.trackedPlayers.map(\.status), Array(repeating: .upToDate, count: 4))
        // With everything in, only the player on screen is checked.
        FakeChessCom.asked = []
        reopened.resumeDownloads()
        XCTAssertTrue(reopened.refreshQueue.waiting.isEmpty)
        try await waitUntil { reopened.refreshQueue.current == nil }

        for player in [alice, bob] { try closed.removePlayer(player) }
        await first.value
        await second.value
    }

    /// Neither player is on screen, and both had their games before.
    @MainActor
    func testAFailedUpdateIsTriedAgainWhenTheAppComesBack() async throws {
        let model = try model()
        FakeChessCom.months = ["2025/01", "2025/02"]
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        try model.players.save(bob)
        for (name, status) in [("alice", PlayerSyncStatus.offline), ("carol", .rateLimited), ("dave", .failed), ("erin", .upToDate)] {
            var player = TrackedPlayer(username: name, displayUsername: name)
            player.status = status
            player.lastSuccessfulRefresh = Date(timeIntervalSinceNow: -86_400)
            try model.players.save(player)
        }
        model.selectedPlayerID = bob.id
        model.reloadPlayers()
        model.resumeDownloads()
        try await waitUntil { model.refreshQueue.current == nil }
        XCTAssertEqual(FakeChessCom.asked.first, "bob/2025/02")
        XCTAssertEqual(Set(FakeChessCom.asked.map { $0.prefix(while: { $0 != "/" }) }), ["bob", "alice", "carol", "dave"])
        XCTAssertEqual(FakeChessCom.mostAtOnce, 1, "one at a time")
        XCTAssertEqual(Set(model.trackedPlayers.map(\.status)), [.upToDate])
    }

    @MainActor
    func testARateLimitPauseOutlivesTheApp() async throws {
        let first = try model()
        FakeChessCom.months = ["2025/01", "2025/02"]
        FakeChessCom.answers = ["2025/02": 429]
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        var alice = TrackedPlayer(username: "alice", displayUsername: "Alice")
        alice.status = .offline
        alice.lastSuccessfulRefresh = Date()
        for player in [bob, alice] { try first.players.save(player) }
        first.selectedPlayerID = bob.id
        first.reloadPlayers()
        first.persistSelection()
        first.resumeDownloads()
        try await waitUntil { first.refreshQueue.current == nil }
        XCTAssertEqual(FakeChessCom.asked, ["bob/2025/02"], "the site is left alone for the next player too")

        FakeChessCom.answers = [:]
        FakeChessCom.served = 0
        let reopened = try model()
        reopened.resumeDownloads()
        try await waitUntil { reopened.refreshQueue.current == nil }
        XCTAssertEqual(FakeChessCom.served, 0, "not one request during the pause")
        XCTAssertEqual(reopened.trackedPlayers.map(\.status), [.rateLimited, .rateLimited])
        guard case .rateLimited? = reopened.refreshError else { return XCTFail("it says why") }

        reopened.preferences.set(PreferenceKey.requestsPausedUntil(.chessCom), String(Date().timeIntervalSince1970 - 1))
        reopened.resumeDownloads()
        try await waitUntil { reopened.refreshQueue.current == nil }
        XCTAssertEqual(reopened.trackedPlayers.map(\.status), [.upToDate, .upToDate])
    }

    /// The whole way through: a download that makes way for another player's ends up complete.
    @MainActor
    func testAnInterruptedPlayersGamesAllArrive() async throws {
        let model = try model()
        FakeChessCom.months = ["2025/01", "2025/02", "2025/03"]
        FakeChessCom.held = ["2025/02"]
        let alice = TrackedPlayer(username: "alice", displayUsername: "Alice")
        let bob = TrackedPlayer(username: "bob", displayUsername: "Bob")
        try model.players.save(alice)
        try model.players.save(bob)
        model.reloadPlayers()
        model.selectedPlayerID = alice.id
        let first = Task { await model.refreshSelectedPlayer() }
        try await waitUntil { FakeChessCom.requests.contains("2025/02") }
        FakeChessCom.held = []
        model.selectedPlayerID = bob.id
        await model.refreshSelectedPlayer()
        XCTAssertEqual(try model.games.totalGameCount(playerID: bob.id), 3)
        await first.value
        try await waitUntil { model.refreshQueue.current == nil }
        XCTAssertEqual(try model.games.totalGameCount(playerID: alice.id), 3)
        model.selectedPlayerID = alice.id
        XCTAssertNil(model.refreshError, "making way is no failure")
        XCTAssertEqual(model.trackedPlayers.map(\.status), [.upToDate, .upToDate])
    }
}

// MARK: - A fake Chess.com

/// Serves any player with one game a month, and answers what a test asks for some months.
private final class FakeChessCom: URLProtocol {
    static let offline = -1
    private static let lock = NSLock()
    static var months: [String] = []
    /// A status code, or `offline`, for a month.
    static var answers: [String: Int] = [:]
    /// Months that get no answer until released, or until the app gives up on them.
    static var held: Set<String> = []
    /// The months asked for, in order.
    static var requests: [String] = []
    /// The same with the player: "alice/2025/01".
    static var asked: [String] = []
    static var mostAtOnce = 0
    /// Every request, whatever it asked for.
    static var served = 0
    private static var open = 0
    private static var waiting: [FakeChessCom] = []

    private var month = ""
    private var isOpen = false

    static func reset() {
        months = []; answers = [:]; held = []; requests = []; asked = []; mostAtOnce = 0; served = 0
        lock.withLock { open = 0; waiting = [] }
    }

    static func release() {
        held = []
        let all = lock.withLock { let all = waiting; waiting = []; return all }
        for request in all { request.answerMonth() }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.chess.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self.served += 1; Self.open += 1; Self.mostAtOnce = max(Self.mostAtOnce, Self.open); isOpen = true }
        let parts = request.url!.path.split(separator: "/").map(String.init)
        if parts.count == 3 { return respond(200, ["username": parts[2]]) }
        if parts.last == "archives" {
            return respond(200, ["archives": Self.months.map { "https://api.chess.com/pub/player/\(parts[2])/games/\($0)" }])
        }
        month = parts.suffix(2).joined(separator: "/")
        Self.requests.append(month)
        Self.asked.append("\(parts[2])/\(month)")
        if Self.held.contains(month) {
            Self.lock.withLock { Self.waiting.append(self) }
        } else {
            answerMonth()
        }
    }

    override func stopLoading() { close() }

    private func close() {
        Self.lock.withLock {
            if isOpen { Self.open -= 1; isOpen = false }
            Self.waiting.removeAll { $0 === self }
        }
    }

    private func answerMonth() {
        let code = Self.answers[month] ?? 200
        if code == Self.offline {
            close()
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let player = request.url!.path.split(separator: "/")[2]
        let year = Int(month.prefix(4))!, number = Int(month.suffix(2))!
        let end = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: number, day: 15).date!
        // The real site's words for a month it cannot find.
        respond(code, code == 200
            ? ["games": [["url": "https://www.chess.com/game/live/\(month)", "uuid": month, "pgn": "[Event \"t\"]\n\n1. e4 e5 1-0\n",
                          "end_time": Int(end.timeIntervalSince1970), "time_class": "rapid", "time_control": "600",
                          "rules": "chess", "rated": true,
                          "white": ["username": String(player), "rating": 1500, "result": "win"],
                          "black": ["username": "zed", "rating": 1500, "result": "resigned"]] as [String: Any]]]
            : ["code": 0, "message": "An internal error has occurred."])
    }

    private func respond(_ status: Int, _ body: [String: Any]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        close()
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}
