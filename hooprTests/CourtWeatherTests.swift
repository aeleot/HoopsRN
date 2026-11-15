import XCTest
import Combine
import CoreLocation
@testable import hoopr

/// The court card's weather: which hours the strip shows, how readings are
/// worded, and the service's cache — the part that decides how many WeatherKit
/// calls the app makes.
///
/// No test touches WeatherKit itself: it needs a provisioned app and a
/// network. `CourtWeatherService` takes its fetch as a closure for exactly this.
final class CourtWeatherTests: XCTestCase {

    // MARK: - Fixtures

    /// 2026-11-15 13:00 UTC — a whole hour, so the arithmetic below is exact.
    private let onePM = Date(timeIntervalSince1970: 1_763_211_600)

    private func hour(_ offset: Int, temperature: Double = 20, rain: Double = 0) -> CourtForecast.Conditions {
        CourtForecast.Conditions(
            date: onePM.addingTimeInterval(TimeInterval(offset) * CourtForecast.hourLength),
            temperature: Measurement(value: temperature, unit: .celsius),
            symbolName: "sun.max",
            summary: "Clear",
            precipitationChance: rain
        )
    }

    /// `count` hours starting at 1pm.
    private func forecast(hours count: Int = 24) -> CourtForecast {
        let hours = (0..<count).map { hour($0) }
        return CourtForecast(
            current: hours[0],
            high: Measurement(value: 25, unit: .celsius),
            low: Measurement(value: 12, unit: .celsius),
            hourly: hours,
            attribution: CourtForecast.Attribution(
                serviceName: "Apple Weather",
                legalPageURL: URL(string: "https://weatherkit.apple.com/legal-attribution.html")!,
                lightMarkURL: URL(string: "https://weatherkit.apple.com/assets/branding/en/Apple_Weather_blk_en_3X_090122.png")!,
                darkMarkURL: URL(string: "https://weatherkit.apple.com/assets/branding/en/Apple_Weather_wht_en_3X_090122.png")!
            )
        )
    }

    private func minutes(_ value: Double, after date: Date) -> Date {
        date.addingTimeInterval(value * 60)
    }

    private func court(_ id: String, latitude: Double = 35.9940, longitude: Double = -78.8986) -> Court {
        Court(
            id: id,
            name: "Durham Central Park Basketball Court",
            latitude: latitude,
            longitude: longitude,
            address: "501 Foster St",
            city: "Durham",
            hoops: 2,
            surface: "asphalt",
            isLit: nil,
            isCovered: nil,
            access: .public,
            osmType: nil,
            osmId: nil
        )
    }

    // MARK: - conditions(at:)

    func testConditionsAtADateFindTheHourContainingIt() {
        let found = forecast().conditions(at: minutes(150, after: onePM))
        XCTAssertEqual(found?.date, hour(2).date, "1pm + 2h30m falls in the 3pm hour")
    }

    func testConditionsOutsideTheForecastAreNil() {
        let forecast = forecast(hours: 3)
        XCTAssertNil(forecast.conditions(at: minutes(-1, after: onePM)))
        XCTAssertNil(forecast.conditions(at: minutes(180, after: onePM)), "the 3-hour forecast ends at 4pm")
    }

    // MARK: - strip(from:minimumCount:runTimes:)

    func testTheStripStartsAtTheHourNowFallsIn() {
        let strip = forecast().strip(from: minutes(140, after: onePM))
        XCTAssertEqual(strip.first?.conditions.date, hour(2).date)
        XCTAssertEqual(strip.first?.isNow, true)
        XCTAssertEqual(strip.dropFirst().filter(\.isNow).count, 0, "only the first cell is Now")
    }

    func testTheStripShowsTheMinimumCountWithNoRuns() {
        XCTAssertEqual(forecast().strip(from: onePM, minimumCount: 12).count, 12)
    }

    func testTheStripNeverAsksForMoreHoursThanTheForecastHas() {
        XCTAssertEqual(forecast(hours: 5).strip(from: onePM, minimumCount: 12).count, 5)
    }

    /// A 9pm run seen at 8am would sit past a 12-hour strip — and it's the
    /// hour the reader most wants.
    func testTheStripStretchesToReachTheLastRun() {
        let run = minutes(15 * 60 + 30, after: onePM) // 4:30am the next day
        let strip = forecast().strip(from: onePM, minimumCount: 12, runTimes: [run])

        XCTAssertEqual(strip.count, 16, "1pm through the 4am hour")
        XCTAssertEqual(strip.last?.hasRun, true)
    }

    func testRunHoursAreMarkedAndOthersAreNot() {
        let runs = [minutes(5 * 60 + 30, after: onePM), minutes(7 * 60, after: onePM)] // 6:30pm, 8pm
        let strip = forecast().strip(from: onePM, runTimes: runs)

        XCTAssertEqual(strip.filter(\.hasRun).map(\.conditions.date), [hour(5).date, hour(7).date])
    }

    func testARunOnTheHourBelongsToThatHourNotTheOneBefore() {
        let strip = forecast().strip(from: onePM, runTimes: [hour(3).date])
        XCTAssertEqual(strip.filter(\.hasRun).map(\.conditions.date), [hour(3).date])
    }

    func testARunPastTheForecastDoesNotStretchTheStrip() {
        let farRun = minutes(48 * 60, after: onePM)
        let strip = forecast().strip(from: onePM, minimumCount: 12, runTimes: [farRun])

        XCTAssertEqual(strip.count, 12)
        XCTAssertTrue(strip.allSatisfy { !$0.hasRun })
    }

    func testARunThatAlreadyTippedOffIsNotMarked() {
        let now = minutes(4 * 60, after: onePM)
        let earlier = minutes(60, after: onePM)
        XCTAssertTrue(forecast().strip(from: now, runTimes: [earlier]).allSatisfy { !$0.hasRun })
    }

    func testAForecastThatHasEndedShowsNoStrip() {
        XCTAssertTrue(forecast(hours: 2).strip(from: minutes(180, after: onePM)).isEmpty)
    }

    // MARK: - Formatting

    func testTemperatureFollowsTheLocalesWeatherUnit() {
        let warm = Measurement(value: 22.2, unit: UnitTemperature.celsius)
        XCTAssertEqual(CourtForecast.temperatureText(warm, locale: Locale(identifier: "en_US")), "72°")
        XCTAssertEqual(CourtForecast.temperatureText(warm, locale: Locale(identifier: "en_GB")), "22°")
    }

    func testRainChanceBelowTenPercentIsLeftOut() {
        XCTAssertNil(CourtForecast.precipitationText(0))
        XCTAssertNil(CourtForecast.precipitationText(0.04))
        XCTAssertEqual(CourtForecast.precipitationText(0.1), "10%")
        XCTAssertEqual(CourtForecast.precipitationText(0.65), "65%")
    }

    func testRangeNeedsBothAHighAndALow() {
        let high = Measurement(value: 25, unit: UnitTemperature.celsius)
        let low = Measurement(value: 12, unit: UnitTemperature.celsius)
        let us = Locale(identifier: "en_US")

        XCTAssertEqual(CourtForecast.rangeText(high: high, low: low, locale: us), "H 77°  L 54°")
        XCTAssertNil(CourtForecast.rangeText(high: high, low: nil, locale: us))
    }

    // MARK: - CourtWeatherService

    /// Counts calls, and can be told to fail or to wait.
    private final class FetchSpy: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [CLLocation] = []
        var result: Result<CourtForecast, Error>
        var delayNanoseconds: UInt64 = 0

        init(result: Result<CourtForecast, Error>) { self.result = result }

        var calls: [CLLocation] { lock.withLock { _calls } }

        var fetch: CourtWeatherService.Fetch {
            { [self] location in
                lock.withLock { _calls.append(location) }
                if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
                return try result.get()
            }
        }
    }

    private struct Offline: Error {}

    @MainActor
    func testAFreshForecastIsServedFromTheCache() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        var clock = onePM
        let service = CourtWeatherService(fetch: spy.fetch, now: { clock })

        _ = try await service.forecast(for: court("a"))
        clock = minutes(10, after: onePM)
        _ = try await service.forecast(for: court("a"))

        XCTAssertEqual(spy.calls.count, 1)
        XCTAssertNotNil(service.cachedForecast(for: court("a")))
    }

    @MainActor
    func testAStaleForecastIsFetchedAgain() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        var clock = onePM
        let service = CourtWeatherService(fetch: spy.fetch, now: { clock })

        _ = try await service.forecast(for: court("a"))
        clock = onePM.addingTimeInterval(CourtWeatherService.freshness)
        XCTAssertNil(service.cachedForecast(for: court("a")), "freshness is exclusive")
        _ = try await service.forecast(for: court("a"))

        XCTAssertEqual(spy.calls.count, 2)
    }

    /// Two courts in one park share a forecast; one across town doesn't.
    @MainActor
    func testNeighbouringCourtsShareAForecastAndDistantOnesDoNot() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        let service = CourtWeatherService(fetch: spy.fetch, now: { self.onePM })

        _ = try await service.forecast(for: court("a", latitude: 35.9940, longitude: -78.8986))
        _ = try await service.forecast(for: court("b", latitude: 35.9952, longitude: -78.8979))
        XCTAssertEqual(spy.calls.count, 1, "~150m apart")

        _ = try await service.forecast(for: court("c", latitude: 35.9132, longitude: -79.0558))
        XCTAssertEqual(spy.calls.count, 2, "Chapel Hill is its own forecast")
    }

    @MainActor
    func testConcurrentRequestsForOneCourtShareOneFetch() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        spy.delayNanoseconds = 50_000_000
        let service = CourtWeatherService(fetch: spy.fetch, now: { self.onePM })

        async let first = service.forecast(for: court("a"))
        async let second = service.forecast(for: court("a"))
        let results = try await [first, second]

        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(spy.calls.count, 1)
    }

    @MainActor
    func testAFailureIsNotCached() async throws {
        let spy = FetchSpy(result: .failure(Offline()))
        let service = CourtWeatherService(fetch: spy.fetch, now: { self.onePM })

        do {
            _ = try await service.forecast(for: court("a"))
            XCTFail("expected the fetch's error")
        } catch {}

        spy.result = .success(forecast())
        let recovered = try await service.forecast(for: court("a"))

        XCTAssertEqual(recovered, forecast())
        XCTAssertEqual(spy.calls.count, 2)
    }

    @MainActor
    func testTheFetchIsAskedForTheCourtsOwnCoordinate() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        let service = CourtWeatherService(fetch: spy.fetch, now: { self.onePM })

        _ = try await service.forecast(for: court("a", latitude: 35.9940, longitude: -78.8986))

        XCTAssertEqual(spy.calls.first?.coordinate.latitude, 35.9940)
        XCTAssertEqual(spy.calls.first?.coordinate.longitude, -78.8986)
    }

    // MARK: - CourtWeatherViewModel

    @MainActor
    func testSelectingACourtLoadsItsForecast() async {
        let spy = FetchSpy(result: .success(forecast()))
        let viewModel = CourtWeatherViewModel(
            service: CourtWeatherService(fetch: spy.fetch, now: { self.onePM }),
            now: { self.onePM }
        )

        await viewModel.load(for: court("a"))

        XCTAssertEqual(viewModel.state, .loaded(forecast()))
        XCTAssertEqual(viewModel.courtID, "a")
        XCTAssertEqual(viewModel.hours(runTimes: []).count, 12)
    }

    @MainActor
    func testDismissingTheCourtClearsTheForecast() async {
        let spy = FetchSpy(result: .success(forecast()))
        let viewModel = CourtWeatherViewModel(service: CourtWeatherService(fetch: spy.fetch, now: { self.onePM }))

        await viewModel.load(for: court("a"))
        await viewModel.load(for: nil)

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertNil(viewModel.courtID)
        XCTAssertNil(viewModel.forecast)
    }

    @MainActor
    func testAFailedFetchLeavesTheWeatherOut() async {
        let spy = FetchSpy(result: .failure(Offline()))
        let viewModel = CourtWeatherViewModel(service: CourtWeatherService(fetch: spy.fetch, now: { self.onePM }))

        await viewModel.load(for: court("a"))

        XCTAssertEqual(viewModel.state, .unavailable)
        XCTAssertNil(viewModel.forecast)
        XCTAssertTrue(viewModel.hours(runTimes: []).isEmpty)
    }

    /// A slow response for the court the reader left must not land on the
    /// court they moved to.
    @MainActor
    func testASlowResponseForAPreviousCourtDoesNotOverwriteTheNewOne() async {
        // Court a (north of 35.95) answers late with a forecast; court c
        // answers at once with a failure. Keyed on the location, so the two
        // can't be confused by the order the fetches happen to start in.
        let lateForecast = forecast(hours: 3)
        let fetch: CourtWeatherService.Fetch = { location in
            guard location.coordinate.latitude > 35.95 else { throw Offline() }
            try await Task.sleep(nanoseconds: 150_000_000)
            return lateForecast
        }
        let viewModel = CourtWeatherViewModel(
            service: CourtWeatherService(fetch: fetch, now: { self.onePM }),
            now: { self.onePM }
        )
        let courtA = court("a", latitude: 35.99, longitude: -78.90)
        let courtC = court("c", latitude: 35.91, longitude: -79.06)

        let first = Task { await viewModel.load(for: courtA) }
        while viewModel.courtID != "a" { await Task.yield() }
        await viewModel.load(for: courtC)
        await first.value

        XCTAssertEqual(viewModel.courtID, "c")
        XCTAssertEqual(viewModel.state, .unavailable, "court c's own result, not court a's late forecast")
    }

    @MainActor
    func testACachedForecastShowsWithoutALoadingState() async throws {
        let spy = FetchSpy(result: .success(forecast()))
        let service = CourtWeatherService(fetch: spy.fetch, now: { self.onePM })
        _ = try await service.forecast(for: court("a"))
        let viewModel = CourtWeatherViewModel(service: service)

        var states: [CourtWeatherViewModel.State] = []
        let observation = viewModel.$state.sink { states.append($0) }
        await viewModel.load(for: court("a"))
        observation.cancel()

        XCTAssertFalse(states.contains(.loading))
        XCTAssertEqual(viewModel.state, .loaded(forecast()))
    }
}
