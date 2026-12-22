import Combine
import Foundation

/// How many runs a week you're aiming for — Home's goal card and the Profile
/// tab's Goals pane. One instance, owned by `MainTabView` and handed to both,
/// so a change on one screen is heard on the other.
///
/// **Deliberately on-device** (the Home redesign's decision 5, 2026-11-11): a
/// goal is a personal nudge, meaningful on the phone you set it on, and not
/// worth a profile field, a rules change or a write. The same reasoning
/// `RecentCourtsStore` records for recents.
///
/// One goal per device, not per account. Two people signing in on one phone is
/// rare enough that a shared nudge costs nothing worth a keyed store.
final class WeeklyGoalStore: ObservableObject {
    /// The goals the picker offers: one to seven runs, one a day at most.
    nonisolated static let range = 1...7

    /// Two — the goal the mockup was drawn with, and a pace a casual player
    /// can actually keep.
    nonisolated static let defaultGoal = 2

    private nonisolated static let storageKey = "weeklyRunGoal"

    @Published private(set) var goal: Int

    private let defaults: UserDefaults

    /// `defaults` is injectable so tests can run against a scratch suite
    /// instead of the real one.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.object(forKey: Self.storageKey) as? Int
        goal = Self.clamped(stored ?? Self.defaultGoal)
    }

    func setGoal(_ newGoal: Int) {
        let value = Self.clamped(newGoal)
        guard value != goal else { return }
        goal = value
        defaults.set(value, forKey: Self.storageKey)
    }

    /// A value from an older build, or a hand-edited plist, never reaches the
    /// card outside the picker's range.
    nonisolated static func clamped(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
