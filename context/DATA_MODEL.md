# hoopsRN — Data Model

**Scope:** `hoopr/Models/`, `hoopr/Support/Distance.swift`,
`hoopr/Support/InviteLink.swift`
**Verified:** 2026-10-08 @ 976d2cf

`Support/CourtSearch.swift` moved to `MAP_LAYER.md`'s scope — it was listed in
both entries, which `INDEX.md` says scopes must never do. It's a search
algorithm over `[Court]`, not a domain type, and `MAP_LAYER.md` is where it was
actually documented.

The domain types and the contracts attached to them. Read this before
changing a field, adding one, or deciding how something gets persisted. The
field lists themselves are plain on reading the files — what's here is the
reasoning that isn't.

---

## `Court`

`id` is a **stable UUID minted at dataset build time, deliberately not derived
from coordinates.** The build scripts compute it as `uuid5` over the OSM
type/id, so re-extracting later yields the same ID for the same real-world
court — and correcting a court's position never orphans the games, ratings, or
check-ins that will reference it. (The abandoned `courts_updated.json`, since
deleted, used `"lat,lon"` strings as IDs; that's the mistake this avoids.)

`osmType` / `osmId` are retained provenance so a future extract can match
existing records instead of minting duplicates.

`Access` (`public` / `school` / `restricted`) is **derived at build time from
the court's name**, not read from an OSM tag: OSM rarely tags apartment- and
hotel-attached courts as private, so the tag alone would classify them as
playable. Current distribution: 172 public, 32 school, 10 restricted.

`hoops`, `surface`, `isLit`, `isCovered` are optional because OSM tags them
inconsistently — most rows are `null`. `CourtBadges` renders all five on the
list row and the map's detail card. Absent means unknown, so nothing is inferred
and no placeholder badge is shown.

**Nothing filters on them.** The map's filters went on 2026-10-10 — the
user's call, with the band's chip row: three of the four ("Games today",
"Starting soon", "Open spots") were refinements of the Now segment, and the
amenity filters before them (`isLit`, `hoops`, until 2026-08-27) hid 95% of the
map, because `isLit` is `null` for 193 of 214 courts and an absent tag was
excluded. `CourtFilter` and the `CourtActivity` join it took went with them.
The attributes are read only by `CourtBadges`, which shows what is known and
nothing for what isn't.

`displayName` is `name` with the words "basketball court" stripped and the
leftover whitespace collapsed. **Every one of the 214 courts in the dataset is
named `<Place> Basketball Court`**, so the words carry no information in an app
where everything is a basketball court — they only push real names onto a second
and third line. It falls back to the stored `name` when stripping would leave
nothing (a court named only after its type). This is derivation, not storage:
`name` is what the dataset holds and what a regeneration overwrites.
`CourtTests` pins the rule, because a string substitution is exactly what
quietly starts mangling names when the dataset's naming changes.

## `CourtDataset`

The versioned envelope around the bundled file: `version`, `generated`,
`attribution`, `cities`, `courts`. `version` exists so a future CDN-hosted copy
can be compared against the bundled one without parsing the court array.
`CourtService` reads `version` and `attribution` into stored properties. The
attribution is the notice the map sheet shows at the foot of every court list
(and in its empty state), linked to OpenStreetMap's copyright page — read from
the dataset rather than restated, so a rebuilt dataset carries its own.
`version` is still unused.

---

## `AuthenticatedUser` and `AuthError`

`AuthenticatedUser` is just `id` + `email?` — the app's own stand-in so no
`FirebaseAuth.User` escapes `AuthService`.

`AuthError` cases and what each actually means:

| Case | Means |
|---|---|
| `invalidEmail`, `emailAlreadyInUse`, `weakPassword` | The obvious form-level failures. `weakPassword` is Firebase's 6-character minimum. |
| `wrongCredentials` | Maps **both** `.wrongPassword` and `.invalidCredential` — modern Firebase projects with email enumeration protection return the latter for a bad password. |
| `userNotFound`, `userDisabled` | Account-level. With enumeration protection on, `userNotFound` rarely appears. |
| `network`, `tooManyRequests` | Transport and throttling. |
| `notConfigured` | **Authentication was never enabled on the Firebase project at all.** The SDK has no error code for this — it arrives as a generic internal error whose `userInfo` contains `CONFIGURATION_NOT_FOUND`, which is why `mapped(_:)` string-matches for it *before* looking at `AuthErrorCode`. |
| `providerDisabled` | Maps `.operationNotAllowed` — the project exists but email/password sign-in is switched off. |
| `keychainUnavailable` | Maps `.keychainError`. Firebase touches the keychain only **after** the server has accepted the credentials, so this never shows for a wrong password — which is what makes it look like one when a password was right. Almost always a build with no `application-identifier` entitlement (`securityd` denies every access group, `-34018`); see `BUILD_AND_CONFIG.md` on why `CODE_SIGNING_ALLOWED=NO` builds do this. `LoginViewModel` says the session couldn't be stored, not that the password is wrong. |
| `unknown(String)` | Carries `localizedDescription`; `LoginViewModel` shows it verbatim. |

## `UserProfile` and `UserProfileError`

`UserProfile` is Firebase-free by design, like `Court`. Five contracts:

- **Every field here is visible to every other player.** The `users` read rule
  grants any signed-in user and Firestore has no field-level read ACLs, so a
  document is readable whole or not at all. That's why the model has **no
  `email`**: it was stored, read by nothing (the profile screen takes the
  address from `AuthService`), and handed every account's address to every
  other account. Private data belongs in an owner-only subcollection instead.
- **`userName` is a display name, not a unique handle.** Nothing — client or
  rules — enforces uniqueness. The rules only bound it to 1–50 characters.
- **`userNameLower` is derived, never edited.** It's the lowercased mirror
  player search prefix-matches on, produced by `UserProfile.searchKey(_:)` and
  written in the same field map as `userName` — the two must never move
  separately, or a profile becomes findable under a name it doesn't display.
  Optional, because profiles provisioned before search existed don't have one.
- **`id` duplicates the Firestore document ID** so the model decodes without
  optionals for the one field everything keys on.
- **`preferredRadius` controls the nearby courts search range** (1–50 miles,
  default 5). The map tab filters its court list to this radius.

**Never read `preferredRadius` directly — go through `effectivePreferredRadius`
or `validRadius(_:)`.** The field is optional *and* unvalidated for rows that
already exist: `firestore.rules` bounds what a client may write, but nothing
sweeps documents that were seeded by hand in the console. A `0` there is a
perfectly good `Double`, so a plain `?? 5` accepts it and the nearby list
silently empties — every court is further than zero miles away. `validRadius`
treats out-of-range exactly like absent. This is the same class of bug as a
stale `homeCourtId`, and it fails far more quietly.

**Never hand this struct to `setData(from:)`.** `UserProfileService` writes
explicit `[String: Any]` field maps so that server timestamps stay
server-assigned and `createdAt` is never clobbered by a later update. Encoding
the whole struct would send a client-side `createdAt` and be rejected by the
rules anyway.

`createdAt` / `updatedAt` are optional `Date?` because a document read back
before the server resolves a `serverTimestamp()` sentinel carries nulls —
covered by `testDecodesPendingServerTimestamps`.

`UserProfileError`:

| Case | Means |
|---|---|
| `notSignedIn` | No `observedUID` — a write was attempted with no session. |
| `emptyUserName` | Client-side guard before the write; the rules reject it too. |
| `permissionDenied` | Firestore `permission-denied`. **Almost always undeployed rules**, or rules deployed to the wrong project — not a genuine authorization bug. |
| `network` | Maps both `unavailable` and `deadlineExceeded`. |
| `decodingFailed(String)` | The stored document drifted from the model (a renamed field). |
| `unknown(String)` | Anything outside `FirestoreErrorDomain`, or an unmapped code. |

---

## `Game` and `GameError`

The first type describing state more than one person writes. Firebase-free like
the rest; `GameService` owns all encoding.

- **`id` mirrors a Firestore-generated document ID**, not a natural key — a
  person hosts many runs, so there's nothing to key on. It's a stored field
  purely so the model decodes without `@DocumentID`, which is a Firebase
  property wrapper and would move the vendor boundary into `Models/`.
- **`scheduledTime` is non-optional; `createdAt`/`updatedAt` are not.** The
  first is client-supplied and can never read back as an unresolved sentinel;
  the other two are `serverTimestamp()` and can.
- **`status` is derived, never chosen.** `Game.status(playerCount:maxPlayers:)`
  is the client's copy of an expression `firestore.rules` also evaluates. They
  must stay identical — a divergence turns every write into a
  `permission-denied`, which reads like an undeployed ruleset rather than a
  logic bug. It only ever returns `open`/`full` — `completed` is *chosen* by the
  host on its own write path, not derived, which is why it doesn't appear here.
  `inProgress` carries the raw value `in_progress`; nothing writes it.
- **`queuedPlayerIds` is non-optional and always stored**, `[]` when empty. The
  one deliberate exception to the "absent, never null" convention, because the
  update rule diffs both rosters together.
- **`completedAt` is the only thing a completion records**, and it is
  **written by the host**, through `GameService.completeGame(id:)` behind the
  "Mark complete" control on `GameCard` (shipped 2026-09-18). `firestore.rules`
  pins it to `request.time` in the same write that sets `status: completed`, so
  the two can't drift — which is also why the write sends
  `FieldValue.serverTimestamp()` for it and for `updatedAt`. A client `Date`
  would have to equal `request.time` to the nanosecond and is rejected, and
  that is what stops a completion being backdated to inflate a streak. Non-nil
  implies completed, and "completed" means only that the run happened — there's
  no way to record who won, and **no attendance concept either**: a host who
  turned up alone may mark their run complete, which is a deliberate call and
  not an oversight (`gaps/GAMES.md` keeps the reasoning). The write is one-way;
  the rule's `resource.data.status != 'completed'` precondition means there is
  no un-complete path. `in_progress` remains declared and never written.
- **`isVisible(at:)` is what actually retires a run.** The Firestore query's
  cutoff is fixed when its listener attaches, so a session left open for hours
  would keep showing a run that has since aged out. Re-applying the predicate on
  every rebuild is the fix — and keeping it a pure function on the model is what
  makes it testable without Firestore.

  It fixes what is *displayed*, not what is *queried*: the listener keeps
  fetching those rows until something re-attaches it, which is why
  `GameService` re-attaches on foreground once its window has drifted far
  enough. See `ARCHITECTURE.md`.
- **`visibilityGrace` is four hours** (raised from three on 2026-09-20): long
  enough that a run which started late or went long is still joinable, short
  enough that a morning game isn't listed into the afternoon. It is applied in
  two places that must agree — the query's cutoff via `visibilityCutoff(from:)`,
  and `isVisible(at:)` on every rebuild. `SeasonGame.visibilityGrace` is a
  separate three-hour constant sized for a 3v3, and deliberately not tied to
  this one.

- **`inviteLink` is derived from the ID and exists on every run**, public or
  not — whether it's worth showing is a visibility question the views answer.
  The format itself lives in `Support/InviteLink.swift` rather than on the
  model, because the create sheet builds one from a bare document ID before any
  `Game` exists. `GameTests` pins the exact string; see below.

- **`waitlistCaveat` is the one sentence for a waitlist that never promotes**
  — "Waitlist spots don't move up yet — ask the host if someone drops." Shared
  by `GameCard`'s waitlist note and both waitlist states of the invite sheet,
  so one limitation is never described two ways.

**Its display text lives on the model, in one place** — `timeText`, `dayText`
("Tonight" from `eveningStartHour`, 17:00, otherwise "Today", "Tomorrow", or the
date) and `spotsText` ("Full", "1 spot left", "N spots left"), each with a static
form taking a bare `Date` for callers with no `Game` yet (the create sheet). Home,
the Runs card, the map's court card and the create sheet all read them, so a run's
time and spots read identically everywhere.

`GameError` mirrors `UserProfileError` case-for-case where the meanings match
(`notSignedIn`, `permissionDenied`, `network`, `unknown`), and adds
`invalidSchedule`, `gameNotFound`, and `gameClosed`.

## `Friendship` and `FriendError`

One document per pair of people, at `friendships/{uidA}_{uidB}`. Firebase-free
like the rest; `FriendService` owns all encoding.

- **`id` is computed, not stored** — `"\(uidA)_\(uidB)"`. This is the deliberate
  opposite of `Game.id`, and the difference is where the ID comes from: a game's
  is generated by Firestore and has to be mirrored to be seen, while a
  friendship's is *derived* from two fields the document already carries. The
  create rule recomputes it and rejects any mismatch, and its key allowlist has
  no `id` in it, so a stored copy couldn't be written even if it were wanted.
- **`Status` has exactly two cases**, `pending` and `accepted`. Declining,
  cancelling and unfriending delete the document rather than adding a third —
  the same "absence, never a tombstone" call that leaves `Game.Status` without
  a `cancelled`.
- **`Direction` is computed from `requestedBy`, never stored.** `direction(for:)`
  answers "sent, received, or mutual" from the caller's point of view. Storing
  "sent" on one person's copy and "received" on the other's is exactly the
  two-copies-that-can-drift shape the single-document schema exists to avoid.
- **`id(for:_:)` is order-independent**, so both participants compute the same
  document ID from the same pair. Firebase uids are ASCII alphanumeric, which is
  what lets Swift's `<` and the rules language's `<` agree on the ordering.
- **`createdAt`/`updatedAt` are optional** for the usual reason — they're
  `serverTimestamp()` sentinels and read back null until the server resolves
  them. Here that's the *common* case rather than a corner one: the person who
  just sent a request sees their own write before it's stamped, which is why
  `FriendService` sorts an unresolved timestamp to the top rather than the
  bottom.

`FriendError` mirrors `GameError` case-for-case where the meanings match
(`notSignedIn`, `permissionDenied`, `indexRequired`, `network`, `unknown`), and
adds `cannotFriendSelf` and `requestNotFound`.

## `Squad`, `SquadFormat` and `SquadError`

A team, at `squads/{squadId}`. Firebase-free like the rest; `SquadService` owns
all encoding.

- **No `wins` / `losses` / `gamesPlayed`, deliberately.** This is the biggest
  integrity decision in the app and a conscious departure from
  `UserProfile.completedGameCount`. A stored counter on a document you control
  is a number you can type; a record derived from confirmed `seasonGames` is
  arithmetic over documents two different leaders had to agree on. See
  `SeasonGame` below.
- **`nameLower` mirrors `UserProfile.userNameLower`** and is written in the same
  field map as `name`. Never one without the other.
- **`iconKey` and `colorKey` are keys, not values.** A stored hex would bypass
  `Color.hooprSquad(_:)` and with it the appearance-aware mechanism. Both
  allowlists are mirrored in the rules and pinned by
  `FirestoreRulesParityTests`; an unrecognised key resolves to the default
  rather than to a neutral fill, because `hooprFill` is dark in dark mode and a
  black glyph on it would be the one unreadable crest in the app.
- **`format` carries `3v3` from day one** even though nothing else is offered,
  so adding 1v1 or 5v5 is an allowlist entry and a roster bound rather than a
  migration. `SquadFormat` owns `maxRoster` and `duration`.
- **`leaderId` is always in `memberIds`.** The leader can never be removed,
  themselves included — disbanding is their exit, the same shape a `games`
  host's cancel takes.
- **A person is on one squad at a time — enforced by the app, not the schema.**
  `Squad.membershipBlock(among:haveLoaded:viewedBy:joining:)` is the one place
  the rule lives; `SquadService` asks it before `createSquad` and
  `acceptInvite`, and `SquadViewModel.joinBlockedReason(for:)` asks it so the
  inbox stops offering a Join that would be refused. Two details worth knowing:
  it **excludes the squad being joined** (a stale invite to a squad you're
  already on is still consumed quietly), and it treats a squads list that
  hasn't loaded as **unknown, not empty**. Nothing in `firestore.rules` backs
  it — rules can't query — so see `gaps/SEASONS.md` for what that leaves open.

`SquadError` mirrors the others where the meanings match, and adds
`missingRegion` — returned when no court is near enough to name a region from,
because a *guessed* region is worse than none: it partitions the matchmaking
pool into groups that can never see each other, with no error anywhere to
explain why nobody ever matches. It also adds the two cases of the one-squad
rule: `alreadyOnASquad(name:isLeader:)`, which carries what its sentence needs
because the way out differs (a member leaves, a leader can only disband), and
`squadsNotLoaded`.

## `SquadInvite`

One document per squad-and-person pair, at `squadInvites/{squadId}_{uid}` —
structurally `Friendship`, and for the same reason: an ID derived from its own
content makes a duplicate impossible rather than merely deduplicated.

- **`id(for:_:)` mirrors `Friendship.id(for:_:)`**, and unlike it is *not*
  order-independent: the pair is a squad and a person, not two peers.
- Declining, revoking and consuming an accepted invite are all **deletes** — the
  same absence-never-null move `friendships` makes.

## `MatchTicket`, `MatchRules` and `MatchCandidate`

A squad's standing offer to play, at `matchTickets/{squadId}` — **the document ID
is the squad ID**, which structurally enforces one live ticket per squad. There
is no duplicate-entry logic because there is nowhere to put a second row.

- **`MatchRules` is a pure function over two tickets**, a court lookup, an
  anchor and `now`. This is the heart of matchmaking and the one piece whose
  correctness cannot be checked by looking at a screen: a subtly wrong score
  produces a *plausible* match, not a visible bug. It gets real coverage only
  because it takes plain values and returns a `MatchCandidate?`.
- **Hard rules reject, soft rules score.** Disjoint `memberIds` is the one most
  likely to be quietly dropped — a person cannot play themselves — and is
  checked in `MatchRules` *and* `SeasonGame.validate`.
- **`relaxation` is derived from ticket age**, in `0...1`, and widens the court
  radius, the record-proximity tolerance and the window slack. It never widens
  the hard rules. The searching UI reads it directly rather than a timer that
  happens to agree, so "Widening the search" is true *because* the standards
  really are. Ageing fires no snapshot, so a scan that finds nothing re-arms
  itself every `relaxationRescanInterval` (15s) while `MatchRules.rescanDelay`
  says waiting can still help — someone else is queued and relaxation is below
  1. Without that, two squads that rejected each other at t=0 never re-ranked.
- **Record proximity is a gate, not only a score** — 0.35 apart at relaxation 0,
  fully open at 1 — so it changes *when* an uneven match happens, never
  *whether*. This is the hook a skill rating would plug into.
- **Records are compared through `MatchRules.recordRating`, not the raw win
  percentage.** It adds `recordPriorGames` (4) imagined games, half won, so a
  short record reads as the little evidence it is. Raw, a squad's first loss
  read as .000 against an unplayed .500 — the widest gap there is — and held
  the pair apart for ~2.3 minutes of relaxation on the strength of one game.
  Rated, 0–1 is .400 and matches at once; 5–0 against 0–5 (.778 vs .222) is
  still held back.
- **`Status` has exactly two cases**, `open` and `matched`, and the second is
  terminal. There was a third, `claimed`, naming the gap between claiming a
  ticket and writing the match — and a gap is a state two clients can disagree
  about. Two squads that claimed *each other* wrote to two different documents,
  so nothing serialized them, both won, and both created a match. The commit is
  one transaction now, so there is no gap and nothing for `claimed` to name.
  `MatchRules.staleClaim = 90s` went with it: the ninety-second recovery existed
  only to clean up after a claimer that died inside that gap.
- **`isClaimable` and `isSearching` ask different questions of the same
  field.** `isClaimable` is the matchmaker's — may this ticket still be spent,
  asked of both sides of a pair. `isSearching` is the UI's — is this squad still
  looking. They agree today and are kept apart because their reasons differ: a
  spent ticket outlives its match by up to a day, and reading one as a live
  search is what showed a squad a spinner after their match had been played.
- **`wins`/`losses` are denormalized at queue time for ranking only** — display
  and scoring, never the record of truth. `MatchRules.recordRating` reads an
  unplayed squad as `0.5`, not as one that loses everything, which is what
  stops every new squad being ranked against the worst opponents in the pool.

## `SeasonGame` and `SeasonGameError`

A scheduled squad-vs-squad match, at `seasonGames/{gameId}`, and **the document a
squad's record is derived from.** Distinct from `Game` and deliberately not a
variant of it: a run has a host and a roster of individuals, a match has two
squads and a result two leaders had to agree on. Folding them together would
give one model where half the fields are always absent.

- **It names squad IDs, not player uids**, which is what makes squad play legal
  under a rules model where a client may only ever write its own membership. The
  away leader writes one identifier they already own, and the rules verify the
  rest against the home squad's own ticket.
- **The record is a query, not a field.** `record(for:in:)` and
  `form(for:in:limit:)` count confirmed matches by `result`; disputed and
  cancelled ones are structurally excluded because they never reach `confirmed`.
  Both were written before anything could populate them, deliberately — a
  ticket that hardcoded zeros would have kept reading zero after reporting
  shipped, with nothing failing to say so.
- **`reportOutcome` is derived, never chosen**, and is the client's copy of an
  expression `firestore.rules` also evaluates — the same relationship
  `Game.status` has, and the same consequence if the two drift. Two reports
  agreeing is `confirmed` with a `result` equal to both; disagreeing is
  `disputed` with none; one report settles nothing.
- **Each report field is owned by one leader.** `reportField(for:)` answers
  which, off the denormalized leader IDs — which are verified against `squads`
  at create and immutable after, because every later write trusts them for free.
- **`isReportable` excludes `confirmed`.** A leader able to re-report a settled
  match could turn their own loss back into a dispute unilaterally, which is
  weaker than the standard mutual confirmation claims to meet. `disputed` *is*
  reportable, because re-entering a report is the designed way out of one.
- **Scores are cosmetic** and never read by the record.

`SeasonGameError` mirrors the others where the meanings match, and adds
`sameSquad`, `sharedPlayer`, `courtNotOffered`, `timeOutsideWindow`,
`claimExpired`, `notLeader`, `notScheduled`, `notPlayed` and `unknownWinner`.

## `SeasonGameNotifications`

**The pure half of game-day reminders**: which notifications a match needs, when
they fire, their identifiers and their copy, as a function of a `SeasonGame` and
a `now`. `NotificationService` executes the returned plan and decides nothing.

Identifiers are `seasonGame:{id}:{kind}` precisely so a reschedule or a
cancellation **removes and replaces** rather than duplicating. Every decision —
including "this match already started, schedule nothing" — is here rather than
in the service, because a notification that fires at the wrong hour is not
something a screen can show you.

## `InviteLink`

One definition of `hoopsrn://game/{id}`, the URL a host sends to reach an
invite-only run — **minted and parsed in the same file**, so the two halves
can't drift. Two call sites mint it from different starting points — the
create sheet has the document ID `GameService.createGame` returns, the queued
card has a whole `Game` — so the format is a static function with a thin
`Game.inviteLink` convenience over it.

The ID is percent-encoded against unreserved characters only, narrower than
`.urlPathAllowed`, which leaves `/` alone and would let a hand-written ID split
into two path components. Firestore's own IDs are alphanumeric, so this never
fires in practice.

**`gameId(from:)` is the parser, and it treats the URL as hostile input.** Its
result goes to `Firestore.document(_:)`, which *traps* on an ID containing `/`
or an empty one, so a malformed link must stop here rather than crash the app
it was sent to. It splits the *encoded* path before decoding — a `%2F` inside
an ID stays inside it and is then refused, rather than decoding into a
separator — and checks `isWellFormed(gameId:)`, Firestore's own document-ID
rules (non-empty, no `/`, not `.`/`..`, not `__x__`, ≤1,500 bytes). Scheme and
host match case-insensitively and one trailing slash is forgiven.
`GameService.fetchGame(id:)` re-checks `isWellFormed` as a backstop.
`InviteJoinTests` round-trips every minted form through the parser and asserts
the built app's `Info.plist` registers `InviteLink.scheme`.

`nonisolated`, since 2026-10-08 — it is pure string work, and the project's
default `MainActor` isolation would otherwise keep it from the nonisolated
rules that call it.

## `Badge`, `BadgeProgress`, `BadgeInputs` and `RunTally`

Home's badges (2026-11-11), pure and `nonisolated`, in `Models/Badge.swift`.
`Badge` is a threshold (`target`) on a `Metric` — `runs`, `courts`, `hosted`,
`streak`, `squadWins` — with a stable `id`, a `name`, a one-line `goal`, and
the ladder's symbol; `Badge.all` is the starter catalog in sheet order.
`BadgeInputs` holds the five numbers; `BadgeProgress.all(for:)` measures the
catalog against them, and `next(in:)` / `earned(in:)` pick the card's badge and
chips. `countText` clamps ("10 of 10 runs", never "27 of 10"); `remainingText`
is "6 more courts to go" or "Earned". `RunTally.make(completedGames:userId:)`
is the one pass over the completed snapshot — distinct `courtId`s and runs with
you as `hostId` — that both the badges and "Your game" read. **Nothing is
stored**: a badge is as trustworthy as its number, no more (see `Game` on the
self-reported counts). Not `HooprBadge`, the status capsule.

## `ParticipationStats` and `CompletedSync`

Both in `Models/Game.swift`, pure and `nonisolated` (2026-11-13).

`ParticipationStats` is the three numbers denormalized onto the profile —
`completedGameCount`, `participationStreak`, `lastCompletedAt` — built from the
completed snapshot, with `isStored(on:)` to say whether a profile already holds
them. It exists so the write can be skipped when it does
(`HomeViewModel.statsNeedingWrite`). `lastCompletedAt` compares within a
millisecond: Firestore keeps microseconds and a `Date` round-trips through a
`Double`, so the stored instant is never bit-for-bit the computed one.

`CompletedSync` is how `GameService` decides between reading the whole
completed history from the server and reading only what's new. `Checkpoint`
(newest `completedAt` the server confirmed, how many runs were known then, when
the last full read was) is kept per account by `CompletedHistoryStore`.
`plan(checkpoint:cachedCount:now:)` returns `.full` with no checkpoint, with a
cache holding fewer runs than the checkpoint recorded, or with a full read 30
days old — otherwise `.delta(after:)`. `merge(history:delta:)` dedupes by id
(the server's copy wins), newest first, a run with no `completedAt` last, capped
at 500. **Every doubtful case is a full read**, which is the old behaviour.

## `WeekProgress`

Home's "This week" card (2026-11-11), pure and `nonisolated`. Built from
`completedGames` and `queuedGames` by `make(completed:upcoming:now:calendar:)`:
seven `Day`s Monday to Sunday (number, initial, weekday name, `DayState` of
`open`/`done`/`booked`, `isToday`), plus `done` and `booked` counts. **Local
calendar, by `scheduledTime`, Monday forced first** — deliberately not the
streak's UTC ISO week by `completedAt` (see `Game` above), so the two can
disagree about a run late on a Sunday. Done outranks booked on a day; booked
means `isVisible(at:)` and not already done. `segments(done:booked:goal:)`
draws the bar (never longer than the goal); `caption`, `headlineUnit`,
`streakText` and `spokenStrip` are its words. The goal itself is device-only
(`WeeklyGoalStore`, `UserDefaults`), not a model field.

## `CourtForecast` and `ForecastHour`

A court's weather, as the map's court card shows it (2026-11-15). Plain
values — current `Conditions`, today's optional `high`/`low`, an ascending
`hourly` list and the Apple Weather `Attribution` — built by
`CourtWeatherService`, the only file that sees WeatherKit. Never stored.
`conditions(at:)` finds the hour containing a date; `strip(from:minimumCount:runTimes:)`
returns the card's `ForecastHour` cells (`isNow` on the first, `hasRun` on a
run's hour), stretching past the minimum to reach the last run the forecast
covers and ignoring runs already past or beyond it. Formatting is static and
locale-injectable: `temperatureText` (whole degrees in the locale's weather
unit), `precipitationText` (`nil` under 10%), `rangeText`.

## `Distance`

Miles conversion and the `"1.2 mi"` / `"12 mi"` format rule, in one place. The
number and its unit are separately available (`valueText`, `unit`) for the
screens that set the number in a heavier weight than its unit (Home's detail
line); `text` joins them.
Extracted because the nearby-courts list and the Local Runs list measure from
the same origin and render the same string — before this each carried its own
copy of the conversion factor.

---

## Invariants

- `Court.id` is never derived from coordinates. If the dataset is rebuilt, IDs
  must stay stable for the same OSM feature — that's what `uuid5(NAMESPACE,
  osmType/osmId)` in the build scripts guarantees.
- `UserProfile` never goes through `setData(from:)` or `Codable` encoding on
  the write path. Writes are explicit field maps in `UserProfileService`.
- Models import no Firebase module. Adding one moves the vendor boundary.
- `createdAt` is write-once. Nothing may include it in an update payload.
- `preferredRadius` is read through `effectivePreferredRadius` / `validRadius`,
  never directly. Stored rows are not guaranteed to be in range.
- `Game.status` is derived on both sides of the wire. Changing the client
  helper without the matching rules expression breaks every write. The same is
  true of `SeasonGame.reportOutcome` and `derivedResultHolds()`.
- A squad's record is **never stored**. `wins`/`losses` on a `MatchTicket` are a
  queue-time display copy; the record of truth is a query over confirmed
  `seasonGames`. Never add one to `Squad`.
- `MatchRules` takes plain values and touches no service. Its bugs are
  plausible-looking rather than visible, which is exactly why it has to stay
  testable without Firestore.
- A ticket goes `open` -> `matched` and nowhere else, in Swift and in the rules.
  That single transition is what makes "one live match per squad" a server fact;
  `FirestoreRulesParityTests` pins both sides of it.
- A squad's crest is stored as an allowlisted **key**, never a colour. A stored
  hex bypasses the appearance-aware palette.
- A `Friendship`'s direction and document ID are computed from stored fields,
  never stored themselves. Adding either as a field would create a second copy
  that can disagree with the first.
- Distances go through `Distance`. Don't reintroduce a local metres-per-mile.
- Anything user-facing names a court through `Court.displayName`, not `name`.
  Six screens do; a seventh reaching for `name` reintroduces the wrapped
  three-line labels the derivation exists to remove.

## See also

- `database/DATABASE_SCHEMA.md` — the stored shape and the server-side
  mutability contract.
- `COURT_DATASET.md` — where `Court` values come from and how to regenerate
  them.
- `ARCHITECTURE.md` — the vendor boundary these types exist to hold.
