import Combine
import FirebaseFirestore
import Foundation
import os

fileprivate let logger = Logger(subsystem: "com.hoopsrn", category: "GameService")

/// Owns the `games` collection — scheduled runs, and the first shared,
/// multi-user state in the app.
///
/// Follows `UserProfileService` closely, which is the house pattern for a
/// Firestore-backed service: it owns its own subscription to `AuthService`, so
/// one pair of listeners stays alive for the whole signed-in session rather
/// than being torn down every time the Local Runs tab is unmounted by a tab
/// switch. Firestore types never escape this file.
@MainActor
final class GameService: ObservableObject {
    /// Runs the signed-in user is confirmed in, host included, soonest first.
    @Published private(set) var queuedGames: [Game] = []

    /// The discoverable upcoming runs in the cities `observe(regions:)` was
    /// last given, soonest first. **Not** filtered by distance: courts live in
    /// the bundled dataset, not in Firestore, so the exact radius is a
    /// client-side join — see `LocalRunsViewModel`. The cities are what keeps
    /// the query to the player's area in the first place.
    @Published private(set) var publicGames: [Game] = []

    /// Runs the signed-in user played or hosted that have wrapped up, most
    /// recent first. Independent of `queuedGames`/`publicGames` — those two
    /// are windowed to the future, this one only ever looks back — and feeds
    /// `UserProfileService.refreshStats` rather than anything rendered
    /// directly from here.
    ///
    /// The whole history, but not all of it from the server: see
    /// `attachCompletedListener` and `CompletedSync`.
    @Published private(set) var completedGames: [Game] = []

    @Published private(set) var errorMessage: String?

    /// A listener died and a re-attach is pending. Mirrors `supervisor` so the
    /// UI can offer "Try again" instead of leaving the user to guess whether
    /// an empty list is empty or broken.
    @Published private(set) var isRecovering = false

    /// True once a listener has delivered a snapshot successfully **and the
    /// public list has been heard from** — see `updateHasLoaded()`.
    ///
    /// Distinguishes "there are no runs today" from "Firestore hasn't answered
    /// yet", which `@Published`'s replay-on-subscribe otherwise makes
    /// indistinguishable: both read as an empty array. The map picks its
    /// opening segment on this rather than on `onAppear`, where the answer is
    /// always the empty one.
    ///
    /// A listener that failed never claims to have loaded on its own account:
    /// it takes a successful snapshot from one of the three to set this.
    @Published private(set) var hasLoadedGames = false

    private enum Collection {
        static let games = "games"
    }

    /// Identifies each listener to `supervisor`, which tracks their health
    /// separately — one of these dying must not be cancelled out by the other
    /// one still working.
    private enum ListenerKey {
        static let queued = "queued"
        static let published = "public"
        static let completed = "completed"
    }

    /// Field names in one place so the write maps can't drift from `Game`'s
    /// coding keys, matching `UserProfileService`.
    private enum Field {
        static let id = "id"
        static let hostId = "hostId"
        static let courtId = "courtId"
        static let scheduledTime = "scheduledTime"
        static let isPublic = "isPublic"
        static let maxPlayers = "maxPlayers"
        static let status = "status"
        static let playerIds = "playerIds"
        static let queuedPlayerIds = "queuedPlayerIds"
        static let createdAt = "createdAt"
        static let updatedAt = "updatedAt"
        static let completedAt = "completedAt"
        /// The run's court's `Court.city`, copied in at create time. Written
        /// and queried here; deliberately **not** on `Game`, because nothing
        /// on screen reads it.
        static let region = "region"
    }

    /// Caps on how much of each list is worth holding in memory. The first
    /// two queries are ordered by `scheduledTime`, so their caps trim the far
    /// future rather than dropping something imminent; `completed` is ordered
    /// by `completedAt` descending, so its cap trims ancient history instead —
    /// generous enough that `completedGameCount` reads as a genuine lifetime
    /// total for any realistically active player, not a windowed one.
    private enum Limit {
        static let queued = 50
        static let published = 100
        static let completed = 500
        /// One calendar month of the user's own runs. Well past what anyone
        /// plays in a month, so it bounds a pathological account rather than
        /// trimming a real one — and, unlike the other three, it is a
        /// `getDocuments` limit, not a listener's.
        static let month = 200
        /// How many cities the public query may name — Firestore's own cap on
        /// an `in` filter.
        static let regions = DiscoveryRegions.maxCities
    }

    /// How far the query window may drift before returning to the foreground
    /// re-attaches the listeners.
    ///
    /// The two windowed queries fix their `scheduledTime` cutoff when they
    /// attach, and nothing moves it afterwards — a healthy session never fails,
    /// so `supervisor` never re-attaches it. A session left open overnight goes
    /// on querying last night's window: `Game.isVisible(at:)` hides those rows
    /// client-side so nothing wrong is *displayed*, but the query still pays for
    /// them and they still spend the `limit(to:)` budget that imminent runs
    /// should be getting.
    ///
    /// An hour against a three-hour `visibilityGrace` is where that overshoot
    /// stops being noise. Below it a re-attach would cost more reads than the
    /// stale rows do — every app switch would re-run both queries — and an hour
    /// between foregrounds means the user genuinely left rather than flicked
    /// away.
    nonisolated static let windowRefreshInterval: TimeInterval = 60 * 60

    /// Resolved lazily so the Firestore singleton is never touched before
    /// `FirebaseApp.configure()` has run.
    private lazy var database = Firestore.firestore()

    private var queuedListener: ListenerRegistration?
    private var publicListener: ListenerRegistration?
    private var completedListener: ListenerRegistration?
    private var observedUID: String?
    private var cancellables = Set<AnyCancellable>()

    /// The cities the public listener is scoped to — see `observe(regions:)`.
    /// Kept across sign-out: they describe where the device is, not who is
    /// signed in.
    private var observedRegions: [String] = []

    /// Whether `observe(regions:)` has been called at all. Until it has, an
    /// empty `observedRegions` means "not worked out yet", not "nowhere".
    private var hasReceivedRegions = false

    /// A listener has delivered a snapshot this session.
    private var hasAnySnapshot = false

    /// The public list has been heard from this session: its listener
    /// answered, or failed, or there are known to be no cities to ask about.
    private var publicIsSettled = false

    private let completedHistoryStore: CompletedHistoryStore

    /// Bumped on every completed-listener attach and on sign-out. The attach
    /// reads the cache first, which suspends; a read that finishes after a
    /// newer attach, or after the account changed, sees a stale number and
    /// stands down rather than installing a second listener.
    private var completedAttachGeneration = 0

    /// When the cutoff the live listeners were built with was computed. `nil`
    /// while nothing is attached. Read only by `refreshWindowIfStale()`.
    private var windowAttachedAt: Date?

    /// Brings both listeners back after one of them dies. See
    /// `ListenerSupervisor` for why an error on a listener is always terminal.
    private let supervisor = ListenerSupervisor(subject: "games")

    /// Whether `errorMessage` came from a listener rather than from something
    /// the user just did.
    ///
    /// Only a load error is cleared by a later successful snapshot. An action's
    /// failure has to survive one: two listeners are open, and other people's
    /// joins produce snapshots continuously, so clearing on any success would
    /// wipe "couldn't join that run" off the screen milliseconds after it
    /// appeared.
    private var errorIsFromLoad = false

    /// The signed-in user, exposed so view models can tell "my run" from
    /// "someone else's" without reaching back into `AuthService`.
    var currentUserId: String? { observedUID }

    /// `completedHistoryStore` is optional rather than defaulted to a new
    /// store, for the reason `HomeViewModel`'s `goalStore` is: a default
    /// argument is evaluated outside the main actor.
    init(authService: AuthService, completedHistoryStore: CompletedHistoryStore? = nil) {
        self.completedHistoryStore = completedHistoryStore ?? CompletedHistoryStore()

        authService.$currentUser
            .receive(on: DispatchQueue.main)
            .sink { [weak self] user in
                self?.handleAuthChange(to: user)
            }
            .store(in: &cancellables)

        // Weak: this service owns the supervisor, so a strong capture here
        // would be a cycle.
        supervisor.onRetry = { [weak self] in
            self?.attachListeners()
        }

        supervisor.onForeground = { [weak self] in
            self?.refreshWindowIfStale()
        }
    }

    deinit {
        queuedListener?.remove()
        publicListener?.remove()
        completedListener?.remove()
    }

    // MARK: - Session wiring

    private func handleAuthChange(to user: AuthenticatedUser?) {
        guard let user else {
            stopObserving()
            return
        }

        // Firebase re-emits the same user on token refresh; don't churn the
        // listeners when nothing actually changed.
        guard user.id != observedUID else { return }

        startObserving(user)
    }

    private func startObserving(_ user: AuthenticatedUser) {
        stopObserving()
        observedUID = user.id
        attachListeners()
    }

    /// Opens all three listeners, replacing any already open.
    ///
    /// Also the retry path, so a re-attach after one listener dies replaces
    /// *all* of them. Supervising them separately would save one cheap
    /// re-attach and cost a second set of backoff state; a healthy listener
    /// re-attaching just re-delivers its snapshot from cache.
    private func attachListeners() {
        guard let uid = observedUID else { return }

        queuedListener?.remove()
        publicListener?.remove()
        completedListener?.remove()

        // Recomputed per attach rather than captured once at sign-in, so a
        // listener re-attached hours later doesn't query yesterday's window.
        // `Game.isVisible(at:)` re-applies the same cutoff on every rebuild,
        // which is what actually retires a run mid-session.
        //
        // Stamped so `refreshWindowIfStale()` can tell how far this window has
        // drifted. Recording it here rather than at each call site is also what
        // makes the recovery and staleness paths safe to run back to back on one
        // foreground: whichever re-attaches first resets the clock, and the
        // other then sees no drift.
        let attachedAt = Date()
        let cutoff = Timestamp(date: Game.visibilityCutoff(from: attachedAt))
        windowAttachedAt = attachedAt

        queuedListener = database
            .collection(Collection.games)
            .whereField(Field.playerIds, arrayContains: uid)
            .whereField(Field.scheduledTime, isGreaterThan: cutoff)
            .order(by: Field.scheduledTime)
            .limit(to: Limit.queued)
            .addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in
                    self?.handle(
                        snapshot,
                        error: error,
                        listener: ListenerKey.queued,
                        describing: "your runs"
                    ) { service, games in
                        service.queuedGames = games
                    }
                }
            }

        attachPublicListener()
        attachCompletedListener(uid: uid)
    }

    // MARK: - The public listener

    /// Points the public listener at the runs in `regions` — the cities with a
    /// court inside the player's radius (`DiscoveryRegions`).
    ///
    /// **Until 2026-11-13 the query had no location in it at all**: every
    /// client asked for the soonest 100 public runs anywhere and trimmed to
    /// its radius on the device. Each launch paid for other cities' runs, each
    /// roster change anywhere was delivered everywhere, and one busy city
    /// could fill the 100 and leave a quiet one with an empty board.
    ///
    /// Passed in rather than derived, the way `SeasonGameService` is handed
    /// its squad ids: working the cities out needs the court dataset, the
    /// device fix and the profile's radius, and a service that reached for
    /// those would depend on three others. `MainTabView` holds them all.
    ///
    /// Re-attaches **only** the public listener, and only when the set of
    /// cities actually changed — a fix that moves the player within the same
    /// cities costs nothing.
    func observe(regions: [String]) {
        let wanted = Array(Set(regions.filter { !$0.isEmpty }).sorted().prefix(Limit.regions))
        let isFirstAnswer = !hasReceivedRegions
        hasReceivedRegions = true
        // The first answer attaches even when it is "no cities", so that the
        // empty case gets settled rather than waited on forever.
        guard wanted != observedRegions || isFirstAnswer else { return }

        observedRegions = wanted
        attachPublicListener()
    }

    /// Sets `hasLoadedGames` once it is true to say so.
    ///
    /// **It used to turn true on the first snapshot from any listener.** That
    /// was near enough when all three attached together. The public listener
    /// now waits for its cities — for the profile's radius, and up to
    /// `DiscoveryRegions.fixWait` for a device fix — so the roster listener
    /// can answer seconds ahead of it, and "loaded" at that point would put
    /// "No runs within 5 miles tonight" on the board, and settle the map's
    /// opening segment, before the public list had been asked for.
    ///
    /// So it also waits for the public list to be *heard from*. A failure
    /// counts: a public query that errors must not hold the player's own runs
    /// behind a loading state — the banner says what's wrong, as it did before.
    private func updateHasLoaded() {
        if hasAnySnapshot, publicIsSettled {
            hasLoadedGames = true
        }
    }

    /// Opens the public listener against `observedRegions`, replacing any
    /// already open. Does nothing while signed out, or before
    /// `attachListeners()` has stamped the window this shares with the queued
    /// listener — whichever of the two happens second attaches it.
    private func attachPublicListener() {
        publicListener?.remove()
        publicListener = nil

        guard observedUID != nil, let attachedAt = windowAttachedAt else { return }

        // No cities — the shell hasn't worked them out yet, or there are
        // none — so there is nothing to ask for. An `in` filter over an empty
        // list is an error, not an empty result.
        guard !observedRegions.isEmpty else {
            publicGames = []
            if hasReceivedRegions {
                publicIsSettled = true
                updateHasLoaded()
            }
            return
        }

        // The queued listener's own cutoff, so the two can't disagree.
        let cutoff = Timestamp(date: Game.visibilityCutoff(from: attachedAt))
        let regions = observedRegions

        publicListener = database
            .collection(Collection.games)
            .whereField(Field.region, in: regions)
            .whereField(Field.isPublic, isEqualTo: true)
            .whereField(Field.scheduledTime, isGreaterThan: cutoff)
            .order(by: Field.scheduledTime)
            .limit(to: Limit.published)
            .addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in
                    self?.handle(
                        snapshot,
                        error: error,
                        listener: ListenerKey.published,
                        describing: "nearby runs"
                    ) { service, games in
                        service.publicGames = games
                    }
                    if let snapshot, !snapshot.metadata.isFromCache {
                        logger.debug(
                            "public: \(snapshot.documents.count, privacy: .public) docs from the server, cities \(regions.joined(separator: ", "), privacy: .public)"
                        )
                    }
                }
            }
    }

    // MARK: - The completed listener

    /// The completed-runs query, without its `completedAt` bound.
    ///
    /// Unwindowed by time — only capped by `Limit.completed` — because
    /// `completedGameCount` is documented as a lifetime total, not a recent
    /// one.
    private func completedQuery(uid: String, after checkpoint: Date? = nil) -> Query {
        var query: Query = database
            .collection(Collection.games)
            .whereField(Field.playerIds, arrayContains: uid)
            .whereField(Field.status, isEqualTo: Game.Status.completed.rawValue)

        if let checkpoint {
            query = query.whereField(Field.completedAt, isGreaterThan: Timestamp(date: checkpoint))
        }

        return query
            .order(by: Field.completedAt, descending: true)
            .limit(to: Limit.completed)
    }

    /// Opens the completed listener — over the whole history, or over only
    /// what's new since the server last confirmed it (`CompletedSync`).
    ///
    /// Reads the history out of the on-device cache first, which is free and
    /// is why this can't be synchronous like the other two attaches. What the
    /// cache holds, checked against the stored checkpoint, decides the plan:
    ///
    /// - **`.full`** — the listener this always was. Publishes its snapshot.
    /// - **`.delta`** — the same query with `completedAt >` the checkpoint.
    ///   Publishes the cached history merged with whatever the listener
    ///   returns, which for a launch with nothing new is no documents and one
    ///   billed read, not one per run ever played.
    ///
    /// **`includeMetadataChanges`, unlike the other two listeners.** The
    /// checkpoint may only move when the *server* has answered, and a listener
    /// without it is not called again when a cache-first snapshot turns out to
    /// have been complete — the documents didn't change, only where they came
    /// from. Without it a device whose cache was already right would never
    /// record a checkpoint and would do a full read on every launch.
    private func attachCompletedListener(uid: String) {
        completedListener?.remove()
        completedListener = nil
        completedAttachGeneration += 1
        let generation = completedAttachGeneration

        Task { [weak self] in
            guard let self else { return }

            // A cache that can't be read is an empty one: with a checkpoint
            // on record that reads as "the cache lost runs", which is `.full`.
            let cached = Self.decoded(
                try? await self.completedQuery(uid: uid).getDocuments(source: .cache)
            )

            guard generation == self.completedAttachGeneration, self.observedUID == uid else {
                return
            }

            let previous = self.completedHistoryStore.checkpoint(for: uid)
            let plan = CompletedSync.plan(
                checkpoint: previous,
                cachedCount: cached.count,
                now: Date()
            )

            let history: [Game]
            let query: Query
            switch plan {
            case .full:
                history = []
                query = self.completedQuery(uid: uid)
            case .delta(let after):
                history = cached
                query = self.completedQuery(uid: uid, after: after)
            }

            self.completedListener = query
                .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                    Task { @MainActor in
                        guard let self, generation == self.completedAttachGeneration else { return }

                        self.handle(
                            snapshot,
                            error: error,
                            listener: ListenerKey.completed,
                            describing: "your completed runs"
                        ) { service, games in
                            service.completedGames = CompletedSync.merge(history: history, delta: games)
                        }

                        // Only the server's answer moves the checkpoint — see
                        // `CompletedSync.Checkpoint`.
                        guard error == nil, let snapshot, !snapshot.metadata.isFromCache else { return }

                        self.completedHistoryStore.save(
                            CompletedSync.checkpoint(
                                after: self.completedGames,
                                plan: plan,
                                previous: previous,
                                now: Date()
                            ),
                            for: uid
                        )
                        switch plan {
                        case .full:
                            logger.debug("completed: full, \(snapshot.documents.count, privacy: .public) docs from the server")
                        case .delta:
                            logger.debug(
                                "completed: delta, \(snapshot.documents.count, privacy: .public) docs from the server, history \(history.count, privacy: .public) from cache"
                            )
                        }
                    }
                }
        }
    }

    /// Re-attaches the listeners when their query window has aged out, so a
    /// long-lived session stops paying for runs it will never render.
    ///
    /// Only worth doing on a return to the foreground: the drift that matters
    /// accumulates while the app is away, and re-attaching on a timer would
    /// re-run both queries in the background for a list nobody is looking at.
    private func refreshWindowIfStale(now: Date = Date()) {
        guard observedUID != nil,
              Self.shouldRefreshWindow(attachedAt: windowAttachedAt, now: now)
        else { return }

        logger.notice("Game query window went stale; re-attaching listeners")
        attachListeners()
    }

    /// Whether a window stamped at `attachedAt` has drifted far enough to be
    /// worth re-attaching for.
    ///
    /// `nonisolated static` and pure, like every other rule in this layer: the
    /// re-attach itself needs a live Firestore, so this is the only part of the
    /// behaviour a test can reach. A `nil` stamp means nothing is attached,
    /// which is never stale.
    nonisolated static func shouldRefreshWindow(attachedAt: Date?, now: Date) -> Bool {
        guard let attachedAt else { return false }
        return now.timeIntervalSince(attachedAt) >= windowRefreshInterval
    }

    private func stopObserving() {
        supervisor.cancel()
        isRecovering = false
        windowAttachedAt = nil
        queuedListener?.remove()
        queuedListener = nil
        publicListener?.remove()
        publicListener = nil
        completedListener?.remove()
        completedListener = nil
        // Strands any completed attach still waiting on its cache read.
        completedAttachGeneration += 1
        observedUID = nil
        queuedGames = []
        publicGames = []
        completedGames = []
        // Signing out discards the snapshots, so the next session has to wait
        // for its own before deciding anything.
        hasLoadedGames = false
        hasAnySnapshot = false
        publicIsSettled = false
        clearError()
    }

    /// Re-attaches now rather than waiting out the backoff. Backs the "Try
    /// again" button on the Local Runs error banner.
    func retry() {
        supervisor.retryNow()
    }

    private func handle(
        _ snapshot: QuerySnapshot?,
        error: Error?,
        listener: String,
        describing subject: String,
        assign: (GameService, [Game]) -> Void
    ) {
        if let error {
            // The listener is already gone — see `ListenerSupervisor`.
            supervisor.recordFailure(for: listener)
            isRecovering = true
            report(Self.mapped(error), whileDoing: "loading \(subject)", context: .load)
            if listener == ListenerKey.published {
                publicIsSettled = true
                updateHasLoaded()
            }
            return
        }

        supervisor.recordSuccess(for: listener)
        // Mirrors the supervisor rather than assuming this one snapshot ended
        // the outage — the *other* listener may still be down.
        isRecovering = supervisor.isRecovering

        assign(self, Self.decoded(snapshot))
        // After `assign`, and only on this path: a listener that errored
        // returned above, so an outage can never look like a loaded empty list.
        hasAnySnapshot = true
        if listener == ListenerKey.published {
            publicIsSettled = true
        }
        updateHasLoaded()

        // Only once *both* listeners are healthy. Clearing on this snapshot
        // alone would wipe the banner explaining why the other list is empty.
        if errorIsFromLoad, !supervisor.isRecovering {
            clearError()
        }
    }

    /// Decodes per document rather than per snapshot: one row that drifted
    /// from the model shouldn't blank a whole list. The skipped document is
    /// logged so it's still discoverable.
    private static func decoded(_ snapshot: QuerySnapshot?) -> [Game] {
        guard let snapshot else { return [] }

        return snapshot.documents.compactMap { document in
            do {
                return try document.data(as: Game.self)
            } catch {
                logger.error(
                    "Skipping game \(document.documentID, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                return nil
            }
        }
    }

    // MARK: - One-shot reads

    /// Every run the signed-in user is **on** that tips off inside `month`,
    /// soonest first — past and future alike, whatever its `status`.
    ///
    /// Backs Home's run calendar, which pages one month at a time. The live
    /// `queuedGames` listener can't: it is windowed to the future, so a past
    /// month is simply not in it. This is a read, not a subscription — no
    /// listener, no `ListenerSupervisor` — because a month that's already
    /// happened never changes, and the current month is merged with
    /// `queuedGames` by the caller instead.
    ///
    /// `playerIds array-contains uid` is the roster only: a run you're
    /// **waitlisted** for is not a run you're on, and gets no mark. The query is
    /// the same shape as the `queued` listener's (`playerIds` contains, a
    /// `scheduledTime` range, ordered), so it reuses that listener's composite
    /// index and the read rule's `playerIds` clause admits it — see
    /// `firestore-tests/games.test.mjs`.
    ///
    /// `month` is half-open: a run at exactly `month.end` belongs to the next
    /// one. Doesn't touch `errorMessage` — that banner belongs to the live
    /// listeners, and a failed calendar page is the sheet's to report, inline,
    /// from the error thrown here.
    ///
    /// - Throws: `GameError`, never a Firestore type.
    func runs(in month: DateInterval) async throws -> [Game] {
        guard let uid = observedUID else { throw GameError.notSignedIn }

        do {
            let snapshot = try await database
                .collection(Collection.games)
                .whereField(Field.playerIds, arrayContains: uid)
                .whereField(Field.scheduledTime, isGreaterThanOrEqualTo: Timestamp(date: month.start))
                .whereField(Field.scheduledTime, isLessThan: Timestamp(date: month.end))
                .order(by: Field.scheduledTime)
                .limit(to: Limit.month)
                .getDocuments()

            return Self.decoded(snapshot)
        } catch {
            let gameError = Self.mapped(error)
            logger.error(
                "Couldn't read runs for a month: \(String(describing: gameError), privacy: .public)"
            )
            throw gameError
        }
    }

    /// One run, by its ID — what an invite link opens.
    ///
    /// A `get`, which the read rule admits for any signed-in account whatever
    /// the run's visibility: the ID is the invite's credential, and the `list`
    /// half of the rule still refuses every query that could turn one up (see
    /// `firestore.rules` and `firestore-tests/games.test.mjs`). This is the
    /// only read in the app that reaches a private run the caller isn't on.
    ///
    /// A read, not a subscription, like `runs(in:)`: the invite sheet shows the
    /// run once and re-fetches after its own join, and a run the caller then
    /// joins arrives on the `queued` listener anyway. Doesn't touch
    /// `errorMessage` either — a link that fails to open is the sheet's to
    /// report, inline, not a banner on whichever tab is underneath.
    ///
    /// - Returns: `nil` when there's no such run — cancelled, or a link that
    ///   never named one — or when the stored document no longer decodes. The
    ///   sheet says "called off" for all three; telling them apart would serve
    ///   no one holding the link.
    /// - Throws: `GameError`, never a Firestore type.
    func fetchGame(id gameId: String) async throws -> Game? {
        guard observedUID != nil else { throw GameError.notSignedIn }

        // `document(_:)` traps on an ID with a `/` in it, or an empty one. The
        // parser already refuses both; this is the backstop for a caller that
        // didn't come through it.
        guard InviteLink.isWellFormed(gameId: gameId) else { return nil }

        let snapshot: DocumentSnapshot
        do {
            snapshot = try await database
                .collection(Collection.games)
                .document(gameId)
                .getDocument()
        } catch {
            let gameError = Self.mapped(error)
            logger.error(
                "Couldn't read run \(gameId, privacy: .public): \(String(describing: gameError), privacy: .public)"
            )
            throw gameError
        }
        guard snapshot.exists else { return nil }

        do {
            return try snapshot.data(as: Game.self)
        } catch {
            // A drifted document, not a failed read — whatever the decoder
            // threw, `Codable`'s `DecodingError` or Firestore's own. The same
            // catch-all `decoded(_:)` applies to a list, so the two read paths
            // agree on what "no longer decodes" means.
            logger.error(
                "Skipping game \(gameId, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }

    // MARK: - Writes

    /// Creates a run with the host as its first confirmed player.
    ///
    /// Everything the schema doesn't take from the organizer — `hostId`,
    /// `status`, the two rosters, and both timestamps — is derived here, so the
    /// creation form only ever collects the four fields a person can actually
    /// decide.
    ///
    /// - Returns: the new run's document ID, which is also its `Game.id` — the
    ///   create form needs it to show an invite link for a private run, and the
    ///   listener that will deliver the run itself arrives a round trip later.
    @discardableResult
    func createGame(
        courtId: String,
        region: String,
        scheduledTime: Date,
        isPublic: Bool,
        maxPlayers: Int
    ) async throws -> String {
        guard let uid = observedUID else { throw GameError.notSignedIn }

        // Rejected, not reshaped: silently clamping a bad roster size would
        // store something the organizer never chose.
        if let invalid = Game.validate(
            courtId: courtId,
            scheduledTime: scheduledTime,
            maxPlayers: maxPlayers
        ) {
            throw invalid
        }

        // The court's city, which is what puts the run in front of players
        // near it: the public query filters on this, so a run stored without
        // one would be invisible to everybody. The rule refuses it too.
        let region = region.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !region.isEmpty else { throw GameError.invalidCourt }

        let roster = maxPlayers
        let reference = database.collection(Collection.games).document()

        let fields: [String: Any] = [
            Field.id: reference.documentID,
            Field.hostId: uid,
            Field.courtId: courtId,
            Field.region: region,
            Field.scheduledTime: Timestamp(date: scheduledTime),
            Field.isPublic: isPublic,
            Field.maxPlayers: roster,
            Field.status: Game.status(playerCount: 1, maxPlayers: roster).rawValue,
            Field.playerIds: [uid],
            Field.queuedPlayerIds: [String](),
            Field.createdAt: FieldValue.serverTimestamp(),
            Field.updatedAt: FieldValue.serverTimestamp(),
        ]

        do {
            try await reference.setData(fields)
            clearError()
            logger.debug("Created run at court \(courtId, privacy: .public)")
            return reference.documentID
        } catch {
            let gameError = Self.mapped(error)
            report(gameError, whileDoing: "starting your run", context: .write)
            throw gameError
        }
    }

    /// Adds the signed-in user to a run — to the roster if there's room, to the
    /// waitlist if there isn't.
    ///
    /// Runs in a transaction rather than through `arrayUnion`: capacity has to
    /// be checked and `status` recomputed against the *same* read, or two
    /// players joining the last slot at once would both succeed and leave the
    /// roster over `maxPlayers` with a stale `open`.
    @discardableResult
    func joinGame(id gameId: String) async throws -> Bool {
        try await mutateRoster(gameId: gameId, joining: true)
    }

    /// Removes the signed-in user from a run's roster or waitlist.
    ///
    /// A freed slot is **not** handed to the first waitlisted player. Doing so
    /// would mean writing another user's uid into `playerIds`, which the update
    /// rule deliberately forbids — promotion needs either a host action or a
    /// Cloud Function, and neither exists yet.
    @discardableResult
    func leaveGame(id gameId: String) async throws -> Bool {
        try await mutateRoster(gameId: gameId, joining: false)
    }

    /// Deletes a run. Host only, enforced server-side.
    func cancelGame(id gameId: String) async throws {
        guard observedUID != nil else { throw GameError.notSignedIn }

        do {
            try await database.collection(Collection.games).document(gameId).delete()
            clearError()
        } catch {
            let gameError = Self.mapped(error)
            report(gameError, whileDoing: "canceling your run", context: .write)
            throw gameError
        }
    }

    /// Marks a run finished. Host only, enforced server-side, and one-way —
    /// the update rule's `resource.data.status != 'completed'` precondition
    /// means a second write is refused, so there is no un-complete path by
    /// design.
    ///
    /// Deliberately **not** folded into `mutateRoster`. The rules admit this
    /// write and the roster write through two separate `allow update` clauses
    /// with disjoint key allowlists — `['completedAt', 'status', 'updatedAt']`
    /// here, `['playerIds', 'queuedPlayerIds', 'status', 'updatedAt']` there —
    /// so one path touching both key sets would satisfy neither. It needs no
    /// transaction for the same reason: nothing here is read-modify-write, and
    /// the rule's own precondition is what makes a double tap idempotent.
    ///
    /// Both timestamps are `FieldValue.serverTimestamp()` because the rule
    /// pins them to `request.time`. That sentinel is resolved by the server
    /// before the rules evaluate, so the comparison holds by construction —
    /// a client `Date` would have to match to the nanosecond across network
    /// latency and never would. It's also what stops a completion being
    /// backdated to inflate a participation streak.
    ///
    /// Completing doesn't check the roster. There's no attendance concept in
    /// the schema, so `completed` carries one claim — *this run happened* —
    /// and a host who turned up alone is as entitled to record it as one who
    /// filled the court. See `gaps/GAMES.md`.
    func completeGame(id gameId: String) async throws {
        guard observedUID != nil else { throw GameError.notSignedIn }

        do {
            try await database.collection(Collection.games).document(gameId).updateData([
                Field.status: Game.Status.completed.rawValue,
                Field.completedAt: FieldValue.serverTimestamp(),
                Field.updatedAt: FieldValue.serverTimestamp(),
            ])
            clearError()
        } catch {
            let gameError = Self.mapped(error)
            report(gameError, whileDoing: "marking your run complete", context: .write)
            throw gameError
        }
    }

    /// The single roster-mutating path. Both directions need the same
    /// read-modify-write under a transaction, and folding them together keeps
    /// the status recomputation in exactly one place.
    ///
    /// - Returns: `true` when the write changed something; `false` when the
    ///   user was already in the requested state, so the caller can stay quiet
    ///   instead of reporting a failure.
    private func mutateRoster(gameId: String, joining: Bool) async throws -> Bool {
        guard let uid = observedUID else { throw GameError.notSignedIn }

        let reference = database.collection(Collection.games).document(gameId)

        do {
            let outcome = try await database.runTransaction { transaction, errorPointer in
                let snapshot: DocumentSnapshot
                do {
                    snapshot = try transaction.getDocument(reference)
                } catch let fetchError as NSError {
                    // Setting the pointer makes `runTransaction` throw, so the
                    // value returned here is never inspected.
                    errorPointer?.pointee = fetchError
                    return nil
                }

                guard let data = snapshot.data(),
                      let maxPlayers = data[Field.maxPlayers] as? Int,
                      let hostId = data[Field.hostId] as? String,
                      var playerIds = data[Field.playerIds] as? [String],
                      var queuedPlayerIds = data[Field.queuedPlayerIds] as? [String] else {
                    return RosterOutcome.missing.rawValue
                }

                if joining {
                    guard !playerIds.contains(uid), !queuedPlayerIds.contains(uid) else {
                        return RosterOutcome.unchanged.rawValue
                    }
                    // A seat if there's one, the waitlist behind it if not.
                    if playerIds.count < maxPlayers {
                        playerIds.append(uid)
                    } else {
                        queuedPlayerIds.append(uid)
                    }
                } else {
                    // The host is structurally locked in — the rules require
                    // `hostId` to stay on the roster, so leaving would fail
                    // server-side. Cancelling is the host's exit.
                    guard hostId != uid else { return RosterOutcome.hostLocked.rawValue }
                    guard playerIds.contains(uid) || queuedPlayerIds.contains(uid) else {
                        return RosterOutcome.unchanged.rawValue
                    }
                    playerIds.removeAll { $0 == uid }
                    queuedPlayerIds.removeAll { $0 == uid }
                }

                transaction.updateData(
                    [
                        Field.playerIds: playerIds,
                        Field.queuedPlayerIds: queuedPlayerIds,
                        Field.status: Game.status(
                            playerCount: playerIds.count,
                            maxPlayers: maxPlayers
                        ).rawValue,
                        Field.updatedAt: FieldValue.serverTimestamp(),
                    ],
                    forDocument: reference
                )

                return RosterOutcome.changed.rawValue
            }

            clearError()

            switch RosterOutcome(rawValue: outcome as? String ?? "") {
            case .missing:
                throw GameError.gameNotFound
            case .hostLocked:
                throw GameError.gameClosed
            case .unchanged:
                return false
            default:
                return true
            }
        } catch let gameError as GameError {
            report(gameError, whileDoing: joining ? "joining the run" : "leaving the run", context: .write)
            throw gameError
        } catch {
            let gameError = Self.mapped(error)
            report(gameError, whileDoing: joining ? "joining the run" : "leaving the run", context: .write)
            throw gameError
        }
    }

    /// What a roster transaction decided. Carried out of the transaction block
    /// as its raw value because `runTransaction` hands back `Any?` — cleaner
    /// than boxing a domain error into an `NSError` just to unbox it again.
    private enum RosterOutcome: String {
        /// The rosters were rewritten — joined, waitlisted, or left.
        case changed
        /// Already in the requested state; nothing was written.
        case unchanged
        case missing
        /// The host tried to leave their own run. Cancelling is their exit.
        case hostLocked
    }

    // MARK: - Helpers

    /// Clears the banner and forgets where it came from, so a later snapshot
    /// can't resurrect stale provenance.
    private func clearError() {
        errorMessage = nil
        errorIsFromLoad = false
    }

    private func report(_ error: GameError, whileDoing action: String, context: FailureContext) {
        logger.error(
            "Game error while \(action, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        errorMessage = Self.message(for: error, whileDoing: action, context: context)
        errorIsFromLoad = context == .load
    }

    /// The user-facing sentence for a failure.
    ///
    /// `context` exists for exactly one case. Firestore returns the same
    /// `permission-denied` whether the ruleset was never deployed or the rules
    /// deliberately rejected what was asked, and the two can't be told apart
    /// from the error — but they can be told apart by *what failed*:
    ///
    /// - A **read** that's denied was one of two queries shaped to match the
    ///   read rule for any signed-in user. If that's refused, the rules the
    ///   server is running aren't the rules in this repo — a deployment
    ///   problem, and the listener is already being re-attached.
    /// - A **write** that's denied was checked client-side first (see
    ///   `Game.validate`), so the server rejected something the client thought
    ///   was legal: a stale roster, a run cancelled underneath it, or a genuine
    ///   authorization bug. Blaming deployment there would send you to the
    ///   wrong file, which is the whole reason this parameter exists.
    nonisolated static func message(
        for error: GameError,
        whileDoing action: String,
        context: FailureContext
    ) -> String {
        switch error {
        case .notSignedIn:      return FailureText.signedOut
        case .invalidCourt:     return "Pick a court for this run."
        case .invalidRoster:
            let range = Game.maxPlayersRange
            return "A run needs between \(range.lowerBound) and \(range.upperBound) players."
        case .scheduleTooSoon:  return "Pick a time at least 5 minutes from now."
        case .scheduleTooFar:   return "Runs can only be scheduled up to 30 days out."
        case .gameNotFound:     return "That run is no longer available."
        case .gameClosed:       return "That run isn't taking players right now."
        case .permissionDenied:
            switch context {
            case .load:
                return FailureText.rulesNotDeployed(loading: "runs")
            case .write:
                return "The server wouldn't accept that change. This run may have changed since it loaded."
            }
        case .indexRequired:
            return "This list needs a database index that's still being built."
        case .network:          return FailureText.network
        case .unknown:          return "Something went wrong while \(action)."
        }
    }

    /// Names what `FirestoreFailure` classified, in this collection's terms.
    ///
    /// Both list queries are composite (an equality or array-contains, plus a
    /// range and an order), so each needs an index — which is why
    /// `.indexRequired` is a case a run can actually hit, unlike on the profile
    /// document.
    private static func mapped(_ error: Error) -> GameError {
        if let gameError = error as? GameError { return gameError }

        switch FirestoreFailure.classify(error) {
        case .permissionDenied:         return .permissionDenied
        case .notFound:                 return .gameNotFound
        case .indexRequired:            return .indexRequired
        case .network:                  return .network
        case .unknown(let description): return .unknown(description)
        }
    }
}
