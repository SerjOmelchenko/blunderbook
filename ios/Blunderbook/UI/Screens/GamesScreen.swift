//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import SwiftUI

// MARK: - Shared row

/// One game on one line: result, opponent, and how well it was played once it has been reviewed.
/// The row itself opens the game; the rings at its end are a separate control (`GameRowRings`).
struct GameRow: View {
    let entry: GameListEntry
    /// A narrow card wraps its line of detail rather than cutting off the date.
    var detailLines = 1

    var body: some View {
        HStack(spacing: 14) {
            Text(entry.outcome.shortLabel)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(entry.outcome.color)
                .frame(width: 20, alignment: .leading)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.opponent.username)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(meta)
                    .font(.footnote)
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(detailLines)
            }

            Spacer(minLength: 8)
        }
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var meta: String {
        var parts: [String] = []
        if let rating = entry.opponent.rating { parts.append("\(rating)") }
        parts.append(entry.color.name)
        parts.append(entry.game.timeControlLabel)
        parts.append(Format.relative(entry.game.endTime))
        return parts.joined(separator: " · ")
    }

    private var accessibilityText: String {
        var parts = ["\(entry.outcome.label) against \(entry.opponent.username) as \(entry.color.name)",
                     entry.game.timeControlLabel,
                     Format.date(entry.game.endTime)]
        if entry.hasDeepReview {
            parts.append("accuracy \(Format.accuracy(entry.accuracy))")
        } else if entry.isQueued || entry.analysisStatus == .pending || entry.analysisStatus == .running {
            parts.append("analysing")
        } else if entry.analysisStatus == .failed {
            parts.append("analysis failed")
        } else {
            parts.append("not reviewed")
        }
        return parts.joined(separator: ", ")
    }
}

/// The end of a game's row: its accuracy, then the three rings. Grey rings start the game's
/// analysis in place, one game at a time: while any game is analysed the others' grey rings are
/// dimmed. Spinning rings mean it waits or runs; finished rings open the game's mistakes. If
/// nobody is touching the screen when the analysis lands, you fly through the rings into the
/// game (`RevealPortal`, started by `AppModel.revealIfLanded`).
struct GameRowRings: View {
    let entry: GameListEntry

    @Environment(AppModel.self) private var model
    @Environment(\.openMistakes) private var openMistakes
    @ScaledMetric(relativeTo: .body) private var figureWidth: CGFloat = 28
    @State private var ringsFrame: CGRect = .zero

    var body: some View {
        if entry.analysisStatus == .failed, !isBusy {
            Text("Failed")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.loss)
                .frame(minHeight: Layout.minimumTarget)
        } else {
            HStack(spacing: 6) {
                Text(figure)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.numericText(value: entry.accuracy ?? 0))
                    .animation(.smooth(duration: 1.1), value: figure)
                    .frame(minWidth: figureWidth, alignment: .trailing)
                    .lineLimit(1)
                    .opacity(isRevealing ? 0 : 1)
                    .accessibilityHidden(true)
                Button(action: tap) {
                    AccuracyRings(phase: phase)
                        // Where the flight starts if this game's analysis lands while it is on screen.
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            ringsFrame = frame
                            if model.pendingReveal?.gameKey == entry.game.gameKey {
                                model.rowRingsFrame = (entry.game.gameKey, frame)
                            }
                        }
                        .onDisappear {
                            if model.rowRingsFrame?.gameKey == entry.game.gameKey { model.rowRingsFrame = nil }
                        }
                        // The flight carries these rings away; the row's own copy steps aside.
                        .opacity(isRevealing ? 0 : 1)
                        .frame(minWidth: Layout.minimumTarget, minHeight: Layout.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Not disabled while busy: a disabled button dims, and the spin should stay bright.
                // One game at a time: grey rings wait while another game is analysed.
                .disabled(phase == .inactive && (!model.canAnalyse || model.isAnalysingAGame))
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(accessibilityHint)
            }
        }
    }

    /// The flight is carrying this game's rings away; the row's own rings and figure step aside.
    private var isRevealing: Bool { model.reveal?.gameKey == entry.game.gameKey }

    private var isBusy: Bool {
        entry.isQueued || entry.analysisStatus == .pending || entry.analysisStatus == .running
    }

    private var phase: AccuracyRings.Phase {
        if isBusy { return .busy }
        if entry.hasDeepReview, let accuracy = entry.accuracy {
            return .values(game: accuracy, days30: entry.accuracy30Days, months12: entry.accuracy12Months,
                           solved: entry.allMistakesSolved)
        }
        return .inactive
    }

    /// Rounded, except that only a perfect game shows 100: 99.6 would otherwise read as flawless.
    private var figure: String {
        guard case .values(let game, _, _, _) = phase else { return "" }
        return "\(game >= 100 ? 100 : min(99, Int(game.rounded())))"
    }

    private func tap() {
        switch phase {
        case .inactive:
            if model.analyseThenOpen(gameKey: entry.game.gameKey) == nil {
                model.rowRingsFrame = (entry.game.gameKey, ringsFrame)
                model.tips.markSeen(.gamesFirstOpen)
            }
        case .values:
            model.tips.markSeen(.gamesFirstAnalysed)
            openMistakes(gameKey: entry.game.gameKey)
        case .busy: break
        }
    }

    private var accessibilityLabel: String {
        switch phase {
        case .inactive: return "Analyse this game"
        case .busy: return "Analysing"
        case .values(let game, let days30, let months12, let solved):
            var parts = ["Accuracy \(Format.accuracy(game))"]
            if let days30 { parts.append("30 days \(Format.accuracy(days30))") }
            if let months12 { parts.append("12 months \(Format.accuracy(months12))") }
            parts.append(solved ? "every mistake solved" : "\(entry.errorCount - entry.solvedCount) mistakes to solve")
            return parts.joined(separator: ", ")
        }
    }

    private var accessibilityHint: String {
        switch phase {
        case .inactive:
            return model.isAnalysingAGame
                ? "Another game is being analysed. Games are analysed one at a time."
                : "Starts an in-depth review here, and opens the game when it is done"
        case .busy: return ""
        case .values: return "Opens this game's mistakes"
        }
    }
}

/// On a phone, rows on the ground, split by hairlines inset to the text. On a large screen,
/// the same rows as cards in a grid of `columns`. With `onNearEnd`, the list asks for more rows
/// while the last few are still coming into view, so scrolling never stops at a button.
struct GameList: View {
    let entries: [GameListEntry]
    /// Above one, the rows are cards in a grid.
    var columns = 1
    var onNearEnd: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The first-run guidance: one line inside the row it is about (`FirstRunTips`).
        let hints = model.tips.hints(for: entries, canStartAnalysis: model.canAnalyse && !model.isAnalysingAGame)
        rows(hints: hints)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: hints)
    }

    @ViewBuilder
    private func rows(hints: [String: FirstRunTips.RowHint]) -> some View {
        if columns > 1 {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns),
                      spacing: 12) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, index: index, hint: hints[entry.game.gameKey])
                        .padding(.leading, 18)
                        .padding(.trailing, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                            .fill(Palette.surface))
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, index: index, hint: hints[entry.game.gameKey])
                        .padding(.leading, Layout.contentInset)
                        .padding(.trailing, Layout.contentInset - 6)
                    Hairline().padding(.leading, Layout.contentInset + 34)
                }
            }
        }
    }

    /// Two targets side by side, never one inside the other: the row opens the game as it is,
    /// without starting an analysis; the rings act on their own.
    private func row(_ entry: GameListEntry, index: Int, hint: FirstRunTips.RowHint?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                NavigationLink(value: Route.game(gameKey: entry.game.gameKey, ply: nil)) {
                    GameRow(entry: entry, detailLines: columns > 1 ? 2 : 1)
                }
                .buttonStyle(.plain)
                GameRowRings(entry: entry)
            }
            if let hint {
                RowHintLine(hint: hint)
                    .transition(.opacity)
            }
        }
        .onAppear {
            if index >= entries.count - 15 { onNearEnd?() }
        }
    }
}

// MARK: - W07 Games

struct GamesScreen: View {
    enum Segment: String, CaseIterable, Identifiable {
        case eligible, saved
        var id: String { rawValue }
        var label: String { self == .eligible ? "All games" : "Analysed games" }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.showPaywall) private var showPaywall
    @Environment(\.screenSpace) private var space

    @State private var segment: Segment = .eligible
    @State private var status: ReviewStatusFilter = .all
    @State private var entries: [GameListEntry] = []
    @State private var totalCount = 0
    @State private var hasMore = false

    private let pageSize = 50

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    PlayerContextHeader()
                    if !space.isCompact {
                        // A large screen: both pickers share one row above the grid.
                        HStack(spacing: 24) {
                            timeClassPicker
                            segmentPicker.frame(width: 320)
                        }
                    } else {
                        timeClassPicker
                        segmentPicker
                    }
                }
                .padding(.horizontal, Layout.gutter)

                headerLine
                    .padding(.horizontal, space.isCompact ? Layout.contentInset : Layout.gutter)
                    .padding(.top, 14)
                    .padding(.bottom, 2)

                if entries.isEmpty {
                    emptyState
                } else {
                    GameList(entries: entries, columns: columns, onNearEnd: loadMore)
                        .padding(.horizontal, space.isCompact ? 0 : Layout.gutter)

                    if hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .onAppear(perform: loadMore)
                    }
                }

                if segment == .eligible, model.canAnalyse {
                    queueLink
                        .frame(maxWidth: space.isCompact ? .infinity : 480)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, Layout.gutter)
                        .padding(.top, 28)
                }
            }
            .padding(.bottom, 40)
            .readableColumn(Layout.gridColumn, margin: Layout.gutter * 2)
        }
        .refreshable { await model.refreshSelectedPlayer() }
        .task(id: listKey) { reload() }
        .onChange(of: refreshKey) { _, _ in reload(keepingLoaded: true) }
    }

    /// One on a phone; cards in two columns on a large screen, three on its side when each card
    /// still gets the width its line of detail needs (an 11" iPad and up).
    private var columns: Int {
        if space.isCompact { return 1 }
        return space.isSideBySide && space.size.width - Layout.gutter * 2 >= Self.cardWidth * 3 ? 3 : 2
    }

    /// The least a game's card needs to show its opponent, colour, time control and date.
    private static let cardWidth: CGFloat = 370

    // Time control is the first thing that decides which games are listed, so it lives here
    // rather than in Filters; it is shared with Analytics.
    private var timeClassPicker: some View {
        ChipRow(items: model.timeClasses, title: \.pickerLabel, selection: Binding(
            get: { model.filters.timeClass },
            set: { var filters = model.filters; filters.timeClass = $0; model.updateFilters(filters) }
        ))
    }

    private var segmentPicker: some View {
        ChipRow(items: Segment.allCases, title: \.label, selection: $segment)
    }

    /// Every game the player has, whatever date range Analytics shows: only the time class,
    /// colour and rating filters narrow this list.
    private var filters: GameFilters { model.filters.ignoringDates }

    /// What the list shows; a change starts it again from the newest game.
    private var listKey: String {
        "\(model.selectedPlayer?.id.uuidString ?? "")|\(filters)|\(segment.rawValue)|\(status.rawValue)|\(model.scope.rawValue)"
    }

    /// New data for the same list; it reloads in place, keeping every row already scrolled past.
    private var refreshKey: String {
        "\(model.dataVersion)|\(model.coordinator.counts.completed)"
    }

    private var headerLine: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text(segment == .eligible ? "\(totalCount.formatted()) games" : "\(totalCount.formatted()) analysed games")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                if let checked = model.selectedPlayer?.lastSuccessfulRefresh {
                    Text("Checked \(Format.relative(checked))")
                        .font(.caption)
                        .foregroundStyle(Palette.inkTertiary)
                }
            }
            Spacer()
            if segment == .eligible {
                Menu {
                    Picker("Show", selection: $status) {
                        ForEach(ReviewStatusFilter.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(status.label)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 38)
                    .glassSurface(in: Capsule(), interactive: true)
                }
                .accessibilityLabel("Show \(status.label) games")
            }
        }
        .frame(minHeight: Layout.minimumTarget)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch GamesEmptyReason(savedOnly: segment == .saved, player: model.selectedPlayer,
                                isRefreshing: model.isRefreshing) {
        case .nothingAnalysed:
            EmptyState(symbol: "bookmark",
                       title: "No analysed games yet",
                       message: "Analyse any game and its review stays here for good.")
        case .stillDownloading:
            EmptyState(symbol: "arrow.down.circle",
                       title: "Games are still arriving",
                       message: "They appear here as they come in. Another time class may already have some.")
        case .offline:
            EmptyState(symbol: "wifi.slash",
                       title: "Offline",
                       message: "Downloaded and analysed games are still here. Pull down to try again.")
        case .noMatch:
            EmptyState(symbol: "square.grid.3x3",
                       title: "No games in this view",
                       message: "Try another time class, or widen the filters.",
                       actionTitle: "Refresh now") {
                Task { await model.refreshSelectedPlayer() }
            }
        }
    }

    @ViewBuilder
    private var queueLink: some View {
        let pending = model.coordinator.counts.pending + model.coordinator.counts.running
        if pending > 0 {
            NavigationLink(value: Route.queue) {
                Text("\(pending) game\(pending == 1 ? "" : "s") queued · open queue")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    // MARK: Loading

    private func reload(keepingLoaded: Bool = false) {
        guard let player = model.selectedPlayer else { entries = []; totalCount = 0; hasMore = false; return }
        totalCount = (try? model.games.pageCount(playerID: player.id, filters: filters, scope: model.scope,
                                                 status: listStatus, savedReviewsOnly: segment == .saved)) ?? 0
        let limit = keepingLoaded ? max(pageSize, entries.count) : pageSize
        let rows = fetch(offset: 0, limit: limit)
        entries = rows
        hasMore = rows.count == limit
    }

    /// The next page, while there is one. Rows arrive in pages of 50 as the end comes into view.
    private func loadMore() {
        guard hasMore else { return }
        let rows = fetch(offset: entries.count, limit: pageSize)
        let known = Set(entries.map(\.id))
        entries.append(contentsOf: rows.filter { !known.contains($0.id) })
        hasMore = rows.count == pageSize
    }

    private var listStatus: ReviewStatusFilter { segment == .eligible ? status : .all }

    private func fetch(offset: Int, limit: Int) -> [GameListEntry] {
        guard let player = model.selectedPlayer else { return [] }
        return (try? model.games.page(playerID: player.id,
                                      filters: filters,
                                      scope: model.scope,
                                      status: listStatus,
                                      savedReviewsOnly: segment == .saved,
                                      limit: limit,
                                      offset: offset)) ?? []
    }
}

// MARK: - W08 Filters

struct FiltersSheet: View {
    /// Games lists every game whatever the dates, so its filters leave the date range out.
    var showsDates = true

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GameFilters.default

    var body: some View {
        NavigationStack {
            Form {
                Section("Colour") {
                    Toggle("Games as White", isOn: binding(for: .white))
                    Toggle("Games as Black", isOn: binding(for: .black))
                }

                Section("Rating") {
                    Toggle("Rated games", isOn: $draft.includeRated)
                    Toggle("Unrated games", isOn: $draft.includeUnrated)
                }

                if showsDates {
                    Section {
                        Picker("Date range", selection: $draft.dateRange) {
                            ForEach(DateRange.displayOrder) { Text($0.longLabel).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Dates")
                    } footer: {
                        Text("Filters narrow what you see. They never delete or hide games permanently.")
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apply") {
                        var applied = draft
                        if applied.colors.isEmpty { applied.colors = [.white, .black] }
                        if !applied.includeRated && !applied.includeUnrated {
                            applied.includeRated = true
                            applied.includeUnrated = true
                        }
                        model.updateFilters(applied)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Reset to defaults") {
                        // Without the dates section, the range Analytics shows stays as it is.
                        draft = GameFilters(timeClass: draft.timeClass,
                                            dateRange: showsDates ? GameFilters.default.dateRange : draft.dateRange)
                    }
                }
            }
            .onAppear { draft = model.filters }
        }
    }

    private func binding(for color: PieceColor) -> Binding<Bool> {
        Binding(get: { draft.colors.contains(color) },
                set: { isOn in
                    if isOn { draft.colors.insert(color) } else { draft.colors.remove(color) }
                    if draft.colors.isEmpty { draft.colors = [color == .white ? .black : .white] }
                })
    }
}

/// Why the Games list is empty, which decides what it says.
enum GamesEmptyReason: Equatable {
    case nothingAnalysed, stillDownloading, offline, noMatch

    /// `isRefreshing` is about `player`, not about any download.
    init(savedOnly: Bool, player: TrackedPlayer?, isRefreshing: Bool) {
        if savedOnly {
            self = .nothingAnalysed
        } else if isRefreshing, player?.lastSuccessfulRefresh == nil {
            // The first download: an empty view may only mean its games are not in yet.
            self = .stillDownloading
        } else if player?.status == .offline {
            self = .offline
        } else {
            self = .noMatch
        }
    }
}
