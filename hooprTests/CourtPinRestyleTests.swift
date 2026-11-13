import XCTest
@testable import hoopr

/// Guards the rule that decides which map pins `MapView.updateUIView`
/// restyles. It replaced "all of them, every update", so the failure worth
/// pinning is the quiet one: a pin left out of the answer keeps its old
/// colour, badge or size and nothing reports it.
final class CourtPinRestyleTests: XCTestCase {

    private func stale(
        from oldCounts: [String: Int] = [:],
        to newCounts: [String: Int] = [:],
        selectionFrom oldSelection: String? = nil,
        selectionTo newSelection: String? = nil
    ) -> Set<String> {
        CourtPinRestyle.staleCourtIDs(
            oldCounts: oldCounts,
            newCounts: newCounts,
            oldSelection: oldSelection,
            newSelection: newSelection
        )
    }

    /// The every-frame case: a sheet drag re-runs `updateUIView` with the same
    /// counts and the same selection, and no pin is touched.
    func testNothingChangedRestylesNothing() {
        let counts = ["court-a": 2, "court-b": 1]

        XCTAssertTrue(
            stale(from: counts, to: counts, selectionFrom: "court-a", selectionTo: "court-a").isEmpty
        )
    }

    func testACourtWhoseCountMovedIsRestyled() {
        XCTAssertEqual(
            stale(from: ["court-a": 1, "court-b": 1], to: ["court-a": 2, "court-b": 1]),
            ["court-a"]
        )
    }

    /// A court's first run of the day: it wasn't in the dictionary at all.
    func testACourtThatGainsItsFirstRunIsRestyled() {
        XCTAssertEqual(stale(from: [:], to: ["court-a": 1]), ["court-a"])
    }

    /// **The one a one-directional diff misses.** `MapViewModel` only lists
    /// courts with a run today, so a pin cooling back to quiet arrives as a key
    /// that disappeared. Walking only the new dictionary would leave it hot.
    func testACourtWhoseLastRunLeftIsRestyled() {
        XCTAssertEqual(stale(from: ["court-a": 2, "court-b": 1], to: ["court-b": 1]), ["court-a"])
    }

    /// Absent and zero both mean no games, so moving between them changes
    /// nothing a pin draws.
    func testAbsentAndZeroAreTheSameCount() {
        XCTAssertTrue(stale(from: [:], to: ["court-a": 0]).isEmpty)
        XCTAssertTrue(stale(from: ["court-a": 0], to: [:]).isEmpty)
    }

    /// Both ends of the change: the old pin has to shrink back as the new one
    /// grows.
    func testMovingTheSelectionRestylesBothPins() {
        XCTAssertEqual(stale(selectionFrom: "court-a", selectionTo: "court-b"), ["court-a", "court-b"])
    }

    func testSelectingAndDeselectingRestyleTheOnePin() {
        XCTAssertEqual(stale(selectionFrom: nil, selectionTo: "court-a"), ["court-a"])
        XCTAssertEqual(stale(selectionFrom: "court-a", selectionTo: nil), ["court-a"])
    }

    func testCountAndSelectionChangesAreCombined() {
        XCTAssertEqual(
            stale(
                from: ["court-a": 1],
                to: ["court-a": 1, "court-b": 3],
                selectionFrom: nil,
                selectionTo: "court-c"
            ),
            ["court-b", "court-c"]
        )
    }
}
