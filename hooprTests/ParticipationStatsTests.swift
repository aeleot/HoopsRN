import XCTest
@testable import hoopr

/// Guards when Home writes the participation stats back to the profile.
///
/// The write used to go out on every non-empty `completedGames` snapshot. It
/// stamps `updatedAt`, so an unchanged one was still a write and a profile
/// snapshot on every launch. These pin the cases that now send nothing — and
/// the ones that must still send.
final class ParticipationStatsTests: XCTestCase {

    private let uid = "me"
    /// Wednesday 23 September 2026, 6 PM UTC.
    private let now = Date(timeIntervalSince1970: 1_790_186_400)

    private func completed(_ id: String, daysAgo: Double) -> Game {
        let when = now.addingTimeInterval(-daysAgo * 86_400)
        return Game(
            id: id,
            hostId: "host-uid",
            courtId: "court-a",
            scheduledTime: when,
            isPublic: true,
            maxPlayers: 10,
            status: .completed,
            playerIds: ["host-uid", uid],
            queuedPlayerIds: [],
            createdAt: when,
            updatedAt: when,
            completedAt: when
        )
    }

    private func profile(
        id: String? = nil,
        count: Int? = nil,
        streak: Int? = nil,
        last: Date? = nil
    ) -> UserProfile {
        UserProfile(
            id: id ?? uid,
            userName: "Elliot",
            userNameLower: UserProfile.searchKey("Elliot"),
            homeCourtId: nil,
            preferredRadius: nil,
            favoriteCourtIds: nil,
            createdAt: nil,
            updatedAt: nil,
            completedGameCount: count,
            participationStreak: streak,
            lastCompletedAt: last
        )
    }

    /// Newest first, as `GameService` queries them: today, and a week ago.
    private var games: [Game] { [completed("b", daysAgo: 0), completed("a", daysAgo: 7)] }

    private func needed(
        games: [Game]? = nil,
        profile: UserProfile?,
        userId: String? = "me",
        lastAttempt: ParticipationStats? = nil
    ) -> ParticipationStats? {
        HomeViewModel.statsNeedingWrite(
            completedGames: games ?? self.games,
            profile: profile,
            userId: userId,
            lastAttempt: lastAttempt,
            now: now
        )
    }

    // MARK: - The stats themselves

    func testStatsAreTheCountTheStreakAndTheNewestCompletion() {
        let stats = ParticipationStats(completedGames: games, now: now)

        XCTAssertEqual(stats.completedGameCount, 2)
        XCTAssertEqual(stats.participationStreak, Game.calculateStreak(from: games, now: now))
        XCTAssertEqual(stats.participationStreak, 2)
        XCTAssertEqual(stats.lastCompletedAt, now)
    }

    // MARK: - Nothing to send

    /// **The point of the change.** A launch whose profile already says what
    /// the snapshot says writes nothing.
    func testAProfileThatAlreadyHoldsTheStatsIsNotRewritten() {
        XCTAssertNil(needed(profile: profile(count: 2, streak: 2, last: now)))
    }

    /// Firestore keeps microseconds and a `Date` goes through a `Double`, so
    /// the stored instant is never bit-for-bit the computed one. Without the
    /// tolerance every launch would read as a mismatch and write anyway.
    func testAStoredTimestampThatRoundTrippedStillMatches() {
        let roundTripped = now.addingTimeInterval(0.000_001)

        XCTAssertNil(needed(profile: profile(count: 2, streak: 2, last: roundTripped)))
    }

    func testNoCompletedRunsNeverWrites() {
        XCTAssertNil(needed(games: [], profile: profile()))
    }

    /// On a cold launch the games can beat the profile. Waiting costs nothing:
    /// the profile arriving asks again.
    func testNoProfileYetWaitsForOne() {
        XCTAssertNil(needed(profile: nil))
    }

    func testSignedOutNeverWrites() {
        XCTAssertNil(needed(profile: profile(), userId: nil))
    }

    /// The moment between one account's profile clearing and the next one's
    /// landing must not write this account's numbers through that comparison.
    func testSomebodyElsesProfileIsNotCompared() {
        XCTAssertNil(needed(profile: profile(id: "someone-else")))
    }

    /// A refused write reverts the profile, which lands back here as a
    /// mismatch. Sending the same numbers again would loop.
    func testTheSameStatsAreNotAttemptedTwice() {
        let stats = ParticipationStats(completedGames: games, now: now)

        XCTAssertNil(needed(profile: profile(count: 1, streak: 1, last: nil), lastAttempt: stats))
    }

    // MARK: - Something to send

    /// Every account's first completion: the fields have never been written.
    func testAProfileWithNoStatsYetIsWritten() {
        XCTAssertEqual(
            needed(profile: profile()),
            ParticipationStats(completedGameCount: 2, participationStreak: 2, lastCompletedAt: now)
        )
    }

    func testANewCompletionIsWritten() {
        let stale = profile(count: 1, streak: 1, last: now.addingTimeInterval(-7 * 86_400))

        XCTAssertEqual(needed(profile: stale)?.completedGameCount, 2)
    }

    /// The numbers can move with no new game: a week passes without a run and
    /// the streak lapses. Same snapshot, different answer, and it is written.
    func testALapsedStreakIsWrittenEvenThoughNoGameChanged() {
        let stored = profile(count: 2, streak: 2, last: now)
        let threeWeeksOn = now.addingTimeInterval(21 * 86_400)

        let stats = HomeViewModel.statsNeedingWrite(
            completedGames: games,
            profile: stored,
            userId: uid,
            lastAttempt: nil,
            now: threeWeeksOn
        )

        XCTAssertEqual(stats?.participationStreak, 0)
        XCTAssertEqual(stats?.completedGameCount, 2)
    }

    /// An earlier attempt with *different* numbers doesn't block this one.
    func testADifferentAttemptDoesNotBlockTheWrite() {
        let earlier = ParticipationStats(completedGameCount: 1, participationStreak: 1, lastCompletedAt: nil)

        XCTAssertNotNil(needed(profile: profile(count: 1, streak: 1, last: nil), lastAttempt: earlier))
    }
}
