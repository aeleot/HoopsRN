# hoopsRN — Build and Config

**Scope:** `hoopr.xcodeproj/`, `hooprTests/`, `hooprUITests/`,
`hoopr/Assets.xcassets/`, `hoopr/GoogleService-Info.plist`, `hoopr/Info.plist`,
`hoopr/hoopr.entitlements`, `.gitignore`,
`tools/check_context_drift.py`, `package.json`, `package-lock.json`
**Verified:** 2026-09-24 @ f30e4b2

`Package.resolved` isn't listed separately — it lives under `hoopr.xcodeproj/`
and is covered by it. (Anything backticked between the `Scope` and `Verified`
lines is parsed as an owned path, so notes belong here, below the stamp.)

Project identity, dependencies, the Firebase CLI surface, and what the tests
actually cover. Read this before changing a build setting, adding a dependency,
or assuming something is tested.

---

## Identity

| | |
|---|---|
| Display name | **hoopsRN** (`INFOPLIST_KEY_CFBundleDisplayName`) |
| Bundle ID | `Big-Boss-LLC.hoopr` (tests `…hooprTests`, UI tests `…hooprUITests`) |
| Deployment target | **iOS 18.0** |
| Swift | 5.0 |
| Version | `MARKETING_VERSION` 1.0, `CURRENT_PROJECT_VERSION` 1 |
| Supported platforms | `iphoneos iphonesimulator` |
| Device family | `1` — iPhone |
| Info.plist | **generated** (`GENERATE_INFOPLIST_FILE = YES`), merged with a partial `hoopr/Info.plist` (`INFOPLIST_FILE`) that holds only `CFBundleURLTypes` |
| URL scheme | `hoopsrn` — invite links, `hoopsrn://game/{id}` |
| Entitlements | `hoopr/hoopr.entitlements` (`CODE_SIGN_ENTITLEMENTS`, app target only; Xcode keeps an `.entitlements` file in the synchronized folder out of the bundle without a membership exception — it removed the one added for it): `com.apple.developer.weatherkit`, for the court card's forecast. **Not enough on its own** — see `gaps/CONFIGURATION.md`. |

The Info.plist is generated, so most plist keys are build settings. The location
permission string is `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription` =
"hoopsRN uses your location to show courts and runs near you." Editing it means
editing the build setting, not a file.

**URL types are the exception** (2026-10-08): there is no `INFOPLIST_KEY_`
setting for `CFBundleURLTypes`, so `hoopr/Info.plist` exists holding that one
key, and Xcode merges it over the generated file. It sits inside the
synchronized `hoopr/` folder, so the target carries a
`PBXFileSystemSynchronizedBuildFileExceptionSet` excluding it from Copy Bundle
Resources — without that, the plist is both processed and copied, and the build
fails on two commands producing `Info.plist`. Keep every other key a build
setting. `InviteJoinTests` reads the built app's plist and fails if the scheme
`InviteLink` mints isn't registered.

**The target was iOS 26.5 until 2026-09-20**, and this page used to say the app
had "no 26-only API requirement". That was wrong twice over: the app called
`glassEffect(_:in:)` at five sites and `MKAddress` at one, all iOS 26. Dropping
to 18.0 meant gating them, which is what `Support/Glass.swift` and
`MapTab.openDirections` now do. **18.0, not 17.0**, because
`onGeometryChange`/`onScrollGeometryChange` (four sites, two of them load-bearing
for `MapTab`'s sheet) are iOS 18 and were left alone deliberately.

`XROS_DEPLOYMENT_TARGET = 26.5` is still in all six configurations. It is inert
now that `xros` is off `SUPPORTED_PLATFORMS`, and Xcode rewrites these keys on
its own, so it was left rather than fought with. **It is not a statement that
visionOS is supported.**

**The product was renamed hoopsRN on 2026-08-15, and the rename was deliberately
shallow.** What changed: the home-screen name (`CFBundleDisplayName`), the
sign-in wordmark, the log subsystem (`com.hoopsrn`), the invite URL scheme
(`hoopsrn://`), and the docs. **The location prompt was missed** — this page
claimed it was renamed in 2026-08-15, but the build setting still read "hoopr
uses your location…" until 2026-09-20. What did **not** change, and still says
`hoopr`:
the bundle ID, the Xcode target and scheme names, `CFBundleName`, the
`hoopr/`, `hooprTests/` and `hooprUITests/` directories, the Swift module, and
every `hoopr`-prefixed identifier in `Theme.swift` and `Typography.swift`. The
bundle ID is the reason — `GoogleService-Info.plist` binds
`Big-Boss-LLC.hoopr` to the Firebase app, so changing it needs a new iOS app
registered in the Firebase console (project `hoopsrn-4f1e9`) and a fresh plist,
and it orphans existing installs. If the identifiers are renamed later, the
agreed prefix is `hoops` — `hoopsOrange`, `hoopsFont`.

**File-system-synchronized groups.** All three targets use
`PBXFileSystemSynchronizedRootGroup`; the `Sources` and `Resources` build phases
are literally empty. A new Swift file or resource in `hoopr/` is picked up
automatically — no pbxproj edit. Excluding one takes an exception set on the
group; the only one is `hoopr/Info.plist`'s, above.

## Dependencies

One direct SPM dependency: `firebase-ios-sdk` **12.16.0**
(`upToNextMajorVersion`). Three products are linked into the app target:
**FirebaseAuth**, **FirebaseCore**, **FirebaseFirestore**. Analytics, Messaging,
Storage, Crashlytics are *not* linked, though transitive pins for
GoogleAppMeasurement and the ads on-device conversion SDK appear in
`Package.resolved` — 13 pins total, all transitive apart from Firebase itself.

`Package.resolved` **is** tracked, so the pins above are reproducible. It was
gitignored until 2026-08-21: `.gitignore` carried a blanket `*.xcworkspace`,
which matches the `project.xcworkspace` *directory* inside `hoopr.xcodeproj`,
and the resolved file lives under it — so a fresh clone re-resolved
`upToNextMajorVersion` to whatever was current that day. The pattern is gone;
per-user workspace state is covered by `xcuserdata/`, which matches at any
depth. **Don't reintroduce a `*.xcworkspace` rule** without checking what it
swallows.

`GoogleService-Info.plist` is committed at `hoopr/GoogleService-Info.plist`.

**UI revamp Phase 5 added no package** (2026-09-24, the user's call).
The revamp's brief suggested four and asked for each to be justified
by something built-ins can't do. None cleared that bar:

| Suggested | For | Built instead with | Why not the package |
|---|---|---|---|
| `lottie-spm` | launch, loading, empty states, match found | nothing | No animation assets exist, and the four uses break the prompt's own rules: a launch animation delays the first screen, empty-state motion animates on first appearance, and match found already has a transition and a haptic. |
| `Pow` | banner/card effects, a shine on the hot list | `CourtGlowHalo` (`TimelineView`) and a keyframe `CAAnimation` on the map pin | Phase 3's transitions already cover the entrances; the "live" signal is one curve (`Motion.Glow`) drawn on both screens, which a SwiftUI-only package couldn't draw on a UIKit pin anyway. |
| `ConfettiSwiftUI` | a won match, streak milestones | `ConfettiBurst` (`Canvas` + `TimelineView`, ~100 lines) | Small enough to own, and testable as a pure particle model (`CelebrationTests`). Streaks aren't celebrated at all: they're self-reported counters the brief holds at row weight. |
| `swiftui-introspect` | UIKit escape hatch | — | Nothing needs one. |

**`UserNotifications` needs no dependency and no project change.** It is a
system framework and auto-links; local notifications need no APNs token, which
is why `AppDelegate` still registers nothing. Real push would need FCM
(unlinked) plus a Cloud Function — see `GAPS.md`.

### The JavaScript half

`package.json` at the repo root exists for **one** purpose: running
`firestore.rules` against the Firestore emulator. The iOS app is the product;
this is test tooling.

Three dev dependencies and nothing else — `firebase-tools` (the emulator),
`firebase` (the client SDK the tests drive), and `@firebase/rules-unit-testing`
(which loads the ruleset off disk and mints authenticated contexts). The runner
is Node's built-in `node:test`, **deliberately**: this repository has no
JavaScript test culture to match, and a second test framework is a second thing
to keep working.

`node_modules/` is gitignored and already contained 27 unrelated packages before
any of this — `axios` and its transitives, belonging to
`location-decoder-script/`, which declares them in its own `package.json`.
Somebody ran `npm install` from the repo root. Left alone they are harmless;
deleted, that script needs its own `npm install` in its own directory.
`firestore-tests/README.md` says so, so nobody deletes the wrong thing.

## Assets

`Assets.xcassets` holds `AppIcon.appiconset`, `AccentColor.colorset` (**no
colour defined**) and **`hoopr.court.fill.symbolset`**, a custom SF Symbol of a
basketball court (`Image.court`) — SF Symbols has none, and the system's
`sportscourt.fill` reads as a soccer pitch. **The SVG is generated, never
hand-edited:** `swift tools/make_court_symbol.swift` draws it (add `--preview
out.png` to see it), and its comment explains the one non-obvious constraint —
the path must carry no class and the file no `<style>`, or the compiled asset
draws as a faint black outline that ignores `.foregroundStyle`. Every colour
comes from `Theme.swift`, so nothing else in the code references the catalogue.
`.gitignore` covers the usual Xcode noise plus `node_modules/` and
`*.xcworkspace`.

### Building and signing on this machine

Two traps that look like app bugs (found 2026-09-21):

- **Never put `-derivedDataPath` inside the repo.** The checkout is on a File
  Provider–backed volume, so anything created in it is stamped with
  `com.apple.FinderInfo`, and `codesign` rejects that on the SPM resource
  bundles ("resource fork, Finder information, or similar detritus not
  allowed"). Use the default DerivedData, or a path under `/tmp`.
- **Never use `CODE_SIGNING_ALLOWED=NO` for an app that will be run.** It builds
  and installs, but yields a `linker-signed` binary with no
  `application-identifier` entitlement, so `securityd` denies every keychain
  call (`-34018`) and Firebase Auth reports `ERROR_KEYCHAIN_ERROR` — only after
  a *correct* password, which is why it reads as a password problem. That is
  `AuthError.keychainUnavailable`. Check a build with `codesign -dvvv <app>`
  (want `flags=0x2(adhoc)`, not `linker-signed`).

**Testing next to a running app:** `xcodebuild test` on the booted simulator
launches into the same data container as a live Run session and dies on
Firestore's exclusive LevelDB lock — and makes the user's own runs crash the
same way. Test on a shut-down device with its own `-derivedDataPath`, and count
results from the `.xcresult` (`xcrun xcresulttool get test-results summary`),
not the log. The blank-white-screen variant of the same lock is in `CLAUDE.md`.

**The app icon shipped 2026-09-20.** Three 1024×1024 slots — `AppIcon.png`
(light), `AppIcon-Dark.png`, `AppIcon-Tinted.png` — replacing the 14 declared-
but-empty slots that would have failed submission outright. The 12 `mac` idiom
slots went with the platform trim above.

**It is the launch screen's mark, rendered.** `RootView.LaunchScreen` draws the
`basketball.fill` SF Symbol in `hooprOrange` over `hooprBackground`; the icon is
that same symbol at 1024, in the same two colours, so the home screen and the
app's first frame agree. All three are opaque — App Store Connect rejects an
icon with an alpha channel.

Regenerating it is a build step nobody has automated: the generator lives
outside the repo and the PNGs are committed. To re-render, draw
`basketball.fill` at ~76% of a 1024 canvas, tint it with the `Theme.swift`
values, and flatten onto an opaque background. Verify with:

```bash
sips -g hasAlpha hoopr/Assets.xcassets/AppIcon.appiconset/AppIcon.png
```

## Repo tooling

`tools/check_context_drift.py` is the context dictionary's own pre-check: it
parses every entry's `Scope`/`Verified` header, diffs the owned paths against
the **working tree** (not just `HEAD`, so uncommitted work counts), and reports
which entries are stale. It lives under `tools/` beside the court scripts but
has nothing to do with court data — it's owned here so a change to it doesn't
mark `COURT_DATASET.md` stale.

It **validates that scope paths exist** before diffing, and leads its report
with a `BROKEN SCOPE` section when they don't. That check is the whole reason to
trust the rest of the output: `git diff <sha> -- <path>` exits 0 with empty
output for a pathspec that matches nothing, so before this an entry with a
typo'd scope was reported CURRENT forever — which is exactly how
`database/USER_PROFILE_WORKFLOW.md` sat two weeks stale with a code map
pointing at a deleted file.

**The directories it scans are listed explicitly in `entry_files()`, not
walked** — `context/*.md`, plus `context/database/` and `context/gaps/`. Adding
a subdirectory under `context/` therefore means adding a line to that function,
and forgetting to is worse than a typo'd scope: every entry in the new folder is
silently unchecked forever, with no `BROKEN SCOPE` line to say so, because the
tool never learns the file exists. `INDEX.md` says this too, next to the
`gaps/` description.

It also folds `git status --porcelain`'s untracked files into every entry's
diff, not just `git diff`'s tracked changes. `git diff <sha> -- <path>` only
ever compares content git already knows about, so a brand-new file — created,
never staged — was invisible to this tool from the moment it landed, no matter
whose scope it fell in. Two new test files and `CourtHeat.swift` sat unowned
this way for one drift-check run during the heat-map work before the tool was
fixed to look for them.

```bash
python3 tools/check_context_drift.py
```

## Firebase CLI surface

Four files at the repo root, all version controlled and authoritative — the
Firebase console is not:

```
.firebaserc              → default project: hoopsrn-4f1e9
firebase.json            → rules, indexes, and the Firestore emulator on 8080
firestore.rules          → security rules (source of truth)
firestore.indexes.json   → composite indexes: six, across three collections
```

Any rules or index change must be deployed:

```bash
firebase deploy --only firestore:rules,firestore:indexes
```

`--dry-run` compiles the rules and reads the index file without changing the
project — worth running before any deploy.

Until deployed, writes fail with `permission-denied` and the app shows "Not
allowed to save yet." A newly created database denies everything.

**`singleProjectMode` is off in `firebase.json`, deliberately.** `node --test`
runs the rules files in parallel processes against one shared emulator, so with
a single project ID one file's `clearFirestore()` deletes another file's
fixtures mid-run — surfacing as a rules `Null value error` on a document seeded
a moment earlier, which reads as a rules bug and isn't one. A project per test
file makes them independent of the runner's concurrency.

### A dry-run is not a test

This is the distinction the whole rules suite exists for.
`firebase deploy --dry-run` proves the file **compiles**. It cannot evaluate
whether a write is allowed, and every `allow` in `firestore.rules` had only ever
been *read* until `firestore-tests/` existed.

That stopped being tolerable at `matchTickets`, whose claim is a contested
single-document transaction between two squads' leaders — the one place
correctness depends on Firestore's concurrency guarantees rather than on
anybody's code. It matters again at `seasonGames`' reporting rules, whose entire
subject is two different people agreeing or disagreeing: a property no
single-client test can exercise.

```bash
npm install        # once
npm run test:rules # starts the emulator, runs every *.test.mjs, shuts it down
npm run emulators  # or: keep one running while you iterate
```

Needs a JDK (`brew install openjdk`). The suite **fails loudly** when no
emulator answers rather than skipping, because a rules suite that reports green
for a ruleset it never evaluated is worse than no rules suite at all.

## Tests

There are **two** suites, in two languages, and neither can do the other's job.

- **`hooprTests` — 827 test methods across 50 suites**, from a green
  `-only-testing:hooprTests` run on 2026-11-11, after the Home redesign added
  `HomeWeekTests` and `BadgeTests` and retired the scoreboard's tests.
  Counted from the `.xcresult`, not from the log: interleaved output from
  parallel clones mangles the odd line, and a log grep read this suite as 462
  once. All of them carry real
  coverage; there is no scaffold left in `hooprTests/`. The per-suite table
  below was last fully recounted on 2026-09-25 — only the rows touched since
  carry fresh numbers.
- **`firestore-tests/` — 148 tests across nine files**, from a green
  `npm run test:rules` run on 2026-10-09 against the Firestore emulator. This is
  the only place `firestore.rules` is *evaluated* rather than read; see "A
  dry-run is not a test" above. **All seven collections are covered** as of that
  date — `games`, `friendships` and `users` were backfilled into the harness,
  which had been Seasons-only.

  **`claim-race.test.mjs` is the one that races rather than asserts.** It runs
  two commits against one ticket, and two squads committing against *each
  other*, fifteen rounds each, and requires exactly one match to survive. The
  second of those is a regression test with a known failing baseline: run
  against the pre-fix ruleset it produces two winners and two matches, which is
  the duplicate-match bug users were seeing.

**Every Swift test targets a `nonisolated static` pure function.** No test in
the suite instantiates a service, and there are no service stubs anywhere in
`hooprTests/`. That is a design constraint, not an accident: logic that can't be
reached as a pure function is, in this project, untestable — which is why
`MatchRules` is a free function over two structs rather than a method on
`MatchmakingService`, and why `SeasonGameNotifications` decides what to schedule
while `NotificationService` merely schedules it.

Three suites are the deliberate exceptions, and a fourth bends the rule a
little. Two measure UIKit rather than logic: `TabBarLabelTests` renders a real
tab bar, and `ThemeContrastTests` resolves real colours. The third, `BrandMarkUsageTests`, reads the real
`Views/` source tree the way `FirestoreRulesParityTests` reads
`firestore.rules` — it is the only guard against a view drawing the brand fill
as text, because a contrast test on a role cannot see a call site. A fourth
measurement style would be one too many. `InviteJoinTests` bends it twice,
narrowly: it builds an `InviteRouter` — the one object in `Services/` with no
dependency at all, so there is nothing to stub — and reads the built app's
`Info.plist`, the way `BrandMarkUsageTests` reads the source tree.

| Suite | Cases | Guards |
|---|---|---|
| `SeasonGameTests` | 47 | The derived record and form guide, the report derivation and what a report write contains, who may report and when, create-time validation mirroring the rules, and the queue windows. |
| `MatchRulesTests` | 50 | The pure matchmaker: every hard rule rejecting in isolation, `recordRating`'s prior (one loss doesn't gate, a long lopsided record still does), soft-rule ordering, relaxation over time and the re-scan it needs, window arithmetic across midnight and DST, empty pool, self-match. Lost the stale-claim cases when the atomic commit deleted the window they pinned. |
| `SquadTests` | 38 | Decoding, name and roster bounds, leadership, the icon/colour allowlists. |
| `GameTests` | 43 | Decoding, derived status, form validation, roster membership, visibility, presentation, the invite-link string, distance. |
| `InviteJoinTests` | 21 | The receiving half of an invite: `InviteLink.gameId(from:)` round-tripping every minted form and refusing any URL that would make `Firestore.document(_:)` trap; that the built app's `Info.plist` registers `InviteLink.scheme`; `InviteRouter` holding a request until consumed; every `InviteJoinViewModel.Landing` (over outranks hosting, and the join agrees with the board's `Action`); and the sheet's copy — the waitlist never promoting, the host told the link lets anyone in. |
| `MatchTicketTests` | 22 | Ticket validation, claimability, `isSearching` vs. `isClaimable`, record decoding and `isUnplayed`. |
| `FirestoreRulesParityTests` | 21 | Every bound mirrored between Swift and `firestore.rules`, parsed out of the rules file as text — including the `open` -> `matched` transition and the two burst-rate floors. |
| `LocalRunsViewModelTests` | 38 | Which button a run offers; whether the host may mark a run complete (host-only, not before tip-off, not twice, and a roster of one is still a run); and the friends-on-a-run join: resolving an edge from either side of the stored pair, never counting yourself, both rosters, sorted and deduped, and the badge's own singular/plural copy. |
| `MapViewModelTests` | 21 | `gameCountsByCourt` — the per-court/per-day join behind the map's heat colours and pin counts — plus `rankActive`, the **Now** segment's ordering: soonest run first, distance/name tiebreaks, `isVisible(at:)` filtering, and that every `ActiveCourt` has at least one game. |
| `UserProfileTests` | 17 | Decoding, the radius coercion ladder, name validation. |
| `SquadViewModelTests` | 17 | `invitableUids`, the roster sort, and the region derivation. |
| `ServiceFailureTests` | 23 | Backoff schedule, per-listener recovery, read/write messaging, `FirestoreFailure` classification — and the stale query window: that the foreground hook fires while healthy (which `retryNow()` deliberately does not), and when `GameService` judges its cutoff worth re-attaching for. |
| `MapTabDetentTests` | 22 | The bottom sheet's detent transitions. |
| `FriendsViewModelTests` | 16 | `looksLikeUserId`, search-stream `merged`, `relationship`. |
| `HomeViewModelTests` | 33 | `rankHotCourts` — ordering, the `displayName` tie-break, zero/absent counts dropped, the limit, unknown court ids ignored. |
| `HomeWeekTests` | 25 | The Home redesign's rules: `WeekProgress` (a Monday-first local week by scheduled day in a Sunday-first locale, done outranking booked, a completed run never also booked, an aged-out run neither), the goal bar's segments and the card's words, `WeeklyGoalStore`'s default, persistence and 1–7 clamp, and `HomeViewModel.yourGame` (hidden with nothing, a squad alone, distinct courts and "nearby to try" within 5 mi, hosted by `hostId`, singulars). |
| `BadgeTests` | 14 | The badge catalog (unique ids, ascending ladders, a low first step), progress and its words ("6 more courts to go", clamped counts), which badge is next (furthest along, then fewest to go, then catalog order; none once all are earned), `RunTally`, and `HomeViewModel.badgeInputs`. |
| `SeasonGameNotificationsTests` | 13 | The scheduling plan: three reminders for a future match, none for one already started, stable identifiers across a reschedule. |
| `ClaimPolicyTests` | 13 | Jitter, the three-attempt bound, and the backoff poll. |
| `ThemeContrastTests` | 41 | Every colour pairing the UI actually draws, against WCAG AA — the crest fills against `hooprOnCrest`, `hooprBrandAccent` on every ground a mark sits on (including the 12% and 14% orange washes behind badges and icon tiles, the tightest at 4.76:1), the tab bar's selected item, every heat tier against its label, the elevation ladder, hover fill and strong separator, the hero washes, and — since UI revamp Phase 6 — every `RunStatus` badge on every ground and every `HooprButtonStyle` role, read off the components rather than restated. Replaced the two tests that pinned the brand-as-foreground gap in the failing direction. |
| `MatchmakingViewModelTests` | 12 | `Phase.phase(ticket:nextGame:committedGame:hasSettlingTimedOut:)` — searching vs. settling vs. matched vs. idle, including a spent ticket that outlives its match by hours and a match that never arrives past `settlingGrace`. |
| `CourtSearchTests` | 11 | Court name matching and ranking. |
| `FriendshipTests` | 10 | Decoding, the derived document ID, direction. |
| `CourtHeatTests` | 13 | `CourtHeat`'s rule — count to tier, clamped at both ends — the five stops it resolves to, the ramp's shape, and where the pin label flips from black to white. |
| `SpacingTests` | 3 | That every `Spacing` role which claims to be a step *is* one on `Spacing.scale`, that the scale rises, and that the roles keep their relative order. Not the values — those would just restate `Spacing.swift`. |
| `BrandMarkUsageTests` | 2 | That no view draws `hooprOrange` as a mark (`foregroundStyle`, `tint`, `stroke`), by reading `hoopr/Views/` — balanced-paren aware, so a wrapped ternary is caught — and that the scanner itself can fail. |
| `SeasonsAccessibilityTests` | 4 | Dynamic Type behind the Seasons tab: that a fixed-diameter pill keeps its glyph inside its own circle at every content size, and that the cap making that true is load-bearing. |
| `LocationServiceTests` | 6 | The home-location anchor. |
| `CourtTests` | 6 | `Court.displayName`. |
| `CourtBadgesTests` | 12 | `amenities(for:limit:)` — that narrowing a row's badges never drops a warning (the "Restricted" caution or the "School" notice), that a school notice isn't drawn as a caution, and what VoiceOver and the card's caveat line say. |
| `CourtMarkerTests` | 4 | Marker count formatting and truncation. |
| `TabBarLabelTests` | 3 | That four tab labels fit the narrowest bar at `.accessibility3` — the evidence behind "Seasons" over "Squad". |
| `CelebrationTests` | 21 | UI revamp Phase 5: when a confirmed win throws confetti (yours, once per device, within a week of `confirmedAt`), the on-device store that remembers it, the seeded particle model (nothing appears mid-air, pieces fade rather than vanish), and the busy-court glow's one curve — its threshold, Reduce Motion, and that the map's keyframes are the same curve Home draws. |
| `MotionTests` | 17 | UI revamp Phase 3's vocabulary: Reduce Motion turns every kind into one cross-fade, durations suit 120Hz, presses only dim under Reduce Motion, the tray bounces only on a rise, and the haptics fire on a change the user caused — never on a rebuild. |
| `SquadHistoryRowTests` | 10 | What a history row says from one squad's side: an unconfirmed match never looks like a loss, and a match awaiting the other leader never implies a deadline. |
| `ComponentConsolidationTests` | 9 | UI revamp Phase 6: `RunStatus`'s one priority ladder, the badge's lighter wash on a band, `HooprButtonStyle`'s three sizes (distinct, ordered, a 44pt target each, a large button as tall as a form's field), that only the primary role is filled orange, and `PlayerAvatar`'s named sizes. |
| `GameDayCountdownTests` | 9 | Game day's countdown headline and arrival count, at the same windows the T-0 and T+90 notifications describe. |
| `CourtCardLayoutTests` | 8 | The map court card's header at `.accessibility3`: the controls can't take the name's width, and the court glyph is shed before the name is cut. |
| `ResultCopyTests` | 8 | The result screen's words per state: waiting implies no deadline, and a dispute reads as a disagreement, not a failure. |
| `TypeRoleTests` | 8 | The `HooprTextRole` ladder, including measured scaled sizes at the largest text sizes. |
| `CourtNameTests` | 7 | The map's name-shortening rule: a trailing "Park" goes first, then the court number, and a "Park" inside a name is never dropped. |
| `CreateGameDayPickerTests` | 7 | The create sheet's day chips: which days they offer, and that picking one keeps the time and lands somewhere `Game.validate` accepts. |
| `FormGuideTests` | 8 | The form guide's five dots and "L5": padding, VoiceOver's reading, and whether the row still sits beside the record. |
| `HomeHeroMetricsTests` | 7 | Home's hero measured against the real dataset — the court names that need more than two lines at `.accessibility3`. |
| `CreateGameCopyTests` | 7 | What the create sheet says about invite-only runs — hidden, and open to anyone with the link — and that the share text carries the link after the court and time. |
| `SeasonsRecordSpeechTests` | 3 | The Seasons band's record read aloud as a sentence, singular at one. |

### The rules suite

`firestore-tests/` covers what only an emulator can:

| File | Guards |
|---|---|
| `claim-race.test.mjs` | Two shapes, fifteen rounds each: concurrent clients racing one ticket, and two squads committing against *each other*. **Exactly one match survives either way** — the guarantee the atomic commit rests on, and the second shape is a regression test with a known failing baseline against the pre-fix ruleset. |
| `squads.test.mjs` | The three squad update paths in isolation, the self-join uid diff, the duplicate-roster hole, the invite friendship gate. |
| `match-tickets.test.mjs` | Ticket bounds, the `open` -> `matched` transition (no more `claimed`), and the two burst-rate floors: a squad younger than 5s can't queue, a ticket younger than 5s can't be abandoned and requeued. |
| `season-games.test.mjs` | What authorizes naming another squad — **both** tickets' `getAfter()` proof, not just the home one — the court/window pinning, and the forged-leader refusal. |
| `arrival.test.mjs` | Self-add only, no undo, no duplicates, refused once a match leaves `scheduled`. |
| `results.test.mjs` | Mutual confirmation, evaluated with **two distinct authenticated leaders** — agreement confirms, disagreement disputes, a leader cannot write the other's report or manufacture an agreement alone, a disputed match is resolved by re-reporting, and the per-leader 5s re-touch floor doesn't catch two different leaders' first reports arriving moments apart. |
| `games.test.mjs` | The membership diff `squads` and `friendships` were both derived from — self-moves only, in both directions, plus the duplicate-roster hole, the disjoint rosters, the locked-in host, and the capacity ceiling over an unbounded waitlist. Also the `get`/`list` read split behind invites (2026-10-08): a private run opens by ID for any signed-in account, a missing run reads as absent rather than refused, an invitee joins through the app's own read-then-write transaction, and no query — unfiltered, `isPublic == false`, `hostId ==` — returns a private run to a stranger. Plus the create bounds, and the two update paths kept disjoint: completion is host-only, one-way, un-backdatable, and cannot travel with a roster change. |
| `friendships.test.mjs` | The asymmetric authority: the requester spends theirs at create, and only the *other* participant may accept. The ordered pair and its derived document ID, the participants-only read, the three deletes that are one operation — and the **simultaneous-request collision**, where the second create falls through to the `update` allowlist and is refused. |
| `users.test.mjs` | The key allowlist that makes a world-readable profile safe, asserted on **create** as well as update — the half `email` originally escaped through. Plus owner-only writes, write-once `id`/`createdAt`, the radius and name bounds, deletion refused outright, and the profile/stats paths kept disjoint so a stats sync cannot smuggle a rename. |

`UserProfileTests`, `GameTests` and
`FriendshipTests` run through `Firestore.Decoder` — the same decoder the
services use — so a field rename in the console or in the model fails a test
rather than silently emptying the UI. `ServiceFailureTests` covers error
classification and `ListenerSupervisor`'s backoff, `FirestoreRulesParityTests`
parses `firestore.rules` and fails when a mirrored bound drifts,
`FriendsViewModelTests` covers the Friends pane's three pure decisions, and
`CourtTests` pins `Court.displayName`.

`CourtTests` (six cases) is the only coverage of a `Court`, and it earns its
place because `displayName` is a string substitution rendered on six screens:
boilerplate stripped, a trailing `#2` suffix kept, whitespace collapsed, case
insensitivity, the strip-to-nothing fallback, and a name without the boilerplate
left alone.

`CourtHeatTests` pins `CourtHeat.color(forGameCount:)` by resolved hex — zero
through four games each land on their own stop, everything at or above four
clamps to the same reddish orange rather than indexing off the end of the
array, and a negative count clamps to the quietest stop instead of crashing.
Two further cases assert the ramp's *shape* rather than its values: that every
stop is darker than the one before it, and that the steps are evenly sized. The
hex assertions alone can't distinguish a deliberate retune from one that
accidentally flattens two tiers into looking identical.
`MapViewModelTests` covers the join underneath it:
`gameCountsByCourt` dedupes a game that appears on both `queuedGames` and
`publicGames` (a public run the signed-in user also hosts or joined) down to
one, buckets by calendar day rather than a rolling 24 hours, **counts only runs
still on the board** (not completed, not past `visibilityGrace` — so a pin,
Home's count and the Runs tab agree), and counts a private run the same as a
public one — deliberately, since by the time a game reaches either array the
read rule has already decided this account may see it.

`GameTests` covers the stored `games` shape, pending server timestamps, the
`in_progress` raw value, required-field failures, and the pure rules the client
shares with `firestore.rules`: derived status, roster clamping, membership
queries, and the visibility grace window.

`UserProfileTests` is worth knowing in more detail, because most of it isn't
about decoding at all:

| Group | Guards |
|---|---|
| Decoding | The full stored shape (`Timestamp` → `Date`), a freshly provisioned document (no `homeCourtId`), a missing `userName` failing loudly rather than rendering blank, and unresolved `serverTimestamp()` sentinels not crashing the decoder. |
| `testIgnoresALegacyEmailField` | A document still carrying the purged `email` field decodes fine. Accounts written before the field was removed still exist. |
| Radius coercion | Six cases over `effectivePreferredRadius` — integer values, unset, stored-overrides-default, **zero**, out-of-range, and the range bounds. Zero is the one that matters: a perfectly good `Double` that would silently empty the nearby list. |
| Name validation | Five cases over `UserProfile.validate(userName:)`, including length measured *after* trimming. |

`FriendsViewModelTests` exercises the three `nonisolated static` helpers on
`FriendsViewModel` — they're static precisely so they can be tested without
Firebase, a live service, or a main actor:

| Test group | Guards |
|---|---|
| `looksLikeUserId` | Which typed text is *also* tried as an exact user ID. A 28-char ASCII alphanumeric yes; names, hyphenated IDs, non-ASCII, and absurd lengths no. |
| `merged` | Exact-ID hit ranks first, duplicates collapse by uid, the signed-in user is dropped without consuming a result slot, and the cap holds. |
| `relationship` | Direction read off `requestedBy` from *both* sides of a pair — the case a naive `uidA == me` implementation gets wrong. |

The only scaffold left is `hooprUITests/LaunchTests.swift` (launch + screenshot
attachment). The empty `hooprTests/hooprTests.swift` and the second UI test file
were deleted on 2026-08-15; every file in `hooprTests/` now carries real
coverage.

Worth testing and currently untested: `RootViewModel`'s gating rule,
`MapViewModel`'s plain nearby-radius `ranked(courts:from:)` (as opposed
to `rankActive`, now covered — see above), and the four `mapped(_:)` error
translations. (`MapTab`'s detent transitions were on this list until
`MapTabDetentTests` landed — see the suite table above. The zoom-conversion
round-trip named here until 2026-08-21 is gone — so are the functions.)

---

## Invariants

- The repo is authoritative for Firebase config. Rules edited in the console are
  lost on the next deploy.
- Deployment target, bundle ID, and the location usage string live in
  `project.pbxproj` build settings. `hoopr/Info.plist` holds the URL scheme and
  nothing else.
- New Firebase products must be added as SPM product dependencies *and* used
  only behind the vendor boundary (`ARCHITECTURE.md`).
- **Never hand-edit `project.pbxproj` to add a file.** The project is
  `objectVersion = 77` with `PBXFileSystemSynchronizedRootGroup`: any `.swift`
  file under `hoopr/` or `hooprTests/` is picked up automatically, and system
  frameworks auto-link. Editing it corrupts a synchronized group and the project
  stops opening.
- **Run the Swift suite with `-only-testing:hooprTests`, always.** Without it
  the UI test runner fails to launch (`RequestDenied` from SpringBoard) and
  masks real unit failures — a green-looking run that proved nothing.
- A rules or index change is not verified by a dry-run. Run `npm run test:rules`
  before claiming a rule works.
- A new mirrored bound gets a `FirestoreRulesParityTests` case in the same
  commit. A mismatch surfaces as `permission-denied` at runtime, not as a
  compile error.

## See also

- `database/DATABASE_SCHEMA.md` — the rules these deploy commands ship.
- `ARCHITECTURE.md` — where the SDK is allowed to be imported.
- `GAPS.md` — untested areas and the deployment-target question.
