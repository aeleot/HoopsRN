import Combine
import XCTest
@testable import hoopr

/// Pins Home's goal card (2026-11-27): one goal, one bar, and words that say
/// the same thing the bar draws — and the one shared `WeeklyGoalStore` that
/// keeps Home and the Profile tab's Goals pane on the same goal.
final class GoalCardTests: XCTestCase {

    // MARK: - The goal's words

    func testTheGoalTitleCountsRunsInTheSingularAndPlural() {
        XCTAssertEqual(GoalCard.goalTitle(goal: 1), "1 run this week")
        XCTAssertEqual(GoalCard.goalTitle(goal: 2), "2 runs this week")
        XCTAssertEqual(GoalCard.goalTitle(goal: 7), "7 runs this week")
    }

    /// One phrase, the goal said once — it used to read "1 run this week …
    /// 0 of 1".
    func testTheCardLineSaysWhereYouStandAgainstTheGoalOnce() {
        XCTAssertEqual(GoalCard.progressText(done: 0, goal: 1), "0 of 1 run this week")
        XCTAssertEqual(GoalCard.progressText(done: 1, goal: 2), "1 of 2 runs this week")
        XCTAssertEqual(GoalCard.progressText(done: 3, goal: 2), "3 of 2 runs this week")
    }

    // MARK: - The bar

    func testTheBarFillsInProportionToTheGoal() {
        XCTAssertEqual(GoalCard.fraction(done: 0, goal: 2), 0)
        XCTAssertEqual(GoalCard.fraction(done: 1, goal: 2), 0.5)
        XCTAssertEqual(GoalCard.fraction(done: 1, goal: 3), 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(GoalCard.fraction(done: 2, goal: 2), 1)
    }

    func testTheBarNeverRunsPastFull() {
        XCTAssertEqual(GoalCard.fraction(done: 5, goal: 2), 1)
    }

    func testTheBarNeverDividesByAZeroGoalOrGoesNegative() {
        XCTAssertEqual(GoalCard.fraction(done: 3, goal: 0), 0)
        XCTAssertEqual(GoalCard.fraction(done: -1, goal: 2), 0)
    }

    // MARK: - Met

    func testTheGoalIsMetAtOrPastIt() {
        XCTAssertFalse(GoalCard.isMet(done: 0, goal: 2))
        XCTAssertFalse(GoalCard.isMet(done: 1, goal: 2))
        XCTAssertTrue(GoalCard.isMet(done: 2, goal: 2))
        XCTAssertTrue(GoalCard.isMet(done: 3, goal: 2))
        XCTAssertFalse(GoalCard.isMet(done: 0, goal: 0))
    }

    // MARK: - VoiceOver

    func testVoiceOverHearsTheGoalAndWhereYouStand() {
        XCTAssertEqual(
            GoalCard.spokenSummary(done: 1, goal: 2),
            "Goals. 2 runs this week, 1 of 2 done"
        )
        XCTAssertEqual(
            GoalCard.spokenSummary(done: 2, goal: 2),
            "Goals. 2 runs this week, 2 of 2 done, goal met"
        )
    }

    // MARK: - One store, two screens

    /// Home and the Goals pane each subscribe to the store they're handed.
    /// Handed the same one, a goal set on one is heard on the other — which
    /// is why `MainTabView` builds a single store rather than each screen
    /// building its own over the same key.
    @MainActor
    func testTwoSubscribersToOneStoreHearTheSameGoal() throws {
        let suite = "GoalCardTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WeeklyGoalStore(defaults: defaults)
        var home: [Int] = []
        var goals: [Int] = []
        var cancellables = Set<AnyCancellable>()
        store.$goal.sink { home.append($0) }.store(in: &cancellables)
        store.$goal.sink { goals.append($0) }.store(in: &cancellables)

        store.setGoal(5)

        XCTAssertEqual(home, [2, 5])
        XCTAssertEqual(goals, [2, 5])
    }

    /// Why one store and not two: a second store over the same key doesn't
    /// hear the first one's change until it's rebuilt.
    @MainActor
    func testASecondStoreDoesNotHearTheFirstStoresChange() throws {
        let suite = "GoalCardTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = WeeklyGoalStore(defaults: defaults)
        let second = WeeklyGoalStore(defaults: defaults)

        first.setGoal(6)

        XCTAssertEqual(second.goal, 2)
    }
}
