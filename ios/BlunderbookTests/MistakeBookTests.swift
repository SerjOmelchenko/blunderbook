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

final class MistakeBookTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func mistake(_ game: String, ply: Int = 10, fen: String? = nil, uci: String = "e2e4",
                         daysAgo: Double = 1, kinds: [MistakeCategory] = [.pattern(.undefendedPiece)],
                         severity: Severity = .mistake, clock: MistakeClock? = nil, opening: String? = nil,
                         review: MistakeReview? = nil, solved: Bool = false) -> MistakeOccurrence {
        var occurrence = MistakeOccurrence(gameKey: game, ply: ply, san: "e4", moveNumberLabel: "6.",
                                           severity: severity, phase: .opening, explanation: "", opponent: "bob",
                                           endTime: now.addingTimeInterval(-daysAgo * 86_400), color: .white,
                                           fenBefore: fen ?? "8/8/8/8/8/8/8/\(game) w - - 0 1", uci: uci,
                                           solvedAt: solved ? now : nil, kinds: kinds)
        occurrence.clock = clock
        occurrence.openingName = opening
        occurrence.review = review
        return occurrence
    }

    private func book(_ occurrences: [MistakeOccurrence]) -> MistakeBook {
        MistakeBook(occurrences: occurrences, now: now, calendar: calendar)
    }

    // MARK: Schedule

    func testCleanSolvesSpaceOutAndTheFourthCountsLearned() {
        var streak = 0
        var gaps: [Double?] = []
        for _ in 0..<4 {
            let next = MistakeSchedule.next(after: .clean, streak: streak, at: now)
            streak = next.streak
            gaps.append(next.dueAt.map { $0.timeIntervalSince(now) / 86_400 })
        }
        XCTAssertEqual(gaps, [3, 10, 30, nil])
        XCTAssertEqual(MistakeSchedule.next(after: .helped, streak: 2, at: now).streak, 0)
        XCTAssertEqual(MistakeSchedule.next(after: .revealed, streak: 2, at: now).dueAt, now.addingTimeInterval(86_400))
    }

    func testStateFollowsTheReview() {
        XCTAssertEqual(mistake("a").state(now: now, calendar: calendar), .new)
        let due = MistakeReview(drills: 1, streak: 1, lastAt: now, dueAt: now.addingTimeInterval(-60))
        XCTAssertEqual(mistake("a", review: due).state(now: now, calendar: calendar), .due)
        let later = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(mistake("a", review: MistakeReview(drills: 1, streak: 1, dueAt: later)).state(now: now, calendar: calendar),
                       .learning(later))
        XCTAssertEqual(mistake("a", review: MistakeReview(drills: 4, streak: 4)).state(now: now, calendar: calendar), .learned)
    }

    // MARK: Book

    func testTheSamePositionInSeveralGamesIsOnePuzzle() {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let book = book([mistake("a", fen: fen), mistake("b", fen: fen.replacingOccurrences(of: "0 1", with: "3 9")),
                         mistake("c")])
        XCTAssertEqual(book.errors, 3, "errors still count one by one")
        XCTAssertEqual(book.puzzles.count, 2)
        XCTAssertEqual(book.repeatedCount, 1)
        let repeated = book.puzzles[0]
        XCTAssertEqual(repeated.gameKey, "a", "the newest stands for the others")
        XCTAssertEqual(repeated.repeats, [MistakeRef(gameKey: "b", ply: 10)])
        XCTAssertTrue(repeated.repeatsSameMove)
        XCTAssertEqual(book.shown(kind: nil, focus: .repeated).map(\.gameKey), ["a"])
    }

    func testAPositionMissedTwiceInOneGameCountsThatGameOnce() throws {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let all = [mistake("a", ply: 20, fen: fen), mistake("a", ply: 10, fen: fen), mistake("b", fen: fen, daysAgo: 2)]
        let book = book(all)
        XCTAssertEqual(book.puzzles.map(\.repeats.count), [2], "a solve still counts for all three errors")
        // The card, narrowed or not, and the drill opened from the list or from a game.
        XCTAssertEqual(book.puzzles.map(\.gamesCount), [2])
        XCTAssertEqual(book.shown(kind: nil, focus: .repeated).map(\.gamesCount), [2])
        XCTAssertEqual(MistakeBook.errors(ofGame: "a", in: all).map(\.gamesCount), [2, 2])
        XCTAssertEqual(MistakeBook.errors(ofGame: "b", in: all).map(\.gamesCount), [2])
        XCTAssertEqual(mistake("c").gamesCount, 1)
    }

    func testTheBiggestLeakPrefersAPatternAndKnowsItsTrend() {
        let book = book([
            mistake("a", daysAgo: 2, kinds: [.pattern(.allowedFork)]),
            mistake("b", daysAgo: 40, kinds: [.pattern(.allowedFork)]),
            mistake("c", daysAgo: 45, kinds: [.pattern(.allowedFork)]),
            mistake("d", kinds: [.outcome(.evaluationLoss)]),
            mistake("e", kinds: [.outcome(.evaluationLoss)]),
            mistake("f", kinds: [.outcome(.evaluationLoss)]),
            mistake("g", kinds: [.outcome(.evaluationLoss)]),
        ])
        let leak = try? XCTUnwrap(book.leak)
        XCTAssertEqual(leak?.category, .pattern(.allowedFork))
        XCTAssertEqual(leak?.count, 3)
        XCTAssertEqual(leak?.trend, MistakeBook.Trend(recent: 1, previous: 2))
    }

    func testTheClockSortsErrorsIntoTraits() {
        let base: TimeInterval = 300
        let rushed = MistakeClock(spent: 2, remaining: 200, lowTime: 30, base: base)
        let short = MistakeClock(spent: 8, remaining: 12, lowTime: 30, base: base)
        let long = MistakeClock(spent: 40, remaining: 150, lowTime: 30, base: base)
        let book = book([mistake("a", severity: .blunder, clock: rushed), mistake("b", severity: .blunder, clock: short),
                         mistake("c", clock: long), mistake("d")])
        XCTAssertEqual(book.time.timed, 3, "no clock, no trait")
        XCTAssertEqual(book.time.counts, [.rushed: 1, .timeTrouble: 1, .longThink: 1])
        XCTAssertEqual(book.time.headline, "50% of your blunders took under 5 seconds")
        XCTAssertEqual(book.shown(kind: nil, focus: .time(.longThink)).map(\.gameKey), ["c"])
    }

    func testOpeningHotSpotsGroupVariationsAndSayWhere() {
        XCTAssertEqual(OpeningFamily.name("French Defense Exchange Variation"), "French Defense")
        XCTAssertEqual(OpeningFamily.name("Sicilian Defense: Najdorf Variation"), "Sicilian Defense")
        XCTAssertEqual(OpeningFamily.name("Scotch Game"), "Scotch Game")
        let book = book([mistake("a", ply: 14, opening: "French Defense Exchange Variation"),
                         mistake("b", ply: 18, opening: "French Defense Advance Variation"),
                         mistake("c", ply: 60, opening: "French Defense"),
                         mistake("d", ply: 10, opening: "Scotch Game")])
        XCTAssertEqual(book.hotSpots, [MistakeBook.HotSpot(name: "French Defense", count: 2, moves: 8...10)],
                       "past move 20 does not count, nor an opening with one error")
        XCTAssertEqual(book.shown(kind: nil, focus: .opening("French Defense")).map(\.gameKey), ["a", "b"])
    }

    func testTheListIsByWeek() {
        let book = book([mistake("a", daysAgo: 0), mistake("b", daysAgo: 7), mistake("c", daysAgo: 30)])
        let sections = book.sections(book.puzzles)
        XCTAssertEqual(sections.map(\.title).prefix(2), ["This week", "Last week"])
        XCTAssertEqual(sections.count, 3)
        XCTAssertEqual(sections[0].caption, "1 error in 1 game")
    }

    /// The clock panel says 2 rushed: the label over the narrowed list must say 2 as well, and
    /// the one made in the older game must not go missing because the newest was not rushed.
    func testANarrowedListCountsTheErrorsItsPanelCounts() {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let rushed = MistakeClock(spent: 2, remaining: 200, lowTime: 30, base: 300)
        let calm = MistakeClock(spent: 8, remaining: 200, lowTime: 30, base: 300)
        let book = book([mistake("a", fen: fen, daysAgo: 1, clock: calm, opening: "Italian Game"),
                         mistake("b", fen: fen, daysAgo: 30, kinds: [.pattern(.allowedFork)], clock: rushed, opening: "Italian Game"),
                         mistake("c", fen: fen, daysAgo: 31, clock: rushed, opening: "Italian Game"),
                         mistake("d", daysAgo: 2, clock: calm)])
        let focus = MistakeFocus.time(.rushed)
        XCTAssertEqual(book.count(focus), 2)
        XCTAssertEqual(book.shownCount(kind: nil, focus: focus), 2)
        XCTAssertEqual(book.shown(kind: nil, focus: focus).map(\.gameKey), ["b"], "listed once, as the newest that was rushed")
        XCTAssertEqual(book.shownCount(kind: .pattern(.allowedFork), focus: nil), 1)
        XCTAssertEqual(book.shown(kind: .pattern(.allowedFork), focus: nil).map(\.gameKey), ["b"])
        XCTAssertEqual(book.shownCount(kind: .pattern(.undefendedPiece), focus: focus), 1)
        let opening = MistakeFocus.opening("Italian Game")
        XCTAssertEqual(book.shownCount(kind: nil, focus: opening), book.count(opening))
        XCTAssertEqual(book.shownCount(kind: nil, focus: .repeated), book.count(.repeated))
        XCTAssertEqual(book.shownCount(kind: nil, focus: nil), book.errors)
    }

    /// Whatever Rushed and Time trouble list can be drilled in ten seconds, from the list, a
    /// session and the widget alike.
    @MainActor
    func testARepeatOnceMadeAgainstTheClockOffersTheSpeedDrill() throws {
        let fen = ChessBoard.startFEN
        let calm = MistakeClock(spent: 8, remaining: 200, lowTime: 30, base: 300)
        let rushed = MistakeClock(spent: 2, remaining: 200, lowTime: 30, base: 300)
        let short = MistakeClock(spent: 8, remaining: 12, lowTime: 30, base: 300)
        for (trait, clock) in [(TimeTrait.rushed, rushed), (.timeTrouble, short)] {
            let book = book([mistake("a", fen: fen, daysAgo: 1, clock: calm), mistake("b", fen: fen, daysAgo: 9, clock: clock)])
            let listed = try XCTUnwrap(book.shown(kind: nil, focus: .time(trait)).first)
            XCTAssertEqual(listed.gameKey, "b", "the card is the error that was against the clock")
            XCTAssertTrue(listed.has(trait))
            XCTAssertEqual(listed.repeats, [MistakeRef(gameKey: "a", ply: 10)])
            XCTAssertEqual(book.sections([listed], focus: .time(trait)).map(\.title), ["Last week"], "under the week it was made")
            XCTAssertEqual(book.sections([listed], focus: .time(trait)).map(\.caption), ["1 error in 1 game"])
            for puzzle in [listed, try XCTUnwrap(book.newestUnsolved), try XCTUnwrap(book.trainingPick().first)] {
                XCTAssertTrue(MistakeDrillModel(occurrence: puzzle).offersSpeedDrill)
            }
        }
        let never = book([mistake("a", fen: fen, daysAgo: 1, clock: calm), mistake("b", fen: fen, daysAgo: 9, clock: calm)])
        XCTAssertFalse(MistakeDrillModel(occurrence: try XCTUnwrap(never.newestUnsolved)).offersSpeedDrill)
    }

    /// Opened from a game's rings, the list holds that game's errors alone, but a repeated
    /// position is still the same puzzle: every game is solved with it and the drill is offered.
    @MainActor
    func testOneGamesErrorsKnowTheirRepeats() throws {
        let fen = ChessBoard.startFEN
        let calm = MistakeClock(spent: 8, remaining: 200, lowTime: 30, base: 300)
        let rushed = MistakeClock(spent: 2, remaining: 200, lowTime: 30, base: 300)
        let every = [mistake("a", fen: fen, daysAgo: 1, clock: calm), mistake("b", fen: fen, daysAgo: 9, clock: rushed),
                     mistake("c", daysAgo: 10)]
        let one = book(MistakeBook.errors(ofGame: "a", in: every))
        XCTAssertEqual(one.all.map(\.gameKey), ["a"])
        let puzzle = try XCTUnwrap(one.puzzles.first)
        XCTAssertEqual(puzzle.repeats, [MistakeRef(gameKey: "b", ply: 10)])
        XCTAssertTrue(MistakeDrillModel(occurrence: puzzle).offersSpeedDrill)
        XCTAssertEqual(MistakeBook.errors(ofGame: "c", in: every).first?.repeats, [])
    }

    /// The sample page shows what it promises: errors against the clock, a drill in ten seconds,
    /// and one position missed in three games as one puzzle.
    @MainActor
    func testTheSamplePageShowsItsOwnFeatures() throws {
        let book = MistakeBook(occurrences: SampleMistakes.occurrences(solved: SampleMistakes.initiallySolved))
        XCTAssertEqual(book.all.count, 8)
        XCTAssertEqual(book.puzzles.count, 6)
        XCTAssertEqual(book.repeatedCount, 1)
        let repeated = try XCTUnwrap(book.puzzles.first { !$0.repeats.isEmpty })
        XCTAssertEqual(repeated.repeats.count, 2)
        XCTAssertTrue(repeated.repeatsSameMove)
        XCTAssertGreaterThan(book.count(.time(.rushed)), 0)
        XCTAssertTrue(book.puzzles.contains { MistakeDrillModel(occurrence: $0).offersSpeedDrill })
        XCTAssertEqual(book.all.map(\.endTime), book.all.map(\.endTime).sorted(by: >), "newest first")
    }

    func testTheSpeedDrillSaysWhatItDoes() {
        XCTAssertEqual(MistakeDrillModel.speedDrillTitle(isOn: false), "Try it in 10 seconds")
        XCTAssertEqual(MistakeDrillModel.speedDrillTitle(isOn: true), "10 seconds: on")
    }

    /// Solved, and an older game with the same position analysed afterwards: the tab says solved,
    /// so the widget must not wait for it. Solved once and missed again is a new mistake.
    func testAPositionSolvedInItsNewestGameWaitsForNothing() {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let settled = book([mistake("a", fen: fen, daysAgo: 1, solved: true), mistake("b", fen: fen, daysAgo: 9)])
        XCTAssertNil(settled.newestUnsolved)
        XCTAssertTrue(settled.isAllClear)
        XCTAssertEqual(settled.errors - settled.solved, 0)
        XCTAssertEqual(settled.backlog.solved, 2)
        let again = book([mistake("a", fen: fen, daysAgo: 1), mistake("b", fen: fen, daysAgo: 9, solved: true)])
        XCTAssertEqual(again.newestUnsolved?.gameKey, "a")
        XCTAssertEqual(again.errors - again.solved, 2, "missed again, it waits in both games")
    }

    /// The case a review found: solved in the tab, but New again in the older game's own list.
    func testOneGamesErrorStandsWhereTheNewestDoes() throws {
        let later = MistakeReview(drills: 1, streak: 1, firstResult: "clean", lastAt: now, dueAt: now.addingTimeInterval(3 * 86_400))
        let every = [mistake("a", fen: ChessBoard.startFEN, daysAgo: 1, review: later, solved: true),
                     mistake("b", fen: ChessBoard.startFEN, daysAgo: 9)]
        // The opened game's errors come first in the list, whatever its date.
        for list in [every, every.reversed()] {
            let one = book(MistakeBook.errors(ofGame: "b", in: list))
            let error = try XCTUnwrap(one.puzzles.first)
            XCTAssertTrue(error.isSolved)
            XCTAssertEqual(error.state(now: now, calendar: calendar), book(every).puzzles[0].state(now: now, calendar: calendar))
            XCTAssertTrue(one.trainingPick().isEmpty)
        }
    }

    /// Under a narrowing every card shows an error it asked for, newest first, and the weeks add
    /// up to the label.
    func testTheWeeksOfANarrowedListAddUpToItsLabel() {
        let fens = ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "8/8/8/8/8/8/8/K1k5 w - - 0 1"]
        let rushed = MistakeClock(spent: 2, remaining: 200, lowTime: 30, base: 300)
        let calm = MistakeClock(spent: 8, remaining: 200, lowTime: 30, base: 300)
        let book = book([mistake("a", fen: fens[0], daysAgo: 0, clock: calm, solved: true),
                         mistake("b", fen: fens[1], daysAgo: 0, clock: rushed),
                         mistake("c", daysAgo: 7, clock: rushed),
                         mistake("d", fen: fens[1], daysAgo: 8, clock: rushed),
                         mistake("e", fen: fens[0], daysAgo: 30, clock: rushed),
                         mistake("f", fen: fens[0], daysAgo: 40, clock: rushed)])
        for focus in [MistakeFocus.time(.rushed), nil] {
            let shown = book.shown(kind: nil, focus: focus)
            let sections = book.sections(shown, focus: focus)
            XCTAssertEqual(sections.reduce(0) { $0 + $1.errors.count }, book.shownCount(kind: nil, focus: focus))
            XCTAssertEqual(shown.map(\.endTime), shown.map(\.endTime).sorted(by: >))
            XCTAssertEqual(Set(sections.map(\.start)).count, sections.count, "a week has one heading")
        }
        let shown = book.shown(kind: nil, focus: .time(.rushed))
        XCTAssertEqual(shown.map(\.gameKey), ["b", "c", "e"])
        XCTAssertTrue(shown.allSatisfy { $0.has(.rushed) })
        XCTAssertTrue(shown[2].isSolved, "a position is as solved as its newest error")
        XCTAssertEqual(Set(shown[2].repeats.map(\.gameKey)), ["a", "f"], "a solve still counts for every game")
        XCTAssertEqual(book.sections(shown, focus: .time(.rushed)).map(\.caption),
                       ["2 errors in 2 games, 1 earlier", "1 error in 1 game", "2 errors in 2 games, 1 earlier"])
    }

    func testAWeekCountsWhatItsCardsStandForHoweverManyAreListed() {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let book = book([mistake("a", fen: fen, daysAgo: 0), mistake("b", fen: fen, daysAgo: 0),
                         mistake("c", daysAgo: 0), mistake("d", fen: fen, daysAgo: 60)])
        let sections = book.sections(book.puzzles)
        XCTAssertEqual(sections.map(\.caption), ["4 errors in 4 games, 1 earlier"], "the one from two months ago is said to be")
        let first = MistakeBook.prefix(1, of: sections)
        XCTAssertEqual(first.map(\.items.count), [1])
        XCTAssertEqual(first.map(\.caption), ["4 errors in 4 games, 1 earlier"], "a shortened list keeps the week's count")
    }

    /// What the widget opens: the drill must know the other games, or a solve counts for one.
    func testTheNewestUnsolvedCarriesItsRepeats() {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let book = book([mistake("solved", solved: true), mistake("a", fen: fen, daysAgo: 2), mistake("b", fen: fen, daysAgo: 3)])
        XCTAssertEqual(book.newestUnsolved?.gameKey, "a")
        XCTAssertEqual(book.newestUnsolved?.repeats, [MistakeRef(gameKey: "b", ply: 10)])
    }

    func testTrainingTakesDueFirstThenTheLeakThenTheNewest() {
        let due = MistakeReview(drills: 1, streak: 1, lastAt: now.addingTimeInterval(-3 * 86_400),
                                dueAt: now.addingTimeInterval(-60))
        let later = MistakeReview(drills: 1, streak: 1, dueAt: now.addingTimeInterval(5 * 86_400))
        let book = book([
            mistake("new1", daysAgo: 1, kinds: [.outcome(.evaluationLoss)]),
            mistake("new2", daysAgo: 2, kinds: [.outcome(.evaluationLoss)]),
            mistake("fork1", daysAgo: 3, kinds: [.pattern(.allowedFork)]),
            mistake("fork2", daysAgo: 4, kinds: [.pattern(.allowedFork)]),
            mistake("fork3", daysAgo: 5, kinds: [.pattern(.allowedFork)]),
            mistake("due", daysAgo: 6, review: due, solved: true),
            mistake("waiting", daysAgo: 7, review: later, solved: true),
        ])
        XCTAssertEqual(book.trainingPick().map(\.gameKey), ["due", "fork1", "fork2", "new1", "new2"])
        XCTAssertEqual(book.trainingCaption, "1 due \u{00B7} 4 new")
        XCTAssertEqual(book.dueToday, 1)
        XCTAssertFalse(book.isAllClear)
    }

    func testAllClearWhenEverythingIsSolvedAndNothingDue() {
        let later = now.addingTimeInterval(2 * 86_400)
        let book = book([mistake("a", review: MistakeReview(drills: 1, streak: 1, firstResult: "clean", dueAt: later), solved: true),
                         mistake("b", review: MistakeReview(drills: 1, streak: 0, firstResult: "helped", dueAt: later), solved: true)])
        XCTAssertTrue(book.isAllClear)
        XCTAssertEqual(book.firstTry, 0.5)
        XCTAssertEqual(book.dueCleared, 1, "nothing due counts as done")
        XCTAssertEqual(book.nextReview?.count, 2)
        XCTAssertTrue(book.trainingPick().isEmpty)
    }
}
