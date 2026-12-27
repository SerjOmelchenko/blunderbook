//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.
import AppIntents
import SwiftUI
import WidgetKit

// MARK: - The summary the widgets read

/// Writes what the widgets show into the container the app shares with them, and asks WidgetKit
/// to reload when it changed. Everything heavy stays here: the widgets get figures, names and
/// one picture of a board, never the database.
@MainActor
enum WidgetSummaryWriter {
    private static var lastWritten: WidgetSummary?

    static func refresh(from model: AppModel) {
        // Until the App Store has answered, the plan is not known: writing now would lock a
        // subscriber's mistakes widget at every launch.
        guard model.entitlement.state != .unknown || !model.isMistakesLocked else { return }
        let summary = summary(from: model)
        guard summary != lastWritten else { return }
        do {
            try WidgetStore.write(summary)
            lastWritten = summary
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The widgets keep what they last had.
        }
    }

    private static func summary(from model: AppModel) -> WidgetSummary {
        // Mistakes are a Premium feature: nothing about them leaves the app on the free plan.
        let isPremium = !model.isMistakesLocked
        let players = model.trackedPlayers.map { player in
            WidgetSummary.Player(id: player.id.uuidString,
                                 name: player.displayUsername,
                                 site: player.provider.displayName,
                                 rings: rings(of: latestGame(of: player, in: model, analysedOnly: true)),
                                 latest: latest(of: player, in: model),
                                 mistakes: isPremium ? mistakes(of: player, in: model) : nil)
        }
        return WidgetSummary(players: players, selectedPlayerID: model.selectedPlayer?.id.uuidString, isPremium: isPremium)
    }

    /// The newest game in the time class the app is showing, across the whole history.
    static func latestGame(of player: TrackedPlayer, in model: AppModel, analysedOnly: Bool = false) -> GameListEntry? {
        (try? model.games.page(playerID: player.id, filters: model.filters.ignoringDates, scope: model.scope,
                               savedReviewsOnly: analysedOnly, limit: 1))?.first
    }

    private static func rings(of entry: GameListEntry?) -> WidgetSummary.Rings? {
        guard let entry, entry.hasDeepReview, let accuracy = entry.accuracy else { return nil }
        return WidgetSummary.Rings(game: accuracy, days30: entry.accuracy30Days, months12: entry.accuracy12Months)
    }

    private static func latest(of player: TrackedPlayer, in model: AppModel) -> WidgetSummary.LatestGame? {
        guard let entry = latestGame(of: player, in: model) else { return nil }
        return WidgetSummary.LatestGame(gameKey: entry.game.gameKey,
                                        opponent: entry.opponent.username,
                                        result: entry.outcome == .unknown ? "" : entry.outcome.shortLabel,
                                        resultLabel: entry.outcome.label,
                                        timeControl: entry.game.timeControlLabel,
                                        playedAt: entry.game.endTime,
                                        rings: rings(of: entry))
    }

    /// The most recent mistake not solved yet, in the view the Mistakes tab shows: read
    /// from the same book, so ignored mistakes stay out and the clock is there for the speed drill.
    /// It carries the same position in other games, so solving it here counts for all of them.
    static func nextMistake(of player: TrackedPlayer, in model: AppModel) -> MistakeOccurrence? {
        guard let occurrences = occurrences(of: player, in: model) else { return nil }
        return MistakeBook(occurrences: occurrences).newestUnsolved
    }

    private static func occurrences(of player: TrackedPlayer, in model: AppModel) -> [MistakeOccurrence]? {
        try? model.mistakeBook.occurrences(playerID: player.id, filters: model.filters, scope: model.scope)
    }

    private static func mistakes(of player: TrackedPlayer, in model: AppModel) -> WidgetSummary.Mistakes? {
        guard let occurrences = occurrences(of: player, in: model) else { return nil }
        let book = MistakeBook(occurrences: occurrences)
        var mistakes = WidgetSummary.Mistakes(waiting: book.errors - book.solved)
        if let next = book.newestUnsolved {
            mistakes.move = "\(next.moveNumberLabel) \(next.san)"
            mistakes.severity = next.severity?.label
            mistakes.boardFile = drawBoard(of: next, player: player)
        }
        return mistakes
    }

    /// The position the mistake was played in, with the move as its red arrow, drawn once by the
    /// app's own board and saved as a picture for the widget. Named after the mistake, so the
    /// widget never shows a stale board under a new caption.
    private static func drawBoard(of mistake: MistakeOccurrence, player: TrackedPlayer) -> String? {
        let game = String(mistake.gameKey.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        let name = "mistake-\(player.id.uuidString)-\(game)-\(mistake.ply).png"
        guard let url = WidgetStore.fileURL(name), let directory = WidgetStore.directory else { return nil }
        if FileManager.default.fileExists(atPath: url.path) { return name }
        var presentation = BoardPresentation(pieces: ChessBoard(fen: mistake.fenBefore)?.snapshot
                                                ?? BoardPresentation.empty.pieces,
                                             orientation: mistake.color)
        presentation.mistakeMove = mistake.move
        let renderer = ImageRenderer(content: BoardView(presentation: presentation, showsCoordinates: false, cornerRadius: 0)
            .frame(width: 240, height: 240))
        renderer.scale = 2
        guard let data = renderer.uiImage?.pngData() else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // One board per player: the last one goes when the next is drawn.
        let prefix = "mistake-\(player.id.uuidString)-"
        for old in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where old.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
        }
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return name
    }
}

// MARK: - Shortcuts and Siri

/// The widgets' two actions, for Shortcuts, Spotlight, Siri and the Action button. Each opens
/// the app on a screen it already has.
struct AnalyseLatestGameIntent: AppIntent {
    static var title: LocalizedStringResource = "Analyse Latest Game"
    static var description = IntentDescription("Opens Blunderbook on Games and analyses the latest game there. An analysed game opens instead.")
    static var openAppWhenRun = true

    @Parameter(title: "Player", description: "Left empty, the player selected in Blunderbook.")
    var player: PlayerEntity?

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.current?.pendingLink = .analyseLatest(player: player?.id)
        return .result()
    }
}

struct ReviewRecentMistakesIntent: AppIntent {
    static var title: LocalizedStringResource = "Review Recent Mistakes"
    static var description = IntentDescription("Opens your most recent unsolved mistake in Blunderbook, to find a better move. Mistakes are a Premium feature.")
    static var openAppWhenRun = true

    @Parameter(title: "Player", description: "Left empty, the player selected in Blunderbook.")
    var player: PlayerEntity?

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.current?.pendingLink = .mistakes(player: player?.id)
        return .result()
    }
}

struct BlunderbookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AnalyseLatestGameIntent(),
                    phrases: ["Analyse my latest game in \(.applicationName)",
                              "Analyze my latest game in \(.applicationName)",
                              "Analyse my last game with \(.applicationName)"],
                    shortTitle: "Analyse latest game",
                    systemImageName: "bolt.fill")
        AppShortcut(intent: ReviewRecentMistakesIntent(),
                    phrases: ["Review my mistakes in \(.applicationName)",
                              "Review my recent mistakes in \(.applicationName)"],
                    shortTitle: "Review recent mistakes",
                    systemImageName: "exclamationmark.triangle.fill")
    }
}

// MARK: - Development

#if DEBUG
/// Development only (`-open-sheet widgets`): the widgets' views at widget sizes, with what the
/// app last wrote for them, then their free-plan and empty states.
struct WidgetGallery: View {
    var body: some View {
        let summary = WidgetStore.read()
        let live = SummaryEntry(player: summary?.player(id: nil), isPremium: summary?.isPremium ?? false)
        let free = SummaryEntry(player: live.player, isPremium: false)
        let empty = SummaryEntry(isPremium: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    tile(.small) { RingsWidgetView(entry: live, shape: .small) }
                    tile(.medium) { RingsWidgetView(entry: live, shape: .medium) }
                }
                HStack(spacing: 14) {
                    tile(.small) { LatestGameWidgetView(entry: live, shape: .small) }
                    tile(.medium) { LatestGameWidgetView(entry: live, shape: .medium) }
                }
                HStack(spacing: 14) {
                    tile(.small) { MistakesWidgetView(entry: live, shape: .small) }
                    tile(.medium) { MistakesWidgetView(entry: live, shape: .medium) }
                }
                HStack(spacing: 14) {
                    tile(.small) { MistakesWidgetView(entry: free, shape: .small) }
                    tile(.small) { RingsWidgetView(entry: empty, shape: .small) }
                    tile(.small) { LatestGameWidgetView(entry: empty, shape: .small) }
                }
                HStack(spacing: 14) {
                    tile(.small) { MistakesWidgetView(entry: empty, shape: .small) }
                    RingsWidgetView(entry: live, shape: .circular)
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                    RingsWidgetView(entry: empty, shape: .circular)
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
            }
            .padding(16)
        }
        .background(Color(white: 0.22).ignoresSafeArea())
    }

    private func tile<Content: View>(_ shape: WidgetShape, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(width: shape == .medium ? 338 : 158, height: 158)
            .background(WidgetStyle.background)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
#endif
