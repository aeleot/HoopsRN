import Combine
import CoreLocation
import Foundation

/// Backs the Home tab: what you're committed to, and where the action is.
///
/// Every *displayed* value here is derived from listeners the app already
/// keeps open for the map and the runs list — `GameService`'s game arrays,
/// the bundled court dataset, the profile snapshot, and the friend graph —
/// costing no extra Firestore read.
///
/// One write lives here too, and it's the exception to "just reshapes what's
/// already published": when `GameService.completedGames` says something the
/// profile doesn't already hold, this writes the participation stats back via
/// `UserProfileService.refreshStats` (`statsNeedingWrite` decides; an
/// unchanged snapshot writes nothing). `HomeViewModel` is where both services
/// are already held for the subscriptions below, so that's the trigger point
/// rather than a new dependency between the two services themselves.
/// Wraps the two profile fields the stats subscription cares about so
/// `.removeDuplicates()` has something `Equatable` to compare — bare Swift
/// tuples aren't.
private struct ProfileStats: Equatable {
    let count: Int
    let streak: Int
}

@MainActor
final class HomeViewModel: ObservableObject {
    /// A court with today's game count, ready for the "Hot right now" list.
    struct HotCourt: Identifiable, Equatable {
        let court: Court
        let gameCount: Int

        var id: String { court.id }
    }

    /// A squad with its record — what the scoreboard's squad panel shows.
    nonisolated struct SquadStanding: Equatable {
        let squad: Squad
        let record: SeasonGame.Record
    }

    /// One cell of Home's "Your game" grid (`YourGameGrid`).
    ///
    /// Words and numbers only: which symbol and which type size a cell takes
    /// is the view's, by `kind`.
    nonisolated struct GameStat: Identifiable, Equatable {
        enum Kind: Hashable, CaseIterable {
            case runs
            case courts
            case hosted
            case squad
        }

        let kind: Kind
        let label: String
        let value: String
        /// The line under the number — "all time", "10 nearby to try", the
        /// squad's name.
        let detail: String
        /// What VoiceOver says for the cell.
        let spoken: String
        /// The squad and its record, for the crest and the record's dash. Only
        /// on the squad cell, and only once its results have loaded.
        let standing: SquadStanding?

        var id: Kind { kind }
    }

    /// The soonest run you're on, with its court resolved.
    ///
    /// Reuses `LocalRunsViewModel.Listing` rather than declaring a parallel
    /// type: it already carries the court join and the distance formatting
    /// this needs, and a second struct with the same three fields would drift.
    @Published private(set) var nextRun: LocalRunsViewModel.Listing?

    /// "Tonight nearby": today's busiest courts, less the one the hero is
    /// already about (`excludingBookedCourt`).
    @Published private(set) var hotCourts: [HotCourt] = []

    /// The courts closest to you, nearest first — the dots on the map preview
    /// "Tonight nearby" draws when nothing is on anywhere today.
    ///
    /// **Not `hotCourts` with the counts dropped.** `rankHotCourts` ranks the
    /// whole dataset by how busy a court is, not how near, so a preview built
    /// from it would frame courts across the Triangle. This is the nearest
    /// `previewCourtLimit` to the same origin every other distance reads.
    @Published private(set) var nearestCourts: [Court] = []

    /// Where `nearestCourts` was measured from — the centre of the preview.
    /// Published beside it, from the same rebuild, so the dots and the "you
    /// are here" marker can never come from two different fixes.
    @Published private(set) var previewOrigin: CLLocationCoordinate2D = LocationService.homeLocation

    /// Whether the signed-in user hosts `nextRun`, and whether they're only
    /// waitlisted on it, so the card badges it the same way `GameCard` does on
    /// the runs list rather than inventing a second vocabulary.
    @Published private(set) var isHostingNextRun = false
    @Published private(set) var isWaitlistedOnNextRun = false

    /// The lifetime run count and the streak — sourced from the profile
    /// snapshot, not computed here. Both default to `0` until the first
    /// `refreshStats` write lands, and reset to it again on sign-out.
    @Published private(set) var completedGameCount = 0
    @Published private(set) var participationStreak = 0

    /// "This week": the Monday-to-Sunday strip and the done and booked counts,
    /// on your local calendar by scheduled day (`WeekProgress`). Off the
    /// `completedGames` and `queuedGames` snapshots already held — no read.
    @Published private(set) var week: WeekProgress = .empty

    /// How many runs a week you're aiming for. On this device only
    /// (`WeeklyGoalStore`).
    @Published private(set) var weeklyGoal: Int

    /// Your squad and its record, once the season's results have loaded — the
    /// grid's one confirmed number. `nil` with no squad, and until the
    /// listener answers, so a "0–0" never flashes at a squad that has a record.
    @Published private(set) var squadStanding: SquadStanding?

    /// "Your game": runs, courts, hosted, squad. Empty for a brand-new account
    /// with no squad, which hides the grid rather than showing it with
    /// all-zero values (`yourGame(…)`).
    @Published private(set) var yourGame: [GameStat] = []

    /// Every badge against your numbers, in catalog order — the "Next badge"
    /// card and the badges sheet (`Badge`). Derived from the same inputs as
    /// `yourGame`, in the same rebuild, so the two can't disagree.
    @Published private(set) var badges: [BadgeProgress] = BadgeProgress.all(for: BadgeInputs())

    /// Whether the games listener has delivered its first snapshot.
    ///
    /// **Without this the screen cannot tell "you have no run tonight" from
    /// "we haven't looked yet"**, and it showed the first while meaning the
    /// second for however long the listener took — the empty state's call to
    /// action flashing at a user who is, in fact, signed up for something.
    /// `GameService.hasLoadedGames` has carried the answer all along;
    /// `MapViewModel` already consumes it. This is the same value, not
    /// a new read.
    @Published private(set) var hasLoaded = false

    /// A listener failure, in the domain's words rather than Firebase's.
    ///
    /// Home had **no error state at all**: a dead listener rendered as an
    /// empty screen, which is the one reading this tab exists for and the one
    /// it must not get wrong silently. Republished from `GameService` rather
    /// than translated again here — the service owns the vocabulary.
    @Published private(set) var errorMessage: String?

    /// The supervisor is re-attaching a dropped listener. Distinguished from
    /// `errorMessage` because it is not a thing the user can act on, and a
    /// banner that cries wolf during a normal network blip trains them to
    /// ignore it.
    @Published private(set) var isRecovering = false

    /// The hero's two halves, split apart.
    ///
    /// `Game.scheduledText()` returns "Today · 6:30 PM" as one string, which
    /// was right when the card set it as a single 14pt line. The band sets the
    /// day as a label and the time as the screen's hero numeral, so they have
    /// to arrive separately — and both derive from the same `scheduledTime`,
    /// so the two can't disagree.
    ///
    /// Each of these is a thin wrapper over a `nonisolated static` function,
    /// for the reason the rest of this file is: the rule can then be tested
    /// without constructing a service or touching Firebase.
    var nextRunDayLabel: String {
        nextRun?.game.dayText() ?? "Tonight"
    }

    /// The time alone — "6:30 PM". The hero.
    var nextRunTimeText: String {
        nextRun?.game.timeText ?? "—"
    }

    // MARK: - Hero text rules

    /// **The day, time and spots rules live on `Game`**, beside `rosterText`
    /// and `scheduledText()` — that is where this codebase already keeps a
    /// run's presentation strings, and putting a second copy here would mean
    /// `GameCard` and this band could drift into disagreeing about what "6:45"
    /// or "Tonight" means for the same run.

    /// How many courts the hot list shows. Three fits above the fold beside
    /// the other cards; the ranking below is written to take any limit.
    nonisolated static let hotCourtLimit = 3

    /// How many courts the empty state's map preview frames. Enough to read
    /// as "courts around you" rather than a single pin, few enough that the
    /// frame stays a neighbourhood at the 1.5km floor.
    nonisolated static let previewCourtLimit = 5

    /// What the "Tonight nearby" section shows.
    nonisolated enum NearbySection: Equatable {
        /// The listener hasn't answered yet.
        case loading
        /// The listener failed or is re-attaching, and there is nothing to
        /// show from before it did. An empty list here means "couldn't look",
        /// not "nothing's on", so it must not draw the empty state.
        case unavailable
        /// Nothing scheduled anywhere today — the map preview.
        case preview
        /// The busiest courts today.
        case list
    }

    var nearbySection: NearbySection {
        Self.nearbySection(
            hasLoaded: hasLoaded,
            hasHotCourts: !hotCourts.isEmpty,
            hasError: errorMessage != nil,
            isRecovering: isRecovering
        )
    }

    // MARK: - Dependencies

    private let courtService: CourtService
    private let gameService: GameService
    private let userProfileService: UserProfileService
    private let seasonGameService: SeasonGameService
    private let goalStore: WeeklyGoalStore
    private var cancellables = Set<AnyCancellable>()

    /// Your squad, as `SquadService` has it — so the grid can name it while
    /// its record is still loading. One squad per person (app-enforced).
    private var squad: Squad?

    /// Where distances are measured from, read from the same seam as every
    /// other distance in the app.
    ///
    /// Computed per read rather than captured at init: the anchor follows the
    /// device now, and a stored copy would freeze Home at Durham while the
    /// map's distances moved — two screens disagreeing about how far away the
    /// same court is.
    private var searchOrigin: CLLocationCoordinate2D { LocationService.homeLocation }

    private var currentUserId: String?

    init(
        authService: AuthService,
        courtService: CourtService,
        locationService: LocationService,
        gameService: GameService,
        userProfileService: UserProfileService,
        squadService: SquadService,
        seasonGameService: SeasonGameService,
        // Optional rather than defaulted to a new store: a default argument is
        // evaluated outside the main actor, where the store can't be built.
        goalStore: WeeklyGoalStore? = nil
    ) {
        let goalStore = goalStore ?? WeeklyGoalStore()
        self.courtService = courtService
        self.gameService = gameService
        self.userProfileService = userProfileService
        self.seasonGameService = seasonGameService
        self.goalStore = goalStore
        weeklyGoal = goalStore.goal

        authService.$currentUser
            .map(\.?.id)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] uid in
                self?.currentUserId = uid
                self?.rebuildNextRun()
                self?.rebuildYourGame()
            }
            .store(in: &cancellables)

        goalStore.$goal
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] goal in self?.weeklyGoal = goal }
            .store(in: &cancellables)

        // The lifetime count and the streak, off the profile snapshot. The
        // `?? 0` defaults are load-bearing: they cover both a pre-`refreshStats`
        // profile (the Int fields are optional until that first write) and a
        // sign-out, which sets `currentProfile` to `nil` and must reset Home
        // to the same "no history" defaults rather than holding onto the
        // previous account's numbers for a frame.
        userProfileService.$currentProfile
            .map { profile in
                ProfileStats(
                    count: profile?.completedGameCount ?? 0,
                    streak: profile?.participationStreak ?? 0
                )
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] stats in
                self?.completedGameCount = stats.count
                self?.participationStreak = stats.streak
                self?.rebuildYourGame()
            }
            .store(in: &cancellables)

        // The squad cell. One squad per person (app-enforced), so the first.
        // Read off the `seasonGames` listener the shell keeps pointed at your
        // squads for the whole session — no read of Home's own.
        squadService.$squads
            .map(\.first)
            .combineLatest(seasonGameService.$games, seasonGameService.$hasLoadedGames)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] squad, games, hasLoaded in
                guard let self else { return }
                let standing = hasLoaded
                    ? squad.map { SquadStanding(squad: $0, record: SeasonGame.record(for: $0.id, in: games)) }
                    : nil
                if standing != self.squadStanding || squad != self.squad {
                    self.squad = squad
                    self.squadStanding = standing
                    self.rebuildYourGame()
                }
            }
            .store(in: &cancellables)

        // A device fix moves the origin every distance here is measured from
        // — the hero's "1.2 mi" and the preview's dots and puck — so both
        // rebuild when one lands, as the map's list does. Until 2026-11-11
        // nothing here listened for it: they were rebuilt only by game and
        // court snapshots, which land before the first fix on a cold launch,
        // so the preview sat on downtown Durham until some run anywhere in
        // the dataset changed.
        locationService.$coordinate
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildNextRun()
                self?.rebuildNearestCourts()
                self?.rebuildYourGame()
            }
            .store(in: &cancellables)

        // The court dataset feeds every derived list — the hot list needs the
        // court behind each id, the next run needs its court resolved for a
        // name and a distance, and "Your game" counts the courts near you.
        courtService.$courts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildNextRun()
                self?.rebuildHotCourts()
                self?.rebuildNearestCourts()
                self?.rebuildYourGame()
            }
            .store(in: &cancellables)

        // Two listeners, not one: a run you host publicly arrives on both, so
        // the count below dedupes by id rather than concatenating.
        gameService.$queuedGames
            .combineLatest(gameService.$publicGames)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] queued, published in
                self?.rebuildNextRun(queued: queued)
                self?.rebuildHotCourts(queued: queued, published: published)
                self?.rebuildWeek(queued: queued)
            }
            .store(in: &cancellables)

        // Loading, failure and recovery, republished as-is. None of the three
        // is derived here: the service is what knows, and a second opinion
        // would be a second thing to keep in step.
        gameService.$hasLoadedGames
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasLoaded in self?.hasLoaded = hasLoaded }
            .store(in: &cancellables)

        gameService.$errorMessage
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in self?.errorMessage = message }
            .store(in: &cancellables)

        gameService.$isRecovering
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRecovering in self?.isRecovering = isRecovering }
            .store(in: &cancellables)

        gameService.$completedGames
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completedGames in
                guard let self else { return }
                self.rebuildWeek(completed: completedGames)
                self.rebuildYourGame(completedGames: completedGames)
            }
            .store(in: &cancellables)

        // The one write in this file — see the type doc comment. Paired with
        // the profile rather than fired off `completedGames` alone, because
        // the question is whether the profile already says what the snapshot
        // says, and on a cold launch either can arrive first.
        gameService.$completedGames
            .removeDuplicates()
            .combineLatest(userProfileService.$currentProfile)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completedGames, profile in
                self?.refreshStatsIfNeeded(completedGames: completedGames, profile: profile)
            }
            .store(in: &cancellables)
    }

    // MARK: - Writing the stats back

    /// The completed-games snapshot `attemptedStats` was worked out from.
    private var statsSnapshot: [Game] = []

    /// The stats last handed to `refreshStats`, whatever came of the write.
    /// Cleared when `completedGames` changes — see `statsNeedingWrite`.
    private var attemptedStats: ParticipationStats?

    private func refreshStatsIfNeeded(completedGames: [Game], profile: UserProfile?) {
        if completedGames != statsSnapshot {
            statsSnapshot = completedGames
            attemptedStats = nil
        }

        let uid = gameService.currentUserId
        guard let uid, let stats = Self.statsNeedingWrite(
            completedGames: completedGames,
            profile: profile,
            userId: uid,
            lastAttempt: attemptedStats
        ) else { return }

        attemptedStats = stats
        Task {
            try? await self.userProfileService.refreshStats(for: uid, to: stats)
        }
    }

    /// The stats to write to the profile, or `nil` when there is nothing to
    /// send.
    ///
    /// **Until 2026-11-13 every non-empty `completedGames` snapshot wrote**,
    /// changed or not. The write stamps `updatedAt`, so each one was a real
    /// write followed by a profile snapshot to every subscriber — on every
    /// cold launch and every listener re-attach. Four reasons now to send
    /// nothing:
    ///
    /// - **No completions.** A brand-new account never issues a write;
    ///   `refreshStats` only has lazy-init work to do once there is one.
    /// - **No profile yet, or somebody else's.** The comparison below needs
    ///   the stored numbers, and `updateData` needs the document. The profile
    ///   arriving re-asks the question, so nothing is lost by waiting.
    /// - **The profile already holds these numbers.** The common case.
    /// - **These exact numbers were the last ones tried** (`lastAttempt`).
    ///   Without this a refused write loops: the local echo shows the new
    ///   numbers, the server's rejection reverts them, the reverted snapshot
    ///   lands here as a mismatch, and the same write goes out again. One
    ///   attempt per `completedGames` snapshot is what the old code made, and
    ///   the caller clears `lastAttempt` on a new snapshot to keep it so.
    ///
    /// The streak is read against `now`, so it lapses on its own when a week
    /// passes without a run — which shows up here as a mismatch with the
    /// stored streak, and is written. That is the one case where the numbers
    /// move without `completedGames` moving.
    ///
    /// `nonisolated static` and pure, like every other rule on this type, so
    /// the suite can pin it without a service.
    nonisolated static func statsNeedingWrite(
        completedGames: [Game],
        profile: UserProfile?,
        userId: String?,
        lastAttempt: ParticipationStats?,
        now: Date = Date()
    ) -> ParticipationStats? {
        guard let userId, !completedGames.isEmpty,
              let profile, profile.id == userId
        else { return nil }

        let stats = ParticipationStats(completedGames: completedGames, now: now)
        guard !stats.isStored(on: profile), stats != lastAttempt else { return nil }
        return stats
    }

    // MARK: - Choosing the next run

    /// The soonest run you're on that is still worth showing.
    ///
    /// **Filtered by `isVisible(at:)`, which this used not to be — and the
    /// gap only mattered once the redesign made this run the screen's hero.**
    /// The queued listener selects by roster and time window, not by status
    /// (`GameService`), so a run the host has marked complete stays in
    /// `queuedGames` for the rest of `Game.visibilityGrace`. The Runs tab and
    /// the map's court card both drop it with `isVisible(at:)`. Home took
    /// `queuedGames.first` as it came, so for up to four hours after a run was
    /// recorded as over, the biggest thing on the app's first screen announced
    /// it as tonight's — with its spots left and a way in. Seen in the live app
    /// on 2026-09-22 with the map saying "No runs here today" about the same
    /// court.
    ///
    /// The listener delivers runs soonest-first, so the first visible one is
    /// the answer. `nonisolated static` so the rule can be tested without a
    /// service, like `rankHotCourts` below.
    nonisolated static func nextRun(from games: [Game], at now: Date = Date()) -> Game? {
        games.first { $0.isVisible(at: now) }
    }

    // MARK: - Ranking

    /// Today's busiest courts, most games first.
    ///
    /// `nonisolated static` and pure so the ranking can be tested without
    /// constructing a service or touching Firebase — the same shape
    /// `MapViewModel.gameCountsByCourt` and `Game.validate` already use.
    ///
    /// Ties break on `displayName`, not on dictionary order: a `[String: Int]`
    /// has no stable iteration order, so without a second key the list would
    /// reshuffle itself between rebuilds while showing identical numbers.
    /// Courts absent from `counts` have nothing scheduled and are dropped
    /// rather than rendered as a zero — a hot list of cold courts is noise.
    nonisolated static func rankHotCourts(
        counts: [String: Int],
        courts: [Court],
        limit: Int
    ) -> [HotCourt] {
        guard limit > 0 else { return [] }

        return courts
            .compactMap { court in
                guard let count = counts[court.id], count > 0 else { return nil }
                return HotCourt(court: court, gameCount: count)
            }
            .sorted { lhs, rhs in
                lhs.gameCount == rhs.gameCount
                    ? lhs.court.displayName < rhs.court.displayName
                    : lhs.gameCount > rhs.gameCount
            }
            .prefix(limit)
            .map { $0 }
    }

    /// "Tonight nearby" without the court the hero is already about.
    ///
    /// **The design critique's repeat (2026-10-09).** Home's hero said
    /// "Tonight 5:45 PM, Long Meadow Park #1", and the list under it led with
    /// Long Meadow Park #1, "1 today" — the same run, told twice. When the
    /// booked run is today, the court whose *only* run today is that one is
    /// dropped. A court with other runs today stays: those are news.
    ///
    /// - **Its count is what says "only".** `gameCount` is today's visible runs
    ///   at the court (`MapViewModel.gamesByCourt`), read from the same
    ///   `queuedGames` the hero is chosen from, with the same `isVisible(at:)`
    ///   rule — so a booked run that is today is always one of them, and a
    ///   count of 1 is the booked run alone.
    /// - **Not today, nothing dropped.** "Tonight nearby" is about today; a
    ///   hero reading "Tomorrow" repeats nothing in it.
    /// - **Never empty because of this.** If the booked court was the whole
    ///   list, the list stays as it was: an empty list switches the section to
    ///   its map preview, "No runs yet", which would say the opposite
    ///   of what is true.
    ///
    /// `ranked` comes from `rankHotCourts` with room for one more than `limit`,
    /// so a dropped court is backfilled by the next busiest rather than leaving
    /// the list a row short. `nonisolated static` and pure, like the ranking.
    nonisolated static func excludingBookedCourt(
        from ranked: [HotCourt],
        bookedRun: Game?,
        limit: Int,
        now: Date = Date()
    ) -> [HotCourt] {
        guard limit > 0 else { return [] }
        guard let bookedRun,
              Calendar.current.isDate(bookedRun.scheduledTime, inSameDayAs: now)
        else {
            return Array(ranked.prefix(limit))
        }

        let others = ranked.filter { hot in
            !(hot.court.id == bookedRun.courtId && hot.gameCount == 1)
        }
        return Array((others.isEmpty ? ranked : others).prefix(limit))
    }

    /// The `limit` courts closest to `origin`, nearest first.
    ///
    /// The same shape and the same tie-break as `rankHotCourts`: ties break on
    /// `displayName`, so two courts at one distance — two hoops at the same
    /// park — can't swap places between rebuilds and move the preview's dots.
    /// Distances are `Distance.between`, the conversion every other distance
    /// in the app uses.
    nonisolated static func nearestCourts(
        to origin: CLLocationCoordinate2D,
        in courts: [Court],
        limit: Int
    ) -> [Court] {
        guard limit > 0 else { return [] }

        let measured = courts.map { court -> (court: Court, meters: CLLocationDistance) in
            (court, Distance.between(origin, court.coordinate))
        }
        let ordered = measured.sorted { lhs, rhs -> Bool in
            guard lhs.meters == rhs.meters else { return lhs.meters < rhs.meters }
            return lhs.court.displayName < rhs.court.displayName
        }
        return ordered.prefix(limit).map(\.court)
    }

    /// Which state "Tonight nearby" is in. `nonisolated static` and pure, like
    /// the ranking above, so the rule is tested without a service.
    ///
    /// **A failure outranks emptiness.** With the listener down, an empty
    /// list is an absence of an answer, and the preview — "No runs
    /// yet" — would state one. A list already on screen stays: it is stale,
    /// not wrong, and the banner above says so.
    nonisolated static func nearbySection(
        hasLoaded: Bool,
        hasHotCourts: Bool,
        hasError: Bool,
        isRecovering: Bool
    ) -> NearbySection {
        if hasError || isRecovering {
            return hasHotCourts ? .list : .unavailable
        }
        guard hasLoaded else { return .loading }
        return hasHotCourts ? .list : .preview
    }

    // MARK: - Your game

    /// How far a court can be and still count as "nearby to try": five miles,
    /// a short drive — wider than the hero's distances, narrower than a metro.
    nonisolated static let courtsToTryRadius = Distance.meters(miles: 5)

    /// "Your game": four numbers, all at once (the Home redesign's decision 1 —
    /// a static grid, not a rotating board).
    ///
    /// - **Runs** is the profile's lifetime count, as the scoreboard's Total was.
    /// - **Courts** and **Hosted** are counted off the `completedGames`
    ///   snapshot already held — courts by distinct `courtId`, hosted by
    ///   `hostId`. That snapshot is capped (`GameService`'s
    ///   `Limit.completed`, 500), so past 500 runs they count the latest 500.
    ///   "Nearby to try" is every dataset court within `courtsToTryRadius` of
    ///   `origin` you haven't completed a run at.
    /// - **Squad** is the record two leaders confirmed; with no squad, a dash
    ///   and "No squad yet".
    ///
    /// **The run cells need a run**, the rule the scoreboard had: with nothing
    /// completed they'd be three zeros, so a squad's record shows alone, and
    /// with neither the grid is hidden. A squad whose record is still loading
    /// shows nothing until it lands, so "0–0" never flashes. `nonisolated
    /// static` and pure, like the rankings.
    nonisolated static func yourGame(
        completedCount: Int,
        completedGames: [Game],
        userId: String?,
        courts: [Court],
        origin: CLLocationCoordinate2D,
        squad: Squad?,
        squadStanding: SquadStanding?
    ) -> [GameStat] {
        let squadCell: GameStat
        if let squadStanding {
            let record = squadStanding.record
            squadCell = GameStat(
                kind: .squad,
                label: "Squad",
                value: record.displayText,
                detail: squadStanding.squad.name,
                spoken: "Squad, \(squadStanding.squad.name), "
                    + SquadRecordLine.spokenRecord(wins: record.wins, losses: record.losses),
                standing: squadStanding
            )
        } else if let squad {
            squadCell = GameStat(
                kind: .squad,
                label: "Squad",
                value: "—",
                detail: squad.name,
                spoken: "Squad, \(squad.name), record loading",
                standing: nil
            )
        } else {
            squadCell = GameStat(
                kind: .squad,
                label: "Squad",
                value: "—",
                detail: "No squad yet",
                spoken: "No squad yet",
                standing: nil
            )
        }

        guard completedCount > 0 else {
            return squadStanding == nil ? [] : [squadCell]
        }

        let tally = RunTally.make(completedGames: completedGames, userId: userId)
        let played = tally.courtsPlayed
        let toTry = courts.filter { court in
            !played.contains(court.id)
                && Distance.between(origin, court.coordinate) <= courtsToTryRadius
        }.count
        let hosted = tally.hosted

        let runs = GameStat(
            kind: .runs,
            label: "Runs",
            value: "\(completedCount)",
            // The label already says what is counted; the line says over
            // what span (2026-11-27 cleanup — "Runs / 5 / runs in all" said
            // "runs" twice).
            detail: "all time",
            spoken: completedCount == 1 ? "Runs, 1 run in all" : "Runs, \(completedCount) runs in all",
            standing: nil
        )
        let courtsCell = GameStat(
            kind: .courts,
            label: "Courts",
            value: "\(played.count)",
            detail: toTry == 0 ? "none left nearby" : "\(toTry) nearby to try",
            spoken: "Courts, \(played.count == 1 ? "1 court" : "\(played.count) courts") played, "
                + (toTry == 0 ? "none left nearby" : "\(toTry) nearby to try"),
            standing: nil
        )
        let hostedCell = GameStat(
            kind: .hosted,
            label: "Hosted",
            value: "\(hosted)",
            detail: "all time",
            spoken: hosted == 1 ? "Hosted, 1 run you hosted" : "Hosted, \(hosted) runs you hosted",
            standing: nil
        )
        return [runs, courtsCell, hostedCell, squadCell]
    }

    /// The five numbers the badges are thresholds on. The squad's wins are 0
    /// until its results load — a badge is never shown as lost, only as not
    /// yet counted. `nonisolated static` and pure, like `yourGame`.
    nonisolated static func badgeInputs(
        completedCount: Int,
        completedGames: [Game],
        userId: String?,
        streak: Int,
        squadStanding: SquadStanding?
    ) -> BadgeInputs {
        let tally = RunTally.make(completedGames: completedGames, userId: userId)
        return BadgeInputs(
            runs: completedCount,
            courts: tally.courtsPlayed.count,
            hosted: tally.hosted,
            streak: streak,
            squadWins: squadStanding?.record.wins ?? 0
        )
    }

    private func rebuildYourGame(completedGames: [Game]? = nil) {
        let completed = completedGames ?? gameService.completedGames
        let cells = Self.yourGame(
            completedCount: completedGameCount,
            completedGames: completed,
            userId: currentUserId,
            courts: courtService.courts,
            origin: searchOrigin,
            squad: squad,
            squadStanding: squadStanding
        )
        if cells != yourGame {
            yourGame = cells
        }

        let progress = BadgeProgress.all(for: Self.badgeInputs(
            completedCount: completedGameCount,
            completedGames: completed,
            userId: currentUserId,
            streak: participationStreak,
            squadStanding: squadStanding
        ))
        if progress != badges {
            badges = progress
        }
    }

    // MARK: - This week

    /// Changes the weekly goal. On this device only.
    func setWeeklyGoal(_ goal: Int) {
        goalStore.setGoal(goal)
    }

    /// Rebuilds the week against the clock — for a return to the foreground
    /// or Home reappearing, where "today" may have moved on with no snapshot
    /// to say so.
    func refreshWeek() {
        rebuildWeek()
    }

    private func rebuildWeek(completed: [Game]? = nil, queued: [Game]? = nil) {
        let progress = WeekProgress.make(
            completed: completed ?? gameService.completedGames,
            upcoming: queued ?? gameService.queuedGames
        )
        if progress != week {
            week = progress
        }
    }

    // MARK: - Rebuilds

    private func rebuildHotCourts(
        queued: [Game]? = nil,
        published: [Game]? = nil
    ) {
        let counts = MapViewModel.gameCountsByCourt(
            queued: queued ?? gameService.queuedGames,
            published: published ?? gameService.publicGames
        )

        // One spare, for the booked court to be dropped from without leaving
        // the list a row short. Reads `nextRun`, so every caller rebuilds that
        // first.
        let ranked = Self.rankHotCourts(
            counts: counts,
            courts: courtService.courts,
            limit: Self.hotCourtLimit + 1
        )
        hotCourts = Self.excludingBookedCourt(
            from: ranked,
            bookedRun: nextRun?.game,
            limit: Self.hotCourtLimit
        )
    }

    /// Rebuilt when the dataset loads and when a fix moves the origin — the
    /// only two things it reads — and published only when it changes, so an
    /// unchanged preview never hands the map behind it a new value to redraw.
    private func rebuildNearestCourts() {
        let origin = searchOrigin
        let nearest = Self.nearestCourts(
            to: origin,
            in: courtService.courts,
            limit: Self.previewCourtLimit
        )

        if nearest != nearestCourts {
            nearestCourts = nearest
        }
        if origin.latitude != previewOrigin.latitude || origin.longitude != previewOrigin.longitude {
            previewOrigin = origin
        }
    }

    /// `queuedGames` arrives sorted soonest-first and is already windowed to
    /// drop anything more than three hours past its start, so the first
    /// element is the run to show. A run that started an hour ago is still the
    /// one you're at, which is why this doesn't skip past it to the next one.
    private func rebuildNextRun(queued: [Game]? = nil) {
        guard let game = Self.nextRun(from: queued ?? gameService.queuedGames) else {
            nextRun = nil
            isHostingNextRun = false
            isWaitlistedOnNextRun = false
            return
        }

        let court = courtService.courts.first { $0.id == game.courtId }

        nextRun = LocalRunsViewModel.Listing(
            game: game,
            court: court,
            distanceMeters: court.map { Distance.between(searchOrigin, $0.coordinate) }
        )
        isHostingNextRun = game.isHost(currentUserId)
        isWaitlistedOnNextRun = game.hasWaitlisted(currentUserId)
    }
}
