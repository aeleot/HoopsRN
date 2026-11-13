import Combine
import CoreLocation
import XCTest
@testable import hoopr

/// Guards which cities the public-runs query asks about — the ones the
/// player's own radius reaches.
///
/// The failure worth pinning is the one a query on "the player's city" would
/// have: a run in the next city over, inside the radius, silently missing from
/// the board. And the expensive one: working the cities out before the device
/// fix or the saved radius is known, which reads the public list twice.
final class DiscoveryRegionsTests: XCTestCase {

    private let durham = CLLocationCoordinate2D(latitude: 35.9940, longitude: -78.8986)
    /// About 10 miles from downtown Durham.
    private let chapelHill = CLLocationCoordinate2D(latitude: 35.9132, longitude: -79.0558)
    /// About 15 miles.
    private let cary = CLLocationCoordinate2D(latitude: 35.7915, longitude: -78.7811)
    /// About 21 miles.
    private let raleigh = CLLocationCoordinate2D(latitude: 35.7796, longitude: -78.6382)
    /// Well outside the dataset; Chapel Hill is the nearest of the four.
    private let charlotte = CLLocationCoordinate2D(latitude: 35.2271, longitude: -80.8431)

    private func court(_ id: String, city: String, at coordinate: CLLocationCoordinate2D) -> Court {
        Court(
            id: id,
            name: "\(city) Basketball Court",
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            address: "1 Main St",
            city: city,
            hoops: 2,
            surface: "asphalt",
            isLit: nil,
            isCovered: nil,
            access: .public,
            osmType: nil,
            osmId: nil
        )
    }

    private var triangle: [Court] {
        [
            court("d1", city: "Durham", at: durham),
            court("ch1", city: "Chapel Hill", at: chapelHill),
            court("c1", city: "Cary", at: cary),
            court("r1", city: "Raleigh", at: raleigh),
        ]
    }

    private func cities(within miles: Double, of origin: CLLocationCoordinate2D? = nil, courts: [Court]? = nil, limit: Int = DiscoveryRegions.maxCities) -> [String] {
        DiscoveryRegions.cities(
            within: miles,
            of: origin ?? durham,
            courts: courts ?? triangle,
            limit: limit
        )
    }

    // MARK: - The cities a radius reaches

    func testASmallRadiusReachesOnlyTheHomeCity() {
        XCTAssertEqual(cities(within: 5), ["Durham"])
    }

    /// **The one a per-city query gets wrong.** Chapel Hill is a different
    /// city and ten miles away; with a twelve-mile radius its runs are the
    /// player's to see.
    func testACityInsideTheRadiusIsIncludedEvenThoughItIsNotTheHomeCity() {
        XCTAssertEqual(cities(within: 12), ["Chapel Hill", "Durham"])
    }

    func testACityBeyondTheRadiusIsLeftOut() {
        XCTAssertFalse(cities(within: 12).contains("Raleigh"))
        XCTAssertEqual(cities(within: 25), ["Cary", "Chapel Hill", "Durham", "Raleigh"])
    }

    /// One court inside the radius is enough to bring its city in — the device
    /// trims the far courts' runs afterwards.
    func testACityCountsOnceHoweverManyOfItsCourtsAreInRange() {
        let courts = triangle + [
            court("d2", city: "Durham", at: CLLocationCoordinate2D(latitude: 36.0, longitude: -78.9)),
            court("d-far", city: "Durham", at: raleigh),
        ]

        XCTAssertEqual(cities(within: 5, courts: courts), ["Durham"])
    }

    /// The result is a query filter: the same cities in another order would
    /// read as a change and re-attach the listener for nothing.
    func testTheAnswerDoesNotDependOnDatasetOrder() {
        XCTAssertEqual(
            cities(within: 25, courts: triangle.reversed()),
            cities(within: 25, courts: triangle)
        )
    }

    func testABlankCityIsIgnoredAndNamesAreTrimmed() {
        let courts = [
            court("blank", city: "   ", at: durham),
            court("padded", city: "  Durham  ", at: durham),
        ]

        XCTAssertEqual(cities(within: 5, courts: courts), ["Durham"])
    }

    // MARK: - Outside coverage, and past the cap

    /// A player nowhere near a court still gets asked-for runs: the closest
    /// city's, which their radius then trims on the device.
    func testNoCourtInRangeFallsBackToTheNearestCity() {
        XCTAssertEqual(cities(within: 5, of: charlotte), ["Chapel Hill"])
    }

    func testNoCourtsAtAllIsNoCities() {
        XCTAssertEqual(cities(within: 5, courts: []), [])
    }

    /// Firestore's `in` filter takes thirty values. Past the cap the nearest
    /// cities win — and the answer is still sorted by name.
    func testPastTheCapTheNearestCitiesAreKept() {
        XCTAssertEqual(cities(within: 25, limit: 2), ["Chapel Hill", "Durham"])
        XCTAssertEqual(cities(within: 25, limit: 3), ["Cary", "Chapel Hill", "Durham"])
    }

    /// The real dataset: from the fallback location at the default radius, the
    /// home city has to be on the list or a fresh install opens on an empty
    /// board.
    func testTheBundledDatasetPutsDurhamInRangeOfTheFallbackLocation() throws {
        let courts = CourtService().courts
        try XCTSkipIf(courts.isEmpty, "Court dataset didn't load in the test bundle.")

        let cities = DiscoveryRegions.cities(
            within: UserProfile.defaultPreferredRadius,
            of: LocationService.defaultLocation,
            courts: courts
        )

        XCTAssertTrue(cities.contains("Durham"))
        XCTAssertLessThanOrEqual(cities.count, DiscoveryRegions.maxCities)
    }

    // MARK: - Where to measure from

    func testAFixIsAlwaysTheOrigin() {
        let origin = DiscoveryRegions.origin(
            fix: raleigh, isAuthorized: true, waitedForFix: false, fallback: durham
        )

        XCTAssertEqual(origin?.latitude, raleigh.latitude)
    }

    /// No permission means no fix is coming, so there is nothing to wait for.
    func testWithoutPermissionTheFallbackIsUsedStraightAway() {
        let origin = DiscoveryRegions.origin(
            fix: nil, isAuthorized: false, waitedForFix: false, fallback: durham
        )

        XCTAssertEqual(origin?.latitude, durham.latitude)
    }

    /// **The one that saves the second read.** Deciding on the fallback while
    /// a fix is on its way attaches the listener for Durham and then again for
    /// wherever the player is.
    func testWithPermissionNothingIsDecidedUntilTheFixLandsOrTheWaitRunsOut() {
        XCTAssertNil(DiscoveryRegions.origin(
            fix: nil, isAuthorized: true, waitedForFix: false, fallback: durham
        ))
        XCTAssertEqual(
            DiscoveryRegions.origin(
                fix: nil, isAuthorized: true, waitedForFix: true, fallback: durham
            )?.latitude,
            durham.latitude
        )
    }

    // MARK: - The pipeline

    private func collect(
        fix: CurrentValueSubject<CLLocationCoordinate2D?, Never>,
        authorization: CLAuthorizationStatus,
        radius: CurrentValueSubject<Double?, Never>,
        fixWait: TimeInterval,
        for duration: TimeInterval,
        during: () -> Void = {}
    ) -> [[String]] {
        var emissions: [[String]] = []
        let done = expectation(description: "collected")

        let cancellable = DiscoveryRegions.publisher(
            courts: Just(triangle),
            fix: fix,
            authorization: Just(authorization),
            radiusMiles: radius,
            fallback: durham,
            fixWait: fixWait
        )
        .sink { emissions.append($0) }

        during()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { done.fulfill() }
        wait(for: [done], timeout: duration + 2)
        cancellable.cancel()
        return emissions
    }

    /// A fix that lands inside the wait is the only origin the listener ever
    /// hears about: one emission, for where the player is — never Durham first.
    func testAFixInsideTheWaitGivesOneAnswerForWhereThePlayerIs() {
        let fix = CurrentValueSubject<CLLocationCoordinate2D?, Never>(nil)

        let emissions = collect(
            fix: fix,
            authorization: .authorizedWhenInUse,
            radius: CurrentValueSubject(5),
            fixWait: 0.3,
            for: 0.7,
            during: { fix.send(self.raleigh) }
        )

        XCTAssertEqual(emissions, [["Raleigh"]])
    }

    func testWithNoFixTheFallbackIsUsedOnceTheWaitRunsOut() {
        let emissions = collect(
            fix: CurrentValueSubject(nil),
            authorization: .authorizedWhenInUse,
            radius: CurrentValueSubject(5),
            fixWait: 0.1,
            for: 0.5
        )

        XCTAssertEqual(emissions, [["Durham"]])
    }

    /// The default radius and the saved one can name different cities, so
    /// nothing is said until the profile has loaded.
    func testNothingIsEmittedUntilTheSavedRadiusIsKnown() {
        let radius = CurrentValueSubject<Double?, Never>(nil)

        let before = collect(
            fix: CurrentValueSubject(durham),
            authorization: .authorizedWhenInUse,
            radius: radius,
            fixWait: 0.1,
            for: 0.3
        )
        XCTAssertEqual(before, [])

        let after = collect(
            fix: CurrentValueSubject(durham),
            authorization: .authorizedWhenInUse,
            radius: radius,
            fixWait: 0.1,
            for: 0.3,
            during: { radius.send(12) }
        )
        XCTAssertEqual(after, [["Chapel Hill", "Durham"]])
    }

    /// A fix that moves the player within the same cities is not a change, so
    /// the listener is left alone.
    func testAMoveWithinTheSameCitiesEmitsNothingNew() {
        let fix = CurrentValueSubject<CLLocationCoordinate2D?, Never>(durham)

        let emissions = collect(
            fix: fix,
            authorization: .authorizedWhenInUse,
            radius: CurrentValueSubject(5),
            fixWait: 0.1,
            for: 0.4,
            during: {
                fix.send(CLLocationCoordinate2D(latitude: 35.9990, longitude: -78.9000))
            }
        )

        XCTAssertEqual(emissions, [["Durham"]])
    }
}
