import SwiftUI

/// The Home tab: what you're committed to, then where the action is.
///
/// The app used to open on the map. The map answers "where can I hoop?" — a
/// question you only have once you've already decided to go out. It can't
/// answer "am I signed up for something tonight?", which is the more common
/// reason to open the app at all, so that answer is what this screen leads
/// with.
///
/// **The redesign is about which element says it.** The screen asked the
/// right question and then buried the answer: the largest type on it was a greeting carrying no information, and the run was
/// a 17pt line inside a box, under a 12pt label, below the stats card for
/// anyone who had stats. Now the run *is* the screen — the tip-off time set as
/// the hero numeral in a full-bleed band, the court under it, everything else
/// below a baseline.
///
/// Three things follow from that and are load-bearing rather than stylistic:
///
/// - **The band replaces the cards.** Five `cardChrome()` call sites became
///   none. What grouped by drawing edges now groups by layer — one region, one
///   hairline — which is also what survives Dynamic Type: at `.accessibility3`
///   the hero-to-caption size ratio falls from 3.4× to 2.3× (`Typography.swift`),
///   so a hierarchy carried only by point size is a third gone. Position is not.
/// - **Below the answer: tonight nearby, then your week, then your game**
///   (the Home redesign, 2026-11-11; the nearby courts moved to the top
///   2026-11-13). `ThisWeekCard` is the goal, the bar, the streak and a
///   Monday-to-Sunday strip that opens the month; `YourGameGrid` is four
///   numbers at once. The run counts are self-reported counters the owner's
///   client writes and they under-count by construction, so they never take
///   the hero's numeral tier — that is kept for the answer and for a squad's
///   record, which is a query over results two leaders confirmed.
/// - **Loading is not emptiness.** `hasLoaded` distinguishes "you have nothing
///   on" from "we haven't looked yet". Without it the empty state's call to
///   action flashed at people who were, in fact, signed up for something.
struct HomeTab: View {
    @StateObject private var viewModel: HomeViewModel
    @StateObject private var calendar: RunCalendarViewModel
    @ObservedObject private var friendService: FriendService
    @ObservedObject private var squadService: SquadService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// The month popup, presented on the month it opens at.
    @State private var calendarMonth: CalendarMonth?

    /// The badges sheet, presented with `sheet(item:)` like the house's other
    /// sheets.
    private struct BadgesRoute: Identifiable {
        let id = 0
    }

    @State private var badgesRoute: BadgesRoute?

    /// Handed up rather than handled here — switching tabs and presenting the
    /// inbox are the shell's jobs, and Home is the one screen that wants to
    /// send you somewhere else.
    let onOpenInbox: () -> Void
    let onOpenRuns: () -> Void
    let onOpenMap: (Court?) -> Void

    init(
        authService: AuthService,
        courtService: CourtService,
        locationService: LocationService,
        gameService: GameService,
        userProfileService: UserProfileService,
        friendService: FriendService,
        squadService: SquadService,
        seasonGameService: SeasonGameService,
        onOpenInbox: @escaping () -> Void,
        onOpenRuns: @escaping () -> Void,
        onOpenMap: @escaping (Court?) -> Void
    ) {
        self.friendService = friendService
        self.squadService = squadService
        self.onOpenInbox = onOpenInbox
        self.onOpenRuns = onOpenRuns
        self.onOpenMap = onOpenMap
        _viewModel = StateObject(wrappedValue: HomeViewModel(
            authService: authService,
            courtService: courtService,
            locationService: locationService,
            gameService: gameService,
            userProfileService: userProfileService,
            squadService: squadService,
            seasonGameService: seasonGameService
        ))
        _calendar = StateObject(wrappedValue: RunCalendarViewModel(
            gameService: gameService,
            seasonGameService: seasonGameService,
            squadService: squadService,
            userProfileService: userProfileService
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heroBand

                VStack(alignment: .leading, spacing: Spacing.section) {
                    if let message = viewModel.errorMessage {
                        ErrorBanner(message: message)
                    }

                    // What's on now comes first (2026-11-13, at the user's
                    // request): the courts with games today are why you open
                    // the app; the goal and the badges are about your history.
                    hotCourts

                    // Not until the games listener answers: "0 of 2" with
                    // an empty strip would be a claim about a week we
                    // haven't looked at yet. Until then, the cards' shapes
                    // (`HomeCardSkeleton`), so the page doesn't assemble
                    // itself in front of you — the band's rule, kept here.
                    if viewModel.hasLoaded {
                        ThisWeekCard(
                            week: viewModel.week,
                            goal: viewModel.weeklyGoal,
                            streak: viewModel.participationStreak,
                            onSetGoal: viewModel.setWeeklyGoal,
                            onOpenMonth: openMonth
                        )
                        .transition(.opacity)
                    } else {
                        HomeCardSkeleton(rows: [(0.28, 12), (0.5, 36), (1, 10), (1, 44)])
                            .transition(.opacity)
                    }

                    if !viewModel.yourGame.isEmpty {
                        yourGame
                            .transition(.opacity)
                    }

                    // With the week: both are claims about your history, and
                    // "First run, 1 more run to go" is the nudge a new
                    // account should see — but not before the listener has
                    // answered.
                    if viewModel.hasLoaded {
                        NextBadgeCard(progress: viewModel.badges) {
                            badgesRoute = BadgesRoute()
                        }
                        .transition(.opacity)
                    } else {
                        HomeCardSkeleton(rows: [(0.3, 12), (0.6, 44), (1, 8)])
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, Spacing.pageMargin)
                .padding(.top, Spacing.xxl)
                .padding(.bottom, Spacing.xxxl)
                // The skeletons cross-fade into the cards, and the grid fades
                // in when its numbers land, rather than everything cutting.
                .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: viewModel.hasLoaded)
                .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: viewModel.yourGame.isEmpty)
            }
        }
        .hooprStatusBarScrim()
        .background(Color.hooprBackground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { calendarPopup }
        .sheet(item: $badgesRoute) { _ in
            BadgesSheet(progress: viewModel.badges) { badgesRoute = nil }
        }
        // "Today" moves at midnight with no snapshot to say so; the strip
        // catches up when Home is next seen.
        .onAppear(perform: viewModel.refreshWeek)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { viewModel.refreshWeek() }
        }
    }

    // MARK: - The band

    /// The hero. Full-bleed, closed by a
    /// `hooprSeparatorStrong` baseline.
    ///
    /// **The app's own mark and colour open it** (2026-09-23, at the user's
    /// request — the home page wanted "some sort of design" and "maybe the
    /// hoopsRN logo"). The top row is the wordmark opposite the inbox button,
    /// in the row every tab already spends on that button, so it costs no
    /// height; the day label moves down to sit on the time it qualifies. The
    /// ground is the brand orange at the band's own luminance, rising from
    /// behind the mark (`HeroWash`, `hooprBrandWash`) — Login's colour, and the
    /// same move the squad bands make with a crest's — so every ratio on the
    /// band is the one `ThemeContrastTests` already holds.
    ///
    /// **The whole band opens Runs** (2026-09-24, at the user's request),
    /// wherever it's pressed — the inbox button excepted, which is a button of
    /// its own and takes the touch first. The arrow at the
    /// last row's trailing edge is what says so: it replaced a "Your runs ›" line
    /// that named the destination but only the words were a target.
    ///
    /// The band is *content*, not chrome, so it scrolls away with everything
    /// else rather than pinning.
    private var heroBand: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(alignment: .center, spacing: Spacing.sm) {
                HooprWordmark()

                Spacer(minLength: 0)

                InboxButton(
                    friendService: friendService,
                    squadService: squadService,
                    action: onOpenInbox
                )
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                // Not over "No run tonight", which says it already.
                if !isOpen {
                    Text(bandLabel)
                        .hooprType(.label)
                        .foregroundStyle(Color.hooprSecondaryText)
                }

                bandAnswer
            }
        }
        .padding(.horizontal, Spacing.pageMargin)
        // The inbox button's slot — the same point on every tab.
        .padding(.top, InboxButton.Slot.top)
        .padding(.bottom, Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        // After the padding, so the margins and the empty space between rows
        // take the press too, not only the text.
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenRuns)
        .background {
            ZStack {
                HeroWash(placement: .leading(.hooprBrandWash))
                HomeBandBall()
            }
            .clipped()
            .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.hooprSeparatorStrong)
                .frame(height: 1)
        }
    }

    private var isOpen: Bool {
        viewModel.hasLoaded && viewModel.nextRun == nil
    }

    /// The label above the answer. It names the *day* when there is a run,
    /// because that is the one thing the hero numeral can't say on its own.
    private var bandLabel: String {
        guard viewModel.hasLoaded else { return "Tonight" }
        return viewModel.nextRun == nil ? "Tonight" : viewModel.nextRunDayLabel
    }

    @ViewBuilder
    private var bandAnswer: some View {
        if !viewModel.hasLoaded {
            loadingAnswer
        } else if let listing = viewModel.nextRun {
            bookedAnswer(listing)
        } else {
            openAnswer
        }
    }

    // MARK: - The band's three states

    /// You're on a run. The time is the hero: the decision this screen
    /// supports is *when do I leave*, and the court answers *where* second.
    ///
    /// Everything under the time carries an icon (2026-09-22, at the user's
    /// request, for visibility): the court, the spots, the distance. An icon
    /// here is not decoration — it is what lets the line be scanned instead of
    /// read, which is the whole job of a screen glanced at on the way out.
    private func bookedAnswer(_ listing: LocalRunsViewModel.Listing) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(viewModel.nextRunTimeText)
                .hooprType(.numeral)
                .foregroundStyle(Color.hooprPrimaryText)
                .lineLimit(1)

            courtLine(listing)

            rowWithArrow {
                detailLine(for: listing)
            }
            .padding(.top, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // One element, read as one sentence, that opens Runs — what the
        // `Button` this replaced gave it. The band's own tap gesture is for
        // touch; VoiceOver needs an element that says what it does. The arrow
        // is hidden, so it stays out of the sentence.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double tap to open your runs")
        .accessibilityAction { onOpenRuns() }
    }

    /// Where. The glyph is a court rather than a pin: the line names *which
    /// court*, and a pin next to the distance below would say "location"
    /// twice. `CourtTitle` is shared with the map's court card, and owns the
    /// rule for when the glyph has to make room for a long name.
    private func courtLine(_ listing: LocalRunsViewModel.Listing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            CourtTitle(name: listing.courtName)
            Spacer(minLength: 0)
        }
    }

    /// Your standing on the run, the spots, the distance — on a line that
    /// wraps rather than truncates.
    ///
    /// **This is where the HOSTING pill sat off the line.** The row mixed a
    /// 20pt numeral with 13pt captions and a capsule, and an `HStack` centred
    /// the capsule against the tall numeral while the caption beside it sat on
    /// its baseline — so the pill read as floating slightly high. Now every
    /// fact is the same size, the numbers carry their weight through weight
    /// and colour instead of point size, and `FlowLayout` centres each item on
    /// its line — which also means that when the line wraps, it wraps only the
    /// item that has to move.
    private func detailLine(for listing: LocalRunsViewModel.Listing) -> some View {
        FlowLayout(spacing: Spacing.lg, lineSpacing: Spacing.sm) {
            if let status {
                // `.band`, not `.surface`: the band is lighter than a card in
                // dark mode, and at a card's 12% HOSTING measured 4.44:1 on it
                // (4.37 on the brand wash) — under AA since Phase 2b, when only
                // the card was asserted. The band's 8% clears
                // (`ThemeContrastTests.testTheHostingPillReadsOnHomesBand`).
                HooprBadge(status, on: .band)
                    // **Aligns the word, not the capsule** (2026-09-24, at the
                    // user's request). The pill's own padding put "HOSTING"
                    // 8pt in from the time, the court and the day label above
                    // it — and at 8% the capsule is too faint to read as the
                    // edge, so the word read as the indent. Pulling the frame
                    // in by that padding lets the capsule reach out past the
                    // margin and the text land on it, the way a tinted chip is
                    // set in a column of text. The gap to the next item is
                    // still measured from the capsule's trailing edge.
                    .padding(.leading, -Spacing.Pill.horizontal)
            }

            spotsItem(listing.game)

            if let meters = listing.distanceMeters {
                detailItem(
                    symbol: "location.fill",
                    value: Distance.valueText(meters),
                    unit: Distance.unit,
                    spoken: "\(Distance.text(meters)) away"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func spotsItem(_ game: Game) -> some View {
        if game.isFull {
            detailItem(symbol: "person.2.fill", value: "Full", unit: nil, spoken: "Full")
        } else {
            detailItem(
                symbol: "person.2.fill",
                value: "\(game.openSlots)",
                unit: game.openSlots == 1 ? "spot left" : "spots left",
                spoken: game.spotsText
            )
        }
    }

    /// One icon, one fact. The number is set in the primary colour at a
    /// heavier weight and the unit beside it in secondary — so it reads as a
    /// number (the redesign's P2, and what a blind review of the first build
    /// asked for) without the point-size jump that knocked the pill off the
    /// line.
    private func detailItem(symbol: String, value: String, unit: String?, spoken: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .hooprType(.body)
                .foregroundStyle(Color.hooprSecondaryText)

            if let unit {
                Text("\(Text(value).fontWeight(.semibold).foregroundStyle(Color.hooprPrimaryText)) \(unit)")
                    .hooprType(.body)
                    .foregroundStyle(Color.hooprSecondaryText)
            } else {
                Text(value)
                    .hooprType(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.hooprPrimaryText)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The band is a button, and this is what says so.
    ///
    /// **A blind reviewer shown only the screenshots could not find a primary
    /// action anywhere on Home** — the band navigates to Runs, but it drew no
    /// affordance at all, so the most-opened screen in the app read as a
    /// scoreboard you cannot act on. The screen's design requires one action
    /// in or under the band. It was a "Your runs ›" line until 2026-09-24, when the user
    /// replaced it with an arrow and made the whole band the target.
    ///
    /// Deliberately a cue rather than a filled button: the action is
    /// *navigation to a decision*, not the decision itself — join, leave and
    /// cancel belong on Runs, which is the rationale `UI_SHELL.md` records for
    /// this card being read-only, and a filled button here would promise the
    /// commitment rather than the trip.
    ///
    /// **Primary text, not white and not the accent** (the user asked for
    /// white, 2026-09-24). `hooprPrimaryText` *is* white in dark mode, where
    /// the band is #242426, and black in light mode, where the band is #F5F5F5
    /// and a literal white would be 1.1:1 — invisible. It is also asserted on
    /// the watermark ball this sits on the rim of (`ThemeContrastTests`,
    /// "court name over the ball").
    ///
    /// Hidden from VoiceOver: it is a picture of the action, and the action is
    /// on the element beside it (`bookedAnswer`).
    private var runsArrow: some View {
        Image(systemName: "arrow.right")
            .hooprFont(18, weight: .semibold, maximumSize: 24)
            .foregroundStyle(Color.hooprPrimaryText)
            .accessibilityHidden(true)
    }

    /// The band's last row, with the arrow at its trailing edge.
    ///
    /// In the row rather than laid over the corner, because the court title
    /// above it has no width to give: `CourtTitle` records a 3pt margin at
    /// `.accessibility3`, so nothing may narrow it. This row is the one that
    /// wraps freely — `FlowLayout` moves only the item that has to move.
    private func rowWithArrow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)

            runsArrow
        }
    }

    /// Nothing booked.
    ///
    /// **A quieter sibling of the booked state, not a louder one** (reworked
    /// 2026-09-22 at the user's request). It first set "Nothing on tonight" in
    /// the 40pt display tier over a full-width button, and a statement that
    /// size, in the band where a tip-off time normally sits, read as a
    /// headline about nothing. Now it has the booked state's own shape: the
    /// icon-and-title line the court name uses, at the same `title` size, and
    /// one line saying what to do, with the band's arrow at its far end. It is
    /// still the largest thing on the screen, which is what the answer should
    /// be.
    ///
    /// **No "Find a court" button since 2026-10-05** (the user's call). It
    /// opened the map with nothing selected, and "Tonight nearby" now draws a
    /// live map that does exactly that, a scroll's width below — two ways to
    /// the same place, one of them a filled button competing with the answer.
    /// So the whole band opens Runs, as it does with a run booked, and with
    /// nothing to press inside it the answer is one VoiceOver element that
    /// says so, as `bookedAnswer` is.
    private var openAnswer: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Image(systemName: "figure.basketball")
                    .hooprType(.headline)
                    .foregroundStyle(Color.hooprBrandAccent)
                    .accessibilityHidden(true)

                Text("No run tonight")
                    .hooprType(.title)
                    .foregroundStyle(Color.hooprPrimaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            rowWithArrow {
                Text("Join one nearby or start your own.")
                    .hooprType(.body)
                    .foregroundStyle(Color.hooprSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double tap to open your runs")
        .accessibilityAction { onOpenRuns() }
    }

    /// The listener hasn't answered yet. Two blocks at the hero's own
    /// proportions, so nothing moves when the answer lands — and the band
    /// keeps its height either way.
    private var loadingAnswer: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            placeholder(width: 180, height: 46)
            placeholder(width: 240, height: 30)
            rowWithArrow {
                placeholder(width: 140, height: 16)
            }
            .padding(.top, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Loading your next run")
    }

    private func placeholder(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.hooprHoverFill)
            .frame(width: width, height: height)
    }

    /// `RunStatus`'s ladder, the one `GameCard` and the map's card use.
    private var status: RunStatus? {
        RunStatus.of(
            isHost: viewModel.isHostingNextRun,
            isWaitlisted: viewModel.isWaitlistedOnNextRun,
            isFull: viewModel.nextRun?.game.isFull == true
        )
    }

    // MARK: - Below the baseline

    /// Where the action is. Rows on the page rather than rows in a card: the
    /// list is already one group, and a box around it grouped nothing a
    /// heading didn't.
    ///
    /// **With nothing on anywhere, a map of the courts around you** —
    /// `TonightNearbyPreview`, which opens the map with nothing selected — the
    /// band's "Find a court" button did that until the preview replaced it.
    /// Which of the four states shows is
    /// `HomeViewModel.nearbySection`; a failed listener is never the empty
    /// state. A change of state cross-fades rather than cuts — games arriving
    /// while the preview is up replace it in place.
    @ViewBuilder
    private var hotCourts: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Tonight nearby")
                .hooprType(.label)
                .foregroundStyle(Color.hooprSecondaryText)
                .accessibilityAddTraits(.isHeader)

            Group {
                switch viewModel.nearbySection {
                case .loading:
                    Text("Checking what's on…")
                        .hooprType(.body)
                        .foregroundStyle(Color.hooprSecondaryText)
                case .unavailable:
                    Text("Couldn't check what's on.")
                        .hooprType(.body)
                        .foregroundStyle(Color.hooprSecondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                case .preview:
                    TonightNearbyPreview(
                        courts: viewModel.nearestCourts,
                        origin: viewModel.previewOrigin
                    ) {
                        onOpenMap(nil)
                    }
                case .list:
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.hotCourts.enumerated()), id: \.element.id) { index, hot in
                            if index > 0 {
                                Divider()
                                    .overlay(Color.hooprBorder)
                            }

                            hotCourtRow(hot)
                        }
                    }
                }
            }
            .transition(.opacity)
        }
        .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: viewModel.nearbySection)
    }

    private func hotCourtRow(_ hot: HomeViewModel.HotCourt) -> some View {
        Button {
            onOpenMap(hot.court)
        } label: {
            HStack(spacing: Spacing.md) {
                // The same scale the map pins use, so a court's colour means
                // the same thing on both screens.
                Circle()
                    .fill(CourtHeat.color(forGameCount: hot.gameCount))
                    .frame(width: 10, height: 10)
                    // A busy court glows, as its pin does on the map. The
                    // background, so the halo swells past the dot without
                    // pushing the name: at its peak it reaches 7pt beyond the
                    // dot, and the name starts 12pt away.
                    .background {
                        if CourtHeat.glows(forGameCount: hot.gameCount) {
                            CourtGlowHalo()
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(hot.court.displayName)
                        .hooprType(.subhead)
                        .foregroundStyle(Color.hooprPrimaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(hot.court.city)
                        .hooprType(.caption)
                        .foregroundStyle(Color.hooprSecondaryText)
                }

                Spacer(minLength: Spacing.sm)

                // A count is content, not a caption — so it is set as one.
                // `gameCountText` still ceilings at "4+", because a row must
                // not promise a distinction the map pin can't draw.
                // The unit stays attached. The first build set a bare "1"
                // under no column header, so nothing on the screen said
                // whether it counted runs, players or miles — the number was
                // promoted and its meaning dropped on the way.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(gameCountText(hot.gameCount))
                        .hooprType(.headline)
                        .monospacedDigit()
                        .foregroundStyle(Color.hooprPrimaryText)

                    Text("today")
                        .hooprType(.caption)
                        .foregroundStyle(Color.hooprSecondaryText)
                }
            }
            .padding(.vertical, Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(hot.court.displayName), \(hot.court.city), \(gameCountText(hot.gameCount)) today")
    }

    /// Runs, courts, hosted and your squad's record, all at once, under the
    /// same kind of label as the hot list (the Home redesign, 2026-11-11 — it
    /// replaced the rotating scoreboard and the month tile beside it). Hidden
    /// with no completed run and no squad (`HomeViewModel.yourGame`).
    private var yourGame: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Your game")
                .hooprType(.label)
                .foregroundStyle(Color.hooprSecondaryText)
                .accessibilityAddTraits(.isHeader)

            YourGameGrid(stats: viewModel.yourGame)
        }
    }

    /// The week strip's way into the month popup.
    private func openMonth() {
        withAnimation(Motion.animation(.snap, reduceMotion: reduceMotion)) {
            calendarMonth = calendar.open()
        }
    }

    /// The month, as one box over a dimmed Home (the user's call: smaller than
    /// a slide-up sheet, with an X). The backdrop closes it too.
    ///
    /// Two insertions, not one, so each takes its own transition: the backdrop
    /// fades, the card settles in on `Motion.present`.
    private var calendarPopup: some View {
        ZStack {
            if calendarMonth != nil {
                Color.hooprBackdrop
                    .ignoresSafeArea()
                    .onTapGesture(perform: closeCalendar)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }

            if calendarMonth != nil {
                RunCalendarPopup(
                    page: calendar.page,
                    onPage: calendar.showMonth(offset:),
                    onRetry: calendar.retry,
                    onClose: closeCalendar
                )
                .transition(Motion.present(reduceMotion: reduceMotion))
            }
        }
    }

    private func closeCalendar() {
        withAnimation(Motion.animation(.snap, reduceMotion: reduceMotion)) {
            calendarMonth = nil
        }
    }

    /// Caps at the same ceiling the heat ramp does — the colour runs out of
    /// luma past four, so a row that said "7" would claim a distinction the
    /// pin beside it can't draw.
    private func gameCountText(_ count: Int) -> String {
        count > CourtHeat.maxTier ? "\(CourtHeat.maxTier)+" : "\(count)"
    }
}

/// What the Home band's hero has to survive, and the measurement that proves
/// it does.
///
/// **This exists because a two-line cap looked fine and wasn't.** The court
/// name is the band's second line, set in the `title` role — 28pt, which
/// `UIFontMetrics` takes to 47pt at `.accessibility3`. At that size the page's
/// 362pt of content width holds about thirteen characters a line, and five
/// courts in the bundled dataset need **three or four lines**; the longest,
/// "Saint Thomas More Academy High School Campus", needs four. A
/// `.lineLimit(2)` truncated every one of them — invisibly, because the court
/// the screenshots happened to show was short enough to fit.
///
/// So the cap is `nil` and `HomeHeroMetricsTests` measures **every court in
/// the shipped dataset** against it. The band is the top of a scroll view; it
/// can grow. Clipping the screen's own answer is the one thing it must not do:
/// reflow, don't clip.
///
/// The same shape as the retired `ResultPillMetrics`: the number the layout depends on
/// lives beside the view that draws it, and a test asks whether it still
/// holds.
nonisolated enum HomeHeroMetrics {
    /// iPhone 17's 402pt width, less `Spacing.pageMargin` on each side. The
    /// device the evidence is captured on; a narrower phone would need more
    /// lines, not fewer, which is the direction `nil` already covers.
    static let contentWidth: CGFloat = 402 - (Spacing.pageMargin * 2)

    /// **Deliberately `nil`.** See above — any finite cap truncates a real
    /// court at `.accessibility3`.
    static let courtNameLineLimit: Int? = nil

    /// How many lines `text` needs in `role` at `category`, in `width`.
    ///
    /// Measured with the same `UIFont` the modifier resolves to, so this can't
    /// drift from what the screen actually draws.
    static func lineCount(
        of text: String,
        role: HooprTextRole,
        width: CGFloat = contentWidth,
        at category: UIContentSizeCategory
    ) -> Int {
        let size = HooprFontMetrics.scaledSize(role.size, maximumSize: role.maximumSize, at: category)
        let font = UIFont.systemFont(ofSize: size, weight: role.uiFontWeight)
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return max(1, Int((box.height / font.lineHeight).rounded()))
    }
}

/// A card's shape while its numbers are on their way: the card chrome around
/// rows of `hooprHoverFill` blocks at the proportions of what will replace it
/// — the band's placeholder rule, for the cards under it. Each row is a
/// fraction of the width and a height in points. Nothing moves; it is a still
/// stand-in, and VoiceOver hears one "Loading" for it.
struct HomeCardSkeleton: View {
    let rows: [(width: CGFloat, height: CGFloat)]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.hooprHoverFill)
                        .frame(width: proxy.size.width * row.width)
                }
                .frame(height: row.height)
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

/// The app icon's basketball, enlarged and half off the band's trailing edge —
/// the ball on its way off the page (the user's design, 2026-09-23). Two
/// thirds of the band's width across, centred on its right edge, so the
/// visible half fills the band's right third; the inbox button sits over it.
///
/// **Drawn at a pressed row's lightness** (`hooprBrandWatermark`): a notch off
/// the band in the orange's hue, so it reads as a shape without taking a
/// contrast ratio from anything that runs across it — the detail line, a long
/// court name, the inbox button. `ThemeContrastTests` holds each of those on
/// its colour. The seams are the symbol's own knockouts, so the band shows
/// through them.
///
/// Decorative: hidden from VoiceOver, and it never takes a touch.
struct HomeBandBall: View {
    /// Tilted a little, so the seams read as a ball in motion rather than a
    /// badge set square.
    private static let tilt: Angle = .degrees(-20)

    var body: some View {
        GeometryReader { proxy in
            let diameter = proxy.size.width * 2 / 3

            Image(systemName: "basketball.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Color.hooprBrandWatermark)
                .rotationEffect(Self.tilt)
                .frame(width: diameter, height: diameter)
                // Centred on the trailing edge, and high enough that the
                // inbox button sits on the ball rather than on its rim —
                // measured on the device, where 58% put the rim through it.
                .position(x: proxy.size.width, y: proxy.size.height * 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
