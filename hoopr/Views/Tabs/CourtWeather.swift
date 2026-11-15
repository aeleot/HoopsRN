import SwiftUI

/// Current conditions at a court, as one item in the card header's meta line:
/// the condition's glyph and the temperature, beside the city and distance.
///
/// In the header because that's what is on screen when a court opens; the
/// hourly detail (`CourtWeatherSection`) sits below the runs, where it doesn't
/// cost the `.medium` sheet any height.
struct CourtWeatherChip: View {
    let conditions: CourtForecast.Conditions

    var body: some View {
        HStack(spacing: 6) {
            WeatherGlyph(name: conditions.symbolName)
                .hooprType(.caption)
            Text(CourtForecast.temperatureText(conditions.temperature))
                .hooprType(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Color.hooprPrimaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(conditions.summary), \(CourtForecast.temperatureText(conditions.temperature))")
    }
}

/// The court card's forecast: today's range, an hourly strip that marks the
/// hours this court has a run, and the Apple Weather attribution WeatherKit's
/// terms require.
struct CourtWeatherSection: View {
    let forecast: CourtForecast
    let hours: [ForecastHour]

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Forecast")
                    .hooprType(.label)
                    .foregroundStyle(Color.hooprSecondaryText)
                Spacer(minLength: Spacing.sm)
                if let range = CourtForecast.rangeText(high: forecast.high, low: forecast.low) {
                    Text(range)
                        .hooprType(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Color.hooprSecondaryText)
                        .accessibilityLabel(rangeAccessibilityLabel)
                }
            }

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Spacing.xs) {
                    ForEach(hours) { hour in
                        ForecastHourCell(hour: hour)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()

            attribution
        }
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rangeAccessibilityLabel: String {
        guard let high = forecast.high, let low = forecast.low else { return "" }
        return "High \(CourtForecast.temperatureText(high)), low \(CourtForecast.temperatureText(low))"
    }

    /// The Apple Weather mark and a link to its legal page. Both are required
    /// wherever WeatherKit data is shown; the mark comes from Apple's own URL
    /// so it is always the current artwork.
    private var attribution: some View {
        HStack(spacing: Spacing.sm) {
            AsyncImage(url: colorScheme == .dark ? forecast.attribution.darkMarkURL : forecast.attribution.lightMarkURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Text(forecast.attribution.serviceName)
                    .hooprType(.caption)
                    .foregroundStyle(Color.hooprSecondaryText)
            }
            .frame(height: 12)
            .accessibilityLabel(forecast.attribution.serviceName)

            Link("Legal", destination: forecast.attribution.legalPageURL)
                .hooprType(.caption)
                .foregroundStyle(Color.hooprSecondaryText)
                .underline()
        }
        .padding(.top, Spacing.xs)
    }
}

/// One hour of the strip: the hour, its glyph, the temperature, and the chance
/// of rain when it's worth mentioning. An hour with a run here is outlined in
/// the brand accent and labelled, so "what's it doing at tip-off" is one
/// glance.
private struct ForecastHourCell: View {
    let hour: ForecastHour

    /// One box for every glyph, scaled with the text. Weather symbols differ
    /// in height — `cloud.rain.fill` is taller than `cloud.fill` — and a fixed
    /// minimum let the temperatures drift out of line at `.accessibility3`.
    @ScaledMetric(relativeTo: .body) private var glyphHeight: CGFloat = 24

    var body: some View {
        let conditions = hour.conditions
        let rain = CourtForecast.precipitationText(conditions.precipitationChance)

        VStack(spacing: Spacing.xs) {
            Text(hour.isNow ? "Now" : conditions.date.formatted(.dateTime.hour()))
                .hooprType(.caption)
                .fontWeight(hour.hasRun || hour.isNow ? .semibold : .regular)
                .foregroundStyle(hour.hasRun ? Color.hooprBrandAccent : Color.hooprSecondaryText)
                .lineLimit(1)
                .fixedSize()

            WeatherGlyph(name: conditions.symbolName)
                .hooprType(.subhead)
                .frame(height: glyphHeight)

            Text(CourtForecast.temperatureText(conditions.temperature))
                .hooprType(.subhead)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Color.hooprPrimaryText)

            // Always laid out, so every cell is the same height and the
            // temperatures line up across the strip.
            Text(rain ?? " ")
                .hooprType(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.hooprSecondaryText)
                .lineLimit(1)
                .fixedSize()

            // Laid out in every cell for the same reason, and shown only in a
            // run's hour.
            Image(systemName: "basketball.fill")
                .hooprType(.caption)
                .foregroundStyle(Color.hooprBrandAccent)
                .opacity(hour.hasRun ? 1 : 0)
        }
        .padding(.vertical, Spacing.sm)
        .padding(.horizontal, Spacing.sm)
        .frame(minWidth: 52)
        .background {
            if hour.hasRun {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.hooprBrandAccent, lineWidth: 1.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        let conditions = hour.conditions
        var parts = [
            hour.isNow ? "Now" : conditions.date.formatted(.dateTime.hour()),
            CourtForecast.temperatureText(conditions.temperature),
            conditions.summary,
        ]
        if let rain = CourtForecast.precipitationText(conditions.precipitationChance) {
            parts.append("\(rain) chance of rain")
        }
        if hour.hasRun {
            parts.append("Run here this hour")
        }
        return parts.joined(separator: ", ")
    }
}

/// A WeatherKit condition symbol, drawn so it can be seen on either sheet.
///
/// **Multicolor only in dark mode.** WeatherKit's symbols are drawn for Apple
/// Weather's dark backgrounds: in `.multicolor` a cloud or moon is white, so on
/// the light sheet `cloud.fill` disappeared entirely and `cloud.rain.fill`
/// showed only its drops (rendered 2026-11-15). `.palette` doesn't help — its
/// layers aren't consistent across symbols, so the rain came out yellow.
/// Light mode draws them `.hierarchical` in the secondary text colour instead:
/// no colour, but every symbol whole.
struct WeatherGlyph: View {
    let name: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            Image(systemName: name)
                .symbolRenderingMode(.multicolor)
        } else {
            Image(systemName: name)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.hooprSecondaryText)
        }
    }
}
