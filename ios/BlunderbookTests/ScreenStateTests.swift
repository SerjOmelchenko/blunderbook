//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import SwiftUI
import XCTest
@testable import Blunderbook

/// What screens show when something changes under them: a route replaced by a widget's, a list
/// still being filled, the device they run on.
@MainActor
final class ScreenStateTests: XCTestCase {
    /// Stands for a drill or a game: it takes its value once, into state, as they do.
    private struct Probe: View {
        @State private var held: String
        let seen: (String) -> Void

        init(_ value: String, seen: @escaping (String) -> Void) {
            _held = State(initialValue: value)
            self.seen = seen
        }

        var body: some View { Text(held).onAppear { seen(held) } }
    }

    @Observable
    final class Stack { var path: [Route] = [] }

    private struct Host: View {
        @Bindable var stack: Stack
        let seen: (String) -> Void

        var body: some View {
            NavigationStack(path: $stack.path) {
                Text("Root").navigationDestination(for: Route.self) { route in
                    RoutedScreen(route: route) { Probe(Self.name(route), seen: seen) }
                }
            }
        }

        static func name(_ route: Route) -> String {
            switch route {
            case .game(let key, _): return key
            case .mistakeDrill(let mistake): return "\(mistake.gameKey)#\(mistake.ply)"
            default: return route.screenName
            }
        }
    }

    private func mistake(_ game: String) -> MistakeOccurrence {
        MistakeOccurrence(gameKey: game, ply: 3, san: "e4", moveNumberLabel: "2.", severity: .mistake,
                          phase: .opening, explanation: "", opponent: "bob", endTime: Date(timeIntervalSince1970: 0),
                          color: .white)
    }

    /// With a drill or a game open, a widget's link replaces the route in the same place.
    func testAReplacedRouteShowsItsOwnScreen() async throws {
        for (open, next) in [(Route.mistakeDrill(mistake("old")), Route.mistakeDrill(mistake("new"))),
                             (.game(gameKey: "old", ply: nil), .game(gameKey: "new", ply: nil))] {
            let stack = Stack()
            var seen: [String] = []
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Host(stack: stack) { seen.append($0) })
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            stack.path = [open]
            try await waitUntil { seen.last == Host.name(open) }
            stack.path = [next]
            try await waitUntil { seen.last == Host.name(next) }
            XCTAssertEqual(seen, [Host.name(open), Host.name(next)])
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<60 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    func testAnEmptyListSaysGamesAreArrivingDuringTheFirstDownload() {
        var player = TrackedPlayer(username: "bob", displayUsername: "Bob")
        player.status = .downloading
        XCTAssertEqual(GamesEmptyReason(savedOnly: false, player: player, isRefreshing: true), .stillDownloading)
        XCTAssertEqual(GamesEmptyReason(savedOnly: true, player: player, isRefreshing: true), .nothingAnalysed)
        player.lastSuccessfulRefresh = Date()
        XCTAssertEqual(GamesEmptyReason(savedOnly: false, player: player, isRefreshing: true), .noMatch,
                       "a later check for new games is no reason to wait")
        player.status = .offline
        XCTAssertEqual(GamesEmptyReason(savedOnly: false, player: player, isRefreshing: false), .offline)
    }

    /// A second player chosen while the first one's games download: theirs download at once, so
    /// "arriving" is true, and the first one's go on afterwards.
    @MainActor
    func testAPlayerChosenDuringADownloadTakesOver() async throws {
        let first = TrackedPlayer(username: "first", displayUsername: "First")
        let second = TrackedPlayer(username: "second", displayUsername: "Second")
        let names = [first.id: "first", second.id: "second"]
        var onScreen = first
        var log: [String] = []
        var finished: Set<UUID> = []
        let queue = RefreshQueue(preferred: { onScreen.id }) { id in
            log.append("start \(names[id]!)")
            while !finished.contains(id), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            log.append((finished.contains(id) ? "end " : "stop ") + names[id]!)
            return finished.contains(id)
        }
        func reason() -> GamesEmptyReason {
            GamesEmptyReason(savedOnly: false, player: onScreen, isRefreshing: queue.includes(onScreen.id))
        }
        var firstReturned = false
        let one = Task { await queue.refresh(first.id); firstReturned = true }
        try await waitUntil { log == ["start first"] }
        XCTAssertEqual(reason(), .stillDownloading)

        onScreen = second
        let two = Task { await queue.refresh(second.id) }
        // Whoever waited for the first one is let go at once, not when it is all in.
        await one.value
        XCTAssertTrue(firstReturned)
        XCTAssertTrue(queue.includes(first.id), "its download still goes on later")
        try await waitUntil { log.count == 3 }
        XCTAssertEqual(log, ["start first", "stop first", "start second"])
        XCTAssertEqual(queue.current, second.id)
        XCTAssertEqual(reason(), .stillDownloading)
        // Asked for again, by another screen: joined, not started twice.
        var joined = false
        let again = Task { joined = true; await queue.refresh(second.id) }
        try await waitUntil { joined }
        finished.insert(second.id)
        await two.value
        await again.value
        XCTAssertEqual(reason(), .noMatch)

        try await waitUntil { queue.current == first.id }
        finished.insert(first.id)
        try await waitUntil { queue.current == nil }
        XCTAssertEqual(log, ["start first", "stop first", "start second", "end second", "start first", "end first"])
        XCTAssertNil(queue.current)
        XCTAssertEqual(queue.waiting, [])
    }

    /// A refresh of a player who is not on screen interrupts nobody.
    @MainActor
    func testOnlyThePlayerOnScreenTakesOver() async throws {
        let first = UUID(), other = UUID()
        var log: [UUID] = [], finished = false
        let queue = RefreshQueue(preferred: { first }) { id in
            log.append(id)
            while !finished, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return finished
        }
        let one = Task { await queue.refresh(first) }
        try await waitUntil { queue.current == first }
        let two = Task { await queue.refresh(other) }
        try await waitUntil { queue.waiting == [other] }
        finished = true
        await one.value
        await two.value
        XCTAssertEqual(log, [first, other])
    }

    /// A caller resumed twice would crash the test, and one never resumed would hang it.
    @MainActor
    func testACancelledCallerIsLetGoAndTheDownloadGoesOn() async throws {
        let player = UUID()
        var finished = false, stopped = false, returned = 0
        let queue = RefreshQueue(preferred: { player }) { _ in
            while !finished, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            stopped = Task.isCancelled
            return finished
        }
        let calls = (0..<3).map { _ in Task { await queue.refresh(player); returned += 1 } }
        try await waitUntil { queue.current == player }
        calls[0].cancel()
        await calls[0].value
        XCTAssertEqual(returned, 1, "the others still wait")
        XCTAssertEqual(queue.current, player)
        // Cancelled before it began to wait, and cancelled as the games come in.
        let late = Task { await queue.refresh(player) }
        late.cancel()
        await late.value
        finished = true
        calls[1].cancel()
        for call in calls { await call.value }
        XCTAssertEqual(returned, 3)
        XCTAssertFalse(stopped)
        try await waitUntil { queue.current == nil }
        calls[1].cancel()
    }

    /// Let go by the player who goes first, then cancelled: resumed once.
    @MainActor
    func testACallerLetGoForAnotherPlayerCanStillBeCancelled() async throws {
        let first = UUID(), second = UUID()
        var onScreen = first, finished = false, log: [UUID] = []
        let queue = RefreshQueue(preferred: { onScreen }) { id in
            log.append(id)
            while !finished, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return finished
        }
        let one = Task { await queue.refresh(first) }
        try await waitUntil { queue.current == first }
        onScreen = second
        let two = Task { await queue.refresh(second) }
        try await waitUntil { queue.waiting.contains(second) || queue.current == second }
        one.cancel()
        await one.value
        // Back to the first one while the second runs: the second's caller is let go too.
        try await waitUntil { log.count == 2 }
        onScreen = first
        let back = Task { await queue.refresh(first) }
        await two.value
        try await waitUntil { log.count == 3 }
        finished = true
        await back.value
        try await waitUntil { queue.current == nil }
        XCTAssertEqual(log, [first, second, first, second])
    }

    func testTheDeviceIsCalledByItsName() {
        XCTAssertEqual(DeviceName.name(for: .pad), "iPad")
        XCTAssertEqual(DeviceName.name(for: .phone), "iPhone")
        for hint in [FirstRunTips.RowHint.analyse, .onDevice, .rings] {
            XCTAssertFalse(hint.text.localizedCaseInsensitiveContains("your phone"))
        }
    }
}
