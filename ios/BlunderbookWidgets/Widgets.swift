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

@main
struct BlunderbookWidgets: WidgetBundle {
    var body: some Widget {
        RingsWidget()
        LatestGameWidget()
        MistakesWidget()
    }
}

// MARK: - Timeline

/// One entry: the summary as the app last wrote it, and the player this widget shows. The app
/// asks WidgetKit to reload whenever it writes, so there is nothing to schedule.
struct SummaryEntry: TimelineEntry {
    var date = Date()
    var player: WidgetSummary.Player?
    var isPremium = false
}

struct SummaryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .sample }

    func snapshot(for configuration: SelectPlayerIntent, in context: Context) async -> SummaryEntry {
        let entry = entry(for: configuration)
        // The widget gallery shows a filled widget even before a player has been added.
        return context.isPreview && entry.player == nil ? .sample : entry
    }

    func timeline(for configuration: SelectPlayerIntent, in context: Context) async -> Timeline<SummaryEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    private func entry(for configuration: SelectPlayerIntent) -> SummaryEntry {
        let summary = WidgetStore.read()
        return SummaryEntry(player: summary?.player(id: configuration.player?.id), isPremium: summary?.isPremium ?? false)
    }
}

extension SummaryEntry {
    static let sample = SummaryEntry(
        player: WidgetSummary.Player(
            id: "sample", name: "You", site: "Chess.com",
            rings: .init(game: 84, days30: 78, months12: 71),
            latest: .init(gameKey: "sample", opponent: "opponent", result: "W", resultLabel: "Win",
                          timeControl: "10 min", playedAt: Date().addingTimeInterval(-3600),
                          rings: .init(game: 84, days30: 78, months12: 71)),
            mistakes: .init(waiting: 5, move: "23. Bf4", severity: "Blunder", boardFile: nil)),
        isPremium: true)
}

// MARK: - Shared pieces

private struct WidgetGround: ViewModifier {
    func body(content: Content) -> some View {
        content.containerBackground(for: .widget) {
            LinearGradient(colors: [WidgetStyle.groundTop, WidgetStyle.ground], startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(WidgetStyle.inkSecondary)
            .lineLimit(1)
    }
}

/// What a widget says before the app has anything for it.
private struct EmptyWidget: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StillRings(rings: nil, diameter: 34)
            Spacer(minLength: 0)
            Text(title)
                .font(WidgetStyle.display(16))
                .foregroundStyle(WidgetStyle.ink)
            Text(text)
                .font(.caption2)
                .foregroundStyle(WidgetStyle.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Accuracy rings

/// The three rings of the latest analysed game: that game, 30 days, 12 months. Opens Games.
struct RingsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Rings", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            RingsWidgetView(entry: entry)
                .widgetURL(WidgetLink.games(player: entry.player?.id).url)
        }
        .configurationDisplayName("Accuracy rings")
        .description("Your accuracy in your latest analysed game, over 30 days and over 12 months.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct RingsWidgetView: View {
    let entry: SummaryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                StillRings(rings: entry.player?.rings, diameter: 54, isTinted: true)
                if let rings = entry.player?.rings {
                    Text(rings.figure).font(.system(size: 11, weight: .bold)).monospacedDigit()
                }
            }
            .containerBackground(for: .widget) { Color.clear }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        case .systemMedium:
            HStack(spacing: 18) {
                ringsWithFigure(diameter: 112)
                VStack(alignment: .leading, spacing: 7) {
                    Eyebrow(text: entry.player.map { "\($0.name) · accuracy" } ?? "Accuracy")
                    line("This game", entry.player?.rings?.game, 0)
                    line("30 days", entry.player?.rings?.days30, 1)
                    line("12 months", entry.player?.rings?.months12, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(WidgetGround())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        default:
            VStack(spacing: 8) {
                ringsWithFigure(diameter: 98)
                Eyebrow(text: entry.player?.rings == nil ? "No analysed game yet" : entry.player?.name ?? "")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(WidgetGround())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private func ringsWithFigure(diameter: CGFloat) -> some View {
        ZStack {
            StillRings(rings: entry.player?.rings, diameter: diameter)
            if let rings = entry.player?.rings {
                Text(rings.figure)
                    .font(WidgetStyle.display(diameter * 0.2))
                    .foregroundStyle(WidgetStyle.ink)
            }
        }
    }

    private func line(_ label: String, _ value: Double?, _ ring: Int) -> some View {
        HStack(spacing: 7) {
            Circle().fill(WidgetStyle.rings[ring]).frame(width: 7, height: 7)
            Text(label)
                .font(.footnote)
                .foregroundStyle(WidgetStyle.inkSecondary)
            Spacer(minLength: 4)
            Text(value.map { String(format: "%.1f", $0) } ?? "—")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(WidgetStyle.ink)
        }
    }

    private var accessibilityText: String {
        guard let rings = entry.player?.rings else { return "Accuracy rings. No analysed game yet." }
        var parts = ["Accuracy \(String(format: "%.1f", rings.game)) in the latest analysed game"]
        if let days30 = rings.days30 { parts.append("30 days \(String(format: "%.1f", days30))") }
        if let months12 = rings.months12 { parts.append("12 months \(String(format: "%.1f", months12))") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Analyse latest game

/// The latest game with its rings, grey until it is analysed. Opens the app on Games and
/// starts that game's analysis there, as tapping its rings does.
struct LatestGameWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LatestGame", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            LatestGameWidgetView(entry: entry)
                .widgetURL(WidgetLink.analyseLatest(player: entry.player?.id).url)
        }
        .configurationDisplayName("Analyse latest game")
        .description("Your latest game. Tap to analyse it in Blunderbook.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct LatestGameWidgetView: View {
    let entry: SummaryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let game = entry.player?.latest {
                if family == .systemMedium { medium(game) } else { small(game) }
            } else {
                EmptyWidget(title: "No games yet", text: "Open Blunderbook to download your games.")
            }
        }
        .modifier(WidgetGround())
    }

    private func small(_ game: WidgetSummary.LatestGame) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                Eyebrow(text: "Latest game")
                Spacer(minLength: 4)
                StillRings(rings: game.rings, diameter: 40)
            }
            Spacer(minLength: 0)
            opponent(game)
            Text(meta(game))
                .font(.caption2)
                .foregroundStyle(WidgetStyle.inkSecondary)
                .lineLimit(1)
            action(game).padding(.top, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func medium(_ game: WidgetSummary.LatestGame) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(text: entry.player.map { "\($0.name) · latest game" } ?? "Latest game")
                Spacer(minLength: 0)
                opponent(game)
                Text(meta(game))
                    .font(.footnote)
                    .foregroundStyle(WidgetStyle.inkSecondary)
                    .lineLimit(1)
                action(game).padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            ZStack {
                StillRings(rings: game.rings, diameter: 96)
                if let rings = game.rings {
                    Text(rings.figure).font(WidgetStyle.display(20)).foregroundStyle(WidgetStyle.ink)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func opponent(_ game: WidgetSummary.LatestGame) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !game.result.isEmpty {
                Text(game.result)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(WidgetStyle.result(game.result))
            }
            Text(game.opponent)
                .font(WidgetStyle.display(17))
                .foregroundStyle(WidgetStyle.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func meta(_ game: WidgetSummary.LatestGame) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return "\(game.timeControl) · \(formatter.localizedString(for: game.playedAt, relativeTo: Date()))"
    }

    private func action(_ game: WidgetSummary.LatestGame) -> some View {
        Text(game.rings == nil ? "Tap to analyse" : "Accuracy \(String(format: "%.1f", game.rings?.game ?? 0))")
            .font(.caption.weight(.semibold))
            .foregroundStyle(WidgetStyle.brand)
            .lineLimit(1)
    }
}

// MARK: - Review recent mistakes

/// How many mistakes wait to be solved, with the position of the most recent one. Opens that
/// position as a drill. On the free plan it says Mistakes come with Premium and opens the
/// Mistakes preview, as the locked tab does.
struct MistakesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Mistakes", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            MistakesWidgetView(entry: entry)
                .widgetURL(WidgetLink.mistakes(player: entry.player?.id).url)
        }
        .configurationDisplayName("Review recent mistakes")
        .description("Your mistakes waiting to be solved, and the most recent one. A Premium feature.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MistakesWidgetView: View {
    let entry: SummaryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if !entry.isPremium {
                locked
            } else if let mistakes = entry.player?.mistakes, mistakes.waiting > 0 {
                if family == .systemMedium { medium(mistakes) } else { small(mistakes) }
            } else {
                EmptyWidget(title: "Nothing to solve",
                            text: entry.player == nil ? "Open Blunderbook to download your games."
                                                      : "Analyse a game and its mistakes wait here.")
            }
        }
        .modifier(WidgetGround())
    }

    private var locked: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "lock.fill")
                .font(.title3)
                .foregroundStyle(WidgetStyle.brand)
            Spacer(minLength: 0)
            Text("Mistakes come with Premium")
                .font(WidgetStyle.display(16))
                .foregroundStyle(WidgetStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Tap to see what is there, on sample games.")
                .font(.caption2)
                .foregroundStyle(WidgetStyle.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func small(_ mistakes: WidgetSummary.Mistakes) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                board(mistakes, side: 74)
                Spacer(minLength: 0)
                Text("\(mistakes.waiting)")
                    .font(WidgetStyle.display(30))
                    .foregroundStyle(WidgetStyle.ink)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(mistakes.waiting == 1 ? "mistake to solve" : "mistakes to solve")
                .font(.caption2)
                .foregroundStyle(WidgetStyle.inkSecondary)
            if let move = mistakes.move {
                Text([move, mistakes.severity].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WidgetStyle.brand)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func medium(_ mistakes: WidgetSummary.Mistakes) -> some View {
        HStack(spacing: 16) {
            board(mistakes, side: 118)
            VStack(alignment: .leading, spacing: 3) {
                Eyebrow(text: entry.player.map { "\($0.name) · mistakes" } ?? "Mistakes")
                Spacer(minLength: 0)
                Text("\(mistakes.waiting)")
                    .font(WidgetStyle.display(34))
                    .foregroundStyle(WidgetStyle.ink)
                Text(mistakes.waiting == 1 ? "mistake to solve" : "mistakes to solve")
                    .font(.footnote)
                    .foregroundStyle(WidgetStyle.inkSecondary)
                if let move = mistakes.move {
                    Text([move, mistakes.severity].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(WidgetStyle.brand)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The position of the most recent mistake, as the app drew it with its own pieces.
    @ViewBuilder
    private func board(_ mistakes: WidgetSummary.Mistakes, side: CGFloat) -> some View {
        if let file = mistakes.boardFile, let url = WidgetStore.fileURL(file),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: side, height: side)
                .overlay {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(WidgetStyle.inkSecondary)
                }
                .accessibilityHidden(true)
        }
    }
}
