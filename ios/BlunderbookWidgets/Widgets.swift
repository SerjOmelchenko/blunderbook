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

struct SummaryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .sample }

    func snapshot(for configuration: SelectPlayerIntent, in context: Context) async -> SummaryEntry {
        let entry = entry(for: configuration)
        // The widget gallery shows a filled widget even before a player has been added.
        return context.isPreview && entry.player == nil ? .sample : entry
    }

    func timeline(for configuration: SelectPlayerIntent, in context: Context) async -> Timeline<SummaryEntry> {
        // The app reloads the widgets whenever it writes. The hourly pass only keeps "2h ago" true.
        Timeline(entries: [entry(for: configuration)], policy: .after(Date().addingTimeInterval(3600)))
    }

    private func entry(for configuration: SelectPlayerIntent) -> SummaryEntry {
        let summary = WidgetStore.read()
        return SummaryEntry(player: summary?.player(id: configuration.player?.id), isPremium: summary?.isPremium ?? false)
    }
}

/// Hands a widget's view the shape WidgetKit gave it.
private struct WidgetBody<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder var content: (WidgetShape) -> Content

    var body: some View { content(WidgetShape(family)) }
}

// MARK: - The widgets

/// The three rings of the latest analysed game: that game, 30 days, 12 months. Opens Games.
struct RingsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Rings", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            WidgetBody { RingsWidgetView(entry: entry, shape: $0) }
                .widgetURL(WidgetLink.games(player: entry.player?.id).url)
        }
        .configurationDisplayName("Accuracy rings")
        .description("Your accuracy in your latest analysed game, over 30 days and over 12 months.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

/// The latest game with its rings, grey until it is analysed. Opens the app on Games and
/// starts that game's analysis there, as tapping its rings does.
struct LatestGameWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LatestGame", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            WidgetBody { LatestGameWidgetView(entry: entry, shape: $0) }
                .widgetURL(WidgetLink.analyseLatest(player: entry.player?.id).url)
        }
        .configurationDisplayName("Analyse latest game")
        .description("Your latest game. Tap to analyse it in Blunderbook.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// How many mistakes wait to be solved, with the position of the most recent one. Opens that
/// position as a drill. On the free plan it says Mistakes come with Premium and opens the
/// Mistakes preview, as the locked tab does.
struct MistakesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Mistakes", intent: SelectPlayerIntent.self, provider: SummaryProvider()) { entry in
            WidgetBody { MistakesWidgetView(entry: entry, shape: $0) }
                .widgetURL(WidgetLink.mistakes(player: entry.player?.id).url)
        }
        .configurationDisplayName("Review recent mistakes")
        .description("Your mistakes waiting to be solved, and the most recent one. A Premium feature.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
