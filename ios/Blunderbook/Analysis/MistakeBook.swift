//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import Foundation

// MARK: - Time

/// How the clock stood when a mistake was played.
enum TimeTrait: String, CaseIterable, Hashable, Identifiable {
    /// Played in under five seconds.
    case rushed
    /// Played short of time (`GameClock.lowTime`).
    case timeTrouble
    /// After a long think: a twelfth of the starting time, at least 15 seconds.
    case longThink

    static let rushedSeconds: TimeInterval = 5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rushed: return "Rushed"
        case .timeTrouble: return "Time trouble"
        case .longThink: return "Long think"
        }
    }

    var caption: String {
        switch self {
        case .rushed: return "under 5 s"
        case .timeTrouble: return "short of time"
        case .longThink: return "thought long"
        }
    }

    var symbol: String {
        switch self {
        case .rushed: return "bolt.fill"
        case .timeTrouble: return "hourglass.bottomhalf.filled"
        case .longThink: return "clock"
        }
    }

    func matches(_ clock: MistakeClock) -> Bool {
        switch self {
        case .rushed:
            return (clock.spent ?? .infinity) < Self.rushedSeconds
        case .timeTrouble:
            return (clock.remaining ?? .infinity) < clock.lowTime
        case .longThink:
            return (clock.spent ?? 0) >= max(15, clock.base / 12)
        }
    }
}

extension MistakeOccurrence {
    func has(_ trait: TimeTrait) -> Bool { clock.map(trait.matches) ?? false }

    /// The speed drill is offered for mistakes made against the clock, in this game or in
    /// another one with the same position.
    var isAgainstTheClock: Bool { has(.rushed) || has(.timeTrouble) || repeatsAgainstTheClock }

    /// The evaluation before and after, from the player's side: "+1.2 → −3.4".
    var swingText: String {
        "\(Self.short(scoreBefore.fromWhite(to: color))) \u{2192} \(Self.short(scoreAfter.fromWhite(to: color)))"
    }

    /// One decimal, or a mate count.
    static func short(_ score: EngineScore) -> String {
        switch score {
        case .centipawns(let value):
            return String(format: "%@%.1f", value >= 0 ? "+" : "\u{2212}", abs(Double(value) / 100))
        default:
            return score.displayText
        }
    }

    /// The order of every list of errors: by game, newest first, then by move.
    func isNewer(than other: MistakeOccurrence) -> Bool {
        if endTime != other.endTime { return endTime > other.endTime }
        return gameKey != other.gameKey ? gameKey > other.gameKey : ply < other.ply
    }

    /// The same error, as solved and as drilled as `newest`, the newest one of its position.
    func settled(by newest: MistakeOccurrence?) -> MistakeOccurrence {
        guard let newest else { return self }
        var error = self
        error.solvedAt = newest.solvedAt
        error.review = newest.review
        return error
    }

    /// Same pieces, side to move, castling and en passant: the same position in another game.
    var positionKey: String { fenBefore.split(separator: " ").prefix(4).joined(separator: " ") }
}

// MARK: - Focus

/// A narrowing of the list beside its kind: one way of meeting the clock, one opening, or the
/// positions that keep going wrong.
enum MistakeFocus: Hashable {
    case time(TimeTrait)
    case opening(String)
    case repeated

    var title: String {
        switch self {
        case .time(let trait): return trait.title
        case .opening(let name): return name
        case .repeated: return "Repeated positions"
        }
    }

    var symbol: String {
        switch self {
        case .time(let trait): return trait.symbol
        case .opening: return "book.closed"
        case .repeated: return "square.on.square"
        }
    }
}

// MARK: - Openings

enum OpeningFamily {
    /// "French Defense Exchange Variation" → "French Defense", "Sicilian Defense: Najdorf
    /// Variation" → "Sicilian Defense": the name up to its first defence, game, opening, gambit,
    /// attack or system, so the variations of one opening count together.
    static func name(_ provider: String?) -> String? {
        guard let provider, !provider.isEmpty else { return nil }
        let head = provider.split(separator: ":").first.map(String.init) ?? provider
        var words: [Substring] = []
        for word in head.split(separator: " ") {
            words.append(word)
            if ["Defense", "Defence", "Game", "Opening", "Gambit", "Attack", "System"].contains(word) { break }
        }
        return words.joined(separator: " ")
    }

    /// Errors up to this move number count as the opening's.
    static let lastMove = 20
}

// MARK: - Book

/// The Mistakes tab worked out from its errors: what to drill, the biggest leak, how the clock
/// played in, where in the openings it goes wrong, and the list by week. Errors count one by
/// one; a position missed in several games is one puzzle, shown once.
struct MistakeBook {
    struct Leak: Equatable {
        var category: MistakeCategory
        var count: Int
        /// Of all errors.
        var share: Double
        /// In the last 30 days and the 30 before.
        var trend: Trend?
    }

    struct Trend: Equatable {
        var recent: Int
        var previous: Int
        var delta: Int { recent - previous }
    }

    struct TimeProfile: Equatable {
        /// Errors with a clock.
        var timed = 0
        var counts: [TimeTrait: Int] = [:]
        var timedBlunders = 0
        var rushedBlunders = 0

        func share(_ trait: TimeTrait) -> Double { timed > 0 ? Double(counts[trait] ?? 0) / Double(timed) : 0 }

        /// The one fact worth a line, when the clock shows a habit.
        var headline: String? {
            if timedBlunders >= 2, rushedBlunders > 0 {
                let percent = Int((Double(rushedBlunders) / Double(timedBlunders) * 100).rounded())
                return "\(percent)% of your blunders took under 5 seconds"
            }
            let trouble = counts[.timeTrouble] ?? 0
            if trouble > 0 { return "\(trouble) of \(timed) errors came short of time" }
            let rushed = counts[.rushed] ?? 0
            if rushed > 0 { return "\(rushed) of \(timed) errors took under 5 seconds" }
            return nil
        }
    }

    struct HotSpot: Equatable, Identifiable {
        var name: String
        var count: Int
        /// Where most of them fall, by move number.
        var moves: ClosedRange<Int>
        var id: String { name }

        var movesText: String {
            moves.lowerBound == moves.upperBound ? "move \(moves.lowerBound)" : "moves \(moves.lowerBound)\u{2013}\(moves.upperBound)"
        }
    }

    struct Section: Identifiable, Equatable {
        var start: Date
        var title: String
        /// The puzzles listed under it.
        var items: [MistakeOccurrence]
        /// The errors they stand for, counted one by one, so the weeks add up to the list's label.
        var errors: [MistakeRef]
        /// How many of those were made before that week, in older games with the same position.
        var earlier = 0
        /// Under Repeated positions, whose label counts positions, the weeks count them too.
        var countsPositions = false
        var id: Date { start }

        var caption: String {
            if countsPositions { return "\(items.count) position\(items.count == 1 ? "" : "s")" }
            let games = Set(errors.map(\.gameKey)).count
            return "\(errors.count) error\(errors.count == 1 ? "" : "s") in \(games) game\(games == 1 ? "" : "s")"
                + (earlier > 0 ? ", \(earlier) earlier" : "")
        }
    }

    /// Every error, newest first.
    let all: [MistakeOccurrence]
    /// One per position: the newest, carrying the others as `repeats`.
    let puzzles: [MistakeOccurrence]
    /// Every error a repeated puzzle stands for, newest first, by the id of each of them.
    private let repeatedErrors: [String: [MistakeOccurrence]]
    let backlog: MistakeBacklog
    let trends: [MistakeCategory: Trend]
    let leak: Leak?
    let time: TimeProfile
    let hotSpots: [HotSpot]
    let repeatedCount: Int
    let dueToday: Int
    let reviewedToday: Int
    let firstTry: Double?
    let now: Date
    private let calendar: Calendar

    static let empty = MistakeBook(occurrences: [])

    /// One game's errors out of `all`, each knowing the same position in the other games and
    /// standing where its newest error stands, so a drill opened from the game is the one the
    /// whole list opens.
    static func errors(ofGame gameKey: String, in all: [MistakeOccurrence]) -> [MistakeOccurrence] {
        let byPosition = Dictionary(grouping: all.filter { !$0.fenBefore.isEmpty }, by: \.positionKey)
        return all.filter { $0.gameKey == gameKey }.map { error in
            let others = (byPosition[error.positionKey] ?? []).filter { $0.id != error.id }
            guard others.contains(where: { $0.gameKey != gameKey }) else { return error }
            var error = error
            error.repeats = others.map(\.ref)
            error.repeatsSameMove = others.allSatisfy { $0.uci == error.uci }
            error.repeatsAgainstTheClock = others.contains(where: \.isAgainstTheClock)
            return error.settled(by: ([error] + others).min { $0.isNewer(than: $1) })
        }
    }

    init(occurrences: [MistakeOccurrence], now: Date = Date(), calendar: Calendar = .current) {
        var occurrences = occurrences
        self.now = now
        self.calendar = calendar

        // Repeats: the same position in more than one game.
        var byPosition: [String: [Int]] = [:]
        for (index, occurrence) in occurrences.enumerated() where !occurrence.fenBefore.isEmpty {
            byPosition[occurrence.positionKey, default: []].append(index)
        }
        var hidden = Set<Int>()
        var puzzles: [MistakeOccurrence] = []
        var repeatedErrors: [String: [MistakeOccurrence]] = [:]
        var repeated = 0
        for (index, occurrence) in occurrences.enumerated() where !hidden.contains(index) {
            var puzzle = occurrence
            let members = (byPosition[occurrence.positionKey] ?? []).filter { $0 != index }
            if !occurrence.fenBefore.isEmpty, Set(members.map { occurrences[$0].gameKey } + [occurrence.gameKey]).count > 1 {
                puzzle.repeats = members.map { occurrences[$0].ref }
                puzzle.repeatsSameMove = members.allSatisfy { occurrences[$0].uci == occurrence.uci }
                puzzle.repeatsAgainstTheClock = members.contains { occurrences[$0].isAgainstTheClock }
                hidden.formUnion(members)
                // The rule of `SettledMistakes`: a position stands where its newest error does,
                // in every game, even one analysed after the solve.
                for member in members { occurrences[member] = occurrences[member].settled(by: occurrence) }
                let errors = [occurrence] + members.map { occurrences[$0] }
                for error in errors { repeatedErrors[error.id] = errors }
                repeated += 1
            }
            puzzles.append(puzzle)
        }
        self.all = occurrences
        self.puzzles = puzzles
        self.repeatedErrors = repeatedErrors
        self.repeatedCount = repeated
        self.backlog = MistakeBacklog(counting: occurrences)

        // Trends: the last 30 days against the 30 before.
        let recentStart = now.addingTimeInterval(-30 * 86_400), previousStart = now.addingTimeInterval(-60 * 86_400)
        var trends: [MistakeCategory: Trend] = [:]
        for occurrence in occurrences {
            for kind in occurrence.kinds {
                if occurrence.endTime >= recentStart { trends[kind, default: Trend(recent: 0, previous: 0)].recent += 1 }
                else if occurrence.endTime >= previousStart { trends[kind, default: Trend(recent: 0, previous: 0)].previous += 1 }
            }
        }
        self.trends = trends

        // The biggest leak: the commonest pattern seen at least twice, otherwise the commonest
        // kind seen twice. With every kind seen once there is no leak to speak of.
        let kinds = backlog.kinds.filter { $0.count >= 2 }
        let pick = kinds.filter(\.category.isPattern).max { $0.count < $1.count } ?? kinds.max { $0.count < $1.count }
        self.leak = pick.map { kind in
            Leak(category: kind.category, count: kind.count,
                 share: occurrences.isEmpty ? 0 : Double(kind.count) / Double(occurrences.count),
                 trend: trends[kind.category])
        }

        // The clock.
        var time = TimeProfile()
        for occurrence in occurrences {
            guard let clock = occurrence.clock, clock.spent != nil || clock.remaining != nil else { continue }
            time.timed += 1
            for trait in TimeTrait.allCases where trait.matches(clock) { time.counts[trait, default: 0] += 1 }
            if occurrence.severity == .blunder {
                time.timedBlunders += 1
                if TimeTrait.rushed.matches(clock) { time.rushedBlunders += 1 }
            }
        }
        self.time = time

        // Openings: errors in the first 20 moves, by opening.
        var byOpening: [String: [Int]] = [:]
        for occurrence in occurrences {
            let moveNumber = occurrence.ply / 2 + 1
            guard moveNumber <= OpeningFamily.lastMove, let name = OpeningFamily.name(occurrence.openingName) else { continue }
            byOpening[name, default: []].append(moveNumber)
        }
        self.hotSpots = byOpening.compactMap { name, moves -> HotSpot? in
            guard moves.count >= 2 else { return nil }
            let sorted = moves.sorted()
            let low = sorted[sorted.count / 4], high = sorted[min(sorted.count - 1, sorted.count * 3 / 4)]
            return HotSpot(name: name, count: moves.count, moves: low...high)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        .prefix(3).map { $0 }

        // Drills, by puzzle.
        let startOfToday = calendar.startOfDay(for: now)
        self.dueToday = puzzles.filter { $0.state(now: now, calendar: calendar) == .due }.count
        self.reviewedToday = puzzles.filter { ($0.review?.lastAt ?? .distantPast) >= startOfToday }.count
        let firsts = puzzles.compactMap { $0.review?.firstResult.flatMap(DrillResult.init(rawValue:)) }
        self.firstTry = firsts.isEmpty ? nil : Double(firsts.filter { $0 == .clean }.count) / Double(firsts.count)
    }

    // MARK: Figures

    var errors: Int { all.count }
    var solved: Int { all.filter(\.isSolved).count }
    var solvedShare: Double { errors > 0 ? Double(solved) / Double(errors) : 0 }
    /// Today's due puzzles done, of all that were due; with nothing due, all done.
    var dueCleared: Double {
        reviewedToday + dueToday > 0 ? Double(reviewedToday) / Double(reviewedToday + dueToday) : 1
    }
    /// The most recent puzzle not solved yet.
    var newestUnsolved: MistakeOccurrence? { puzzles.first { !$0.isSolved } }
    var unsolvedPuzzles: Int { puzzles.filter { !$0.isSolved }.count }
    /// Every puzzle solved and none due.
    var isAllClear: Bool { errors > 0 && unsolvedPuzzles == 0 && dueToday == 0 }

    /// The next day a puzzle comes back, and how many come back that day.
    var nextReview: (date: Date, count: Int)? {
        let dates = puzzles.compactMap { puzzle -> Date? in
            if case .learning(let date) = puzzle.state(now: now, calendar: calendar) { return date }
            return nil
        }
        guard let first = dates.min() else { return nil }
        return (first, dates.filter { calendar.isDate($0, inSameDayAs: first) }.count)
    }

    func count(_ focus: MistakeFocus) -> Int {
        switch focus {
        case .time(let trait): return time.counts[trait] ?? 0
        case .opening(let name): return hotSpots.first { $0.name == name }?.count ?? 0
        case .repeated: return repeatedCount
        }
    }

    // MARK: List

    /// Every error `puzzle` stands for: itself, and the same position in other games.
    private func errors(of puzzle: MistakeOccurrence) -> [MistakeOccurrence] {
        repeatedErrors[puzzle.id] ?? [puzzle]
    }

    private func matches(_ error: MistakeOccurrence, kind: MistakeCategory?, focus: MistakeFocus?) -> Bool {
        if let kind, !error.kinds.contains(kind) { return false }
        switch focus {
        case .time(let trait)?: return error.has(trait)
        case .opening(let name)?:
            return error.ply / 2 + 1 <= OpeningFamily.lastMove && OpeningFamily.name(error.openingName) == name
        case .repeated?, nil: return true
        }
    }

    /// The puzzles to list, newest first. Under a narrowing each is shown as the newest error the
    /// narrowing asks for, so its clock, kind and week are the ones asked about; it stays the
    /// same puzzle, as solved as its newest error, and a solve counts for every game.
    func shown(kind: MistakeCategory?, focus: MistakeFocus?) -> [MistakeOccurrence] {
        let shown = puzzles.compactMap { puzzle -> MistakeOccurrence? in
            if focus == .repeated, puzzle.repeats.isEmpty { return nil }
            let errors = errors(of: puzzle)
            guard var card = errors.first(where: { matches($0, kind: kind, focus: focus) }) else { return nil }
            if card.id == puzzle.id { return puzzle }
            let others = errors.filter { $0.id != card.id }
            card.repeats = others.map(\.ref)
            card.repeatsSameMove = puzzle.repeatsSameMove
            card.repeatsAgainstTheClock = others.contains(where: \.isAgainstTheClock)
            card.solvedAt = puzzle.solvedAt
            card.review = puzzle.review
            return card
        }
        return shown.enumerated().sorted {
            $0.element.endTime != $1.element.endTime ? $0.element.endTime > $1.element.endTime : $0.offset < $1.offset
        }.map(\.element)
    }

    /// What a narrowing's label counts, the way the panels above the list count it: errors one
    /// by one, and repeated positions by position.
    func shownCount(kind: MistakeCategory?, focus: MistakeFocus?) -> Int {
        let puzzles = shown(kind: kind, focus: focus)
        if focus == .repeated { return puzzles.count }
        return puzzles.reduce(0) { total, puzzle in
            total + errors(of: puzzle).filter { matches($0, kind: kind, focus: focus) }.count
        }
    }

    /// `items` by the week their game ended: "This week", "Last week", then the dates. Each week
    /// counts the errors its puzzles stand for that `kind` and `focus` ask for.
    func sections(_ items: [MistakeOccurrence], kind: MistakeCategory? = nil, focus: MistakeFocus? = nil) -> [Section] {
        var sections: [Section] = []
        let thisWeek = RatingSeries.start(of: now, period: .week, calendar: calendar)
        for item in items {
            let start = RatingSeries.start(of: item.endTime, period: .week, calendar: calendar)
            if sections.last?.start != start {
                sections.append(Section(start: start, title: title(week: start, thisWeek: thisWeek), items: [], errors: [],
                                        countsPositions: focus == .repeated))
            }
            sections[sections.count - 1].items.append(item)
            let made = errors(of: item).filter { matches($0, kind: kind, focus: focus) }
            sections[sections.count - 1].errors += made.map(\.ref)
            sections[sections.count - 1].earlier += made.filter { $0.endTime < start }.count
        }
        return sections
    }

    /// The first `limit` puzzles of `sections`, each week keeping its full count.
    static func prefix(_ limit: Int, of sections: [Section]) -> [Section] {
        var left = limit
        return sections.compactMap { section in
            guard left > 0 else { return nil }
            var section = section
            section.items = Array(section.items.prefix(left))
            left -= section.items.count
            return section
        }
    }

    private func title(week start: Date, thisWeek: Date) -> String {
        if start == thisWeek { return "This week" }
        if let last = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek), start == last { return "Last week" }
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let sameYear = calendar.isDate(start, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let first = start.formatted(style)
        let last = calendar.isDate(start, equalTo: end, toGranularity: .month) ? end.formatted(.dateTime.day()) : end.formatted(style)
        return "\(first) \u{2013} \(last)" + (sameYear ? "" : ", \(start.formatted(.dateTime.year()))")
    }

    // MARK: Training

    /// What a training session drills: puzzles due, oldest first, then new ones — up to two of the
    /// biggest leak first, then the newest.
    func trainingPick(count: Int = 5) -> [MistakeOccurrence] {
        let due = puzzles.filter { $0.state(now: now, calendar: calendar) == .due }
            .sorted { ($0.review?.dueAt ?? now) < ($1.review?.dueAt ?? now) }
        var pick = Array(due.prefix(count))
        let fresh = puzzles.filter { !$0.isSolved && $0.state(now: now, calendar: calendar) == .new }
        if let leak, pick.count < count {
            pick += fresh.filter { $0.kinds.contains(leak.category) }.prefix(min(2, count - pick.count))
        }
        for puzzle in fresh where pick.count < count && !pick.contains(where: { $0.id == puzzle.id }) {
            pick.append(puzzle)
        }
        return pick
    }

    /// The training button's line: "3 due · 2 new".
    var trainingCaption: String {
        let pick = trainingPick()
        let due = pick.filter { $0.state(now: now, calendar: calendar) == .due }.count
        let fresh = pick.count - due
        return [due > 0 ? "\(due) due" : nil, fresh > 0 ? "\(fresh) new" : nil].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}
