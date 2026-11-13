import Foundation

/// Which map pins have to be redrawn when the map's inputs change.
///
/// A pin draws exactly two things that can change under it without the pin
/// itself being added or removed: **its court's game count today** (the heat
/// colour, the numeric badge, the glow, the VoiceOver label) and **whether it
/// is the selected court** (the scale-up and the collision priority).
/// `MapView.updateUIView` used to answer "what changed?" with "everything",
/// re-running `configureAsCourt` over every pin on every SwiftUI update — and
/// `MapTab` updates on each frame of a sheet drag. This is the rule that lets
/// it restyle only the pins whose answer moved.
///
/// Pure and free of MapKit so `CourtPinRestyleTests` can pin it: the failure
/// it guards against is silent — a pin that keeps yesterday's colour looks
/// fine until someone compares it with the list.
nonisolated enum CourtPinRestyle {
    /// The `Court.id`s whose pin no longer shows what it should.
    ///
    /// - A court whose count differs between the two dictionaries. **A court
    ///   missing from a dictionary has no games, the same as an explicit 0** —
    ///   `MapViewModel` only lists courts with a run today, so a pin cooling
    ///   back to quiet shows up as a key that disappeared, not as a zero.
    /// - Both ends of a selection change: the pin that was selected has to
    ///   shrink back, and the one that now is has to grow.
    static func staleCourtIDs(
        oldCounts: [String: Int],
        newCounts: [String: Int],
        oldSelection: String?,
        newSelection: String?
    ) -> Set<String> {
        var stale = Set<String>()

        // Dictionary equality is a pointer comparison when both sides share
        // storage, which is the every-frame case: `MapViewModel` holds one
        // dictionary and hands the same one over until the counts change.
        if oldCounts != newCounts {
            for (courtID, count) in newCounts where (oldCounts[courtID] ?? 0) != count {
                stale.insert(courtID)
            }
            for (courtID, count) in oldCounts where newCounts[courtID] == nil && count != 0 {
                stale.insert(courtID)
            }
        }

        if oldSelection != newSelection {
            if let oldSelection { stale.insert(oldSelection) }
            if let newSelection { stale.insert(newSelection) }
        }

        return stale
    }
}
