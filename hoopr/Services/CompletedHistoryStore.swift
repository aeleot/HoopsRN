import Foundation

/// Where each account's `CompletedSync.Checkpoint` is kept between launches —
/// the record of how much of a player's completed-run history the server has
/// already confirmed to this device.
///
/// **Deliberately on-device**, like `RecentCourtsStore` and `WeeklyGoalStore`,
/// and here it could be nothing else: the checkpoint describes *this device's*
/// Firestore cache. A second phone has its own cache and needs its own
/// checkpoint; a copy in the profile would tell it a history it doesn't hold
/// was already synced.
///
/// **Keyed by uid.** The Firestore cache is shared by every account that signs
/// in on the device, but a checkpoint is about one account's runs, and the
/// one-goal-per-device shortcut `WeeklyGoalStore` takes would hand the second
/// account the first one's anchor.
///
/// Losing it costs one full read. `UserDefaults` goes with the app on delete,
/// and so does the cache it describes.
final class CompletedHistoryStore {
    private nonisolated static let keyPrefix = "completedHistoryCheckpoint."

    private let defaults: UserDefaults

    /// `defaults` is injectable so tests can run against a scratch suite
    /// instead of the real one.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// `nil` when nothing was stored, or when what was stored no longer
    /// decodes — either way the caller reads the whole history, which is the
    /// safe answer to not knowing.
    func checkpoint(for uid: String) -> CompletedSync.Checkpoint? {
        guard let data = defaults.data(forKey: Self.key(for: uid)) else { return nil }
        return try? JSONDecoder().decode(CompletedSync.Checkpoint.self, from: data)
    }

    /// Stores `checkpoint`, or forgets the account's when it is `nil`.
    func save(_ checkpoint: CompletedSync.Checkpoint?, for uid: String) {
        guard let checkpoint, let data = try? JSONEncoder().encode(checkpoint) else {
            defaults.removeObject(forKey: Self.key(for: uid))
            return
        }
        defaults.set(data, forKey: Self.key(for: uid))
    }

    private nonisolated static func key(for uid: String) -> String {
        keyPrefix + uid
    }
}
