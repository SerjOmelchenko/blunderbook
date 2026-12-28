//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import SwiftUI

/// The app's only teaching, each part shown once per install, and always inside the layout:
/// nothing dims the screen, floats over it or pops up. The download screen of the first run
/// walks through the rings while the games arrive (`FirstRunLessons`); after that the Games
/// list carries one line of guidance in the row it is about, until that row has been used.
@MainActor
@Observable
final class FirstRunTips {
    enum Moment: String, CaseIterable {
        /// A game not analysed yet is listed: tap its rings, or the row.
        case gamesFirstOpen = "games_first_open"
        /// The first analysed game is listed: what its rings show, and what tapping them does.
        case gamesFirstAnalysed = "games_first_analysed"
        /// The first analysis is running: it runs on the device.
        case analysisNote = "analysis_note"
    }

    /// A line of guidance inside a Games row.
    enum RowHint: Equatable {
        /// On the first game that has no analysis yet.
        case analyse
        /// On the game being analysed, the first time one is.
        case onDevice
        /// On the first analysed game.
        case rings

        @MainActor var text: String {
            switch self {
            case .analyse:
                return "Tap the rings to analyse this game. Tap the row to open it."
            case .onDevice:
                return "Analysed on your \(DeviceName.current): slower than the chess sites, but private, and it works offline for games already loaded. Your \(DeviceName.current) may feel warm."
            case .rings:
                return "Your accuracy in this game, over your last 30 days and over your last 12 months. Tap the rings for this game’s mistakes."
            }
        }

        /// The line ends in an arrow up to the rings.
        var pointsAtRings: Bool { self != .onDevice }

        fileprivate var moment: Moment {
            switch self {
            case .analyse: return .gamesFirstOpen
            case .onDevice: return .analysisNote
            case .rings: return .gamesFirstAnalysed
            }
        }
    }

    /// The line about the rings of an analysed game goes after this many launches, tapped or not.
    private static let ringsHintLaunches = 3

    private let preferences: PreferencesRepository
    private var seen: Set<Moment>
    @ObservationIgnored private var countedRingsHint = false

    init(preferences: PreferencesRepository) {
        self.preferences = preferences
        #if DEBUG
        if DevelopmentSeed.resetsTips {
            Moment.allCases.forEach { preferences.set(PreferenceKey.tipSeen($0.rawValue), nil) }
            preferences.set(PreferenceKey.tipShownCount(Moment.gamesFirstAnalysed.rawValue), nil)
        }
        #endif
        seen = Set(Moment.allCases.filter { preferences.string(PreferenceKey.tipSeen($0.rawValue)) == "1" })
        if shownCount(.gamesFirstAnalysed) >= Self.ringsHintLaunches { markSeen(.gamesFirstAnalysed) }
    }

    func hasSeen(_ moment: Moment) -> Bool { seen.contains(moment) }

    /// Ends a part of the teaching for good.
    func markSeen(_ moment: Moment) {
        guard !seen.contains(moment) else { return }
        seen.insert(moment)
        preferences.set(PreferenceKey.tipSeen(moment.rawValue), "1")
    }

    /// The rows that carry a line, by game: at most one row per line, the first listed that fits.
    func hints(for entries: [GameListEntry], canStartAnalysis: Bool) -> [String: RowHint] {
        guard seen.count < Moment.allCases.count else { return [:] }
        var wanted: [RowHint] = []
        if !seen.contains(.analysisNote) { wanted.append(.onDevice) }
        if !seen.contains(.gamesFirstOpen), canStartAnalysis { wanted.append(.analyse) }
        if !seen.contains(.gamesFirstAnalysed) { wanted.append(.rings) }
        var hints: [String: RowHint] = [:]
        for entry in entries where !wanted.isEmpty {
            guard let hint = Self.hint(fitting: entry), let index = wanted.firstIndex(of: hint) else { continue }
            hints[entry.game.gameKey] = hint
            wanted.remove(at: index)
        }
        return hints
    }

    private static func hint(fitting entry: GameListEntry) -> RowHint? {
        if entry.isQueued || entry.analysisStatus == .pending || entry.analysisStatus == .running { return .onDevice }
        if entry.hasDeepReview, entry.accuracy != nil { return .rings }
        if entry.analysisStatus == .failed { return nil }
        return .analyse
    }

    /// A line came on screen. The one about an analysed game's rings counts its launches.
    func didShow(_ hint: RowHint) {
        guard hint == .rings, !countedRingsHint else { return }
        countedRingsHint = true
        preferences.set(PreferenceKey.tipShownCount(hint.moment.rawValue), "\(shownCount(hint.moment) + 1)")
    }

    private func shownCount(_ moment: Moment) -> Int {
        Int(preferences.string(PreferenceKey.tipShownCount(moment.rawValue)) ?? "") ?? 0
    }
}

// MARK: - In a Games row

/// One line of guidance under a game's row, in the row's own column: amber text, and an arrow
/// up to the rings when the line is about them.
struct RowHintLine: View {
    let hint: FirstRunTips.RowHint

    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(hint.text)
                .font(.footnote)
                .foregroundStyle(Palette.brand)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hint.pointsAtRings {
                Image(systemName: "arrow.turn.right.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.brand)
                    .frame(width: Layout.minimumTarget)
                    .accessibilityHidden(true)
            }
        }
        // Under the opponent's name: past the result letter.
        .padding(.leading, 34)
        .padding(.top, -4)
        .padding(.bottom, 12)
        .onAppear { model.tips.didShow(hint) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tip. \(hint.text)")
    }
}

// MARK: - While the first games download

/// What the first-run download screen teaches while the games arrive, one idea at a time: the
/// rings, tapping them, mistakes by the clock, and where the analysis runs. It turns its own pages, and a
/// tap or a swipe turns them too.
struct FirstRunLessons: View {
    private struct Lesson {
        let title: String
        let text: String
        let art: Art
    }

    private enum Art { case rings, analyse, clock, device }

    private static let lessons = [
        Lesson(title: "Three rings for every game",
               text: "Your accuracy in that game, over your last 30 days, and over your last 12 months.",
               art: .rings),
        Lesson(title: "Tap the rings to analyse",
               text: "Grey rings mean a game has no analysis yet. Tap them: the game is analysed right there, and opens when it is done.",
               art: .analyse),
        Lesson(title: "Mistakes, by the clock",
               text: "With Premium, see which moves you rushed and which position you keep missing. Then solve them, some in ten seconds.",
               art: .clock),
        Lesson(title: "Analysed on your \(DeviceName.current)",
               text: "A little slower than the chess sites, but private, and it works offline for games already loaded. Your \(DeviceName.current) may feel warm.",
               art: .device),
    ]

    private static let pageSeconds = 5.0

    /// False once the games are in: the heading stops saying there is something to wait for.
    var isWaiting = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    /// The second lesson's rings: grey, then spinning, then settled.
    @State private var demo: AccuracyRings.Phase = .inactive
    /// A tap or swipe restarts the clock.
    @State private var turn = 0

    var body: some View {
        let lesson = Self.lessons[page]
        VStack(alignment: .leading, spacing: 12) {
            Text(isWaiting ? "While you wait" : "Good to know").eyebrowStyle()
            HStack(alignment: .top, spacing: 16) {
                art(lesson.art)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(lesson.title)
                        .font(.display(.headline))
                        .foregroundStyle(Palette.ink)
                    Text(lesson.text)
                        .font(.subheadline)
                        .foregroundStyle(Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
            .transition(.opacity)
            // Every lesson takes the height of the longest, so nothing below moves as they turn.
            .frame(minHeight: 108, alignment: .top)

            HStack(spacing: 6) {
                ForEach(Self.lessons.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Palette.brand : Palette.ink.opacity(0.18))
                        .frame(width: index == page ? 18 : 6, height: 6)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { Hairline() }
        .contentShape(Rectangle())
        .onTapGesture { show(page + 1) }
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            show(page + (value.translation.width < 0 ? 1 : -1))
        })
        .task(id: turn) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pageSeconds))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { page = (page + 1) % Self.lessons.count }
            }
        }
        .task(id: page) { await playDemo() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lesson.title). \(lesson.text)")
        .accessibilityHint("Double-tap for the next tip")
        .accessibilityAddTraits(.isButton)
    }

    private func show(_ index: Int) {
        let count = Self.lessons.count
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { page = (index + count) % count }
        turn += 1
    }

    @ViewBuilder
    private func art(_ art: Art) -> some View {
        switch art {
        case .rings:
            AccuracyRings(phase: .values(game: 86, days30: 78, months12: 71, solved: false), diameter: 56)
        case .analyse:
            AccuracyRings(phase: demo, diameter: 56)
        case .clock:
            Image(systemName: "stopwatch")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Palette.brand)
        case .device:
            Image(systemName: "cpu")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Palette.brand)
        }
    }

    /// The rings of the second lesson show what a tap does: grey, a spin, then the result.
    private func playDemo() async {
        guard Self.lessons[page].art == .analyse else { return }
        demo = .inactive
        try? await Task.sleep(for: .seconds(0.9))
        guard !Task.isCancelled else { return }
        demo = .busy
        try? await Task.sleep(for: .seconds(1.6))
        guard !Task.isCancelled else { return }
        demo = .values(game: 86, days30: 78, months12: 71, solved: false)
    }
}
