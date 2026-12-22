import CoreLocation
import MapKit
import SwiftUI

/// "Tonight nearby" when nothing is scheduled anywhere today: a quiet, live
/// map of the courts around you, and one tap to the Map tab.
///
/// It replaced a single grey sentence ("Nothing scheduled anywhere today. Be
/// the first.") that left everything under Home's band an empty black page.
/// The answer is the same, but now it shows *where* you could go.
///
/// **Every part of it is honest about there being nothing on:**
///
/// - The dots are `CourtHeat`'s tier for no runs — what the same courts show as
///   on the map you land on. Never a busy colour.
/// - The rows under the map are **the two nearest real courts**, with their
///   distance — never a run count, so nothing reads as a run that isn't on.
///   They replaced grey "ghost" bars (2026-11-27 cleanup) that sat beside the
///   empty-state copy and read as a card still loading.
/// - The courts are the nearest `HomeViewModel.previewCourtLimit` to the same
///   origin every distance reads, not `hotCourts` (which ranks the whole
///   dataset by how busy, not by how near).
///
/// **One button, one VoiceOver element.** The whole card opens the map with
/// nothing selected. The map is hidden from VoiceOver and takes no touches;
/// the card's one label names the courts and says nothing is on.
///
/// **Motion is ambient and bounded** (`Motion.Drift`, `Motion.Glow`): the map
/// wanders a few points on a 24-second loop and the dots ping on the busy
/// glow's clock, in their own colour. Under Reduce Motion it is a still frame.
struct TonightNearbyPreview: View {
    let courts: [Court]
    let origin: CLLocationCoordinate2D
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                mapArea
                courtRows
                callToAction
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: CardChrome.cornerRadius))
            .cardChrome()
            // The map area takes no touches, so the card's own shape is what
            // the press lands on — all of it, edge to edge.
            .contentShape(RoundedRectangle(cornerRadius: CardChrome.cornerRadius))
        }
        .buttonStyle(.hooprPress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenSummary(listed: listed, origin: origin))
        .accessibilityHint("Opens the map.")
    }

    // MARK: - Layout

    /// The fixed geometry of the graphic. The map does not grow with Dynamic
    /// Type — nothing on it is text — so at `.accessibility3` the card grows
    /// only by the copy beneath it, which reflows.
    enum Layout {
        /// The map alone; the court rows sit on the card's surface below it.
        static let mapHeight: CGFloat = 150
        /// How far the scrim takes to fade the map into the card's surface.
        static let scrimFade: CGFloat = 36
        /// How many of the nearest courts are listed under the map.
        static let listedCourts = 2
    }

    // MARK: - The map

    private var mapArea: some View {
        ZStack(alignment: .bottom) {
            DriftingMap(courts: courts, origin: origin)
            scrim
        }
        .frame(maxWidth: .infinity)
        .frame(height: Layout.mapHeight)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The card's own surface rising over the map's lower edge, so the rows
    /// below meet a ground whose every pairing is asserted rather than a cut.
    private var scrim: some View {
        LinearGradient(
            colors: [Color.hooprSurface.opacity(0), Color.hooprSurface],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: Layout.scrimFade)
    }

    // MARK: - Court rows

    private var listed: [Court] {
        Array(courts.prefix(Layout.listedCourts))
    }

    /// The nearest courts, shaped like `HomeTab`'s hot-court row: the no-runs
    /// dot, the name over the city, the distance where a count would be.
    private var courtRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(listed.enumerated()), id: \.element.id) { index, court in
                if index > 0 {
                    Rectangle()
                        .fill(Color.hooprBorder)
                        .frame(height: 1)
                }
                courtRow(court)
            }
        }
        .padding(.horizontal, Spacing.cardPadding)
    }

    private func courtRow(_ court: Court) -> some View {
        HStack(spacing: Spacing.md) {
            Circle()
                .fill(CourtHeat.color(forGameCount: 0))
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(court.displayName)
                    .hooprType(.subhead)
                    .foregroundStyle(Color.hooprPrimaryText)
                    .lineLimit(1)

                Text(court.city)
                    .hooprType(.caption)
                    .foregroundStyle(Color.hooprSecondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: Spacing.sm)

            Text(Distance.text(Distance.between(origin, court.coordinate)))
                .hooprType(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.hooprSecondaryText)
                .fixedSize()
        }
        .padding(.vertical, Spacing.md)
    }

    /// What VoiceOver reads for the whole card.
    nonisolated static func spokenSummary(listed: [Court], origin: CLLocationCoordinate2D) -> String {
        let courts = listed.map {
            "\($0.displayName), \(Distance.text(Distance.between(origin, $0.coordinate)))"
        }
        return (["No runs nearby yet"] + courts).joined(separator: ". ")
    }

    // MARK: - The call to action

    /// One line: the state on the left, where the tap goes on the right.
    /// It was a headline and a sentence ("Nothing on nearby yet / Open the map
    /// to find a court and start a run.") that repeated the band's own "No
    /// run tonight / Join one nearby or start your own." two inches above.
    private var callToAction: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Text("No runs yet")
                .hooprType(.body)
                .foregroundStyle(Color.hooprSecondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: Spacing.xs) {
                Text("Open map")
                Image(systemName: "chevron.right")
                    .imageScale(.small)
            }
            .hooprType(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Color.hooprBrandAccent)
            .fixedSize()
        }
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.cardPadding)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.hooprBorder)
                .frame(height: 1)
                .padding(.horizontal, Spacing.cardPadding)
        }
    }
}

// MARK: - Framing

/// Where the preview's camera looks. Pure, so the rule is tested without a map.
nonisolated enum NearbyPreviewFraming {
    /// The tightest the frame goes, on either axis. Narrower and a single
    /// court in the next block fills the card with one street.
    static let minimumSpanMeters: CLLocationDistance = 1_500

    /// The widest. Outside the dataset's six cities the nearest courts can be
    /// a state away, and a frame zoomed out to the coastline says nothing
    /// about "nearby" — so those courts fall outside the frame instead.
    static let maximumSpanMeters: CLLocationDistance = 30_000

    /// Room past the farthest court, so its dot never sits on the edge.
    static let padding = 1.4

    /// Centred on `origin`, wide and tall enough to hold every court in
    /// `courts` — within the two bounds above.
    static func region(
        around origin: CLLocationCoordinate2D,
        framing courts: [Court]
    ) -> MKCoordinateRegion {
        var farthestNorthSouth: CLLocationDistance = 0
        var farthestEastWest: CLLocationDistance = 0

        for court in courts {
            farthestNorthSouth = max(
                farthestNorthSouth,
                Distance.between(origin, CLLocationCoordinate2D(latitude: court.latitude, longitude: origin.longitude))
            )
            farthestEastWest = max(
                farthestEastWest,
                Distance.between(origin, CLLocationCoordinate2D(latitude: origin.latitude, longitude: court.longitude))
            )
        }

        return MKCoordinateRegion(
            center: origin,
            latitudinalMeters: span(holding: farthestNorthSouth),
            longitudinalMeters: span(holding: farthestEastWest)
        )
    }

    /// Both sides of the origin, padded, then clamped.
    static func span(holding farthest: CLLocationDistance) -> CLLocationDistance {
        min(max(farthest * 2 * padding, minimumSpanMeters), maximumSpanMeters)
    }
}

// MARK: - The drifting map

/// The map, drawn `Motion.Drift.overscan` larger than its frame on every side
/// and slid along the drift's loop. The clip is the card's.
private struct DriftingMap: View {
    let courts: [Court]
    let origin: CLLocationCoordinate2D

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            PreviewMap(courts: courts, origin: origin)
                // Equatable, so a tick of the drift re-evaluates the offset
                // and not the map: a new camera position sixty times a second
                // is exactly the work the offset exists to avoid.
                .equatable()
                .padding(-Motion.Drift.overscan)
                .offset(Motion.Drift.offset(at: context.date, reduceMotion: reduceMotion))
        }
    }
}

/// The map itself: the nearest courts, you, nothing else.
///
/// Muted, flat and without points of interest — the main map's basemap
/// (`MAP_LAYER.md` § Basemap suppression), so the two read as one place.
/// `interactionModes: []` and no hit testing: it is a picture of the map, and
/// the card it sits in is the button.
///
/// **The bottom safe area is the scrim.** MapKit frames its camera and places
/// its logo and legal link inside the safe area, so this keeps both above the
/// scrim instead of behind it.
private struct PreviewMap: View, Equatable {
    let courts: [Court]
    let origin: CLLocationCoordinate2D

    nonisolated static func == (lhs: PreviewMap, rhs: PreviewMap) -> Bool {
        lhs.courts == rhs.courts
            && lhs.origin.latitude == rhs.origin.latitude
            && lhs.origin.longitude == rhs.origin.longitude
    }

    var body: some View {
        Map(
            position: .constant(.region(NearbyPreviewFraming.region(around: origin, framing: courts))),
            interactionModes: []
        ) {
            ForEach(courts) { court in
                Annotation("", coordinate: court.coordinate, anchor: .center) {
                    PreviewCourtDot()
                }
                .annotationTitles(.hidden)
            }

            Annotation("", coordinate: origin, anchor: .center) {
                YouAreHereMarker()
            }
            .annotationTitles(.hidden)
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .safeAreaPadding(.horizontal, Motion.Drift.overscan)
        .safeAreaPadding(.top, Motion.Drift.overscan)
        .safeAreaPadding(.bottom, Motion.Drift.overscan + TonightNearbyPreview.Layout.scrimFade)
    }
}

/// A court with nothing on: `CourtHeat`'s tier for no runs, pinging on the
/// busy glow's clock.
///
/// **Not `CourtGlowHalo`.** That halo means "busy" — it is reserved for courts
/// at `CourtHeat.glowsFrom` runs — so these ping in their own quiet colour,
/// at a little over half the glow's opacity. Under Reduce Motion the ping
/// holds at the glow's resting frame.
private struct PreviewCourtDot: View {
    /// The ping's opacity relative to the busy glow's.
    private static let pingOpacity = 0.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let frame = Motion.Glow.frame(
                    at: Motion.Glow.phase(at: context.date),
                    reduceMotion: reduceMotion
                )

                Circle()
                    .fill(CourtHeat.color(forGameCount: 0))
                    .frame(width: 10, height: 10)
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity * Self.pingOpacity)
            }

            Circle()
                .fill(CourtHeat.color(forGameCount: 0))
                .frame(width: 10, height: 10)
                // Lifts the dot off whatever street it lands on.
                .overlay(Circle().stroke(Color.hooprSurface, lineWidth: 1.5))
        }
        // Room for the ping at its widest, so MapKit never clips it.
        .frame(width: 10 * Motion.Glow.peakScale, height: 10 * Motion.Glow.peakScale)
    }
}

/// The origin every distance is measured from — the device, or Durham when
/// there is no fix. A puck in the text colours rather than the system's blue
/// location dot, which would claim a fix the fallback doesn't have.
private struct YouAreHereMarker: View {
    var body: some View {
        Circle()
            .fill(Color.hooprPrimaryText)
            .frame(width: 10, height: 10)
            .padding(3)
            .background(Circle().fill(Color.hooprSurface))
            .shadow(color: Color.hooprShadow(opacity: 0.25), radius: 2, x: 0, y: 1)
    }
}

#Preview {
    let origin = LocationService.defaultLocation
    let courts = (0..<5).map { index in
        Court(
            id: "c\(index)",
            name: "Court \(index)",
            latitude: origin.latitude + Double(index - 2) * 0.004,
            longitude: origin.longitude + Double(index % 3 - 1) * 0.006,
            address: "",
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

    TonightNearbyPreview(courts: courts, origin: origin) {}
        .padding(Spacing.pageMargin)
        .background(Color.hooprBackground)
}
