import Combine
import Foundation

/// The weather on the map's court card: the selected court's forecast, and
/// the hours its strip shows.
///
/// Its own view model rather than more of `MapViewModel`: weather has no
/// bearing on the list, the pins or the search, and keeping it apart means the
/// map's tests don't need a forecast to build one.
final class CourtWeatherViewModel: ObservableObject {
    enum State: Equatable {
        /// No court is selected.
        case idle
        case loading
        case loaded(CourtForecast)
        /// The fetch failed. The card leaves the weather out rather than
        /// saying so — it's a nice-to-have on a card about runs, and an error
        /// on every court would be noise.
        case unavailable
    }

    @Published private(set) var state: State = .idle

    /// The court `state` describes, so a slow response for a court the reader
    /// has already moved on from can't overwrite the newer one.
    private(set) var courtID: String?

    private let service: CourtWeatherService
    private let now: () -> Date

    init(service: CourtWeatherService, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.now = now
    }

    var forecast: CourtForecast? {
        if case .loaded(let forecast) = state { return forecast }
        return nil
    }

    /// Loads the forecast for `court`, or clears it when `nil`. Called from a
    /// `.task(id:)`, so a newer selection cancels this one; the `courtID`
    /// check covers the window between the response landing and the
    /// cancellation being noticed.
    func load(for court: Court?) async {
        guard let court else {
            courtID = nil
            state = .idle
            return
        }

        courtID = court.id
        if let cached = service.cachedForecast(for: court) {
            state = .loaded(cached)
            return
        }

        state = .loading
        do {
            let forecast = try await service.forecast(for: court)
            guard courtID == court.id, !Task.isCancelled else { return }
            state = .loaded(forecast)
        } catch {
            guard courtID == court.id, !Task.isCancelled else { return }
            state = .unavailable
        }
    }

    /// The strip's hours, stretched to reach the last of today's runs.
    func hours(runTimes: [Date]) -> [ForecastHour] {
        forecast?.strip(from: now(), runTimes: runTimes) ?? []
    }
}
