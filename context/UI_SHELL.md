# hoopsRN — UI Shell

**Scope:** `hoopr/Views/RootView.swift`, `hoopr/Views/MainTabView.swift`,
`hoopr/Views/LoginView.swift`, `hoopr/Views/Profile/`, `hoopr/Views/Games/`,
`hoopr/Views/Tabs/LocalRunsTab.swift`, `hoopr/Views/Tabs/HomeTab.swift`,
`hoopr/Views/Tabs/TonightNearbyPreview.swift`,
`hoopr/Views/Tabs/GoalCard.swift`,
`hoopr/Views/Tabs/ThisWeekCard.swift`, `hoopr/Views/Tabs/YourGameGrid.swift`,
`hoopr/Views/Tabs/NextBadgeCard.swift`, `hoopr/Views/Tabs/BadgesSheet.swift`,
`hoopr/Views/Tabs/RunCalendarPopup.swift`,
`hoopr/ViewModels/HomeViewModel.swift`, `hoopr/ViewModels/GoalsViewModel.swift`,
`hoopr/ViewModels/RunCalendarViewModel.swift`, `hoopr/Views/Friends/`,
`hoopr/Views/Components/ErrorBanner.swift`,
`hoopr/Views/Components/InboxButton.swift`,
`hoopr/Views/Components/HooprSearchField.swift`,
`hoopr/Views/Components/CardChrome.swift`,
`hoopr/Views/Components/GlassChip.swift`,
`hoopr/Views/Components/ScoreboardHousing.swift`, `hoopr/Views/Seasons/`,
`hoopr/Support/Theme.swift`,
`hoopr/Support/Typography.swift`, `hoopr/Support/AppearancePreference.swift`,
`hoopr/Support/Glass.swift`, `hoopr/Support/Spacing.swift`
**Verified:** 2026-10-08 @ 976d2cf

Navigation structure and the visual conventions every screen follows. Read this
before adding a screen, changing how one is presented, or picking a colour or a
font size.

---

## Navigation

The shell is a native `TabView` with a bottom tab bar. `RootView` above it is
still conditional rendering.

```
RootView                    switches on RootViewModel.destination
├── .launching → LaunchScreen
├── .login     → LoginView
└── .main      → MainTabView
                 ├── TabView (bottom bar) — Home · Map · Runs · Seasons · Profile
                 │   └── Profile tab → ProfileView
                 │       ├── top bar: handle-on-scroll · inbox
                 │       ├── Profile pane  (identity + field rows)
                 │       ├── Goals pane    (This week card + Next badge card)
                 │       └── Friends pane  (search + friends list)
                 ├── .sheet(item:) InboxSheet   ← every tab's InboxButton,
                 │                                any tapped notification
                 └── .sheet(item:) InviteJoinSheet ← an opened invite link
                                                     (hooprApp .onOpenURL →
                                                     InviteRouter)
```

`.launching` exists so the login screen never flashes at a user whose cached
session is about to restore — `RootViewModel` holds there until
`AuthService.hasLoadedInitialState` is true. The three cases crossfade with a
0.2s `.easeInOut` keyed on `destination`.

**Profile is the fifth tab** (2026-09-25, at the user's request). It used to
replace `MainTabView` entirely — a `showProfile` flag swapped the shell's body,
and `ProfileView` carried its own back button — reached through a person glyph
in every tab's top-right corner. That corner went to the inbox (`InboxButton`,
below) and the profile moved into the bar, where it keeps its scroll position
and pane across switches like any other tab. There is no back button: the tab
bar is the way out. `ProfileView` takes an `onOpenInbox` closure instead.

**The inbox is one sheet, presented by `MainTabView`** over whichever tab is
showing (`sheet(item:)` on an `InboxRoute`). Two things open it: the
`InboxButton` on every tab (Profile included), and **any tapped
notification** (Home's friend-request row did too, until 2026-11-11) — see `NotificationService` in `ARCHITECTURE.md`,
including the stacked presentation used when a notification lands while some
other sheet is up. `InboxSheet` builds its own `FriendsViewModel`,
`SquadViewModel` and `InboxMatchesViewModel` per presentation; it used to
borrow the profile's, back when the profile was the only way in.

**An invite link is the other route in from outside the app, and it is
presented the same way** (2026-10-08): `hooprApp`'s `.onOpenURL` hands the URL
to `InviteRouter`, which holds the request; `MainTabView` consumes it on
appearance (so a link that launched the app, or landed on the login screen, is
shown the moment the signed-in shell exists) and presents `InviteJoinSheet` —
through its own `sheet(item:)` when nothing is up, stacked over whatever sheet
*is* up otherwise, and replacing an invite already showing. The stacking is
`ModalStack.present(_:over:)`, shared with the notification route, which also
handles an alert on top (dismissed, since it can't present).

Edit flows *within* the profile are `.sheet(item:)` bound to
`ProfileViewModel.editingField`, so adding an editable field means adding an
`EditableField` case and a branch in `editSheet(for:)` — not a new screen.

Two edits sit **outside** that enum, each with its own `@State` + `.sheet(isPresented:)`:
appearance (device-local, never touches Firestore) and the password reset (a
Firebase Auth action, not a document write). Neither shares `editingField`'s
in-flight or failure handling, and the password reset carries its own
`isSendingPasswordReset` / `didSendPasswordReset` / `passwordResetError` for
that reason — routing its error through `errorMessage` would also print it in
the screen's bottom bar, which only hides itself while an `editingField` sheet
is up.

## `MainTabView`

A native `TabView` with five `Tab` items — **Home** (`house.fill`), **Map**
(`map.fill`), **Runs** (`calendar`), **Seasons** (`trophy.fill`), **Profile**
(`person.crop.circle.fill`) — selected through a private `Screen` enum. Named `Screen` and not `Tab` because
`SwiftUI.Tab` is the builder it uses.

**Five tabs, and every label was measured.** `TabBarLabelTests` renders all
five at `.accessibility3` and asserts "Seasons" is the widest and still fits its
share of a 320pt bar — 64pt with five tabs, where it had 80pt with four. That
is what settled "Seasons" over the shorter "Squad", and what cleared Profile to
join. The measurement turned up something worth keeping: `UITabBar` **clamps
its own content size category**, so at accessibility sizes the labels render at
~10pt and the system offers the large-content-viewer HUD instead of growing
them. That clamp is UIKit's, not ours, so the test asserts the outcome rather
than the clamp. A sixth tab, or a longer label, fails there instead of on
somebody's phone.

**This replaced a hand-rolled floating glass header on 2026-08-26**, and the
reasons are worth keeping because they are the argument against rebuilding one:

- The old header was pinned to `geo.size.height * 0.14`. Its pills were ~40pt
  tall against Apple's 44pt floor, and both the greeting and the pill labels
  carried `minimumScaleFactor` — type shrinking to fit a fixed bar, which the
  app no longer does anywhere.
- It needed `.contentShape(Rectangle())` on a clear fill purely so taps stopped
  falling through to MapKit. A system tab bar is hit-tested by the system.
- It needed a `\.floatingHeaderHeight` environment key to tell `MapTab` how far
  to inset its chrome. That key is gone.

**Tab state is the system's now.** The old shell kept `MapTab` permanently
mounted behind `.opacity` + `.allowsHitTesting` to preserve map region and
sheet state across switches. `TabView` retains tab content after first
appearance, so that hack is gone and the behaviour is unchanged.

**Selected tabs take `hooprBrandAccent` via `.tint`; unselected stay in the
system grey.** `.tint` colours the selected item's glyph *and* its ~10pt label,
so the brand is drawn as a **foreground** on a near-white glass ground — which
the filled `hooprOrange` fails as (3.17:1 on white). That was the AA gap
`GAPS.md` used to track, with the tab bar as its most prominent instance: in
light mode the selected label read *lighter* than the unselected ones, inverting
the hierarchy it exists to signal. **It closed on 2026-09-21** when the tint
moved to `hooprBrandAccent` (`#B8400F`, 5.56:1 on white); dark is unchanged,
because there the accent *is* `hooprOrange`.

**iOS 26 adjusts a tint before it paints it**, so the number to trust is the
rendered one, not the nominal one. Sampled from the live app, `hooprOrange`
rendered as `#E55E27` on the `#EDEDED` selection pill in light mode — **3.01:1**,
the real figure; the "roughly 2.55:1" this paragraph used to quote was the
nominal value for an orange since retuned — and as `#FF8F6A` on `#3A3A3A` in
dark (5.09:1). With the accent, the **live app measures 5.32:1 in light**
(`#AF3706` on `#EDEDED`) and 4.98:1 in dark, sampled from screenshots.
`ThemeContrastTests.testTabBarSelectionClearsAA` asserts the nominal value on the
grounds this code controls; the rendered figure has to be re-measured from a
screenshot whenever the tint changes.

**The bar itself is opaque, not the system's default floating glass** — set
in `MainTabView.configureTabBarAppearance()` via `UITabBarAppearance`
(`configureWithOpaqueBackground()`, `backgroundColor = hooprFill`,
`selectionIndicatorTintColor = hooprHoverFill`), applied to
`UITabBar.appearance()` in `init()` since SwiftUI's `TabView` still bridges to
`UITabBarController` on iPhone. `.toolbarBackground(Color.hooprFill, for:
.tabBar)` / `.toolbarBackgroundVisibility(.visible, for: .tabBar)` sit
alongside it as the SwiftUI-native path to the same result. `hooprFill` (the
existing "filled but unemphasised region" role) is what gives the bar its own
presence against whatever's behind it — translucent chrome was reading as no
bar at all — and `hooprHoverFill` behind the selected item is the same
"selected without being loud" role a pressed row already uses. Added
2026-09-22.

**The inbox button appears on all five tabs, in one place.** It is a shared
`InboxButton` component (`Views/Components/`) — a tray, not a bell: the app
has no push infrastructure to make a bell honest — with one appearance and one
position, `InboxButton.Slot`: the 44pt frame 12pt below the safe area with its
trailing edge on the page margin, so switching tabs never moves it. The
profile's top bar pads to the same slot. It took the profile button's place on
2026-09-25; the slot and its constants are that button's (2026-09-22; before,
Seasons and the map each placed it a few points off Home).

It owns the badge rule: a `hooprRed` count (`HooprCountBadge`, capped at "9+")
of **incoming friend requests plus incoming squad invites** — the two inbox
sections asking for an answer — read from `FriendService` and `SquadService`
directly, so it stays live on every tab without any screen's view model being
alive. The tray bounces once when the count rises. The profile's old tray
counted friend requests only, and disagreed with the profile button's dot
whenever a squad invite was the only thing waiting; `InboxButtonTests` pins
the sum.

Each tab names itself in its band's `label` row, beside `InboxButton` in its
shared `Slot` — "Tonight", "Runs", "This season". **The Map is the exception**
(2026-10-10): its band is one row, the search field beside the inbox in the
same `Slot`, because there the header's height comes straight out of the map —
see `MAP_LAYER.md` § Map chrome. (Home's `"Let's hoop
<name>."` greeting, which shrank to fit with `minimumScaleFactor`, was removed
in the UI revamp, assumption A2; **no text in the app shrinks to fit any more**
— the last three `minimumScaleFactor` calls went on 2026-09-23.)

`courtToShowOnMap` is a `@State Court?` handed to `MapTab` as a binding. Home's
hot-court rows write to it and switch tabs; `MapTab` consumes it and writes back
`nil`, so the same court can be sent twice.
## `HomeTab`

The launch tab, added 2026-08-26. The app used to open on the map, which answers
"where can I hoop?" — a question you only have once you've decided to go out. It
can't answer "am I signed up for something tonight?", which is the more common
reason to open the app, so that is what this screen leads with.

**One band, then three rows of opportunity** (UI revamp, 2026-09-22 → 24).

**The band is the answer.** Full-bleed, closed by a `hooprSeparatorStrong`
baseline, and scrolled away with the page rather than pinned:

- **Top row:** the app's mark (`HooprWordmark` — the icon's basketball beside
  "hoopsRN") opposite the inbox button, in the row every tab gives that
  button, so the mark costs no height.
- **With a run booked:** the day label ("Tonight", "Tomorrow", the weekday)
  over the tip-off time as the screen's numeral, the court (`CourtTitle`, which
  wraps and never truncates), then a detail line — your standing as a
  `RunStatus` badge on the band's 8% wash, spots left, distance — with a
  chevron at its trailing end (an arrow until 2026-11-27; every Home card that
  goes somewhere now ends in the same `chevron.right`).
- **With nothing booked:** "No run tonight" over "Join one or start your
  own.", with the same chevron at that line's end. **No button** since 2026-10-05 (the
  user's call): "Find a court" opened the map with nothing selected, which the
  "Tonight nearby" map preview below now does, and a filled button in the band
  competed with the answer. The band is shorter for it than its loading
  placeholder, which keeps the booked answer's proportions, so with nothing
  booked it shrinks once when the listener answers.
- **The whole band opens Runs** (the user's call, 2026-09-24), wherever it is
  pressed — the inbox button excepted, which keeps its own destination. The
  chevron is the cue; it replaced a "Your runs ›" line whose words were the only
  target. In both states the answer is also one VoiceOver element that opens
  Runs.
- **Ground:** the brand orange at the band's own luminance rising from the
  leading edge (`HeroWash`, `hooprBrandWash`), and the app icon's basketball two
  thirds of the band wide, half off the trailing edge and tilted
  (`HomeBandBall`, in `hooprBrandWatermark`). Everything that can cross the ball
  is asserted on it; the HOSTING badge can't reach it.
- **Loading is not emptiness.** Until `hasLoaded`, the band draws placeholder
  blocks at the answer's proportions — never "No run tonight" to someone who
  has one.

**Why Home draws its own answer rather than a `GameCard`:** the card carries
join, leave, cancel and the invite link, which are decisions that belong on
Runs. Home's answer is read-only and navigates there. It reuses
`LocalRunsViewModel.Listing` for the court join and distance, and `RunStatus`
for the badge, so a run reads the same on both screens.

Below the band, in order (the Home redesign, 2026-11-11 — built from the
"Proposed Home screen" canvas; it replaced "Your stats" and the friend-request
row). **Tonight nearby comes first** (2026-11-13, at the user's request): what's
on now outranks the goal and the badges, which are about your history.

- **Tonight nearby** — the three courts with the most games today, each dotted
  with `CourtHeat.color(forGameCount:)` so a court's colour means the same thing
  here as on the map. Tapping one opens the map with that court selected.
  **With nothing on anywhere, a map preview** (below) instead.
- **It doesn't repeat the band** (design critique, 2026-10-09). With a run
  booked *today*, the court whose only run today is that one is left out — the
  band already says it — and the next busiest court takes its row
  (`HomeViewModel.excludingBookedCourt`). A booked court with other runs today
  stays, and a booked run on another day drops nothing. **If the booked court
  was the whole list, the list stays as it was**: emptied, the section would
  switch to the preview, "No runs yet", beside a band saying you're
  playing tonight. The live account on 2026-10-09 was exactly that case, so it
  still shows its one row.
- **Goals** — under a "Goals" heading drawn outside the card like the other
  two sections' (one `HomeTab.sectionHeading`), `GoalCard` (`Views/Tabs/`,
  2026-11-27), shown once the games
  listener has answered; until then a `HomeCardSkeleton` at its shape, which
  cross-fades into it (the band's "loading is not emptiness", kept for the
  cards). See "The goal card" below.
- **Your game** — `YourGameGrid`, four numbers at once. Hidden with no
  completed run and no squad.
- **No friend-request row.** It was removed with the redesign; the inbox
  button's red count (unchanged, on every tab) is what says a request is
  waiting.
- **No badge card, no week strip** (2026-11-27). `ThisWeekCard` and
  `NextBadgeCard` moved, unchanged, to the Profile tab's Goals pane, with the
  month popup and `BadgesSheet`; their sections below still describe them.

**The goal card** (2026-11-27, at the user's request — `ThisWeekCard` "just
did not flow": a goal menu, a headline, a segmented bar, counts, a streak and
a day strip, in one card). **One line and a bar** since the cleanup the same
day — the heading moved out of the card (it had been an orange "Goals" beside
an orange "See my goals ›"), and the line stopped saying the goal twice:

- **"1 of 2 runs this week"** (headline; the count primary, the rest
  secondary — `GoalCard.progressText`) with a secondary-colour chevron
  opposite, over one continuous `hooprBrandAccent` bar on a `hooprFill` track, filled to
  `GoalCard.fraction` (done ÷ goal, clamped to 0…1, empty at zero rather
  than a sliver). A met goal gets a check before the line. The bar is
  decoration — the numbers say it — so it's hidden from VoiceOver; it fills
  in once on appear, a still frame under Reduce Motion.

**The whole card is one button** into the Goals pane: `HomeTab.onOpenGoals`
hands up to `MainTabView`, which sets its `profilePane` to `.goals` and
switches to the Profile tab. VoiceOver hears one element, "Goals. 2 runs this
week, 1 of 2 done" (", goal met" when it is), hint "Opens your goals". Both
rows drop their trailing half under the leading one at the accessibility
sizes rather than breaking a word — the line wraps, the chevron holds. The goal is set only on
the Goals pane; the card reads it. `GoalCardTests` pins the words, the
fraction and the shared store.

**One `WeeklyGoalStore` for the app.** `MainTabView` owns it (`@StateObject`)
and hands it to `HomeTab` (→ `HomeViewModel`) and `ProfileView`
(→ `GoalsViewModel`). Two stores over the same `UserDefaults` key wouldn't
hear each other: a goal set on Profile wouldn't reach Home's card until
relaunch.

**The empty "Tonight nearby" is a live map, not a sentence** (2026-10-05).
`TonightNearbyPreview` (`Views/Tabs/`) replaced "Nothing scheduled anywhere
today. Be the first.", which left everything under the band an empty page. It
is one card and one button — the whole card opens the map with nothing
selected, which the band's "Find a court" button did until this replaced it —
and one VoiceOver element (hint "Opens the map.").

- **The map** is a SwiftUI `Map` of the nearest
  `HomeViewModel.previewCourtLimit` (5) courts — `nearestCourts(to:in:limit:)`,
  pure, sorted by `Distance.between` with `rankHotCourts`' `displayName`
  tie-break — centred on the same origin every distance reads (the Durham
  fallback with no fix; Home never prompts). **Not `hotCourts`**, which ranks
  the whole dataset by busyness, not nearness. `NearbyPreviewFraming` holds
  the frame between 1.5km and 30km: outside the dataset's cities the nearest
  court can be a state away, and a frame of the coastline says nothing about
  "nearby". The main map's muted, flat, POI-free basemap; no interaction, no
  hit testing. Its bottom safe area is the scrim's height, so MapKit centres
  the courts in the part you can see and keeps the logo and legal link above
  the scrim rather than behind it — visible, though not tappable here; they
  are on the Map tab the card opens.
- **The dots are `CourtHeat`'s no-runs tier** — the colour the same courts have
  on the map you land on — with a "you are here" puck in the text colours (not
  the system's blue dot, which would claim a fix the fallback doesn't have).
  The three Long Meadow Park courts share a spot, so Durham's five draw as
  three dots.
- **The two nearest courts, by name, under the map** (2026-11-27 cleanup —
  they replaced skeleton "ghost" rows, which beside the empty-state copy read
  as a card still loading). The hot-court row's shape: the no-runs dot, name
  over city, and the **distance** where a count would be — never a number of
  runs, so nothing reads as a run that isn't on. A scrim of the card's surface
  fades the map into them; they and the copy sit on the plain surface, so
  every pairing is already asserted and nothing is drawn on map tiles.
- **One line of copy:** "No runs yet" opposite an accent "Open map ›". It was
  "Nothing on nearby yet / Open the map to find a court and start a run.",
  which repeated the band's "No run tonight" two inches above it. VoiceOver
  hears one element: "No runs nearby yet", then each listed court and its
  distance (`TonightNearbyPreview.spokenSummary`).
- **It moves, ambiently** — see Motion below: the map wanders on
  `Motion.Drift` and the dots ping on `Motion.Glow`'s clock in their own
  colour, not `CourtGlowHalo`'s, which means "busy".
- **Which state shows is `HomeViewModel.nearbySection`**: loading, the list,
  the preview — or, with the games listener failed or recovering and no list
  already on screen, "Couldn't check what's on." An empty list then means
  "couldn't look", and the preview would say "nothing's on". A change of state
  cross-fades (`Motion.animation(.swap, …)`), so games arriving replace the
  preview in place.

**It reads nothing new.** Every value comes off listeners the app already keeps
open: `GameService`'s three arrays, `CourtService.courts`, the profile
snapshot, and the squad and season-game listeners (`HomeViewModel` stopped
reading `FriendService` with the request row, 2026-11-11; `HomeTab` still
hands it to the inbox button). The hot list calls
`MapViewModel.gameCountsByCourt(queued:published:)` directly — it is
`nonisolated static` and pure, so Home shares the map's counting rule instead of
restating it. No extra Firestore read, no rules change. **A busy court's dot
glows** (`CourtGlowHalo`, Phase 5), from the same threshold and on the same
curve as its map pin — see `MAP_LAYER.md` § `CourtHeat`.

**This week and Your game** (2026-11-11, the user's calls on the canvas's open
decisions):

- **The card's rows, in order:** "This week" opposite a goal menu ("Goal 2 a
  week ›", one to seven); "1 of 2 runs done" on one line (the unit drops under
  the number only at the accessibility sizes, `ViewThatFits`); a bar of one
  segment per run of the goal — done filled, booked ringed and striped, the
  rest an empty `hooprFill` track, never growing past the goal; "1 done · 1
  booked" (or "nothing booked") opposite the flame and "4-week streak" (absent
  at 0; the streak drops under the counts where both don't fit on a line —
  `ViewThatFits` — since at `.accessibility3` the counts were breaking a word
  a line beside it); and a Monday-to-Sunday strip — a done day filled `hooprOrange` with
  `hooprOnBrand` digits, a booked day ringed in `hooprBrandAccent`, today bold
  and underlined. **The strip is one button that opens the month popup**
  (the tile that used to open it is gone); VoiceOver hears only the days with
  something on, and today.
- **The week is local, by scheduled day** (decision 4, `WeekProgress`):
  `Calendar.current` with Monday forced first, so 11:30 PM Sunday is this
  week's Sunday. Done = `completedGames` scheduled this week; booked =
  `queuedGames` this week that are `isVisible(at:)` and not already done. A run
  nobody marked complete stops being booked when it ages out and never becomes
  done. **Deliberately not the streak's calendar** (UTC ISO weeks by
  `completedAt`), which must agree across devices — the two can disagree about
  a run late on a Sunday. `HomeTab` rebuilds the week on appear and on return
  to the foreground, since midnight moves "today" with no snapshot.
- **The goal is device-only** (decision 5, `WeeklyGoalStore`, `UserDefaults`
  key `weeklyRunGoal`, default 2, clamped 1–7). No profile field, no write, no
  rules change.
- **Your game is a static grid** (decision 1) on the scoreboard's screen
  (`ScoreboardHousing`): Runs (the profile's lifetime count, "all time"
  under it — the label already says "runs", 2026-11-27), Courts (distinct
  courts in `completedGames`, with "N nearby to try" — unplayed dataset courts
  within 5 mi of `homeLocation`), Hosted (`completedGames` you host, also "all time"; VoiceOver keeps the
  full "5 runs you hosted"), Squad
  (the confirmed record at the numeral tier, the crest once loaded; "—" and
  "No squad yet" without one). Two columns, one from `.xxLarge`. With no
  completed run, a loaded squad record shows alone; with neither, hidden.
  Courts and Hosted read the capped `completedGames` snapshot (500).
- **Decision 3 (any rostered player can complete a run) is not built.** Only
  the host's "Mark complete" writes `completed`, so done days, the streak and
  the counts still reflect what hosts recorded (`gaps/GAMES.md`).

**Badges** (2026-11-11, the canvas's "WIP · later" card, built the same day):

- **Derived, never stored** (`Models/Badge.swift`). Thirteen starter badges on
  five ladders — runs (First run 1, Regular 10, Veteran 25, Century 100),
  courts (Explorer 3, Court hopper 10, Cartographer 25), hosted (Host 1,
  Commissioner 10), streak (On a roll 4, Unbroken 12), squad wins (First W 1,
  Dynasty 10). The inputs are `HomeViewModel.badgeInputs`: the profile's
  count and streak, `RunTally` off `completedGames` (distinct courts, runs you
  host — the same tally "Your game" reads), and the squad's confirmed wins (0
  until its results load; a badge is never shown as lost). Adding a badge is
  one line in `Badge.all`; `BadgeTests` holds every ladder ascending with
  unique ids and a low first step.
- **"Next" is the unearned badge you're furthest along** by fraction, then
  the one with fewest to go, then catalog order (`BadgeProgress.next`). A new
  account's is "First run, 1 more run to go" — the card is the nudge. With
  every badge earned the header reads "Badges" and the body says so.
- **The card:** "Next badge" opposite "All badges ›"; the badge as a
  `BadgeMedallion` (its symbol in the accent on a `hooprBrandWash` disc — the
  one picture of a badge, shared with the sheet, where an unearned one is a
  secondary glyph on `hooprFill`), its name and "6 more courts to go" over a
  `BadgeTrack` filled to the fraction (empty at zero, never a sliver); then the
  earned badges as check-and-name capsules in a `FlowLayout` (none when none
  is earned). The sheet (`BadgesSheet`,
  `sheet(item:)` from `HomeTab`) lists the whole catalog under "4 of 13
  earned": an earned row lit with a check, an unearned one with "4 of 10
  courts" and a track. Read-only; Done closes it.
- **Motion and touch** (the launch polish, 2026-11-11): the week bar's
  filled segments grow in from the leading edge a beat apart, and the badge
  track fills to where you are, once, on appear — still frames under Reduce
  Motion (`Motion.animation(.move, …)`). Changing the goal ticks
  (`.sensoryFeedback(.selection)`); a badge crossing the line while Home is
  up taps `.success`, never on the first draw. Nothing else celebrates a new
  badge — no confetti, no "seen" store; it appears in the chips the rebuild
  after its number crosses the line.
- **Not `HooprBadge`**, the HOSTING / WAITLIST capsule.

**The rotating scoreboard and the month tile are gone** (2026-11-11).
`StatsScoreboard`, `RunCalendarTile`, `HomeStatsLayout`, `Motion.Scoreboard`,
`HomeViewModel.scoreboardStats` and `RunCalendarViewModel.tile` were removed
with their tests once "This week" and "Your game" replaced them;
`ScoreboardHousing`, `ScoreboardScreen` and `ScoreboardMetrics`
(`Views/Components/ScoreboardHousing.swift`) stay, for the grid and the month
popup. Git history has the board.

**The run calendar** (`RunCalendarPopup`, `RunCalendarViewModel`,
2026-10-06 — the user's design). **Opened by the week strip** on the "This
week" card since 2026-11-11 (by a month tile beside the scoreboard before):
**the month popup**, the full month, paged by month, with the selected day
named in its footer. All of it on **the scoreboard's screen**
— `ScoreboardHousing` and `ScoreboardScreen` are shared, not copied. A game
day's colour is `hooprScoreboardSquad`: the crest colour on the dark screen,
and in light mode the crest's hue at `hooprSeparatorStrong`'s lightness, because
crest colours such as gold (240,194,48) fall well below 3:1 on a pale ground
(`ThemeContrastTests`).

- **One box over a dimmed Home** (the user's calls, 2026-10-06: not a
  slide-up sheet, then not a card holding a second card and a list). The
  popup *is* the scoreboard's screen in its bezel, inside the page margins —
  so exactly Home's content width, the width its grid is measured at — over
  `hooprBackdrop`. In it: the month's name between its arrows, and the X; the
  grid; the legend; any status line; and a footer naming the selected day,
  under a hairline. Nothing else — a day's runs and games are told to
  VoiceOver by its cell, not listed. As tall as its month, scrolling under the
  header only at the largest text sizes (`ViewThatFits`), so the X never
  scrolls away. It closes on the X, a tap on the backdrop, or VoiceOver's
  escape gesture; it is modal to VoiceOver, which lands on the X when it
  opens. It settles in from 94% on `Motion.present` — a fade under Reduce
  Motion — and the backdrop fades. It covers Home, not the tab bar: it is
  Home's overlay, so `MainTabView` is unchanged.
- **Every day has a zone**, a rounded square around its number (the user's
  design): **a dot per run you are on, up to three**; **three or more runs set
  the zone on fire** — the LED orange fading to `hooprScoreboardEmber`
  (`FireZone`); **a season game fills it with your squad's colour**, which
  outranks fire (the rarer, bigger thing; the dots still count the runs). On a
  lit zone the number and dots are cut out of it — the screen's own colour on
  fire, `hooprOnCrest` on a game day — and on an unlit one the screen's text. A
  legend under the grid names the three; VoiceOver doesn't need it. **Today is
  bold with a 2pt underline**; the selected day is ringed in white *outside*
  its zone, where it reads against the screen whatever the zone's colour. The
  tile's squares follow the same rule (`DayMark.zone`), with a run day lit
  orange.
- **Which runs:** every run you are **on** (`playerIds`), past and future —
  **not waitlisted ones**. The live `queuedGames` listener is windowed to the
  future, so earlier days and every past month come from
  `GameService.runs(in:)` (`database/DATABASE_SCHEMA.md` → `games` → Indexes),
  one month at a time, cached for the session by month start; the current month
  is refetched each time the popup opens. Every month is merged with the live
  listener, union by `id`, live copy wins — and a fetched run the listener
  should hold but doesn't (you left it, or it was cancelled) is dropped instead
  of keeping its dot. **Season games** come off `SeasonGameService.games`, no
  new read; every status but `cancelled` is marked.
- **Days bucket on `Calendar.current`, by `scheduledTime`**: a run at 11:30 PM
  local is on that local day. Deliberately not the streak's UTC ISO week, which
  has to agree across devices.
- **The selected day** is today on opening, in another month the first day
  with something on it (otherwise the 1st), and any day tapped; the footer
  names it.
- **The month's name heads the grid** (the user's call), right above the
  weekday initials, between the arrows that page it — 44pt targets, dark when
  there's no month that way (`RunCalendarViewModel.bounds`: back to the month
  you joined, or twelve months without a `createdAt`; forward to next month, or
  a later scheduled squad game). A mostly-sideways swipe pages too.
  Paging is the user's only; the month cross-fades on `Motion.animation(.swap,
  …)`, and nothing else moves.
- **The grid fits at every text size**: a column is 47.7pt — the grid reaches
  8pt past the screen's text inset (`RunCalendarMetrics.gridBleed`) — so every
  day is a 44pt target, and a zone is 41.7pt across. **The day numbers stop
  at 30pt** (`dayNumberMaximumSize`), which only `.accessibility4` and `5`
  reach: a bold two-digit number past it is wider than its zone. The dots grow
  with the text until three of them fill a zone (`maximumDotDiameter`). So
  there is no list-shaped fallback for the accessibility sizes.
- **Loading is not emptiness.** While the live listener, the month's fetch, or
  the squad's games haven't answered, the grid draws bare with "Loading…" and
  the tile tells VoiceOver "October: loading". A failed fetch says so above the
  footer with a Retry — `FailureText.rulesNotDeployed(loading: "this month")` for
  a denied read, "Couldn't load October. Check your connection." otherwise —
  and still draws what the live listener holds; it never becomes a banner, and
  `GameService.errorMessage` is not touched. With the squad's games failed or
  recovering there are **no squad zones** and the popup says "Couldn't load
  your squad's games." — never a month drawn as if the squad had none; with no
  squad, no squad zones and no squad copy.
- **VoiceOver:** the tile is one button, "October: runs on 3 days, squad games
  on 1 day" (singular at one; the squad clause left out when the squad's games
  aren't known), hint "Opens the month". Each day in the popup reads "Friday,
  October 9, 1 run, squad game against Hornets" with the selected trait; the
  zones' colours, the dots and the legend are hidden.

**The pipeline behind it is now complete end to end** (2026-09-18).
`GameService`'s third listener publishes `completedGames` (`status ==
completed`, ordered by `completedAt`), `HomeViewModel` recalculates the three
numbers off that snapshot and writes them back through
`UserProfileService.refreshStats` — the one write on this screen, placed here
because both services are already held for the subscriptions above rather than
by giving either a dependency on the other. **The write only goes out when the
profile doesn't already hold those numbers** (2026-11-13,
`HomeViewModel.statsNeedingWrite`, `ParticipationStatsTests`): it stamps
`updatedAt`, so sending it unchanged was still a write and a profile snapshot
on every launch. **And `completedGames` is no longer a full server read each
launch** — history comes from the on-device cache and only new completions are
fetched (`CompletedSync`, `ARCHITECTURE.md`); nothing on this screen changed
for it. The step that was missing, a write
of `status: completed`, is the host's "Mark complete" control on `GameCard`
(see `LocalRunsTab` below). So `hasStats` now turns true on a real account the
first time a host marks one of their runs complete, rather than only on data
seeded by hand.

**Nothing refreshes the card by hand, and nothing should.** The completion
write lands, the `completedGames` listener echoes it, and `HomeViewModel`
recalculates off that snapshot — the card appearing is a consequence of the
listener, not of the tap. A second write path to force it would double-count.

**They remain self-reported profile counters.** They are stored on
`users/{uid}`, which the owner writes, so they carry exactly the forgeability
`database/DATABASE_SCHEMA.md` records for `completedGameCount` — unlike a
squad's record, which is derived from documents two leaders had to agree on.
Read them as a personal activity summary, not as a competitive claim.

`HomeViewModel.rankHotCourts` is `nonisolated static` and pure, pinned by
`HomeViewModelTests`. Its tie-break on `displayName` is load-bearing: a
`[String: Int]` has no stable iteration order, so without it the list reshuffles
between rebuilds while showing identical numbers. It ranks one court more than
the list shows, and `excludingBookedCourt` — pure, beside it, and pinned in
the same suite — takes the list down to three. "Only run today" is read off the
court's count: it comes from the same `queuedGames` and the same
`isVisible(at:)` rule as the band's run, so a booked run that is today is
always one of the runs counted.

## `LocalRunsTab`

**The band is the week; the board is one list, grouped by day** (UI revamp,
2026-09-22 → 24, reworked at the user's request — the first band was "very
plain, very grey" and its header "does not make sense").

- **The band**, top to bottom: "This week" over the week's run count
  (`title`), in the inbox button's row; then — only when there is one — a
  waitlist place or runs after the week, each a glyph and a number
  (`RunsBandStat`); and the week strip last (`RunsWeekStrip`): today and the six
  days after it, a dot per run — **filled** in the accent where you're on it, a
  **ring** where you could join, "+" past three, a shape difference as well as a
  colour one. Today sits in an orange disc. A day with runs is a button that
  scrolls the board to that day's heading. The ground is the brand fade with
  the court glyph half off the trailing edge (`RunsBandCourt`, in
  `hooprBrandWatermark`) — Runs' emblem, as the ball is Home's.
- **The board** is every visible run — the ones you're on and the public ones
  inside your `preferredRadius` — in **one list ordered by tip-off**, under a
  heading per day ("Today", "Tomorrow", the weekday within the week, the date
  beyond it). A run you're on carries a rail down its leading edge rather than
  living in a section of its own. Cards lift slightly at the scroll view's
  edges, and a run arriving or leaving moves the others.
- **Empty** is a sentence and a regular **Start one** button to the map — the
  one thing that fixes an empty board, and the only filled button on the tab.

This replaced two collapsible sections (Queued Games / Public Games) in Phase
2b, which is why the Invariants list's "collapsible section header" clause is
withdrawn for this tab.

Cards are `GameCard`, so a run reads identically wherever it appears — only the primary action differs (Join / Join waitlist /
Leave / Cancel run, resolved by `LocalRunsViewModel.action(for:)`). The action
is resolved **once per row** and handed to both the button and its confirmation
dialog, so a dialog saying "Cancel run" can't perform a join. A host's two
buttons — Cancel run, Mark complete — sit in one group at `Spacing.xs`: each
compact button draws 36pt inside a 44pt target, so the drawn gap is the spacing
plus 8, and at the card's own `md` it was 20pt and read as two unrelated rows
(the user, 2026-09-25).

Only one roster write is in flight at a time: the acting card shows a spinner
and every other card's button goes inert, so a double tap can't race the
transaction already running.

**A card shows "N friends here" when any of your friends are on its roster or
waitlist** — the one piece of social proof on the card: you can see a run is
worth joining without changing how you join it. It gets **its own line rather
than a detail chip** and **rather than the header badge** (that
slot is at most one badge about *your own* relationship to the run — HOSTING →
WAITLIST → FULL — and who else is here is a different question, so folding them
into one chain would mean a run you host could never show it). It's drawn in
`hooprPrimaryText` so it outweighs the grey details above it.

The intersection is a `nonisolated static` on `LocalRunsViewModel`, resolved
once per rebuild alongside the distance rather than per row during scroll, and
it **widens nothing**: it reads the roster of a run already on screen. A
friend's *private* run stays invisible — that needs an authorization design,
deferred on purpose (`gaps/FRIENDS.md`).

**A host gets a second control on their own run once it has started: "Mark
complete".** It is deliberately *not* a `LocalRunsViewModel.Action` case —
`action(for:)` returns exactly one thing to offer and a host already gets
"Cancel run", so after tip-off the card has to show both, which one-of-N can't
express. It's gated on `LocalRunsViewModel.canComplete(_:currentUserId:now:)`, a
`nonisolated static` pure predicate: host, `now >= scheduledTime`, and not
already completed. The roster isn't consulted — there's no attendance concept,
so a host who turned up alone may still record that the run happened.

It's drawn as a **secondary** button (`HooprButtonStyle`'s edged role) below
the primary one — not a second primary and not destructive. Completing takes nothing away, and drawing
it in `hooprRed` beside "Cancel run" would make two very different outcomes look
alike. It shares `pendingGameId` with the roster writes, so while either is in
flight neither is tappable.

**The card disappears once the write lands, and that's correct.**
`Game.isVisible(at:)` excludes `completed`, so `rebuild()` drops the run from
the board the moment the listener echoes it — it has moved to the Home stats
card. That's why the confirmation dialog says so ("It moves to your stats and
leaves this list"): without it, the disappearance reads as a deletion. The
dialog also has to name the two things that can't be taken back — the write is
one-way, since the rule refuses a document already `completed`, and it freezes
the roster, since the roster clause only admits a run whose status is
`open`/`full`.

**Runs tab only.** The map's court card renders its rows from the same `Action`,
and since completion isn't a case of it, that surface gets nothing — intended,
and what keeps the blast radius off `MapViewModel`.

A card for a run you host that isn't public also carries an `InviteLinkCard` —
the run's `hoopsrn://game/{id}` link, shown in full with a tap that copies it,
and one line under it: "Anyone with this link can open the run and join."
Host-only: an invite-only run is the host's to hand out, so a player who joined
through the link doesn't get it on their card. **The note used to say the link
didn't work** — it didn't, until 2026-10-08 — and now says the thing a host
handing out a key should know.

## `SeasonsTab`

The fourth tab: squads, matchmaking, and the record that comes out of them. One
`NavigationStack` over a scroll view, with two sheets and three pushes.

**Squad home opens on a band like Home's and Runs'** (UI revamp, 2026-09-22 →
23): the squad's crest and name (`SquadIdentity`, which opens squad detail),
and the **record** as the screen's numeral with the last five results as dots
beside it (`SquadRecordLine`, `FormGuide`) — the one number in the app nobody
can type, a query over results two leaders confirmed. The band's ground is the
**squad's own colour** (`HeroWash`, `hooprSquadWash`) — at the band's
luminance in dark mode, so no ratio on it moves, and a step under it in light,
where that buys the colour room to read (2026-10-08): dark mode reads as the
squad's colour, light mode as a pastel of it, with the crest carrying it. Under
the band: `MatchmakingCard`, then the roster as rows under a label. With no
squad, the band is the hero empty state — crest, "Play a season", one line,
**Create a squad**.

**One squad per person, and no way to start a second from here**
(`Squad.membershipBlock`, app-enforced — `gaps/SEASONS.md`). The "Your other
squads" rows that once let someone who joined two squads before that rule
reach the extra one were removed 2026-09-24; see `gaps/SEASONS.md` for who that
strands.

**Searching, match found and "waiting" are *states*, not destinations.** Squad home
has one card that matters right now — *find a match*, *searching*, *match
found*, or *next match* — and `MatchmakingCard` swaps its contents in place
rather than pushing. Making them separate screens would mean navigating between
views that differ by one sentence.

**The state is decided by `MatchmakingViewModel.phase`, a `nonisolated static`
pure function**, and it is worth knowing why it is not simply "is there a
ticket". Nothing deletes a ticket once it has been spent on a match; it ages out
on `expiresAt`, up to a day later. Reading any non-nil ticket as *searching*
meant that the moment a match stopped being live — played and confirmed, called
off, or aged past its window — the card fell back to a search nobody had
started, with a timer counting up from when the squad first queued and a "Cancel
search" button that cancelled nothing. `MatchTicket.isSearching` is the only
question the searching state may ask.

*Match found* is the fourth state and covers a real gap rather than a cosmetic
one: the match and both tickets are written in one transaction but reach the
client on two listeners, so for a few hundred milliseconds the ticket is spent
and the match hasn't arrived. Without it the card blinks through *find a match*
— the wrong answer, and an offer to queue that would be refused.

**It is also bounded, by `MatchmakingViewModel.settlingGrace` (20s).** Nothing
re-evaluates `phase` once the ticket itself stops changing, so if the match
never arrives — `matchedGameId` pointing at a document this client can't see,
which rules make narrow but a hand-edited or otherwise corrupted ticket can
still produce — *match found* had no way out at all: a permanent spinner, with
no cancel control on it. Past the grace period `phase` falls back to *find a
match*, which is what lets a leader queue again instead of being stuck behind a
match that will never resolve.

**Queue up is gated on `canQueue`, not on being the leader.** One live match at
a time: a leader with a match scheduled is shown the match, and the queue
re-opens once it is over.

| Surface | File | Presentation |
|---|---|---|
| No squad — hero empty state | `SeasonsTab` | inline |
| Squad home — crest, record, form, the one live card, roster | `SeasonsTab` | inline |
| Create squad | `CreateSquadSheet` | `sheet(item:)` |
| Queue up — window chips and court multi-select | `QueueSheet` | `sheet(item:)` |
| Searching · match found · next match | `MatchmakingCard` | states of squad home |
| Game day — countdown, court, both rosters, arrival | `GameDayView` | push |
| Result — who won, and what the two reports say | `ResultView` | push |
| Squad detail — record, form, history, roster, controls | `SquadDetailView` | push |

Pushes carry the `SeasonGame` **value**, not an ID to look back up — it is
already `Hashable` and already in hand at every call site. The stack and its
`Route` enum belong to `SeasonsTab`, so `GameDayView` and `SquadDetailView` take
an `onOpenResult` closure rather than reaching for the path, the same way
`MatchmakingCard` takes `onOpenGameDay`.

**Squad detail hides the navigation bar and carries its own back button**
(`BandBackButton`, the user's call, 2026-09-23). With the bar showing, the band
started below it and the bar's strip of page background sat between the status
bar and the band — "cuts off abruptly towards the top". Hidden, the band starts
at the safe area exactly where the tab's does, and the back button sits in the
band's first row in `InboxButton.Slot`'s frame, mirrored to the leading edge.
Verified on the device: the left-edge swipe still pops with the bar hidden, the
button pops, and mid-push the two bands' crest, name and record line up. The
screen keeps its `navigationTitle` for VoiceOver and adds an `.escape` action.
`GameDayView` and `ResultView` do the same since their redesign (2026-09-23), so
every push in the Seasons stack opens on a band that starts where the tab's does.

**Squad invites are no longer answered here.** They used to render inline on
squad home — a leader can invite from squad detail, but without somewhere to
*accept*, a roster could never gain a second member, which is the only thing
the self-join rule exists for — and moved to `InboxSheet`
alongside friend requests once that inbox existed, on the same "everything
waiting on you belongs in one place" reasoning. See the Friends section's
`InboxSheet` entry below.

**The `seasonGames` listener is pointed by `MainTabView`**, not this tab (since
2026-09-25, so the inbox's Matches section has data before this tab is ever
opened), at every squad the user is on rather than only the primary one — squad
detail's history reads off the same listener, so a secondary squad's detail view
would otherwise show an empty season. See `ARCHITECTURE.md`'s session-scoped
listeners.

**The inbox can open a match here.** `SeasonsTab` takes a
`matchToOpen: Binding<MatchDestination?>` — game day or result, the only two
screens reachable from outside — and on a value replaces its stack with that
screen and writes back `nil` (`onChange(initial: true)`, because the inbox
selects this tab and sets the binding in one transaction, possibly before the
tab has ever mounted). The `courtToShowOnMap` hand-off, for Seasons.

### Reporting a result

The result screen renders three states off `SeasonGame.reportOutcome`, and **a
disagreement is a designed outcome rather than a failure**: "Results don't
match" is a card explaining that nobody's record moves until the two leaders
agree, not an error banner. Whoever was wrong reports again — the same write
path, called a second time.

**Your squad's confirmed win throws confetti, once** (`ConfettiBurst`, UI
revamp Phase 5). `ResultViewModel.shouldCelebrate` decides: a confirmed win
for *this* squad, not already celebrated on this device
(`CelebratedWinsStore`, on-device like recents), confirmed within the last
week. It fires on opening the result or live as the other leader's report
lands, never again on reopening or re-render. It takes no touch, is hidden from
VoiceOver, draws nothing under Reduce Motion, and ends by itself after 2.6s.
Unseen live, like the rest of this screen (`gaps/SEASONS.md`).

The two crest buttons are the only place a `SquadCrest` is not decorative, so
they carry explicit labels naming the squad and the action. Reachable from game
day once tip-off has passed, and from any history row — which matters because
game day stops rendering a match three hours after tip-off, and a result
reported the next morning would otherwise have nowhere to go.

## Friends — a pane of `ProfileView`

Held the third tab slot until the shell needed it back; it's the Friends pane of
the profile now. `Views/Tabs/FriendsTab.swift` is gone and its two halves live
in `Views/Friends/FriendsPane.swift` as **`FriendsSearchField`** and
**`FriendsPaneContent`**. `ProfileView` owns the scroll view, the page margin
and every piece of presentation state.

**The inbox is not here.** It was a second button beside the search field,
then the profile's own top-bar tray, and since 2026-09-25 it is the shared
`InboxButton` every tab carries. What's left in the pane header is one control
doing one thing, which is why it's a field now rather than a toolbar.

**Both halves are stateless** — they render what `FriendsViewModel` holds and
report intent through closures. That's load-bearing, not tidiness: the toolbar
pins as a section header while the list scrolls in the section body, so any
state held *between* them would be stranded. `presentedPlayer`,
`pendingRemoval` and the search `@FocusState` are all `ProfileView`'s, and so
are the sheets they raise. (The inbox sheet is `MainTabView`'s.)

**This is the one list screen that is *not* built from the `LocalRunsTab`
parts,** and the departure is deliberate. It was that shape once — two
collapsible sections (Requests, Friends) over one `ScrollView` — which fits
Local Runs because its two lists answer one question together ("am I busy, and
what else is on?"). A social screen isn't that. Finding someone is an *action*
and needs a permanently visible control, and requests waiting on you must not
be reachable only by expanding a dropdown. So:

```
ScrollView (ProfileView's)
├── pinned section header  [ 🔍 search field .......................... ]
└── section body
    ├── query empty → Friends list
    └── query typed → Results (idle / searching / results / empty / failed)
```

No `@AppStorage` here any more — there are no collapsible sections left to
remember, so the keys `friends.requestsExpanded` and `friends.friendsExpanded`
are gone. The `ErrorBanner` + `isRecovering` retry treatment is unchanged.

**Search** is one field for two lookups. `FriendsViewModel` debounces the text
by 300ms, then always runs a `userNameLower` prefix range and — only when the
text is uid-shaped (`looksLikeUserId`: 20–128 ASCII alphanumerics) —
*additionally* a direct document read. Running both rather than routing between
them means a wrong guess never costs the user a result; a display name is never
uid-shaped, so ordinary typing never pays for the extra read. An exact ID match
ranks first, duplicates collapse, and **the signed-in user is dropped** from
results. Clearing the field restores the friends list in the same frame —
`reactToQueryEdit` handles that undebounced, so an empty field never sits on
stale results.

**Rows are `FriendRow`** — avatar, name, `@handle`, one trailing control — **on
the page, not in a card** (UI revamp Phase 2b, 2026-09-23): the lists put them
in `DividedRows`, a hairline between each starting under the name
(`FriendRow.textInset`). It replaced the tall `FriendCard`, which put a
full-width button under every name and made twelve friends read as twelve
forms; the card chrome it kept until the revamp was an inline, unnamed copy of
the card recipe. The trailing control is passed in
as a `@ViewBuilder`, so one row serves the friends list, the search results and
the friends pane's lists without a mode flag. (The inbox draws its own cards —
see `InboxSheet` below.)

The subtitle is **always the handle**, never the home court. A subtitle that's a
court on one row and a handle on the next means two different things in one
column — and the handle is what distinguishes two friends who share a display
name, since `userName` isn't unique. The home court has a labelled row on the
profile.

**`InboxSheet`** is one feed of cards (`InboxCard`), no section headers
(2026-09-28, at the user's request — the four titled sections, two shown even
when empty, made a single request read as a form). Each card names its own
kind in an eyebrow line over a 44pt leading visual, a title and a detail line.
In order: **matches** (see below), **friend requests** (Accept/Decline inline,
counted by the badge), **squad invites** (Join/Decline inline, also counted),
and **new friends** — someone accepted a request *you* sent, within a week
(`FriendsViewModel.recentlyAccepted`, pure, pinned in `FriendsViewModelTests`).
A new-friend card asks nothing, so it's the only one with an × — dismissals are
on-device (`InboxDismissalsStore`, like `CelebratedWinsStore`) and don't count
toward the badge. **There is no Sent list**: an outgoing request is waiting on
someone else, not news, and is still cancellable from that player's profile.
Squad invites used to render inline on Squad home, where a leader could invite
from squad detail but there was nowhere to *answer* one; they moved here once
there was a dedicated inbox for "something's waiting on you."

The inbox's buttons are the shared `hooprFilled(.compact)` capsule (primary /
destructive), not `FriendActionButton` — every card's actions look the same
whether they answer a friend or a squad. The friend buttons carry
`FriendActionButton`'s pending/blocked behaviour by hand.

**Matches** (2026-09-25) exist because every tapped notification opens the
inbox, and every notification the app sends is about a season match — before
this section, a tip-off reminder opened onto friend requests. Match cards come
from `InboxMatchesViewModel.rows(games:mySquadIds:uid:now:)` (pure, pinned by
`InboxMatchesViewModelTests`): a match **waiting on your report** — you lead a
side, it's reportable, T+90 has passed (the recap notification's delay) and you
haven't reported — or **disputed**, within a week of tip-off, opens the result
screen; otherwise a match **still upcoming** (to three hours after tip-off, like
game day) opens game day. Answers first, then soonest. A card tap closes the
inbox, selects Seasons and pushes the screen (`SeasonsTab.MatchDestination`).
**Matches don't count toward the tray's badge** — the badge is still friend
requests plus squad invites; a report waiting on a leader is announced by the
recap notification instead.

**Join is absent, not dimmed, when you're already on a squad.** A person is on
one squad at a time, so the squad-invite card drops the Join button and puts the
reason where the roster line was ("You're on Rim Reapers. Leave it to join or
start another squad."; a leader is told to disband instead). Absent rather than
disabled because `hooprPress` adds nothing to a disabled state, and a greyed
capsule would leave the reason to be guessed — and because this sheet has no
error banner, so a refusal reported after the tap would land on the Seasons
tab behind it. Decline stays. The same rule is why the Seasons tab has no
"Create another squad" button. See `gaps/SEASONS.md` for what's app-only about it.

Four kinds of card and still no `InboxItem` enum: they share a card, not a
model, and each keeps its own view model. `InboxButton`'s badge reads
`squadService.incomingInvites` alongside `friendService.incomingRequests`, so
it's live whether or not the Seasons tab has been opened this session.

**`PlayerProfileSheet`** shows another player: name, home court, joined. That's
a *display* decision, not an access control — `users` is readable whole by any
signed-in account (see `database/DATABASE_SCHEMA.md`), so leaving
`favoriteCourtIds` and `preferredRadius` off the screen doesn't make them
private; it just declines to amplify them. Friend counts and mutual friends
aren't omitted but *impossible*: `friendships` is participants-only. It reuses
`ProfileRow` with `onTap: nil`, so these rows can't drift from your own
profile's. Its identity band is the page colour with an orange-ringed avatar —
it followed `ProfileView`'s orange gradient before that header was retired, and
it follows the replacement for the same reason: a profile should read as a
profile wherever it appears. The band is laid out sideways rather than stacked
because a sheet opens at a height it has to live within. Every relationship
action lives in its bottom action bar (a `safeAreaInset`). It holds a **uid**,
never a snapshot, and reads back through the view model on every render, so a
name landing or the other person accepting updates the open sheet.

Removing a friend is the one action behind a confirmation dialog: a declined
request can be re-sent by the other person, but an unfriend is only undone by
asking again. One write in flight at a time, keyed on the **person** rather than
the friendship — a search result has no friendship document yet.

Names are **not** stored on a friendship — `FriendsViewModel` resolves them
through `UserProfileService.profiles(for:)` and renders the row with a skeleton
until they arrive. A name that fails to resolve leaves the row fully actionable,
retries on the next snapshot, and is healed by `loadProfileIfNeeded(for:)` when
its profile sheet opens.

Waiting requests are announced in one place, outside this pane: the
**`InboxButton`** on every tab carries a red count badge. The pane selector
deliberately carries none — it had a dot while the inbox lived inside the pane
it selects, and keeping it would now point at a place the requests aren't. The
Profile tab carries none either: the inbox isn't in it.

## Starting a run

`CreateGameSheet` is presented from the court detail card in `MapTab`.
**Both entry points the feature calls for — a map pin and a nearby-list row —
already converge on that card**, so one "Start Run" button there covers both
without duplicating a control in the list.

The form collects four fields: when, public or invite-only, and roster size.
Everything else the `games` schema stores — host, status, both rosters, both
timestamps — is derived by `GameService` on the write path, so none of it
appears in the UI.

A **public** run dismisses the sheet on save; it arrives in Local Runs on the
listener that's already open. A **private** one doesn't — `createGame` returns
the new document ID, `CreateGameViewModel.inviteLink` is set from it, and the
sheet swaps the form for an invite step titled "Run Created". Cancel is dropped
there and Create becomes Done: the run already exists, so offering Cancel would
read as "discard it".

**The invite step sends the court, the time and the link together.** Under
its title it says what the link does ("Send your players the link. It opens
this run in the app so they can join."), shows the court and time in a panel,
and offers **"Send invite"** through the system share sheet
(`CreateGameViewModel.shareText`: "Pickup run at East End Park, Durham —
Tonight at 7:30 PM", then the link on its own line). The sentence still leads
because the link only opens for someone with the app. The link also sits last
in the panel, in the same `InviteLinkCard` the Runs card uses, with its access
note switched off **here only** — the form's Invite-only caption said who the
link lets in a moment earlier ("Hidden. Anyone with the link can join.").
Until 2026-10-08 this step and that caption said invites didn't work, because
they didn't (UI revamp Phase 2b, a correctness fix); `CreateGameCopyTests`
pins the current wording.

**The form is an inset-grouped form** (rebuilt 2026-09-23, the user's call: the
Phase 2b version was "not very structured", with "more text and not a lot of
icons"). The court is the heading (`CourtTitle`, over its address with a pin),
on `hooprGroupedBackground`; under it, three `FormPanel`s — **when** (Day,
Tip-off), **how many** (Players), **who can join** (Public, Invite only). Every
row is the same shape, `FormRow`: an accent glyph in a 28pt column, a title,
and the value or control at the trailing edge, stacking under the title at the
largest text sizes. **Day** opens a strip of chips — Today, Thu 24, … — for
every day the rules allow (30 on), and picking one keeps the time
(`CreateGameViewModel.tipOff(on:keepingTimeOf:within:)`, which moves a time
already past to the next quarter hour the rules allow). **Tip-off** opens a
time wheel. One picker is open at a time and neither by default, so the three
taps with the defaults accepted are unchanged. **Players** is `− n +` at the
trailing edge with the format ("5-on-5") under the title, one adjustable element
to VoiceOver. **Public / Invite only** are two option rows with a radio mark and
one short line each. A same-day time before 5 PM reads "Today", from 5 PM
"Tonight" — `Game.dayText(for:)`, shared with Home and Runs.

`InviteLink` (in `Support/`) owns the `hoopsrn://game/{id}` format — one
definition, because the create flow holds a bare document ID and the card holds
a whole `Game` — and parses it back. `GameTests` pins the string and
`InviteJoinTests` round-trips it and checks the built `Info.plist` registers the
scheme, so it can't move on one side alone.

## `InviteJoinSheet`

What an invite link opens (2026-10-08): one run, and the one thing to do about
it. Presented by `MainTabView` (above), never signed out. Built from the create
sheet's vocabulary — `hooprGroupedBackground`, the "Your run is set" heading
block (a 40pt glyph, a title, a sentence), one `FormPanel` of `FormRow`s, one
large filled button — so a run reads the same whether you're making one or
being asked to one. Done is the only toolbar item.

`InviteJoinViewModel` (per presentation) reads the run with
`GameService.fetchGame(id:)` and resolves a `Landing` with a pure
`landing(for:currentUserId:now:)`. **Every state a link can land in is
designed**, and `InviteJoinTests` pins each:

| State | Heading | Offers |
|---|---|---|
| room on the roster | You're invited | **Join** |
| full | This run is full — and the waitlist never moves (`Game.waitlistCaveat`) | **Join waitlist** |
| already on it | You're on this run | See it in Runs |
| waitlisted | You're on the waitlist (+ caveat) | See it in Runs |
| your own run | This is your run — "Anyone you send this link to can open it and join." | See it in Runs |
| completed, or past `visibilityGrace` | This run is over | nothing (Done) |
| no such run | This run was called off | nothing (Done) |
| the read failed | Couldn't open this invite (+ `GameService.message`, `.load`) | Try again |

**Over outranks hosting**: yesterday's run reads as over, even to its host.
The rest follows `LocalRunsViewModel.action(for:currentUserId:)`'s order, and
the join button is that type's own `Action` — titled "Join"/"Join waitlist" as
on the board, and written through `GameService.joinGame(id:)`, the board's own
transaction. **There is no second join path into `games`.** After any join
attempt the sheet re-reads the run quietly (no spinner), so success becomes
"You're on this run" from the server's copy and a refusal shows why — filled,
completed or cancelled meanwhile — with the write's message under the button.
A join the server accepted is felt (`.success`, off `joinCount`); arriving on a
run you're already on is not.

The panel shows **where** (court, then city · distance from `homeLocation`),
**when** (`dayText()` at `timeText`), and **room** (`spotsText` over
`rosterText`, with a lock and "Invite only" trailing for a private run) —
**never who**, like every run surface (`gaps/GAMES.md`). "See it in Runs"
closes the sheet, and anything stacked under it, and selects the Runs tab.

## `ProfileView`

**Three panes, one screen.** A `Pane` enum — `.profile`, `.goals`,
`.friends` — behind three labels with a sliding accent underline (the map list's Now / Nearby / Saved
treatment; it was an orange pill on a grey track until the revamp). The pairing isn't arbitrary: both panes answer "who am I in
this app", one about your own settings and one about the people attached to
them, and it's what lets a friend request be visible from the same place you go
to change your home court. The screen holds **two view models** for that reason,
`ProfileViewModel` and `FriendsViewModel`, both `@StateObject` — the friends one
lives here rather than in the pane so search text and results survive a trip
through the Profile pane and back.

**The Goals pane** (2026-11-27) is what Home's goal card opens: `ThisWeekCard`
(the goal menu — the one place the goal is set — the bar, counts, streak and
the day strip that opens the month popup), then `NextBadgeCard`, whose
"All badges ›" opens `BadgesSheet`. Both moved from Home unchanged. Its data is
`GoalsViewModel` — **read-only, no Firestore read**: it reshapes
`GameService`'s completed and queued games, the profile's count and streak,
and the squad's season games through the same pure functions Home uses
(`WeekProgress.make`, `HomeViewModel.badgeInputs`), and the participation-stats
write stays in `HomeViewModel`. `RunCalendarViewModel` moved here from Home
with the strip, so the app still holds one and its month fetch isn't doubled.
The selected pane is a `@Binding` owned by `MainTabView` (`profilePane`), so
Home can open the tab on Goals. The week refreshes on appear and on return to
the foreground, as Home's did.

**One scroll view owns the whole page:**

```
ScrollView
└── LazyVStack(pinnedViews: .sectionHeaders)
    ├── ProfileIdentityBlock          ← scrolls away
    └── Section
        ├── header: pane selector (+ friends search on that pane)    ← pins
        └── body:   field rows, or the friends list
      ⇧ safeAreaInset(.top): ProfileTopBar
```

The top bar is a **`safeAreaInset`, not a `ZStack` overlay** — that's what makes
the scroll view treat it as safe area, so the pinned section header stops
underneath it instead of sliding up under the status bar.

**The inbox button sits in that bar**, trailing — the shared `InboxButton`,
padded to `InboxButton.Slot` so it is where every other tab has it. It was
this bar's own tray, 8pt higher and 14pt further right, badging friend
requests only; before that, a button beside the Friends pane's search field,
visible only on the pane you had to already be on. The badge is `hooprRed` —
the one thing on the screen asking to be dealt with, in the colour the app
reserves for exactly that; orange is the brand and is everywhere on this
screen, so a badge in it would say "waiting" no louder than the row icons
beside it.

**There is no orange header any more.** It was a fixed `0.14` slab of
`hooprOrange → hooprDarkOrange` under the status bar, and it spent the most
valuable real estate on the page restating something the user already knows,
in the app's loudest colour, permanently. The identity is *content* now:
`ProfileIdentityBlock` sets a 72pt avatar, the `@handle` at 30pt and the uid
underneath on the page background, and it scrolls past like anything else.
Orange survives as the avatar's ring and the row icons — an accent, not a
ground.

What replaces it is `ProfileTopBar`: a bar holding the inbox button, always
there, plus a glass background and a small avatar + handle that fade in only
once the identity block is gone. It has no back chevron since Profile became a
tab (2026-09-25) — there is nothing behind it. The fade is driven by two measurements —
`onScrollGeometryChange` for the offset, `onGeometryChange` for the block's
height, since that height moves with the reader's text size — crossing 0→1 over
the last 32pt of the block's travel (`barProgress`). The glass is the same
surface the shell header floats on — `.hooprGlass(interactive: false, in: .rect)`
— extended past the top safe area, with the same load-bearing `contentShape` (a
clear fill doesn't hit-test, and content scrolls directly underneath).
`interactive: false` because this is chrome, not a control: it has nothing to
respond to a touch with.

**Glass is never called directly.** `.hooprGlass(tint:interactive:in:)` in
`Support/Glass.swift` wraps the `#available(iOS 26)` for the whole app and
falls back to `.ultraThinMaterial` below it — the floor is iOS 18. That covers
this header, `GlassChip`, `HooprSearchField`'s glass ground, `BandBackButton`,
and the two map controls in `MAP_LAYER.md`. Glass shapes that sit side by side
are grouped with `HooprGlassGroup` (iOS 26's `GlassEffectContainer`, the
content unchanged below it), since glass can't sample other glass (UI revamp
Phase 4) — only the component gallery groups any now; the map's glass chips,
its one real use, went in the 2026-09-26 revamp, and their solid successors on
2026-10-10. The map's sheet stays deliberately opaque: it
holds rows you read (`MAP_LAYER.md`).

The handle is **rendered, not stored** — `userName` is a display name (see
`UserProfile`), so it strips whitespace and prefixes an `@`. The uid comes from
`AuthService`, not the profile document, so it resolves with the session rather
than waiting on a Firestore snapshot. The uid is a button that copies it to the
pasteboard, its glyph swapping to a checkmark for 1.6s rather than raising a
toast: quoting the uid is the only reason it's on screen, and nobody retypes 28
characters.

**The Profile pane is one column of rows, not a card mosaic.** `ProfileRow`
replaced `ProfileCard`, and the mosaic went with it. That layout sized every
card to its slot — a `.feature` `Home Court` spanning two tiles, `Email` full
width between two pairs — which meant a card's *height* carried meaning its
content didn't, and a long court name had to shrink to fit a tile rather than
simply be read. A row is the opposite trade: one field per line, a symbol on
the left, label over value, chevron when it leads somewhere, values free to run
the width of the page.

**Since UI revamp Phase 2b the rows sit on the page.** Each field used to carry its own card *and* a tinted icon tile — 7 panels
and 14 shapes in one screenful, the boxiest screen in the app. Now the rows are
grouped under `label`s ("Your game", "Account") inside `DividedRows`, the symbol
is a plain secondary mark in a fixed 28pt column, and the identity above is the
screen's band: the handle at `display`, the home court under it (the one fact
that identifies you to other people), the uid demoted to a caption. At rest the
top bar takes the band's ground, so the page opens on one band rather than a
bar, a strip of page and then the block.

**Rows state no height at all** — the mosaic's `@ScaledMetric` floors
(`tileHeight`, `featureHeight`) are gone with it. A row is as tall as its own
content, which is what lets a value wrap or scale at large Dynamic Type sizes
without a caller predicting it. Nothing interlocks any more, so nothing needs a
floor. `ProfileRow` and `ProfileActionRow` share `ProfileRowSymbol`, so the
tappable rows and Sign Out keep one leading column.

A row's `detail` (the home court's city) is a trailing fragment on the *value*
line, set off with a middot — and it's dropped **whole** rather than truncated
alongside the value. `ViewThatFits` offers the pair first and the bare value
second, so a wide row reads "Bethesda Park · Durham" and a narrow one reads one
cleanly truncated name. Laid out as a plain `HStack` both halves end in an
ellipsis, which is worse than either.

Values are **one line, truncating with an ellipsis** rather than wrapping. That
makes every row the same height without any of them stating one, and it's why
`homeCourtName` resolves through `Court.displayName`: "Bethesda Park Basketball
Court" is "Bethesda Park" on a row already labelled Home Court, and the words it
drops are the ones that push a real name past the width.

Passing `onTap: nil` renders a row read-only — `Email` (owned by Firebase Auth;
changing it needs a re-authentication flow this screen doesn't have), `Joined`
(`createdAt` is write-once server-side), and `Favorites` (starred from the map,
so the profile only counts them). A read-only row isn't a `Button` at all, so
there's no disabled state to style.

`Password` is the one row whose value is a fiction: `••••••••` is a stand-in,
because Auth stores a hash and this app has never held the password. Tapping it
opens `ChangePasswordSheet`, which **collects no password either** — it sends a
one-time reset link to the account's address, and the new password is chosen on
that link's page. Being signed in is the authorisation, so no current password
is asked for. The row falls back to read-only when there's no address to send
to, via the same `onTap: nil` mechanism.

**Sign Out is the last row, not a bar.** It was a `safeAreaInset` with a rule
along its top; a pinned bar over a page that already scrolls to the bottom is a
permanent reminder of the one action nobody comes here for — and it made no
sense at all under the Friends pane. It's a `ProfileActionRow` tinted
`hooprRed`, the last row of the Account group. Errors raised outside a sheet (a profile load, a sign-out) used to
surface in that bar and now lead the Profile pane, where they're read before
the fields they're about.

Edit flows are unchanged: `.sheet(item:)` on `ProfileViewModel.editingField`,
with appearance and the password reset outside it — see "Navigation" above.
Every sheet on the screen, both panes', is applied in `body` around a `page`
property, which is the only reason `body` and the page are separate.

The home-court picker is search-only: with 214 courts an up-front list is noise.
Name matches rank above city-only matches, capped at 25 suggestions.

## Visual conventions

Colours are named by **role** in `Support/Theme.swift`, and every one resolves
per appearance through a `UIColor` dynamic provider. There are no literal
colours in `Views/` — no `.black`, no `Color.white`, no RGB — which is what
keeps a light-only value from creeping back in.

| Role | Used for |
|---|---|
| `hooprOrange` | Brand **fill** — primary buttons, selected chips and pills (the selected profile pane, the queue sheet's day selector, the format chip), the tint on active glass, and the 12–14% wash behind a badge. **A fill, never a mark:** as a foreground it is 3.17:1 on white, 2.91:1 on `hooprFill`, and 2.78:1 on its own wash. Lifted in dark mode, where the light-mode orange reads muddy. |
| `hooprBrandAccent` | Brand **mark** — orange drawn as something *read*: text ("Sign up", a sheet's "Done", the HOSTING badge), glyphs, focus rings and selection strokes, the capacity bar, spinner / slider / date-picker tints, and the tab bar's selected item. `hooprOrange`'s own hue and saturation, deepened in light mode (`#B8400F`) until it clears 4.5:1 on every ground it is drawn on; in dark mode it *is* `hooprOrange`'s dark value, which already does. **Never a fill** — black on it is 3.78:1. `BrandMarkUsageTests` fails if a view draws `hooprOrange` in `foregroundStyle`, `tint` or `stroke`. |
| `hooprDarkOrange` | The map's marker tint, via `UIColor(Color.hooprDarkOrange)`. |
| `hooprRed` | Errors, Sign Out, "Remove home court", and the notification indicator — the inbox button's badge. Lightened in dark mode to hold contrast. |
| `hooprOnBrand` | Content *on top of* the orange — button labels, the selected pane's title, the map pin's glyph. **Black**, and fixed: orange is a light colour in both appearances, so white on it measured 2.55:1 / 2.25:1 — under AA, on every primary button. Black clears 8.24:1 / 9.33:1. |
| `hooprOnRed` | The one label drawn on a solid red fill (the inbox badge's count). The only role here that inverts, because `hooprRed` is deep in light mode and lightened in dark: white passes light and fails dark, black the reverse. |
| `hooprFormWin` / `hooprFormLoss` | The form guide's played dots — green a win, red a loss (the user's call, 2026-09-22). Each clears the 3:1 graphic floor on the band and on a card, in both appearances; win on the light band (3.15:1), and on the light squad washes (3.05:1), sets how light the green can go. `hooprFormLoss` is a role of its own rather than `hooprRed`: a loss is a result, not an error, and dark mode's error red sits too close to the win green in lightness (1.62:1 against 2.25:1). |
| `hooprFormUnplayed` | A form slot not yet played. **About 2:1, deliberately below the played dots** — a placeholder, not a third kind of result. Light `#ABABAF` (from `#AEAEB2`, 2026-10-08) to keep 2:1 on the light squad washes. |
| `hooprOnFormResult` | The ✓ / ✕ drawn on a played dot when *Differentiate Without Color* is on. White in light mode, black in dark (the dark dots are light colours), like `hooprOnRed`. |
| `hooprBackground` | The page behind everything. |
| `hooprSurface` | Cards and sheets. Equal to the background in light mode (separation there comes from border + shadow); lifted in dark mode, where a shadow on black conveys nothing. |
| `hooprFill` | Field and button fills, unselected chips, the empty half of a capacity bar. |
| `hooprSquadWash(_:)` / `hooprBrandWash` | A crest colour, or the brand orange, as a hero band's ground (`HeroWash`: the squad bands, game day's, and Home, Runs, Map and Login's). **Dark mode: at the band's own luminance**, scaled toward black in linear light — contrast depends only on luminance, so every ratio on the band holds unchanged; it reads as the squad's colour (a maroon, a navy). **Light mode: a step under the band, at `#F1F1F1`'s luminance, pushed to 0.020 OKLCH chroma** (`Color.vivid`, 2026-10-08). At the band's own luminance near-white sRGB has room for only ~0.014 chroma, and the old white-mix took 0.011 — a grey with a cast, which the user found flat. The step is as far as the floors allow (win dot 3.05:1, HOSTING pill 4.54:1; the unplayed dot went a notch darker to keep 2:1). Chroma is **capped, not maximised**: teal and green could reach 0.075 near white, four times blue, so every squad gets the same strength. `ThemeContrastTests` asserts the luminance in each appearance, a visible cast in dark, the same chroma in light, and every band pairing on every wash and on the mixes the mesh draws between wash and band. |
| `hooprGroupedBackground` | The ground of an inset-grouped form — `CreateGameSheet` — whose `FormPanel`s are `hooprSurface`, so the page steps *down* around them: `hooprFill`'s value in light, the page's black in dark. Resolves to those proven values on purpose, so every pairing drawn on it is already asserted; `ThemeContrastTests` pins that and that a panel steps off it in both appearances. |
| `hooprBorder` | Rules, dividers, unfocused borders, the sheet's drag handle. Deliberately faint (1.2:1 on white) — a hairline that tidies a card's edge, not a boundary. |
| `hooprElevatedSurface` | A surface raised one level above a card — a card inside a sheet, a popover. **Dark carries the lift in the fill** (`#242426`, one visible step above a card and one below a field); **light cannot** — nothing is lighter than white — so it *is* white there and the lift comes from `hooprShadow`. Defined and asserted in Phase 1, not yet drawn anywhere. Whether light mode's page ground moves off pure white is a design decision the role does not make. |
| `hooprCourtGlow` | The halo a busy court's dot and pin pulse with (`CourtGlowHalo`, `CourtMarkerView`). The brand accent's hue with **its own alpha per appearance** — opaque in dark, ~0.53 in light — because translucent orange over near-black composites to brown, not light, so one alpha can't serve both. Decorative, so it asserts no pairing. See `MAP_LAYER.md`. |
| `hooprHoverFill` | A row or control being touched or hovered, drawn over a card. Light `#ECECEC` matches the pill the iOS 26 tab bar draws behind its selected item (`#EDEDED`, sampled). Dark is deliberately no lighter than `#2E2E30` — primary text, secondary text and the accent must keep clearing 4.5:1 on it, and the accent is the ceiling. Drawn as the tab bar's selection pill and as the loading skeletons' fill (Home, Runs, Seasons). |
| `hooprSeparatorStrong` | A line that has to be *seen* — a component boundary at the 3:1 WCAG 1.4.11 asks of one, on every ground in both appearances. Where `hooprBorder` is faint on purpose. Drawn as every hero band's baseline, the Login fields' unfocused outline, `WinnerButton`'s edge, game day's not-yet-arrived circle and the create sheet's unselected radio — each where a boundary has to be seen, not merely tidied. |
| `hooprHeat(tier:)` / `hooprOnHeat(tier:)` | The "how busy is this court today" ramp — five fixed fills, each paired with the label that reads on it. **One table**, so a fill and its label can't be retuned apart: black through tier 2, white from tier 3, where black stops clearing 4.5:1 (it was 4.01 and 3.43 on the two deepest, on the map pin's count). Fixed, not appearance-aware, on purpose — a data scale read against the map's own basemap. Views call `CourtHeat`, which owns the count-to-tier rule. |
| `hooprScoreboard{Screen,Text,Label,Dim,Dot,Ember}`, `hooprScoreboardSquad(_:)` | Home's stats scoreboard: its screen, its numbers, its LED-orange labels, its dim units and pause glyph, and the unlit LEDs of its dot grid — and the run calendar drawn on the same screen, whose unlit zones are the dot colour, whose days on fire run from the LED orange to the ember red with the screen's colour as ink, and whose game days are `hooprScoreboardSquad`. **Follows the appearance** (since 2026-10-06; it was fixed near-black): near-black in dark mode with the values it always had, and a pale `#F3F3F4` panel in light, where text, label and dim are the page's own primary text, brand accent and secondary text. Numbers 17.57 / 18.94:1 (dark / light), labels 6.70 / 5.01, units 7.52 / 5.18 on the screen, and 14.85 / 17.64, 5.66 / 4.67, 6.36 / 4.82 over the dots. A game day is the crest colour on the dark screen and the crest's hue at `hooprSeparatorStrong`'s lightness on the light one (3.05:1 or better on the dots, black ink 5.75:1); the crest disc beside the squad's name is asserted only on the dark screen. `ThemeContrastTests` asserts all of it. |
| `hooprPrimaryText` | Titles, values, primary labels. |
| `hooprSecondaryText` | Labels, captions, unselected tab text. |
| `hooprShadow(opacity:)` | Card and sheet shadows. Takes the *light-mode* opacity and deepens it in dark mode. |
| `hooprOnCrest` | The glyph at the centre of a squad crest. **Black, and a role of its own rather than a reuse of `hooprOnBrand`** — the two resolve alike today but answer different questions, and borrowing the brand role is exactly the mistake the inbox badge made before `hooprOnRed` existed: it passed by luck, under a name that promised something else. |
| `hooprSquad(_:)` | The eight crest fills, by allowlisted key. Every one is light enough in both appearances that `hooprOnCrest` clears the 4.5:1 *text* floor on it — stricter than the 3:1 a glyph needs, so an initial or a record could be dropped into the disc later without re-litigating the palette. |

### The crest and the form guide

`SquadCrest` is **one view with a size parameter, not five drawings**. Five named
sizes (`hero` 64, `card` 44, `row` 32, `pool` 24, `inline` 20) and every
proportion inside — glyph, hairline — derives from that one number, so a new size
can't disagree with the others. Its glyph deliberately keeps
`.font(.system(size:))` rather than `hooprFont`: it is locked inside a frame that
can't grow, and a name always sits beside it, so it never needs to scale.

**The crest is `accessibilityHidden` almost everywhere, on purpose** — it is
rendered beside the squad's name, and announcing it too would read the squad
twice. Two exceptions earn a label: `CreateSquadSheet`'s preview, the one crest
that is *feedback* rather than decoration, and the result screen's two winner
buttons, where the crest is the control. Where a crest carries the meaning alone
— the match card's crest-vs-crest row — the **row** gets the label, not the
crest.

`FormGuide` renders the last five confirmed results as **five dots** — green a
win, red a loss, grey for a game not yet played, most recent on the left — so the
row is always five long (the user's call, 2026-09-22; it replaced W/L letter
pills). **Colour is the only cue drawn by default, and that is measured, not
overlooked:** WCAG accepts lightness as a second cue at 3:1 between the two
fills, and that isn't reachable while both dots clear 3:1 on the band (1.95:1
light, 2.25:1 dark at best). So the record numeral beside the dots gives the
counts, VoiceOver reads the order, and with iOS's *Differentiate Without Color*
on each played dot grows (16 → 22pt) and carries a ✓ or ✕. `ThemeContrastTests`
pins every one of those numbers, and `FormGuideTests` covers the padding and the
spoken form.

**The lettered pills are gone.** `FormPill` (W/L) and `NeutralResultPill` (!, –, ·)
were retired on 2026-09-23 when squad detail's history moved to the same dots:
each history row is a `FormDot` (green, red, or grey for anything unconfirmed)
beside the result **spelled out** — "Won", "Lost", "Results don't match",
"Cancelled" — so the list never relies on colour. The neutral pill's history is
worth keeping: it shipped with no `maximumSize` in a fixed 28pt circle and its
glyph rendered taller than the circle; a dot carries no glyph to overflow.

**On squad home the dots are pinned to the band's bottom-right corner** (the
user's call, 2026-09-22): the record numeral holds the left edge with no caption,
the dots hold the right, and their bottoms sit on the numeral's baseline. A
`ViewThatFits` moves them beneath the numeral, still right-aligned, only when
they don't fit beside it. **"L5" sits to the left of the dots** (the user's
call, 2026-09-25), inside `FormGuide` so the label and dots never separate, and
hidden from VoiceOver, whose sentence already begins "Recent form". It cost one
fit: a double-digit record at `.accessibility3` now stacks the row beneath the
numeral (367pt of 362pt); single-digit records fit at every size, and any
record fits at the default size. The larger *Differentiate Without Color* dots
stack there too (397pt). All measured in `FormGuideTests` against the row as
drawn.

**The record's dash is a separator, not a third numeral** (2026-09-25). A
44pt bold en dash was as heavy as the digits and sat tight against them, so
"1–0" read as one lump. `SquadRecordLine.RecordDash` sets it at 60% size,
semibold, in secondary text, with a thin space either side at numeral size,
lifted 0.115× the numeral's size back to the digits' middle (a smaller dash
sits lower). It is one `Text` by interpolation, so the dots still have one
baseline and the numeral one content transition. Squad detail draws the same line — the
crest row and the record line are shared components (`SquadIdentity`,
`SquadRecordLine` in `SquadBand.swift`), so the push opens on the band that was
tapped.

Type goes through `.hooprFont(_:weight:maximumSize:)` in
`Support/Typography.swift`, never `.font(.system(size:))`. The design's literal
point sizes are kept and scaled with `UIFontMetrics` against whichever text
style's default size is nearest, so Dynamic Type works while the default text
size still renders exactly what was drawn. `maximumSize` caps the scaling where
a frame can't grow (the pinned header, fixed-height buttons, 44pt hit targets);
omit it wherever the layout can reflow.

**Appearance follows the device by default, and can be pinned.**
`AppearancePreference` (System / Light / Dark) is stored in `UserDefaults` — a
device preference, not an account one — read by `hooprApp` and applied to the
window itself (`windowAppearance`, which sets the window's
`overrideUserInterfaceStyle` and cross-fades it), so it reaches every screen and
every sheet, including one already up. **Not `.preferredColorScheme`**: that
pinned a sheet to the scheme it was presented in, so the Appearance sheet stayed
in the old palette while the app behind it changed (fixed 2026-10-06). It's
edited from the Appearance row on the profile screen, which is why that row sits
outside `ProfileViewModel.EditableField`: nothing about it touches Firestore.

### Motion

**One vocabulary, in `Support/Motion.swift`** (UI revamp Phase 3). A change
says what *kind* of change it is and the file decides how it moves:
`.hooprSpring` for something the user moved (a selection sliding, a panel
opening, the map's sheet on a detent), `.hooprSnap` for a control's own state
(a radio, a chip, a count, a press), `.hooprSwap` for content replacing content
(the matchmaking card's states, the create sheet's invite step). Entrances use
`.hooprLift` — fade in while rising 8pt, with a quicker fade out for what they
replace — and small things on top of others use `.hooprPop`. **No view writes
its own duration or spring**; the one exception left is `MainTabView`, which a
parallel session owns.

**Reduce Motion turns every kind into the same 0.15s cross-fade**, stops
entrances travelling, stops pressed buttons shrinking and symbols bouncing, and
turns the zoom pushes back into ordinary pushes. The static members read
`UIAccessibility.isReduceMotionEnabled`, because an action closure has no
environment; `MotionTests` pins the rules through the pure functions.

**Nothing animates on first appearance.** Every animation hangs off a change —
`withAnimation` in an action, `.animation(_:value:)` keyed on a value, a
transition on an insertion — so a screen draws in its final state the first
time.

**One named exception: a busy court's glow** (`Motion.Glow`, UI revamp Phase
5). It is an ambient indicator rather than a change — "this court is live
today" — so it runs for as long as it's on screen. It is bounded: only courts
at `CourtHeat.glowsFrom` runs (3) or more, behind the dot so it never moves
layout, still under Reduce Motion, and never the only carrier of how busy a
court is (the count and the heat colour say the same thing).

**A second: the empty-state map's drift** (`Motion.Drift`, 2026-10-05). Home's
"Tonight nearby" preview wanders a few points around an ellipse every 24s,
and its dots ping on the glow's clock. It is an offset of a map drawn
`overscan` larger than its clip, not a camera move — a transform per frame, no
new tiles mid-scroll, and the map view itself is `Equatable` so a tick
re-evaluates only the offset. Bounded like the glow: one decorative map, no
layout moved, a still frame under Reduce Motion (`MotionTests` pins the rest
frame, the seamless loop, and that the drift never uncovers an edge).

**And a third, a change on a clock: the stats scoreboard** (`Motion.Scoreboard`,
2026-10-05). Each slide is an ordinary animated change, so the board draws in
its final state first; what's new is that a timer makes the change. Bounded
hardest of the three, because it moves text: a visible pause control, no
rotation under Reduce Motion or VoiceOver, and no timer while it's scrolled
away or backgrounded. `MotionTests` pins the rules (`isStatic`, `advances`).

The confetti on a confirmed win *is* keyed to a change — the confirmation arriving — and fires
once per device (`CelebratedWinsStore`).

What it's used for:

- **Press feedback:** `.buttonStyle(.hooprPress)` on every button that draws
  its own fill — it shrinks to 97% and dims while held.
- **Live counts roll:** `hooprNumericTransition(_:)` on spots left, the Runs
  count, the record, arrivals on game day, the inbox badge and the friends and
  inbox counts. Not on the radius numeral, which tracks a slider and must not
  lag it.
- **Symbols:** the invite link's and the user ID's copy glyph, the create
  sheet's radio marks, the map card's star and game day's arrival circles swap
  with `.symbolEffect(.replace)`; the inbox tray bounces once when a request
  *arrives* (`hooprBounce(onRiseOf:)`), not when one is answered.
- **Card to detail:** squad detail zooms out of the band's squad or its row,
  and game day out of the match card (`hooprZoomSource` /
  `hooprZoomDestination`, iOS 18's zoom navigation transition).
- **Lists:** Runs' cards fade and shrink slightly as they cross the scroll
  view's edges (`hooprScrollLift`), and a run arriving or leaving moves the
  others rather than jumping them.
- **Haptics** (`.sensoryFeedback`), only for changes the user caused: joining
  a run, joining a waitlist or marking one complete is `.success`; leaving or
  cancelling is a light impact; starting a run, copying a link, marking yourself
  here and a search turning into a match are `.success`. The run haptics hang off
  `lastConfirmation` on `LocalRunsViewModel` and `MapViewModel`, which
  only a write the server accepted sets — a roster changing under the listener
  never buzzes. Match found is keyed on the card going *from searching* to
  matched, so opening the tab onto an existing match is silent.

### Hero washes

`HeroWash` (`Views/Components/HeroWash.swift`, UI revamp Phase 4) is a band's
ground with colour in it: a static, linearly interpolated `MeshGradient` from a
wash into the plain `hooprHeroBand`, which is always drawn underneath so the
colour fades *in* over it when a squad loads. **It carries identity, never
decoration** — the squad's colour on Seasons, squad detail and game day (*whose
squad, which of mine is playing*), the brand's on Login (*what app is this*).
Home carries the brand's (the user's call, 2026-09-23: the home page wanted
"some sort of design" and the logo), with the wordmark above it. Runs and
Profile have no owner colour and stay plain; `ResultView` stays
plain too, because its hero is the winner's crest and a band in one squad's
colour would read as the answer.

### The status bar scrim

The band screens — Home, Runs, Seasons, squad detail, game day, result — have
no bar: the band is the header and it scrolls. `hooprStatusBarScrim()` puts the
status bar's own strip in the page colour, solid behind the clock and fading
over its lower quarter, so scrolled content passes under it rather than under
the clock and battery. **At rest it's invisible** — the band starts below the
status bar — and it sizes itself from its view's position on screen (62pt on
iPhone 17). iOS 26's scroll edge effect was tried first and draws nothing
without real bar content.

### The court glyph

A court is marked with **`Image.court`** (`Views/Components/CourtSymbol.swift`):
a basketball court from above — a three-point arc and the key at each end, the
centre circle, the half-court line — knocked out of a filled tile. **SF Symbols
has no basketball court**; the app used `sportscourt.fill` until 2026-09-23,
and the user pointed out it is a soccer pitch. It is a custom symbol
(`Assets.xcassets/hoopr.court.fill.symbolset`), drawn by
`tools/make_court_symbol.swift` — regenerate it there, never edit the SVG — so
it sizes with `.hooprType(_:)`, sits on a text baseline and takes
`.foregroundStyle` as the system glyph did. It draws about **1.36× wider than
its point size** (the old glyph was 1.56×), which `CourtCardLayoutTests`
measures. Drawn by `CourtTitle` (Home's band, the map's court card, the create
sheet), the profile's home-court line, and the create sheet's invite step.

### Spacing

Named in `Support/Spacing.swift`, in two layers: a **scale** on a 4pt grid
(`hairline` 2, `xs` 4, `sm` 8, `md` 12, `lg` 16, `xl` 20, `xxl` 24, `xxxl` 32) and
the **roles** views should reach for — `pageMargin` (20), `cardPadding` (16),
`interCard` (16), `interRow` (12), `section` (24), and the `Pill` and `Chip`
paddings. The values were already the app's; what was missing was a name, and
the absence is how the Runs tab came to inset its title 20pt and its cards 16.
That tab now uses `pageMargin` throughout — the one intentional layout change
of Phase 1.

**Fixed points, not `@ScaledMetric`.** Text reflows and never shrinks; the space
around it is deliberately not what grows with it, or a reader at
`.accessibility3` loses a third of the width to margins.

**What is not on the scale, on purpose:** corner radii, `ProfileView`'s 10pt
row gap, and `Chip`'s 14 × 9, which is optically tuned against its 13pt label.
They are composition decisions. (Button heights used to be on this list —
seven, for three kinds of button — until Phase 6 gave them three sizes; see
Components below.)

**Every screen now insets its content `Spacing.pageMargin` (20).** The last
four at 16 — `InboxSheet`, `QueueSheet`, `GameDayView`, `ResultView` — moved
with their Phase 2b redesigns on 2026-09-23.

### Components

**Consolidated in UI revamp Phase 6** (2026-09-24), each from copies that had
already drifted. A new screen picks from these rather than drawing its own:

- **`HooprButtonStyle`** (`.buttonStyle(.hooprFilled(_:role:shape:fillsWidth:))`)
  — every filled button. Three **sizes**: `compact` (in a row or a card — Invite,
  Join, a run's actions; drawn 36pt inside a 44pt target), `regular` (a lone
  action at its label's width, 44pt), `large` (a screen's main action across its
  width, 52pt). Four **roles**, each an asserted pairing: `primary`,
  `secondary` (with a `hooprBorder` edge), `destructive` (a red label on
  `hooprFill` — a leave or cancel isn't an error), `unavailable`. **A capsule,
  except a form's submit** (`shape: .form`), which keeps the rounded corners of
  the fields above it — Login and password reset (the user's call). The label
  passes content only; type, colour, padding, height, shape, target and press
  are the style's. It draws no disabled state, because the app has two:
  *pending* keeps full colour with a spinner, *blocked* is dimmed by the caller.
  Plain, unfilled buttons stay on `.hooprPress` — the map card's Leave and
  Cancel run among them since 2026-10-09: quiet `hooprRed` text in a 44pt
  target rather than a destructive pill, inside a row that is no longer a card.
- **`HooprFieldChrome`** (`.hooprFieldChrome(isFocused:)`) — a form's text
  field: `hooprFill`, a 3:1 edge, a 2pt focus ring. Owns
  `HooprField.cornerRadius`, which the `form` button reads. **Every text field
  passes `prompt: .hooprPrompt(…)`** (`Text.hooprPrompt`, same file): the
  system's own placeholder colour measured 2.6–2.9:1 in dark and 1.5:1 in
  light on the Map's and Friends' search fields (live pass, 2026-09-25) — and
  on Login the placeholder is the only label a field has — so the hint is set
  in `hooprSecondaryText`, the ratio the field's own glyphs read at. On the
  map's glass ground that is 4.2:1 in light, the same as the magnifier beside
  it: glass over a map has no fixed ground to assert.
- **`HooprBadge`** — the small uppercase capsule, `tinted` (a status to notice)
  or `filled` (a status the row is read for — the map's "3 spots").
  **`RunStatus`** is the one HOSTING › WAITLIST › FULL ladder that Home, the
  Runs card and the map's card all used to copy. The wash depends on the ground
  (`HooprBadge.Ground`: 12% on a card, 8% on a band), and `ThemeContrastTests`
  reads those same constants. **`HooprCountBadge`** and
  **`HooprNotificationDot`** are the red marks — the inbox count, and a dot
  with no caller since the profile button it marked became the inbox button
  (still in the gallery). `CourtBadges` stays its own component: regular-weight,
  mixed-case facts about a court are a different job.
- **`PlayerAvatar.Size`** — `inline` 28, `roster` 34, `row` 44, `sheet` 56,
  `profile` 72 (the base the profile scales from), named like `SquadCrest.Size`.
- **`CardChrome`** needed no folding: the two drifted copies the Phase 0 audit
  found (`profileRowChrome`, `FriendRow`'s inline card) went with their Phase 2b
  redesigns. Its call sites: `GameCard`, `MatchmakingCard`'s matched state,
  Home's "Tonight nearby" preview, and the bezel of Home's stats scoreboard.
  (The map's run rows were one until 2026-10-09; they are `DividedRows` on the
  sheet now — see `MAP_LAYER.md`.) `CardChrome.cornerRadius` is what the
  last two clip their own content to.
- **Section labels** are `.hooprType(.label)` everywhere now; the last two hand
  spellings (the map's search header, the match card's "Next match") went.

**The component gallery** (`Views/Debug/ComponentGallery.swift`) renders every
colour role, type role, the spacing scale, every button size × role and its
states, every badge on both grounds, avatars, crests and the form guide, cards
and banners, the band washes, glass, and the motion — with appearance and text
size switches over all of it. **Debug builds only**: triple-tap the version
caption at the bottom of Profile. The caption and the gallery are both compiled
out of a release.

---

## Invariants

- Top-level screen selection lives in `RootViewModel.destination`. Don't add a
  fourth presentation path around it.
- `ProfileView` is presented in place of `MainTabView`, never inside it.
- Tab content keeps its state across switches, and that is `TabView`'s job now
  rather than an opacity trick. Don't reintroduce a hand-rolled tab bar: the
  system one is what supplies 44pt targets, Dynamic Type, VoiceOver and hit
  testing over the map. The Friends pane still has the rebuild problem inside
  `ProfileView` — its views are rebuilt on every pane switch — and solves it by
  keeping `FriendsViewModel` and every piece of pane state on the screen.
- The inbox button appears on every tab, Profile included, in
  `InboxButton.Slot`. It is `InboxButton`, not a per-screen copy, because the
  badge rule belongs in one place — and the inbox it opens is one sheet
  presented by `MainTabView`, not one per tab.
- A list screen is built from the `LocalRunsTab` parts — collapsible section
  header *(**withdrawn 2026-09-22** for `LocalRunsTab` itself: Phase 2b
  replaced disclosure with rank — one list ordered by tip-off, ownership drawn
  as a rail. The other two clauses stand)*, one shared card, one write in
  flight — **unless the screen's primary job is an action rather than a list**,
  which is the Friends exception: search
  is a pinned control and the inbox is shell chrome, so only the last of those
  three parts survives there. `ProfileView`'s rows are a fixed set of distinct fields, not a
  list.
- One write in flight is keyed by whatever the screen's rows are *about* —
  `pendingGameId` on Local Runs, `pendingUid` on Friends. A friendship ID can't
  key a search result, because a search result has no friendship yet.
- Anything showing another player renders a deliberate subset of their profile.
  `users` is readable whole by any signed-in account, so that subset is a
  display choice, not privacy — don't reach for a field just because it decodes.
- A card's action is resolved once and reused by its button and its
  confirmation dialog. Don't recompute it at tap time.
- Colours come from `Theme.swift`, including the map's `UIColor` marker tint,
  which bridges from `Color.hooprDarkOrange` rather than restating its RGB. A
  literal colour in a view is a bug — it won't invert.
- Font sizes go through `.hooprFont(...)`. The deliberate exceptions are sized
  as a fraction of a fixed shape and commented as such: `PlayerAvatar`'s initial
  and glyph, `SquadCrest`'s glyph, `FormDot`'s ✓ / ✕, and `CreateSquadSheet`'s
  crest-picker glyphs (20pt in a fixed 44pt cell — the crest glyph's case, and
  missing from this list until the Phase 6 sweep found it). (`ProfileRow`'s
  symbol left the list with its tinted square in the Phase 2b revamp; it now
  scales through `hooprFont` up to a cap that fits its column.)
- Read-only profile fields are expressed by omitting `onTap`, not by a
  disabled-state flag.
- A filled button is `HooprButtonStyle`, a status pill is `HooprBadge`, a
  form field is `hooprFieldChrome`, an avatar's diameter is a
  `PlayerAvatar.Size`. A hand-drawn copy of any of them is how the six button
  heights and three badge ladders happened — see Components above.
- Profile rows are sized by their content. Don't give one a fixed height:
  `.frame(height:)` doesn't clip, so a row whose text needs more room paints
  over its neighbour. This is what the old card mosaic's `minHeight` floors
  existed to work around.
- The Friends pane's two halves stay stateless. Anything they'd hold between
  them would be stranded — the search field pins as a section header while the
  list scrolls in the section body.
- There is **one** notification indicator, and it's `hooprRed`: the inbox
  button's count, on every tab. Don't add a second that points at a screen the
  requests don't live on — the profile button's dot was exactly that, a
  signpost to a screen the inbox was one more tap inside.
- Every colour pairing the UI draws clears WCAG AA, and `ThemeContrastTests`
  holds the line. Contrast is arithmetic on two resolved colours, not taste —
  if a new pairing appears, assert it there rather than eyeballing it. Measure
  the ground a mark *actually* sits on: HOSTING's orange text is on a 12% orange
  wash, not on the card, and that is what took it to 2.78:1 while a check
  against the card said 3.17.
- **Orange is a fill or a mark, never both.** `hooprOrange` fills a surface that
  carries `hooprOnBrand`; anything *read* in orange — text, a glyph, a stroke, a
  spinner or control tint — is `hooprBrandAccent`. `BrandMarkUsageTests` reads
  `Views/` and fails on `hooprOrange` inside `foregroundStyle`, `tint` or
  `stroke`; it never fires on a fill, so a new orange button is free.
- A mark and the wash behind it are two colours. A badge draws its
  mark in `hooprBrandAccent` over a wash of `hooprOrange`; sharing one tint
  between them dulls the wash the moment the mark is deepened.
- A label drawn on the heat ramp is `hooprOnHeat(tier:)`, never `hooprOnBrand`.
- Spacing that means "the page margin", "a card's padding" or "the gap between
  cards" is a `Spacing` role, not a literal.
- A court is rendered through `Court.displayName`, never `name`. The stored name
  repeats "Basketball Court" in an app where everything is one.
- Text locked in a frame that can't grow carries `maximumSize`; text that can
  reflow doesn't. **Never `minimumScaleFactor`** — a hand-rolled header full of
  it is what the native tab bar was adopted to stop needing. Where a row of
  chips stops fitting, `ViewThatFits` takes a column instead of squeezing them:
  the queue sheet's three time chips broke mid-word at `.accessibility3` until
  it did.
- A decorative glyph is `accessibilityHidden` **only** while the thing it stands
  for is named beside it. When a glyph carries meaning alone, label the element
  that contains it — a label on a hidden view is silent, and the hidden view is
  usually right.
- An empty list gets a sentence saying why it's empty, and "nothing here yet"
  is a different sentence from "this failed to load". `hasLoadedGames` /
  `hasLoadedSquads` exist so the two can be told apart.

## See also

- `MAP_LAYER.md` — everything inside the map tab.
- `ARCHITECTURE.md` — what's injected into each of these views.
- `database/USER_PROFILE_WORKFLOW.md` — what backs the profile screen.
