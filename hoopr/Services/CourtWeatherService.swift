import CoreLocation
import Foundation
import WeatherKit

/// Forecasts for the map's court card, from WeatherKit.
///
/// **The only file that imports WeatherKit.** It maps Apple's types into
/// `CourtForecast` here, so nothing above the service layer sees them — the
/// same boundary the Firebase services keep.
///
/// **Cached, and shared between neighbouring courts.** A forecast is reused for
/// any court within `shareRadius` of where it was fetched, for `freshness`.
/// Tapping between the three courts of one park costs one call,
/// and so does reopening a court a minute later. WeatherKit's free tier is
/// 500,000 calls a month; this keeps the app nowhere near it.
///
/// **Concurrent requests for one key share one call.** A pin tapped twice in
/// quick succession, or the same court selected from search while its first
/// request is in flight, waits on the request already running.
///
/// Failures aren't cached: the next selection simply asks again. The card
/// treats every failure the same way — it leaves the weather out — so there is
/// no domain error enum to translate into; `WeatherKit`'s own error is logged
/// in debug builds, which is where a missing entitlement shows up.
final class CourtWeatherService {
    /// Fetches a forecast for a location. Injected so tests run without
    /// WeatherKit, which needs a provisioned app and a network.
    typealias Fetch = @Sendable (CLLocation) async throws -> CourtForecast

    /// How long a forecast is reused before it's fetched again. WeatherKit's
    /// hourly data doesn't move faster than this.
    static let freshness: TimeInterval = 15 * 60

    /// How near a court must be to a cached forecast's location to reuse it.
    /// Weather doesn't differ across a kilometre, and the courts within one
    /// are mostly the same park.
    ///
    /// A distance rather than a grid key (coordinates rounded to two decimals)
    /// because a grid splits neighbours that straddle a cell edge: two courts
    /// 150m apart in Durham Central Park rounded to 35.99 and 36.00.
    static let shareRadius: CLLocationDistance = 1_000

    private struct Entry {
        let location: CLLocation
        let forecast: CourtForecast
        let fetchedAt: Date
    }

    private struct Pending {
        let location: CLLocation
        let task: Task<CourtForecast, Error>
    }

    private let fetch: Fetch
    private let now: () -> Date
    /// A handful of entries at most — one per kilometre the reader has tapped
    /// in the last `freshness` — so a linear scan is the right structure.
    private var cache: [Entry] = []
    private var inFlight: [UUID: Pending] = [:]

    init(fetch: @escaping Fetch = CourtWeatherService.weatherKit, now: @escaping () -> Date = Date.init) {
        self.fetch = fetch
        self.now = now
    }

    /// A forecast still fresh enough to show, without fetching. Lets the card
    /// draw a cached forecast in the same frame the court opens, rather than
    /// flashing through a loading state for an answer it already has.
    func cachedForecast(for court: Court) -> CourtForecast? {
        let location = Self.location(of: court)
        let now = now()
        return cache
            .filter { now.timeIntervalSince($0.fetchedAt) < Self.freshness }
            .filter { $0.location.distance(from: location) <= Self.shareRadius }
            .min { $0.location.distance(from: location) < $1.location.distance(from: location) }?
            .forecast
    }

    func forecast(for court: Court) async throws -> CourtForecast {
        if let cached = cachedForecast(for: court) {
            return cached
        }

        let location = Self.location(of: court)
        if let running = inFlight.values.first(where: { $0.location.distance(from: location) <= Self.shareRadius }) {
            return try await running.task.value
        }

        let fetch = self.fetch
        let id = UUID()
        let task = Task { try await fetch(location) }
        inFlight[id] = Pending(location: location, task: task)
        defer { inFlight[id] = nil }

        do {
            let forecast = try await task.value
            prune()
            cache.append(Entry(location: location, forecast: forecast, fetchedAt: now()))
            return forecast
        } catch {
            #if DEBUG
            print("[CourtWeatherService] forecast failed for \(court.id): \(error)")
            #endif
            throw error
        }
    }

    private static func location(of court: Court) -> CLLocation {
        CLLocation(latitude: court.latitude, longitude: court.longitude)
    }

    /// Drops stale entries, so a long session panning across cities doesn't
    /// grow the cache without bound.
    private func prune() {
        let now = now()
        cache.removeAll { now.timeIntervalSince($0.fetchedAt) >= Self.freshness }
    }
}

// MARK: - WeatherKit

extension CourtWeatherService {
    /// The live fetch: current conditions, the hourly forecast (WeatherKit's
    /// default, the next 24 hours or so) and today's daily summary for the high
    /// and low, plus the attribution its terms require beside them.
    nonisolated static let weatherKit: Fetch = { location in
        let service = WeatherService.shared
        let (current, hourly, daily) = try await service.weather(
            for: location,
            including: .current, .hourly, .daily
        )
        let attribution = try await service.attribution

        let hours = hourly.forecast.map { hour in
            CourtForecast.Conditions(
                date: hour.date,
                temperature: hour.temperature,
                symbolName: hour.symbolName,
                summary: hour.condition.description,
                precipitationChance: hour.precipitationChance
            )
        }
        let today = daily.forecast.first

        return CourtForecast(
            current: CourtForecast.Conditions(
                date: current.date,
                temperature: current.temperature,
                symbolName: current.symbolName,
                summary: current.condition.description,
                precipitationChance: hours.first?.precipitationChance ?? 0
            ),
            high: today?.highTemperature,
            low: today?.lowTemperature,
            hourly: hours,
            attribution: CourtForecast.Attribution(
                serviceName: attribution.serviceName,
                legalPageURL: attribution.legalPageURL,
                lightMarkURL: attribution.combinedMarkLightURL,
                darkMarkURL: attribution.combinedMarkDarkURL
            )
        )
    }
}
