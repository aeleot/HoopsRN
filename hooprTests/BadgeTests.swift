import XCTest
@testable import hoopr

/// Pins the badge system (the Home redesign, 2026-11-11): the starter catalog's
/// shape, how progress is measured, which badge is "next", and the words the
/// card and the sheet use. Pure and `nonisolated`, so no service or Firebase.
final class BadgeTests: XCTestCase {

    // MARK: - The catalog

    func testEveryBadgeHasAUniqueIdAndAPositiveTarget() {
        let ids = Badge.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate ids: \(ids)")
        for badge in Badge.all {
            XCTAssertGreaterThan(badge.target, 0, badge.id)
            XCTAssertFalse(badge.name.isEmpty, badge.id)
            XCTAssertFalse(badge.goal.isEmpty, badge.id)
        }
    }

    /// Each metric's ladder climbs, so a new step can't land out of sequence
    /// and the sheet reads bottom to top within a metric.
    func testEachLaddersTargetsRiseInCatalogOrder() {
        for metric in Badge.Metric.allCases {
            let targets = Badge.all.filter { $0.metric == metric }.map(\.target)
            XCTAssertFalse(targets.isEmpty, "\(metric) has no badge")
            XCTAssertEqual(targets, targets.sorted(), "\(metric): \(targets)")
            XCTAssertEqual(Set(targets).count, targets.count, "\(metric) repeats a target")
        }
    }

    /// Every ladder starts with a first step a new player can reach in a
    /// week or two, so the card always has something near.
    func testEveryLadderStartsLow() {
        for metric in Badge.Metric.allCases {
            let first = Badge.all.first { $0.metric == metric }!
            XCTAssertLessThanOrEqual(first.target, 4, "\(metric) starts at \(first.target)")
        }
    }

    // MARK: - Progress

    private func progress(
        runs: Int = 0, courts: Int = 0, hosted: Int = 0, streak: Int = 0, squadWins: Int = 0
    ) -> [BadgeProgress] {
        BadgeProgress.all(for: BadgeInputs(runs: runs, courts: courts, hosted: hosted, streak: streak, squadWins: squadWins))
    }

    private func item(_ id: String, in progress: [BadgeProgress]) -> BadgeProgress {
        progress.first { $0.id == id }!
    }

    func testProgressCoversTheWholeCatalogInOrder() {
        XCTAssertEqual(progress().map(\.id), Badge.all.map(\.id))
    }

    /// The mockup's player: 27 runs at 4 courts, 9 hosted, a 4-week streak.
    func testTheMockupsPlayerHasEarnedTheChipsItShows() {
        let all = progress(runs: 27, courts: 4, hosted: 9, streak: 4)

        let earned = BadgeProgress.earned(in: all).map(\.badge.name)
        XCTAssertEqual(earned, ["First run", "Regular", "Veteran", "Explorer", "Host", "On a roll"])
        XCTAssertFalse(item("century", in: all).isEarned)
    }

    func testAnEarnedBadgeReadsEarnedAndIsFull() {
        let regular = item("regular", in: progress(runs: 27))
        XCTAssertTrue(regular.isEarned)
        XCTAssertEqual(regular.remaining, 0)
        XCTAssertEqual(regular.fraction, 1)
        XCTAssertEqual(regular.remainingText, "Earned")
        XCTAssertEqual(regular.countText, "10 of 10 runs", "clamped, never 27 of 10")
    }

    func testAnUnearnedBadgeSaysHowFarToGo() {
        let hopper = item("court-hopper", in: progress(courts: 4))
        XCTAssertFalse(hopper.isEarned)
        XCTAssertEqual(hopper.remaining, 6)
        XCTAssertEqual(hopper.fraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(hopper.remainingText, "6 more courts to go")
        XCTAssertEqual(hopper.countText, "4 of 10 courts")
    }

    func testTheUnitsReadNaturallyAtOne() {
        XCTAssertEqual(item("host", in: progress()).remainingText, "1 more run to host")
        XCTAssertEqual(item("first-w", in: progress()).remainingText, "1 more win to go")
        XCTAssertEqual(item("on-a-roll", in: progress(streak: 3)).remainingText, "1 more week to go")
        XCTAssertEqual(item("first-run", in: progress()).remainingText, "1 more run to go")
        XCTAssertEqual(item("unbroken", in: progress(streak: 4)).remainingText, "8 more weeks to go")
    }

    // MARK: - Which badge is next

    func testANewAccountsNextBadgeIsTheFirstRun() {
        XCTAssertEqual(BadgeProgress.next(in: progress())?.id, "first-run")
    }

    /// Furthest along by fraction wins: 9 of 10 hosted beats 27 of 100 runs
    /// and 4 of 10 courts.
    func testTheNextBadgeIsTheOneFurthestAlong() {
        let next = BadgeProgress.next(in: progress(runs: 27, courts: 4, hosted: 9, streak: 4))
        XCTAssertEqual(next?.id, "commissioner")
        XCTAssertEqual(next?.remainingText, "1 more run to host")
    }

    /// Equal fractions: the one with fewer to go, then catalog order.
    func testTiesBreakOnFewestRemainingThenCatalogOrder() {
        // Half way on both: 5 of 10 courts (5 to go) and 50 of 100 runs (50 to go).
        XCTAssertEqual(BadgeProgress.next(in: progress(runs: 50, courts: 5, hosted: 1, streak: 4))?.id, "court-hopper")
        // Nothing started anywhere but the first steps all at 0 of n: the
        // smallest remaining is a tie at 1 between first-run, host and first-w;
        // catalog order picks first-run.
        XCTAssertEqual(BadgeProgress.next(in: progress())?.id, "first-run")
    }

    func testWithEveryBadgeEarnedThereIsNoNext() {
        let all = progress(runs: 1000, courts: 100, hosted: 100, streak: 100, squadWins: 100)
        XCTAssertNil(BadgeProgress.next(in: all))
        XCTAssertEqual(BadgeProgress.earned(in: all).count, Badge.all.count)
    }

    // MARK: - The tally

    private func run(_ id: String, hostId: String, courtId: String) -> Game {
        let now = Date()
        return Game(
            id: id, hostId: hostId, courtId: courtId, scheduledTime: now, isPublic: false,
            maxPlayers: 10, status: .completed, playerIds: [hostId, "me"], queuedPlayerIds: [],
            createdAt: now, updatedAt: now, completedAt: now
        )
    }

    func testTheTallyCountsDistinctCourtsAndRunsYouHosted() {
        let tally = RunTally.make(
            completedGames: [
                run("a", hostId: "me", courtId: "x"),
                run("b", hostId: "me", courtId: "x"),
                run("c", hostId: "them", courtId: "y"),
            ],
            userId: "me"
        )
        XCTAssertEqual(tally.courtsPlayed, ["x", "y"])
        XCTAssertEqual(tally.hosted, 2)
        XCTAssertEqual(RunTally.make(completedGames: [], userId: nil), .empty)
    }

    /// The inputs the view model hands the badges: the profile's count and
    /// streak, the tally's courts and hosted, the squad's wins — 0 until the
    /// squad's results have loaded.
    func testBadgeInputsComeFromTheProfileTheTallyAndTheRecord() {
        let games = [run("a", hostId: "me", courtId: "x"), run("b", hostId: "them", courtId: "y")]

        let loading = HomeViewModel.badgeInputs(completedCount: 27, completedGames: games, userId: "me", streak: 4, squadStanding: nil)
        XCTAssertEqual(loading, BadgeInputs(runs: 27, courts: 2, hosted: 1, streak: 4, squadWins: 0))
    }
}
