import SwiftUI
import MapKit

struct RecenterTrigger: Equatable {
    let center: CLLocationCoordinate2D
    let id: UUID

    init(center: CLLocationCoordinate2D) {
        self.center = center
        self.id = UUID()
    }

    static func == (lhs: RecenterTrigger, rhs: RecenterTrigger) -> Bool {
        lhs.id == rhs.id
    }
}

final class CourtAnnotation: NSObject, MKAnnotation {
    let court: Court
    var coordinate: CLLocationCoordinate2D { court.coordinate }

    /// Carried for VoiceOver only — `CourtMarkerView` draws no label, and
    /// callouts are off. The sheet is where a court is named on screen.
    var title: String? { court.displayName }

    init(court: Court) {
        self.court = court
        super.init()
    }
}

/// A flat circular disc, rather than MapKit's default teardrop.
///
/// Two reasons this isn't `MKMarkerAnnotationView`. The teardrop silhouette is
/// instantly recognisable as stock Apple Maps furniture, and — the bigger
/// problem — a marker view draws `annotation.title` beneath itself. With a
/// dataset where every court is named `<Place> Basketball Court`, that produced
/// labels wrapping onto three lines that covered more of the map than the roads
/// did. A plain `MKAnnotationView` subclass draws no label at all.
///
/// Colours are read from `Theme.swift` through `UIColor`, and set as UIView
/// background colours rather than layer colours, because a `UIColor` from the
/// palette's dynamic provider only re-resolves on a trait change when it's held
/// by a view. A `CALayer.backgroundColor` would freeze at whichever appearance
/// was current when it was assigned.
final class CourtMarkerView: MKAnnotationView {
    static let courtReuseID = "courtMarker"

    /// 20% down from the 34pt this was while clustering existed. With every
    /// court now drawn individually (see `MapView`'s note on why clustering
    /// was dropped), a smaller disc is what keeps a dense block of courts
    /// legible: MapKit hides a pin whose circle collides with a
    /// higher-priority neighbour's, so shrinking the circle is what lets more
    /// of them survive that test at a given zoom.
    private static let courtDiameter: CGFloat = 27
    private static let ringWidth: CGFloat = 3

    /// A busy court's glow, behind everything else (UI revamp Phase 5). A view
    /// rather than a sublayer for the reason the type's note gives: its colour
    /// is a palette `UIColor`, held by a view so it would re-resolve. It sits
    /// outside the pin's bounds at its peak, which is deliberate — collision is
    /// computed from `bounds`, so a glow never costs a neighbour its place.
    private let halo = UIView()
    private let ring = UIView()
    private let disc = UIView()
    private let glyph = UIImageView()
    private let countLabel = UILabel()

    private static let glowAnimationKey = "courtGlow"

    /// The count a pin draws, exact through 9.
    ///
    /// Deliberately *not* capped at 4 to match `CourtHeat`'s ramp. The colour
    /// ceilings there because that's where it runs out of luma to distinguish
    /// with — but the number is a different channel carrying a precise datum,
    /// and truncating it to match a limitation of the colour would discard the
    /// very information the badge exists to show. `HomeTab` caps at "4+" for
    /// the opposite and correct reason: the only other signal on that row *is*
    /// the colour dot beside it.
    static func countText(_ gameCount: Int) -> String {
        gameCount > 9 ? "9+" : "\(gameCount)"
    }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)

        // A circular pin marks its spot with its centre, unlike a teardrop
        // whose tip does — so no centre offset, and a circular collision shape
        // instead of MapKit's default rectangle.
        centerOffset = .zero
        collisionMode = .circle
        // The sheet owns detail display; a callout would be a second surface
        // saying the same thing.
        canShowCallout = false
        backgroundColor = .clear

        halo.isUserInteractionEnabled = false
        halo.isHidden = true
        addSubview(halo)

        ring.backgroundColor = UIColor(Color.hooprSurface)
        ring.isUserInteractionEnabled = false
        // Bridged from the theme rather than `.black`, which was the one
        // literal colour left in the view layer — and the one value here that
        // wouldn't have inverted with the appearance.
        ring.layer.shadowColor = UIColor(Color.hooprShadow(opacity: 1)).cgColor
        ring.layer.shadowOpacity = 0.25
        ring.layer.shadowRadius = 3
        ring.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(ring)

        disc.isUserInteractionEnabled = false
        ring.addSubview(disc)

        glyph.contentMode = .center
        glyph.tintColor = UIColor(Color.hooprOnBrand)
        // Scaled with `courtDiameter` so the glyph keeps its share of the
        // disc rather than crowding it at the smaller size.
        glyph.image = UIImage(
            systemName: "basketball.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        disc.addSubview(glyph)

        // A placeholder: the right colour depends on the heat tier, so
        // `configureAsCourt` sets it per court. The glyph above can stay
        // `hooprOnBrand` because it only ever shows on a quiet court, which is
        // the filled-orange pairing; a *label* also lands on the deep stops,
        // where black is 4.01:1 and 3.43:1 and white is what clears.
        countLabel.textColor = UIColor(CourtHeat.labelColor(forGameCount: 0))
        countLabel.textAlignment = .center
        // Fixed size rather than Dynamic Type, the same deliberate exception
        // `PlayerAvatar`'s initial takes: this is sized as a fraction of a
        // fixed shape, and a numeral that outgrew its disc would be less
        // legible, not more. The accessibility answer for a pin is the
        // VoiceOver label set in `configureAsCourt`.
        countLabel.font = .systemFont(ofSize: 12, weight: .bold)
        countLabel.adjustsFontSizeToFitWidth = true
        countLabel.minimumScaleFactor = 0.7
        countLabel.isUserInteractionEnabled = false
        countLabel.isHidden = true
        disc.addSubview(countLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CourtMarkerView is created in code, never from a nib")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        transform = .identity
        // Both, or a recycled view carries the previous court's badge into a
        // quiet one.
        countLabel.text = nil
        countLabel.isHidden = true
        glyph.isHidden = false
        // Or a recycled busy pin keeps glowing on a quiet court.
        stopGlowing()
    }

    /// - Parameters:
    ///   - color: The disc fill. Callers pass `CourtHeat.color(forGameCount:)`
    ///     for that court, bridged to `UIColor` — selection no longer swaps the
    ///     tint (see the type-level note on why).
    ///   - gameCount: Runs scheduled at this court today. A court with any
    ///     shows the number in place of the glyph; a quiet one keeps the glyph.
    ///     This is the pin's primary signal — the heat ramp reinforces it, but
    ///     five stops ~15 luma points apart is not something a reader can
    ///     decode into a quantity, and there is no legend to help them.
    ///   - isSelected: Still drives the scale-up and collision priority. A
    ///     selected pin outranking its neighbours is what stops MapKit hiding
    ///     it when markers collide; that signal is independent of colour, so
    ///     it survives the heat map without conflating "selected" with "busy".
    func configureAsCourt(color: UIColor, gameCount: Int, isSelected: Bool) {
        layOut()

        disc.backgroundColor = color

        // Both branches assign both views unconditionally. A recycled view that
        // only touched the branch it landed in would keep whatever the previous
        // annotation left behind.
        let isActive = gameCount > 0
        countLabel.text = isActive ? Self.countText(gameCount) : nil
        // Every call, not only when active, for the same recycled-view reason.
        countLabel.textColor = UIColor(CourtHeat.labelColor(forGameCount: gameCount))
        countLabel.isHidden = !isActive
        glyph.isHidden = isActive

        countLabel.frame = disc.bounds
        glyph.frame = disc.bounds

        if CourtHeat.glows(forGameCount: gameCount) {
            glow()
        } else {
            stopGlowing()
        }

        // Priority, not size, is what makes a busy court win a collision.
        // MapKit resolves collisions during its own layout pass, *before*
        // `updateUIView`'s restyle loop mutates these views — so a pin that
        // grew when its first run was booked would keep its old footprint
        // until the next region change. `displayPriority` is re-read on the
        // next collision pass without needing a re-layout. It also keeps the
        // documented reason the disc shrank to 27pt intact.
        displayPriority = isSelected
            ? .required
            : (isActive ? .defaultHigh : .defaultLow)
        zPriority = isSelected
            ? .max
            : (isActive ? .defaultSelected : .defaultUnselected)
        transform = isSelected
            ? CGAffineTransform(scaleX: 1.25, y: 1.25)
            : .identity

        // Overrides the annotation's `title`, which alone would read out the
        // court name and say nothing about why this pin looks different.
        let name = (annotation as? CourtAnnotation)?.court.displayName ?? ""
        accessibilityLabel = isActive
            ? "\(name), \(gameCount) \(gameCount == 1 ? "run" : "runs") today"
            : name
    }

    private func layOut() {
        let diameter = Self.courtDiameter
        bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        ring.frame = bounds
        ring.layer.cornerRadius = diameter / 2

        disc.frame = ring.bounds.insetBy(dx: Self.ringWidth, dy: Self.ringWidth)
        disc.layer.cornerRadius = disc.bounds.width / 2

        // Set through `bounds` and `center`, not `frame`: the halo carries a
        // scale transform under Reduce Motion, and `frame` is undefined on a
        // transformed view.
        halo.bounds = CGRect(origin: .zero, size: bounds.size)
        halo.center = CGPoint(x: bounds.midX, y: bounds.midY)
        halo.layer.cornerRadius = diameter / 2
    }

    /// Starts the glow, or leaves a running one alone — `configureAsCourt` is
    /// called on every restyle, and restarting would stutter every busy pin
    /// each time a run was booked anywhere.
    ///
    /// Reduce Motion is read here, per configure, rather than observed by the
    /// pin: `MapView` watches the setting and restyles every pin when it
    /// changes.
    private func glow() {
        // `hooprCourtGlow`, not the heat colour: see there. Dynamic, which is
        // why the halo is a view.
        halo.backgroundColor = UIColor(Color.hooprCourtGlow)
        halo.isHidden = false

        if UIAccessibility.isReduceMotionEnabled {
            halo.layer.removeAnimation(forKey: Self.glowAnimationKey)
            let still = Motion.Glow.frame(at: 0, reduceMotion: true)
            halo.transform = CGAffineTransform(scaleX: still.scale, y: still.scale)
            halo.alpha = still.opacity
            return
        }

        // The model values stay at rest; the animation draws everything.
        halo.transform = .identity
        halo.alpha = 0
        guard halo.layer.animation(forKey: Self.glowAnimationKey) == nil else { return }
        halo.layer.add(Self.glowAnimation(for: halo.layer), forKey: Self.glowAnimationKey)
    }

    private func stopGlowing() {
        halo.layer.removeAnimation(forKey: Self.glowAnimationKey)
        halo.transform = .identity
        halo.alpha = 0
        halo.isHidden = true
    }

    /// `Motion.Glow`'s curve as keyframes, so the pin and Home's dot pulse the
    /// same way, and started part-way through a cycle so it joins the others in
    /// phase.
    ///
    /// Kept on completion: an infinite animation is otherwise removed when the
    /// app goes to the background, and the pins would come back still.
    private static func glowAnimation(for layer: CALayer) -> CAAnimation {
        let frames = Motion.Glow.samples(count: 24)

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = frames.map { $0.scale }

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = frames.map { $0.opacity }

        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = Motion.Glow.period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            - Motion.Glow.phase(at: Date())
        return group
    }
}

/// The court map. **Every court is its own pin — there is no clustering.**
///
/// MapKit's automatic clustering was removed on 2026-08-22. It folded nearby
/// courts into a numbered disc, and that number was the problem: it counted
/// *member annotations*, so it read as a court count while sitting on a disc
/// whose colour meant games-today. Two different quantities in one badge, and
/// the count was the misleading one — "3" on a pin in a park with three
/// adjacent courts said nothing about whether anyone was playing. MapKit
/// exposes no radius/distance control over when it clusters (only the coarse
/// `clusteringIdentifier` opt-out), so there was no way to tune it into
/// something honest, and a heat map you can't read at a glance isn't worth a
/// badge that lies.
///
/// What replaces it: nothing. `CourtMarkerView` shrank 20% instead, and
/// MapKit's own collision handling (`collisionMode = .circle` plus
/// `displayPriority`) thins dense areas by *hiding* overlapping pins rather
/// than merging them — so a visible pin always means one court, and its
/// colour always means that court's games today.
struct MapView: UIViewRepresentable {
    let courts: [Court]
    let initialRegion: MKCoordinateRegion
    @Binding var recenterTrigger: RecenterTrigger?
    /// How many games are scheduled today at each court, keyed by `Court.id`.
    /// Drives a pin's fill through `CourtHeat` — see `heatColor(for:)`, the
    /// one place this is actually read.
    var gameCountByCourtID: [String: Int] = [:]
    /// Drawn larger, and outranking its neighbours in a collision, so the
    /// tapped court stays findable once the sheet covers part of the map.
    /// No longer changes colour — see `CourtHeat`.
    var selectedCourtID: String?
    var onMarkerTap: ((Court) -> Void)?
    var onMarkerDeselect: (() -> Void)?

    /// The sheet covers the bottom of the map's own rectangle. Moving the
    /// region south by half that coverage centres the target in the visible gap.
    var northBias: Double = MapFraming.fallbackNorthBias

    /// Read so that a change to it re-runs `updateUIView`, which then
    /// restyles every pin — see `restylePins`.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func biasedNorth(_ region: MKCoordinateRegion) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: region.center.latitude - region.span.latitudeDelta * northBias,
                longitude: region.center.longitude
            ),
            span: region.span
        )
    }

    /// A single court's heat colour, bridged for `CourtMarkerView`. A court
    /// absent from the dictionary has no games today, same as an explicit 0 —
    /// `CourtHeat` doesn't distinguish "counted and empty" from "never
    /// scheduled anything".
    fileprivate func heatColor(for court: Court) -> UIColor {
        UIColor(CourtHeat.color(forGameCount: gameCountByCourtID[court.id] ?? 0))
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = true

        // Everything Apple's map offers that isn't "where am I and where is
        // that court". None of these carry information this app needs, and each
        // one competes with the pins for attention.
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.showsTraffic = false
        mapView.showsBuildings = false
        mapView.pitchButtonVisibility = .hidden
        mapView.selectableMapFeatures = []

        // Courts sit in parks, and Apple's default basemap renders parks in a
        // saturated green that competes with the pins on top of them. Muting
        // the basemap and dropping Apple's own POIs leaves the courts as the
        // only thing asking for attention.
        //
        // This is as far as MapKit goes: road labels, highway shields and
        // neighbourhood names have no API and stay. Getting rid of those means
        // leaving Apple's tiles — see `MAP_LAYER.md`.
        let configuration = MKStandardMapConfiguration(
            elevationStyle: .flat,
            emphasisStyle: .muted
        )
        configuration.pointOfInterestFilter = .excludingAll
        mapView.preferredConfiguration = configuration

        mapView.setRegion(biasedNorth(initialRegion), animated: false)
        mapView.register(
            CourtMarkerView.self,
            forAnnotationViewWithReuseIdentifier: CourtMarkerView.courtReuseID
        )
        return mapView
    }

    /// **Does nothing when nothing changed, and that is most calls.** SwiftUI
    /// runs this on every update of `MapTab`, which includes each frame of a
    /// sheet drag. It used to rebuild two ID sets over the whole dataset and
    /// re-run `configureAsCourt` on every pin each time (until 2026-11-13);
    /// now each half is skipped unless its own input moved, and the three
    /// comparisons that decide so are pointer-cheap in the steady state — an
    /// array and a dictionary that share storage with the ones last applied
    /// compare equal without being walked.
    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        placeAnnotations(on: mapView, coordinator: coordinator)
        restylePins(on: mapView, coordinator: coordinator)

        if let trigger = recenterTrigger, trigger.id != coordinator.lastRecenterId {
            coordinator.lastRecenterId = trigger.id
            let region = MKCoordinateRegion(
                center: trigger.center,
                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
            )
            mapView.setRegion(biasedNorth(region), animated: true)
        }
    }

    /// Diffs by `court.id` — set difference in both directions, then the
    /// delta only. Never a wholesale reload: that drops the current selection
    /// and re-animates every pin.
    private func placeAnnotations(on mapView: MKMapView, coordinator: Coordinator) {
        guard courts != coordinator.placedCourts else { return }
        coordinator.placedCourts = courts

        let newIds = Set(courts.map(\.id))
        let removed = coordinator.annotationsByCourtID.filter { !newIds.contains($0.key) }
        let added = courts
            .filter { coordinator.annotationsByCourtID[$0.id] == nil }
            .map { CourtAnnotation(court: $0) }

        if !removed.isEmpty {
            mapView.removeAnnotations(Array(removed.values))
            for id in removed.keys { coordinator.annotationsByCourtID[id] = nil }
        }
        if !added.isEmpty {
            mapView.addAnnotations(added)
            for annotation in added {
                coordinator.annotationsByCourtID[annotation.court.id] = annotation
            }
        }
    }

    /// Re-applies heat and selection styling to the pins whose inputs moved.
    ///
    /// `viewFor` only runs when a view is created or recycled, so a view
    /// already on screen has to be restyled here — the count behind a pin's
    /// colour can change (a game gets booked) without the set of courts or
    /// the selection changing at all, which is exactly the case `viewFor`
    /// never re-runs for. **Which** pins is `CourtPinRestyle`'s answer. A pin
    /// with no view yet is skipped: `viewFor` configures it from `parent`,
    /// which is already this update's values, when MapKit builds it.
    ///
    /// Reduce Motion is the one input that touches every pin at once — it
    /// decides whether a busy pin's glow animates — so a change to it
    /// restyles them all, as does the first call.
    private func restylePins(on mapView: MKMapView, coordinator: Coordinator) {
        let everyPin = coordinator.styledReduceMotion != reduceMotion
        let stale = everyPin
            ? Set(coordinator.annotationsByCourtID.keys)
            : CourtPinRestyle.staleCourtIDs(
                oldCounts: coordinator.styledCounts,
                newCounts: gameCountByCourtID,
                oldSelection: coordinator.styledSelection,
                newSelection: selectedCourtID
            )

        coordinator.styledCounts = gameCountByCourtID
        coordinator.styledSelection = selectedCourtID
        coordinator.styledReduceMotion = reduceMotion

        for courtID in stale {
            guard let annotation = coordinator.annotationsByCourtID[courtID],
                  let markerView = mapView.view(for: annotation) as? CourtMarkerView
            else { continue }
            markerView.configureAsCourt(
                color: heatColor(for: annotation.court),
                gameCount: gameCountByCourtID[courtID] ?? 0,
                isSelected: courtID == selectedCourtID
            )
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: MapView
        var lastRecenterId: UUID?

        // What `updateUIView` last applied, so the next call can tell what
        // moved. Written only there.

        /// The dataset the annotations were last diffed against.
        var placedCourts: [Court] = []
        /// The annotation on the map for each court — how a restyle finds one
        /// pin by `Court.id` without walking `mapView.annotations`.
        var annotationsByCourtID: [String: CourtAnnotation] = [:]
        /// The counts and selection the pins were last styled with.
        var styledCounts: [String: Int] = [:]
        var styledSelection: String?
        /// `nil` until the first update, which therefore styles every pin.
        var styledReduceMotion: Bool?

        init(parent: MapView) {
            self.parent = parent
        }

        /// Never sets `clusteringIdentifier` — leaving it `nil` is what keeps
        /// MapKit from folding courts into group annotations at all. See the
        /// note on `MapView` for why that folding was dropped.
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            guard let court = annotation as? CourtAnnotation,
                  let view = mapView.dequeueReusableAnnotationView(
                      withIdentifier: CourtMarkerView.courtReuseID,
                      for: court
                  ) as? CourtMarkerView
            else { return nil }

            view.annotation = court
            view.configureAsCourt(
                color: parent.heatColor(for: court.court),
                gameCount: parent.gameCountByCourtID[court.court.id] ?? 0,
                isSelected: court.court.id == parent.selectedCourtID
            )
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let ann = view.annotation as? CourtAnnotation else { return }
            parent.onMarkerTap?(ann.court)
        }

        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                if mapView.selectedAnnotations.compactMap({ $0 as? CourtAnnotation }).isEmpty {
                    self.parent.onMarkerDeselect?()
                }
            }
        }
    }
}
