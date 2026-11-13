import XCTest
@testable import hoopr

/// Guards how `GameService` decides between reading a player's whole
/// completed-run history from the server and reading only what's new.
///
/// A delta is the saving — one read instead of one per run ever played. But a
/// delta laid over an incomplete cache publishes a short history, and Home
/// then writes the shrunken count to the profile. So the cases pinned hardest
/// are the ones that must **refuse** a delta.
final class CompletedSyncTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_790_186_400)

    private func day(_ offset: Double) -> Date {
        now.addingTimeInterval(offset * 86_400)
    }

    private func completed(
        _ id: String,
        at completedAt: Date?,
        players: [String] = ["host-uid", "me"]
    ) -> Game {
        let when = completedAt ?? now
        return Game(
            id: id,
            hostId: "host-uid",
            courtId: "court-a",
            scheduledTime: when,
            isPublic: true,
            maxPlayers: 10,
            status: .completed,
            playerIds: players,
            queuedPlayerIds: [],
            createdAt: when,
            updatedAt: when,
            completedAt: completedAt
        )
    }

    private func checkpoint(
        through: Date? = nil,
        count: Int = 3,
        fullSyncDaysAgo: Double = 1
    ) -> CompletedSync.Checkpoint {
        CompletedSync.Checkpoint(
            syncedThrough: through ?? day(-2),
            count: count,
            fullSyncAt: day(-fullSyncDaysAgo)
        )
    }

    // MARK: - Full or delta

    /// A new install, a new account on the device, or no completed runs yet.
    func testNoCheckpointIsAFullRead() {
        XCTAssertEqual(CompletedSync.plan(checkpoint: nil, cachedCount: 0, now: now), .full)
        XCTAssertEqual(CompletedSync.plan(checkpoint: nil, cachedCount: 40, now: now), .full)
    }

    /// The everyday launch: the cache still holds what the checkpoint
    /// recorded, so only what's newer is asked for.
    func testAnIntactCacheIsADeltaFromTheCheckpoint() {
        let stored = checkpoint(through: day(-2), count: 3)

        XCTAssertEqual(
            CompletedSync.plan(checkpoint: stored, cachedCount: 3, now: now),
            .delta(after: day(-2))
        )
    }

    /// **The one that protects the lifetime count.** The cache was cleared or
    /// evicted; a delta on top of it would publish two runs where there were
    /// three.
    func testACacheThatLostRunsIsAFullRead() {
        XCTAssertEqual(
            CompletedSync.plan(checkpoint: checkpoint(count: 3), cachedCount: 2, now: now),
            .full
        )
        XCTAssertEqual(
            CompletedSync.plan(checkpoint: checkpoint(count: 3), cachedCount: 0, now: now),
            .full
        )
    }

    /// The cache can hold *more* than the checkpoint: the roster listener
    /// delivers a run the moment its host completes it. That's a delta still.
    func testACacheAheadOfTheCheckpointIsStillADelta() {
        XCTAssertEqual(
            CompletedSync.plan(checkpoint: checkpoint(through: day(-2), count: 3), cachedCount: 4, now: now),
            .delta(after: day(-2))
        )
    }

    /// The cached history isn't live, so it is re-read whole every thirty
    /// days — which is what clears a completed run deleted on the server.
    func testAnOldFullReadIsRenewed() {
        XCTAssertEqual(
            CompletedSync.plan(checkpoint: checkpoint(fullSyncDaysAgo: 29), cachedCount: 3, now: now),
            .delta(after: day(-2))
        )
        XCTAssertEqual(
            CompletedSync.plan(checkpoint: checkpoint(fullSyncDaysAgo: 30), cachedCount: 3, now: now),
            .full
        )
    }

    // MARK: - Merging

    func testHistoryAndDeltaMergeNewestFirst() {
        let merged = CompletedSync.merge(
            history: [completed("b", at: day(-3)), completed("a", at: day(-9))],
            delta: [completed("c", at: day(-1))]
        )

        XCTAssertEqual(merged.map(\.id), ["c", "b", "a"])
    }

    /// `Timestamp(date:)` can land a hair under the stored instant, so the
    /// newest cached run can come back in the delta too. It counts once, and
    /// the server's copy is the one kept.
    func testARunInBothCountsOnceAndTheServersCopyWins() {
        let cached = completed("b", at: day(-3))
        let fromServer = completed("b", at: day(-3), players: ["host-uid", "me", "late-joiner"])

        let merged = CompletedSync.merge(history: [cached], delta: [fromServer])

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.playerIds.count, 3)
    }

    /// A completion still on its way to the server has no `completedAt`. It
    /// goes last, where Firestore's own descending order puts a null — so
    /// `lastCompletedAt`, read off the first element, is never blanked by it.
    func testARunWithNoCompletionTimeYetSortsLast() {
        let merged = CompletedSync.merge(
            history: [completed("old", at: day(-9))],
            delta: [completed("pending", at: nil), completed("new", at: day(-1))]
        )

        XCTAssertEqual(merged.map(\.id), ["new", "old", "pending"])
    }

    func testTiesBreakOnIdSoIdenticalInputsCannotReorder() {
        let a = completed("a", at: day(-1))
        let b = completed("b", at: day(-1))

        XCTAssertEqual(
            CompletedSync.merge(history: [b, a], delta: []).map(\.id),
            CompletedSync.merge(history: [a, b], delta: []).map(\.id)
        )
    }

    func testTheMergeKeepsTheListenersCap() {
        let history = (0..<CompletedSync.historyLimit).map {
            completed("h\($0)", at: day(-Double($0) - 2))
        }

        let merged = CompletedSync.merge(history: history, delta: [completed("new", at: day(-1))])

        XCTAssertEqual(merged.count, CompletedSync.historyLimit)
        XCTAssertEqual(merged.first?.id, "new")
    }

    // MARK: - The checkpoint

    func testAFullReadRecordsTheNewestRunTheCountAndItsOwnDate() {
        let games = [completed("b", at: day(-1)), completed("a", at: day(-9))]

        XCTAssertEqual(
            CompletedSync.checkpoint(after: games, plan: .full, previous: nil, now: now),
            CompletedSync.Checkpoint(syncedThrough: day(-1), count: 2, fullSyncAt: now)
        )
    }

    /// A delta moves the anchor and the count but not the full-read date, or
    /// a daily player would never reach the thirty-day renewal.
    func testADeltaAdvancesTheAnchorButKeepsTheFullReadDate() {
        let previous = checkpoint(through: day(-3), count: 2, fullSyncDaysAgo: 12)
        let games = [
            completed("c", at: day(-1)), completed("b", at: day(-3)), completed("a", at: day(-9)),
        ]

        XCTAssertEqual(
            CompletedSync.checkpoint(after: games, plan: .delta(after: day(-3)), previous: previous, now: now),
            CompletedSync.Checkpoint(syncedThrough: day(-1), count: 3, fullSyncAt: day(-12))
        )
    }

    /// Nothing completed means nothing to anchor a delta to. The next attach
    /// is a full read of an empty history, which costs one read.
    func testNoCompletedRunsLeavesNoCheckpoint() {
        XCTAssertNil(CompletedSync.checkpoint(after: [], plan: .full, previous: checkpoint(), now: now))
    }

    // MARK: - The store

    private func scratchDefaults() throws -> UserDefaults {
        let suite = "CompletedSyncTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    func testACheckpointSurvivesARelaunch() throws {
        let defaults = try scratchDefaults()
        let stored = checkpoint(through: day(-2), count: 7, fullSyncDaysAgo: 4)

        CompletedHistoryStore(defaults: defaults).save(stored, for: "me")

        XCTAssertEqual(CompletedHistoryStore(defaults: defaults).checkpoint(for: "me"), stored)
    }

    /// The cache is shared by every account on the device; the checkpoint is
    /// about one account's runs.
    @MainActor
    func testCheckpointsAreKeptPerAccount() throws {
        let store = CompletedHistoryStore(defaults: try scratchDefaults())

        store.save(checkpoint(count: 7), for: "me")

        XCTAssertNil(store.checkpoint(for: "someone-else"))
    }

    @MainActor
    func testSavingNothingForgetsTheCheckpoint() throws {
        let store = CompletedHistoryStore(defaults: try scratchDefaults())
        store.save(checkpoint(), for: "me")

        store.save(nil, for: "me")

        XCTAssertNil(store.checkpoint(for: "me"))
    }
}
