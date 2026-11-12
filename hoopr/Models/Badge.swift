import Foundation

/// A milestone you earn by playing — Home's "Next badge" card and the
/// badges sheet behind its "All badges" button (the Home redesign, 2026-11-11).
///
/// **Derived, never stored.** Every badge is a threshold on a number the app
/// already has: the profile's lifetime run count and streak, and tallies off
/// the `completedGames` snapshot (`RunTally`), and your squad's confirmed wins.
/// Nothing is written when one is earned, so there is no document to forge,
/// no rules change, and a badge can never disagree with the number beside it.
/// The cost is that a badge is only as trustworthy as its number: the run
/// counts are self-reported (`gaps/GAMES.md`), and the tallies read a snapshot
/// capped at 500 runs.
///
/// **Not `HooprBadge`**, the HOSTING / WAITLIST capsule — that is a status, this
/// is an achievement. The word is the user's, from the mockup.
///
/// **A ladder per metric.** The starter set is three to four steps on each of
/// the five metrics; adding a badge is one line in `all`, and `BadgeTests`
/// holds every ladder in ascending order with unique ids, so a new step can't
/// land out of sequence.
nonisolated struct Badge: Identifiable, Equatable, Sendable {
    /// The number a badge is a threshold on.
    enum Metric: Equatable, Sendable, CaseIterable {
        /// `UserProfile.completedGameCount` — runs you were on that a host
        /// marked complete.
        case runs
        /// Distinct courts among your completed runs.
        case courts
        /// Completed runs you hosted.
        case hosted
        /// `UserProfile.participationStreak` — consecutive weeks with a run.
        case streak
        /// Your squad's confirmed wins this season.
        case squadWins

        /// The unit a count reads in: "4 of 10 courts", "9 of 10 runs hosted".
        func unit(_ count: Int) -> String {
            switch self {
            case .runs: return count == 1 ? "run" : "runs"
            case .courts: return count == 1 ? "court" : "courts"
            case .hosted: return count == 1 ? "run hosted" : "runs hosted"
            case .streak: return count == 1 ? "week" : "weeks"
            case .squadWins: return count == 1 ? "win" : "wins"
            }
        }

        /// What's left, as the card says it: "6 more courts to go", "1 more
        /// run to host".
        func remainingText(_ count: Int) -> String {
            switch self {
            case .hosted: return count == 1 ? "1 more run to host" : "\(count) more runs to host"
            default: return "\(count) more \(unit(count)) to go"
            }
        }

        /// The symbol every badge on this ladder wears.
        var symbol: String {
            switch self {
            case .runs: return "basketball.fill"
            case .courts: return "map.fill"
            case .hosted: return "crown.fill"
            case .streak: return "flame.fill"
            case .squadWins: return "shield.fill"
            }
        }
    }

    /// Stable, for `ForEach` and any future "seen" store — never the name,
    /// which copy may change.
    let id: String
    let name: String
    let metric: Metric
    /// The number that earns it. Always positive.
    let target: Int
    /// What it's for, in one line: "Complete 10 runs".
    let goal: String

    var symbol: String { metric.symbol }

    /// The starter set, in the order the badges sheet lists them.
    static let all: [Badge] = [
        Badge(id: "first-run", name: "First run", metric: .runs, target: 1, goal: "Complete your first run"),
        Badge(id: "regular", name: "Regular", metric: .runs, target: 10, goal: "Complete 10 runs"),
        Badge(id: "veteran", name: "Veteran", metric: .runs, target: 25, goal: "Complete 25 runs"),
        Badge(id: "century", name: "Century", metric: .runs, target: 100, goal: "Complete 100 runs"),

        Badge(id: "explorer", name: "Explorer", metric: .courts, target: 3, goal: "Play at 3 different courts"),
        Badge(id: "court-hopper", name: "Court hopper", metric: .courts, target: 10, goal: "Play at 10 different courts"),
        Badge(id: "cartographer", name: "Cartographer", metric: .courts, target: 25, goal: "Play at 25 different courts"),

        Badge(id: "host", name: "Host", metric: .hosted, target: 1, goal: "Host a run that happens"),
        Badge(id: "commissioner", name: "Commissioner", metric: .hosted, target: 10, goal: "Host 10 runs"),

        Badge(id: "on-a-roll", name: "On a roll", metric: .streak, target: 4, goal: "Play 4 weeks in a row"),
        Badge(id: "unbroken", name: "Unbroken", metric: .streak, target: 12, goal: "Play 12 weeks in a row"),

        Badge(id: "first-w", name: "First W", metric: .squadWins, target: 1, goal: "Win a squad game"),
        Badge(id: "dynasty", name: "Dynasty", metric: .squadWins, target: 10, goal: "Win 10 squad games"),
    ]
}

/// The numbers the badges are measured against, in one place so the card,
/// the sheet and the tests read the same five.
nonisolated struct BadgeInputs: Equatable, Sendable {
    var runs = 0
    var courts = 0
    var hosted = 0
    var streak = 0
    var squadWins = 0

    func value(for metric: Badge.Metric) -> Int {
        switch metric {
        case .runs: return runs
        case .courts: return courts
        case .hosted: return hosted
        case .streak: return streak
        case .squadWins: return squadWins
        }
    }
}

/// Where you stand on one badge.
nonisolated struct BadgeProgress: Identifiable, Equatable, Sendable {
    let badge: Badge
    /// The metric's current value, uncapped — "27 of 25" is clamped by the
    /// views, not here, so a tie-break can still see who is further along.
    let value: Int

    var id: String { badge.id }
    var isEarned: Bool { value >= badge.target }
    var remaining: Int { max(0, badge.target - value) }
    /// 0…1, for the track.
    var fraction: Double {
        min(1, max(0, Double(value) / Double(badge.target)))
    }

    /// "4 of 10 courts" — what the sheet's rows and VoiceOver say.
    var countText: String {
        "\(min(value, badge.target)) of \(badge.target) \(badge.metric.unit(badge.target))"
    }

    /// "6 more courts to go", or "Earned".
    var remainingText: String {
        guard !isEarned else { return "Earned" }
        return badge.metric.remainingText(remaining)
    }

    // MARK: - The rules

    /// Every badge, in catalog order, against `inputs`.
    static func all(for inputs: BadgeInputs, from catalog: [Badge] = Badge.all) -> [BadgeProgress] {
        catalog.map { BadgeProgress(badge: $0, value: inputs.value(for: $0.metric)) }
    }

    /// The badge to show as "next": the unearned one you're furthest along,
    /// by fraction; then the one with fewest to go; then catalog order. `nil`
    /// once every badge is earned.
    static func next(in progress: [BadgeProgress]) -> BadgeProgress? {
        progress
            .filter { !$0.isEarned }
            .enumerated()
            .min { lhs, rhs in
                if lhs.element.fraction != rhs.element.fraction { return lhs.element.fraction > rhs.element.fraction }
                if lhs.element.remaining != rhs.element.remaining { return lhs.element.remaining < rhs.element.remaining }
                return lhs.offset < rhs.offset
            }?
            .element
    }

    /// The badges earned so far, in catalog order.
    static func earned(in progress: [BadgeProgress]) -> [BadgeProgress] {
        progress.filter(\.isEarned)
    }
}

/// What the `completedGames` snapshot says about you: the courts you've
/// played and the runs you hosted. One pass, shared by "Your game" and the
/// badges so the two can't count differently.
nonisolated struct RunTally: Equatable, Sendable {
    /// Distinct `courtId`s among your completed runs.
    let courtsPlayed: Set<String>
    /// Completed runs with you as `hostId`.
    let hosted: Int

    static let empty = RunTally(courtsPlayed: [], hosted: 0)

    static func make(completedGames: [Game], userId: String?) -> RunTally {
        RunTally(
            courtsPlayed: Set(completedGames.map(\.courtId)),
            hosted: completedGames.filter { $0.isHost(userId) }.count
        )
    }
}
