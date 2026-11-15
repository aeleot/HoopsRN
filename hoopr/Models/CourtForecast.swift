import Foundation

/// The weather at a court, as the map's court card shows it.
///
/// Built by `CourtWeatherService` from WeatherKit, which is the only file that
/// imports it — the same vendor boundary Firebase keeps. Everything here is a
/// plain value, so the card and its tests never see a WeatherKit type.
nonisolated struct CourtForecast: Sendable, Equatable {
    /// One reading: now, or one hour of the hourly forecast.
    struct Conditions: Sendable, Equatable {
        /// For an hour, the hour's start. For current conditions, when they
        /// were observed.
        let date: Date
        let temperature: Measurement<UnitTemperature>
        /// An SF Symbol, as WeatherKit names it ("cloud.sun.rain").
        let symbolName: String
        /// The localized condition — "Mostly Cloudy".
        let summary: String
        /// 0...1. WeatherKit's current conditions carry no chance of rain, so
        /// `current` borrows the first hour's.
        let precipitationChance: Double
    }

    /// The other half of WeatherKit's terms: the Apple Weather mark and a link
    /// to its legal page, shown wherever its data is.
    struct Attribution: Sendable, Equatable {
        let serviceName: String
        let legalPageURL: URL
        /// The mark for light backgrounds.
        let lightMarkURL: URL
        /// The mark for dark backgrounds.
        let darkMarkURL: URL
    }

    let current: Conditions
    /// Today's high and low, when WeatherKit returned a daily forecast.
    let high: Measurement<UnitTemperature>?
    let low: Measurement<UnitTemperature>?
    /// Ascending by `date`, one entry per hour from the current hour on.
    let hourly: [Conditions]
    let attribution: Attribution

    /// How long an hourly entry covers.
    static let hourLength: TimeInterval = 60 * 60

    /// The hour that contains `date`, or `nil` when it falls outside the
    /// forecast — before it started, or past its last hour.
    func conditions(at date: Date) -> Conditions? {
        hourly.last { $0.date <= date && date < $0.date.addingTimeInterval(Self.hourLength) }
    }

    /// The hours the card's strip shows: from the one `now` falls in, at least
    /// `minimumCount` of them, and further if that's what it takes to reach the
    /// last of `runTimes`. A run at 9pm seen at 8am is the hour the reader most
    /// wants and would otherwise sit just past the strip's end.
    ///
    /// Runs outside the forecast are ignored rather than stretching it — there
    /// is nothing to show for them.
    func strip(from now: Date, minimumCount: Int = 12, runTimes: [Date] = []) -> [ForecastHour] {
        let upcoming = hourly.filter { $0.date.addingTimeInterval(Self.hourLength) > now }
        guard !upcoming.isEmpty else { return [] }

        let reachable = runTimes.filter { conditions(at: $0) != nil && $0 >= upcoming[0].date }
        var count = min(minimumCount, upcoming.count)
        if let lastRun = reachable.max(),
           let index = upcoming.firstIndex(where: { lastRun < $0.date.addingTimeInterval(Self.hourLength) }) {
            count = max(count, index + 1)
        }

        return upcoming.prefix(count).enumerated().map { offset, hour in
            let end = hour.date.addingTimeInterval(Self.hourLength)
            return ForecastHour(
                conditions: hour,
                isNow: offset == 0,
                hasRun: reachable.contains { hour.date <= $0 && $0 < end }
            )
        }
    }
}

/// One cell of the court card's hourly strip.
nonisolated struct ForecastHour: Sendable, Equatable, Identifiable {
    let conditions: CourtForecast.Conditions
    /// The first cell, labelled "Now" rather than with its hour.
    let isNow: Bool
    /// A run at this court tips off during this hour.
    let hasRun: Bool

    var id: Date { conditions.date }
}

// MARK: - Formatting

nonisolated extension CourtForecast {
    /// "72°" — whole degrees, in the unit the reader's locale uses for weather.
    ///
    /// Converted and suffixed by hand rather than with a `.narrow` measurement
    /// style, because that style isn't consistent across locales: it gave
    /// "72°" for en_US but "22°C" for en_GB. A bare degree sign is what a
    /// weather strip reads as everywhere.
    static func temperatureText(
        _ temperature: Measurement<UnitTemperature>,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let unit = UnitTemperature(forLocale: locale, usage: .weather)
        let degrees = Int(temperature.converted(to: unit).value.rounded())
        return "\(degrees.formatted(.number.locale(locale)))°"
    }

    /// "30%", or `nil` below 10% — a chance that low isn't worth a glyph in a
    /// strip that's meant to be glanced at.
    static func precipitationText(_ chance: Double) -> String? {
        let percent = Int((chance * 100).rounded())
        return percent >= 10 ? "\(percent)%" : nil
    }

    /// "H 78°  L 61°", or `nil` without a daily forecast.
    static func rangeText(
        high: Measurement<UnitTemperature>?,
        low: Measurement<UnitTemperature>?,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        guard let high, let low else { return nil }
        return "H \(temperatureText(high, locale: locale))  L \(temperatureText(low, locale: locale))"
    }
}
