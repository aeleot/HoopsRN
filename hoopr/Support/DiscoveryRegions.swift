import Combine
import CoreLocation
import Foundation

/// Which cities the public-runs query asks the server about: **the ones with a
/// court inside the player's own radius**.
///
/// The radius is the player's, set on their profile, and it is what decides
/// which runs they see. Firestore can't filter by distance, so the radius
/// reaches the server as the set of cities it touches: `GameService` asks for
/// public runs whose `region` — the court's `Court.city`, stamped on the run
/// when it's created — is one of them, and `LocalRunsViewModel` goes on
/// trimming the result to the exact radius, as it always has. A run in the
/// next city over that is inside the radius is still found, which a query on
/// the player's own city alone would lose.
///
/// Until 2026-11-13 the query had no location in it: see
/// `GameService.observe(regions:)` for what that cost.
///
/// Pure, apart from `publisher`, so `DiscoveryRegionsTests` can pin the rules
/// without a service.
nonisolated enum DiscoveryRegions {
    /// Firestore's limit on the values of an `in` filter. Six cities exist
    /// today; the cap matters once a wide radius can reach more than thirty.
    static let maxCities = 30

    /// How long a launch waits for the first device fix before measuring from
    /// the fallback location instead — see `origin`.
    static let fixWait: TimeInterval = 3

    /// The city of the court nearest `anchor`, or `nil` when there is no
    /// court, or the nearest one names no city.
    ///
    /// Also the matchmaking pool key (`SquadViewModel.region(near:in:)`), which
    /// is where this lived until both needed it.
    static func nearestCity(to anchor: CLLocationCoordinate2D, in courts: [Court]) -> String? {
        let nearest = courts.min { lhs, rhs in
            Distance.between(anchor, lhs.coordinate) < Distance.between(anchor, rhs.coordinate)
        }

        guard let city = nearest?.city.trimmingCharacters(in: .whitespacesAndNewlines),
              !city.isEmpty else { return nil }
        return city
    }

    /// The cities with at least one court within `radiusMiles` of `origin`.
    ///
    /// - **No court in range** — the player is outside the dataset's coverage
    ///   — falls back to the nearest court's city, so the board shows the
    ///   closest runs there are rather than nothing. Their radius still trims
    ///   the list on the device; the fallback only decides what is asked for.
    /// - **More than `limit` cities** keeps the nearest ones, by each city's
    ///   closest court.
    /// - **Sorted by name**, not by distance: the result is a query filter,
    ///   and the same cities in a different order would look like a change
    ///   and re-attach the listener for nothing.
    static func cities(
        within radiusMiles: Double,
        of origin: CLLocationCoordinate2D,
        courts: [Court],
        limit: Int = maxCities
    ) -> [String] {
        let radiusMeters = Distance.meters(miles: radiusMiles)
        var nearestCourtByCity: [String: CLLocationDistance] = [:]

        for court in courts {
            let city = court.city.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !city.isEmpty else { continue }

            let distance = Distance.between(origin, court.coordinate)
            guard distance <= radiusMeters else { continue }

            nearestCourtByCity[city] = min(nearestCourtByCity[city] ?? distance, distance)
        }

        guard !nearestCourtByCity.isEmpty else {
            return nearestCity(to: origin, in: courts).map { [$0] } ?? []
        }

        return nearestCourtByCity
            // Name breaks a tie in distance, so which city makes the cut at
            // the limit can't depend on dictionary order.
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            .prefix(limit)
            .map(\.key)
            .sorted()
    }

    /// Where a launch should measure from, or `nil` to keep waiting.
    ///
    /// **The wait is what stops a launch paying for the public list twice.**
    /// `LocationService` starts every launch at its fallback, downtown Durham,
    /// and the first fix lands a moment later. Working the cities out at once
    /// would attach the listener for Durham and then, for anyone elsewhere,
    /// re-attach it for where they actually are — two full reads of the list.
    /// So when a fix is on its way (`isAuthorized`), nothing is decided until
    /// it lands or `fixWait` runs out. Without permission no fix is coming and
    /// the fallback is the answer straight away.
    static func origin(
        fix: CLLocationCoordinate2D?,
        isAuthorized: Bool,
        waitedForFix: Bool,
        fallback: CLLocationCoordinate2D
    ) -> CLLocationCoordinate2D? {
        if let fix { return fix }
        if !isAuthorized || waitedForFix { return fallback }
        return nil
    }

    /// The cities to hand `GameService.observe(regions:)`, re-worked whenever
    /// the dataset, the device fix or the saved radius changes, and emitted
    /// only when the answer does.
    ///
    /// `radiusMiles` is `nil` until the profile has loaded. Nothing is emitted
    /// before then, for the reason `origin` waits for a fix: the default
    /// radius and the saved one can name different cities, and attaching for
    /// the default first would read the list twice.
    static func publisher(
        courts: some Publisher<[Court], Never>,
        fix: some Publisher<CLLocationCoordinate2D?, Never>,
        authorization: some Publisher<CLAuthorizationStatus, Never>,
        radiusMiles: some Publisher<Double?, Never>,
        fallback: CLLocationCoordinate2D,
        fixWait: TimeInterval = DiscoveryRegions.fixWait
    ) -> AnyPublisher<[String], Never> {
        let waited = Just(true)
            .delay(for: .seconds(fixWait), scheduler: DispatchQueue.main)
            .prepend(false)

        let origin = fix
            .combineLatest(authorization, waited)
            .compactMap { fix, status, waited in
                DiscoveryRegions.origin(
                    fix: fix,
                    isAuthorized: status == .authorizedWhenInUse || status == .authorizedAlways,
                    waitedForFix: waited,
                    fallback: fallback
                )
            }

        return courts
            .combineLatest(origin, radiusMiles.compactMap { $0 })
            .map { courts, origin, radius in
                DiscoveryRegions.cities(within: radius, of: origin, courts: courts)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }
}
