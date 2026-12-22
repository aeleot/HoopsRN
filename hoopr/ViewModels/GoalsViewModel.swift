import Combine
import Foundation

/// Backs the Goals pane of the Profile tab (2026-11-27): the weekly goal you
/// set, the week measured against it, the streak, and the badges.
///
/// **Read-only, and costs no Firestore read.** Every value is reshaped from
/// arrays the app's listeners already publish — `GameService`'s completed and
/// queued games, the profile snapshot, your squad's season games — through the
/// same pure functions Home uses (`WeekProgress.make`,
/// `HomeViewModel.badgeInputs`, `BadgeProgress.all`), so the two screens can't
/// disagree about a number. The one write the stats need stays in
/// `HomeViewModel`; nothing here writes.
///
/// The goal is the shell's one `WeeklyGoalStore`, the same instance Home reads,
/// so a goal changed here is the goal Home's card shows.
@MainActor
final class GoalsViewModel: ObservableObject {
    @Published private(set) var week: WeekProgress = .empty
    @Published private(set) var weeklyGoal: Int
    @Published private(set) var participationStreak = 0
    @Published private(set) var badges: [BadgeProgress] = BadgeProgress.all(for: BadgeInputs())

    /// Not until the games listener answers — the rule Home's cards keep: a
    /// week of zeros before anyone has looked is a claim, not a loading state.
    @Published private(set) var hasLoaded = false

    private let gameService: GameService
    private let goalStore: WeeklyGoalStore
    private var cancellables = Set<AnyCancellable>()

    private var currentUserId: String?
    private var completedGameCount = 0
    private var squadStanding: HomeViewModel.SquadStanding?

    init(
        authService: AuthService,
        gameService: GameService,
        userProfileService: UserProfileService,
        squadService: SquadService,
        seasonGameService: SeasonGameService,
        goalStore: WeeklyGoalStore
    ) {
        self.gameService = gameService
        self.goalStore = goalStore
        weeklyGoal = goalStore.goal

        goalStore.$goal
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] goal in self?.weeklyGoal = goal }
            .store(in: &cancellables)

        authService.$currentUser
            .map(\.?.id)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] uid in
                self?.currentUserId = uid
                self?.rebuildBadges()
            }
            .store(in: &cancellables)

        // `?? 0` covers both a profile from before its first stats write and
        // a sign-out — the same defaults `HomeViewModel` relies on.
        userProfileService.$currentProfile
            .map { ($0?.completedGameCount ?? 0, $0?.participationStreak ?? 0) }
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count, streak in
                guard let self else { return }
                completedGameCount = count
                participationStreak = streak
                rebuildBadges()
            }
            .store(in: &cancellables)

        // The squad's wins, for the squad badge. Zero until its results load:
        // a badge is never shown as lost, only as not yet counted.
        squadService.$squads
            .map(\.first)
            .combineLatest(seasonGameService.$games, seasonGameService.$hasLoadedGames)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] squad, games, hasLoaded in
                guard let self else { return }
                let standing = hasLoaded
                    ? squad.map { HomeViewModel.SquadStanding(squad: $0, record: SeasonGame.record(for: $0.id, in: games)) }
                    : nil
                if standing != squadStanding {
                    squadStanding = standing
                    rebuildBadges()
                }
            }
            .store(in: &cancellables)

        gameService.$completedGames
            .removeDuplicates()
            .combineLatest(gameService.$queuedGames)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completed, queued in
                self?.rebuildWeek(completed: completed, queued: queued)
                self?.rebuildBadges(completedGames: completed)
            }
            .store(in: &cancellables)

        gameService.$hasLoadedGames
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasLoaded in self?.hasLoaded = hasLoaded }
            .store(in: &cancellables)
    }

    /// Changes the weekly goal — on this device only (`WeeklyGoalStore`).
    func setWeeklyGoal(_ goal: Int) {
        goalStore.setGoal(goal)
    }

    /// Rebuilds the week against the clock, for when "today" has moved on
    /// with no snapshot to say so.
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

    private func rebuildBadges(completedGames: [Game]? = nil) {
        let progress = BadgeProgress.all(for: HomeViewModel.badgeInputs(
            completedCount: completedGameCount,
            completedGames: completedGames ?? gameService.completedGames,
            userId: currentUserId,
            streak: participationStreak,
            squadStanding: squadStanding
        ))
        if progress != badges {
            badges = progress
        }
    }
}
