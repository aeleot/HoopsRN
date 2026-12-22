import CoreLocation
import XCTest
@testable import hoopr

/// Pins the Home redesign's new rules (2026-11-11): the "This week" card's
/// week (`WeekProgress`), its device-only goal (`WeeklyGoalStore`), and the
/// "Your game" grid's numbers (`HomeViewModel.yourGame`).
///
/// The week is fixed at Wednesday 11 November 2026 in New York, with an
/// `en_US` calendar — a Sunday-first locale, so a Monday-first strip is
/// something the code does, not something the locale gave it.
final class HomeWeekTests: XCTestCase {

    // MARK: - Fixtures

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 18, _ minute: Int = 0, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Wednesday, noon.
    private var now: Date { date(11, 12) }

    private func run(
        _ id: String,
        at scheduledTime: Date,
        status: Game.Status = .open,
        hostId: String = "host",
        courtId: String = "court-a"
    ) -> Game {
        Game(
            id: id,
            hostId: hostId,
            courtId: courtId,
            scheduledTime: scheduledTime,
            isPublic: false,
            maxPlayers: 10,
            status: status,
            playerIds: [hostId, "me"],
            queuedPlayerIds: [],
            createdAt: scheduledTime,
            updatedAt: scheduledTime,
            completedAt: status == .completed ? scheduledTime : nil
        )
    }

    private func week(completed: [Game] = [], upcoming: [Game] = []) -> WeekProgress {
        WeekProgress.make(completed: completed, upcoming: upcoming, now: now, calendar: calendar)
    }

    // MARK: - The week

    func testTheStripRunsMondayToSundayInASundayFirstLocale() {
        let days = week().days

        XCTAssertEqual(days.map(\.initial), ["M", "T", "W", "T", "F", "S", "S"])
        XCTAssertEqual(days.map(\.dayNumber), [9, 10, 11, 12, 13, 14, 15])
        XCTAssertEqual(days.filter(\.isToday).map(\.dayNumber), [11])
    }

    /// The mockup's default phone: Monday done, Wednesday booked tonight.
    func testADoneDayIsFilledAndABookedOneRinged() {
        let progress = week(
            completed: [run("mon", at: date(9), status: .completed)],
            upcoming: [run("wed", at: date(11, 19, 30))]
        )

        XCTAssertEqual(progress.done, 1)
        XCTAssertEqual(progress.booked, 1)
        XCTAssertEqual(progress.days.map(\.state), [.done, .open, .booked, .open, .open, .open, .open])
    }

    /// The mockup's empty phone: nothing booked, today still underlined.
    func testWithNothingBookedTodayIsStillMarked() {
        let progress = week(completed: [run("mon", at: date(9), status: .completed)])

        XCTAssertEqual(progress.booked, 0)
        XCTAssertEqual(progress.days[2].state, .open)
        XCTAssertTrue(progress.days[2].isToday)
    }

    /// Decision 4: a run counts on the local day it was scheduled. 11:30 PM on
    /// Sunday is this week's Sunday; half past midnight on Monday is next week.
    func testARunLateOnSundayIsThisWeeksAndMondayMorningIsNot() {
        let progress = week(
            completed: [
                run("sun", at: date(15, 23, 30), status: .completed),
                run("next-mon", at: date(16, 0, 30), status: .completed),
                run("last-sun", at: date(8, 23, 30), status: .completed),
            ]
        )

        XCTAssertEqual(progress.done, 1)
        XCTAssertEqual(progress.days.last?.state, .done)
    }

    /// Done outranks booked on a day with both.
    func testADayWithADoneRunAndABookedOneIsDone() {
        let progress = week(
            completed: [run("early", at: date(11, 9), status: .completed)],
            upcoming: [run("late", at: date(11, 19))]
        )

        XCTAssertEqual(progress.days[2].state, .done)
        XCTAssertEqual(progress.done, 1)
        XCTAssertEqual(progress.booked, 1)
    }

    /// The queued listener keeps a completed run for the grace window. It's
    /// done, not done *and* booked.
    func testACompletedRunStillInTheQueuedListIsNotAlsoBooked() {
        let finished = run("tonight", at: date(11, 10), status: .completed)
        let progress = week(completed: [finished], upcoming: [finished])

        XCTAssertEqual(progress.done, 1)
        XCTAssertEqual(progress.booked, 0)
    }

    /// A run nobody marked complete stops counting as booked once it ages out
    /// — and never becomes done on its own.
    func testARunPastTheGraceWindowIsNeitherBookedNorDone() {
        let progress = week(upcoming: [run("monday", at: date(9, 18))])

        XCTAssertEqual(progress.booked, 0)
        XCTAssertEqual(progress.done, 0)
        XCTAssertEqual(progress.days[0].state, .open)
    }

    func testARunNextWeekIsNotBookedThisWeek() {
        let progress = week(upcoming: [run("next", at: date(17))])

        XCTAssertEqual(progress.booked, 0)
    }

    // MARK: - The bar and the words

    func testTheBarHasOneSegmentPerRunOfTheGoal() {
        XCTAssertEqual(WeekProgress.segments(done: 1, booked: 1, goal: 2), [.done, .booked])
        XCTAssertEqual(WeekProgress.segments(done: 1, booked: 0, goal: 2), [.done, .open])
        XCTAssertEqual(WeekProgress.segments(done: 0, booked: 0, goal: 3), [.open, .open, .open])
        XCTAssertEqual(WeekProgress.segments(done: 1, booked: 5, goal: 3), [.done, .booked, .booked])
    }

    func testPastTheGoalTheBarIsFullAndDoesNotGrow() {
        XCTAssertEqual(WeekProgress.segments(done: 4, booked: 1, goal: 2), [.done, .done])
        XCTAssertEqual(WeekProgress.segments(done: 0, booked: 0, goal: 0), [])
    }

    func testTheCaptionSaysNothingBookedRatherThanZero() {
        XCTAssertEqual(WeekProgress.caption(done: 1, booked: 1), "1 done · 1 booked")
        XCTAssertEqual(WeekProgress.caption(done: 1, booked: 0), "1 done · nothing booked")
    }

    func testTheHeadlineUnitIsSingularForAGoalOfOne() {
        XCTAssertEqual(WeekProgress.headlineUnit(goal: 2), "runs done")
        XCTAssertEqual(WeekProgress.headlineUnit(goal: 1), "run done")
    }

    func testNoStreakSaysNothing() {
        XCTAssertEqual(WeekProgress.streakText(4), "4-week streak")
        XCTAssertNil(WeekProgress.streakText(0))
    }

    func testVoiceOverHearsTheDaysWithSomethingOnThemAndToday() {
        let progress = week(
            completed: [run("mon", at: date(9), status: .completed)],
            upcoming: [run("fri", at: date(13))]
        )

        XCTAssertEqual(
            WeekProgress.spokenStrip(progress.days),
            "Monday, done. Wednesday, today. Friday, booked"
        )
        XCTAssertEqual(WeekProgress.spokenStrip(week().days), "Nothing on this week yet")
    }

    // MARK: - The goal

    @MainActor
    func testTheGoalDefaultsToTwoAndPersistsOnTheDevice() throws {
        let suite = "WeeklyGoalStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WeeklyGoalStore(defaults: defaults)
        XCTAssertEqual(store.goal, 2)

        store.setGoal(4)
        XCTAssertEqual(store.goal, 4)
        XCTAssertEqual(WeeklyGoalStore(defaults: defaults).goal, 4)
    }

    @MainActor
    func testTheGoalStaysBetweenOneAndSeven() throws {
        let suite = "WeeklyGoalStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WeeklyGoalStore(defaults: defaults)
        store.setGoal(12)
        XCTAssertEqual(store.goal, 7)
        store.setGoal(0)
        XCTAssertEqual(store.goal, 1)

        defaults.set(40, forKey: "weeklyRunGoal")
        XCTAssertEqual(WeeklyGoalStore(defaults: defaults).goal, 7)
    }

    // MARK: - Your game

    private let origin = CLLocationCoordinate2D(latitude: 35.99, longitude: -78.90)

    private func court(_ id: String, milesNorth: Double) -> Court {
        // A degree of latitude is about 69 miles.
        Court(
            id: id,
            name: id,
            latitude: origin.latitude + milesNorth / 69,
            longitude: origin.longitude,
            address: "1 Test Way",
            city: "Durham",
            hoops: 2,
            surface: nil,
            isLit: nil,
            isCovered: nil,
            access: .public,
            osmType: nil,
            osmId: nil
        )
    }

    private func squad() -> Squad {
        Squad(
            id: "squad-1",
            name: "Rim Reapers",
            nameLower: "rim reapers",
            leaderId: "leader",
            memberIds: ["leader", "me"],
            format: .threeVThree,
            iconKey: "basketball.fill",
            colorKey: "orange",
            region: "durham",
            createdAt: nil,
            updatedAt: nil
        )
    }

    private func yourGame(
        count: Int = 3,
        games: [Game] = [],
        courts: [Court] = [],
        squad: Squad? = nil,
        standing: HomeViewModel.SquadStanding? = nil
    ) -> [HomeViewModel.GameStat] {
        HomeViewModel.yourGame(
            completedCount: count,
            completedGames: games,
            userId: "me",
            courts: courts,
            origin: origin,
            squad: squad,
            squadStanding: standing
        )
    }

    func testWithNoRunsAndNoSquadTheGridIsHidden() {
        XCTAssertTrue(yourGame(count: 0).isEmpty)
    }

    func testWithNoRunsASquadsRecordShowsAloneOnceLoaded() {
        let squad = squad()
        let standing = HomeViewModel.SquadStanding(squad: squad, record: .init(wins: 3, losses: 1))

        XCTAssertTrue(yourGame(count: 0, squad: squad).isEmpty, "no 0–0 while the record loads")
        XCTAssertEqual(yourGame(count: 0, squad: squad, standing: standing).map(\.kind), [.squad])
    }

    func testTheFourCellsInOrder() {
        let cells = yourGame()
        XCTAssertEqual(cells.map(\.kind), [.runs, .courts, .hosted, .squad])
        XCTAssertEqual(cells.map(\.label), ["Runs", "Courts", "Hosted", "Squad"])
    }

    func testCourtsCountsDistinctCourtsAndTheUnplayedOnesNearby() {
        let courts = [
            court("played", milesNorth: 1),
            court("near", milesNorth: 2),
            court("edge", milesNorth: 4.9),
            court("far", milesNorth: 8),
        ]
        let games = [
            run("a", at: now, status: .completed, courtId: "played"),
            run("b", at: now, status: .completed, courtId: "played"),
            run("c", at: now, status: .completed, courtId: "elsewhere"),
        ]

        let cell = yourGame(games: games, courts: courts)[1]
        XCTAssertEqual(cell.value, "2")
        XCTAssertEqual(cell.detail, "2 nearby to try")
    }

    func testCourtsSaysSoWhenEveryNearbyCourtIsPlayed() {
        let courts = [court("played", milesNorth: 1)]
        let games = [run("a", at: now, status: .completed, courtId: "played")]

        XCTAssertEqual(yourGame(games: games, courts: courts)[1].detail, "none left nearby")
    }

    func testHostedCountsOnlyRunsYouHosted() {
        let games = [
            run("a", at: now, status: .completed, hostId: "me"),
            run("b", at: now, status: .completed, hostId: "someone"),
        ]

        let cell = yourGame(games: games)[2]
        XCTAssertEqual(cell.value, "1")
        XCTAssertEqual(cell.detail, "all time")
    }

    func testTheSquadCellWithoutASquadSaysSo() {
        let cell = yourGame()[3]
        XCTAssertEqual(cell.value, "—")
        XCTAssertEqual(cell.detail, "No squad yet")
        XCTAssertNil(cell.standing)
    }

    func testTheSquadCellCarriesTheRecordAndTheName() {
        let squad = squad()
        let standing = HomeViewModel.SquadStanding(squad: squad, record: .init(wins: 3, losses: 1))

        let cell = yourGame(squad: squad, standing: standing)[3]
        XCTAssertEqual(cell.value, "3–1")
        XCTAssertEqual(cell.detail, "Rim Reapers")
        XCTAssertEqual(cell.standing, standing)
    }

    /// The label says what is counted, so the line under the number says
    /// only the span — never "runs" a second time.
    func testRunsLineGivesTheSpanNotTheNounAgain() {
        XCTAssertEqual(yourGame(count: 1)[0].detail, "all time")
        XCTAssertEqual(yourGame(count: 27)[0].detail, "all time")
        // VoiceOver still hears the noun, where there is no label to read.
        XCTAssertEqual(yourGame(count: 1)[0].spoken, "Runs, 1 run in all")
    }
}
