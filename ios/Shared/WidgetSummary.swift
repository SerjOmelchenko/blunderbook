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

// Shared by the app and its widget extension: what the widgets show, where it is kept, the
// links a widget opens, and the few colours and shapes both sides draw with.

// MARK: - Summary

/// What the widgets show, per tracked player. The app writes it into the shared container
/// whenever the rings, the games or the mistakes change (`WidgetSummaryWriter`); the widgets
/// only read it. The database and the engines stay in the app.
struct WidgetSummary: Codable, Equatable {
    struct Player: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        /// "Chess.com" or "Lichess".
        var site: String
        var rings: Rings?
        var latest: LatestGame?
        var mistakes: Mistakes?
    }

    /// Accuracies from 0 to 100 of the latest analysed game: that game, the 30 days up to it,
    /// the 12 months up to it.
    struct Rings: Codable, Equatable {
        var game: Double
        var days30: Double?
        var months12: Double?
    }

    struct LatestGame: Codable, Equatable {
        var gameKey: String
        var opponent: String
        /// "W", "L", "D", or empty when the result is not known.
        var result: String
        var resultLabel: String
        var timeControl: String
        var playedAt: Date
        /// Nil until the game is analysed.
        var rings: Rings?
    }

    struct Mistakes: Codable, Equatable {
        /// Mistakes not solved yet.
        var waiting: Int
        /// The most recent of them: "23. Bf4", "Blunder", and a picture of the position.
        var move: String?
        var severity: String?
        var boardFile: String?
    }

    var players: [Player] = []
    var selectedPlayerID: String?
    var isPremium = false

    /// The player a widget shows: the one picked for it, or the one selected in the app.
    func player(id: String?) -> Player? {
        players.first { $0.id == id } ?? players.first { $0.id == selectedPlayerID } ?? players.first
    }
}

enum WidgetStore {
    static let appGroup = "group.com.example.chessanalyser"

    /// A folder in the container the app and its widgets share.
    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Widgets", isDirectory: true)
    }

    private static var summaryURL: URL? { directory?.appendingPathComponent("summary.json") }

    static func read() -> WidgetSummary? {
        guard let url = summaryURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSummary.self, from: data)
    }

    static func write(_ summary: WidgetSummary) throws {
        guard let directory, let url = summaryURL else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(summary).write(to: url, options: .atomic)
    }

    static func fileURL(_ name: String) -> URL? { directory?.appendingPathComponent(name) }
}

// MARK: - Links

/// Where a widget or a shortcut takes you. Each one lands on a screen the app already has.
enum WidgetLink: Equatable {
    /// The Games list.
    case games(player: String?)
    /// Games, with the latest game's analysis started as if its rings had been tapped; an
    /// analysed game opens instead.
    case analyseLatest(player: String?)
    /// The most recent unsolved mistake as a drill, or the Mistakes preview on the free plan.
    case mistakes(player: String?)

    static let scheme = "blunderbook"

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        let player: String?
        switch self {
        case .games(let id): components.host = "games"; player = id
        case .analyseLatest(let id): components.host = "analyse-latest"; player = id
        case .mistakes(let id): components.host = "mistakes"; player = id
        }
        if let player { components.queryItems = [URLQueryItem(name: "player", value: player)] }
        return components.url ?? URL(string: "\(Self.scheme)://games")!
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let player = components.queryItems?.first { $0.name == "player" }?.value
        switch components.host {
        case "games": self = .games(player: player)
        case "analyse-latest": self = .analyseLatest(player: player)
        case "mistakes": self = .mistakes(player: player)
        default: return nil
        }
    }
}

// MARK: - Choosing a player

/// A tracked player, as a widget's or a shortcut's "Player" setting offers it.
struct PlayerEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Player"
    static var defaultQuery = PlayerQuery()

    var id: String
    var name: String
    var site: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(site)")
    }
}

struct PlayerQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PlayerEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PlayerEntity] { all() }

    private func all() -> [PlayerEntity] {
        (WidgetStore.read()?.players ?? []).map { PlayerEntity(id: $0.id, name: $0.name, site: $0.site) }
    }
}

/// Every widget's one setting. Left empty, the widget follows the player selected in the app.
struct SelectPlayerIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Player"
    static var description = IntentDescription("Whose games the widget shows. Left empty, it follows the player selected in Blunderbook.")

    @Parameter(title: "Player")
    var player: PlayerEntity?
}

// MARK: - Drawing

/// The colours the widgets share with the app's `Palette`. Kept in step by hand: the app's
/// palette lives with types the extension does not have.
enum WidgetStyle {
    static let ground = Color(red: 0x0B / 255, green: 0x10 / 255, blue: 0x0E / 255)
    static let groundTop = Color(red: 0x16 / 255, green: 0x1F / 255, blue: 0x1A / 255)
    static let ink = Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE6 / 255)
    static let inkSecondary = Color(red: 0x9F / 255, green: 0xA5 / 255, blue: 0x9C / 255)
    static let brand = Color(red: 0xF5 / 255, green: 0xB5 / 255, blue: 0x46 / 255)
    static let win = Color(red: 0x7E / 255, green: 0xD9 / 255, blue: 0xA0 / 255)
    static let loss = Color(red: 0xFF / 255, green: 0x8A / 255, blue: 0x7A / 255)
    static let draw = Color(red: 0xAE / 255, green: 0xB2 / 255, blue: 0xAA / 255)
    /// Amber stepped down in lightness, outside in, as `AccuracyRings.colors`.
    static var background: LinearGradient {
        LinearGradient(colors: [groundTop, ground], startPoint: .top, endPoint: .bottom)
    }
    static let rings = [brand,
                        Color(red: 0xD9 / 255, green: 0xA0 / 255, blue: 0x43 / 255),
                        Color(red: 0xB9 / 255, green: 0x89 / 255, blue: 0x3F / 255)]

    static func display(_ size: CGFloat) -> Font {
        .custom(size >= 26 ? "FrauncesDisplay-SemiBold" : "FrauncesTitle-SemiBold", fixedSize: size)
    }

    static func result(_ letter: String) -> Color {
        switch letter {
        case "W": return win
        case "L": return loss
        default: return draw
        }
    }
}

/// The app's three rings, still: the same proportions as `AccuracyRings`, drawn without its
/// spin. Nil values draw grey, empty rings, the app's sign for a game not analysed yet.
struct StillRings: View {
    var rings: WidgetSummary.Rings?
    var diameter: CGFloat
    /// On the Lock Screen the system tints the widget: one colour, told apart by opacity.
    var isTinted = false

    var body: some View {
        let scale = diameter / 40
        let values = [rings?.game, rings?.days30, rings?.months12]
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                let size = (40 - 3.5 - Double(ring) * 9.5) * scale
                Circle()
                    .stroke(isTinted ? Color.primary.opacity(0.22) : Color.white.opacity(0.1), lineWidth: 3.5 * scale)
                    .frame(width: size, height: size)
                if let value = values[ring] {
                    Circle()
                        .trim(from: 0, to: min(0.995, max(0, value / 100)))
                        .stroke(isTinted ? Color.primary.opacity(1 - Double(ring) * 0.25) : WidgetStyle.rings[ring],
                                style: StrokeStyle(lineWidth: 3.5 * scale, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: size, height: size)
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

extension WidgetSummary.Rings {
    /// Rounded, except that only a perfect game shows 100, as in the Games list.
    var figure: String { "\(game >= 100 ? 100 : min(99, Int(game.rounded())))" }
}
