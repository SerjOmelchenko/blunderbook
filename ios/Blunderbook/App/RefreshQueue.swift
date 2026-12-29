//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import Foundation
import Observation

/// Whose games are downloading and whose come next. One player at a time: both sites ask an app
/// to send one request at a time. The player on screen goes first: chosen during another's
/// download they take over, since a whole history can take many minutes, and the other's
/// download goes on afterwards from where it stopped.
@MainActor
@Observable
final class RefreshQueue {
    /// The player whose games are downloading.
    private(set) var current: UUID?
    /// Players still to download, or to go on with, in the order they were asked for.
    private(set) var waiting: [UUID] = []

    /// Downloads one player's games. Returns false when it was cancelled before the end.
    @ObservationIgnored private let download: (UUID) async -> Bool
    /// The player on screen.
    @ObservationIgnored private let preferred: () -> UUID?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var callers: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    init(preferred: @escaping () -> UUID?, download: @escaping (UUID) async -> Bool) {
        self.preferred = preferred
        self.download = download
    }

    func includes(_ player: UUID) -> Bool { current == player || waiting.contains(player) }

    /// Returns once `player`'s games are in. Asking again meanwhile joins that download.
    func refresh(_ player: UUID) async {
        add(player)
        await withCheckedContinuation { callers[player, default: []].append($0) }
    }

    /// Takes `player` in without waiting for the games.
    func add(_ player: UUID) {
        if !includes(player) { waiting.append(player) }
        if current == nil {
            startNext()
        } else if current != player, player == preferred() {
            running?.cancel()
        }
    }

    /// Drops a player who is no longer followed: their download stops and is not taken up again.
    func remove(_ player: UUID) {
        if current == player { running?.cancel() }
        guard waiting.contains(player) else { return }
        waiting.removeAll { $0 == player }
        for caller in callers.removeValue(forKey: player) ?? [] { caller.resume() }
    }

    private func startNext() {
        guard let next = preferred().flatMap({ waiting.contains($0) ? $0 : nil }) ?? waiting.first else { return }
        waiting.removeAll { $0 == next }
        current = next
        // Owned here, not by the caller: a view that goes away never stops a download.
        running = Task {
            let isDone = await download(next)
            if !isDone { waiting.append(next) }
            current = nil
            startNext()
            guard isDone else { return }
            for caller in callers.removeValue(forKey: next) ?? [] { caller.resume() }
        }
    }
}
