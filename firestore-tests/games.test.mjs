// The `games` rules, evaluated rather than read.
//
// `games` is the oldest shared, multi-user state in the app and the only one of
// the original three collections that had never been checked by hand at all —
// `friendships` was walked through once in August, `games` never. Everything
// here was previously guaranteed by reading the ruleset and believing it.
//
// The load-bearing rule is the membership diff: two different people write one
// document, and each may only ever move themselves across the two rosters. It
// is the pattern `squads` and `friendships` were both derived from, so a hole
// here is a hole in the shape three collections share.
//
// The duplicate-roster check is the subtle half of that. A set difference is
// only a faithful proxy for a stored list when the list has no duplicates:
// ['host','me','me','me'] reads as a single addition to a set comparison, so
// without the no-duplicates guard one player consumes every seat and locks the
// run to `full`. `squads.test.mjs` asserts its own copy; this is the original.

import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';

import { assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  limit,
  orderBy,
  query,
  runTransaction,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
} from 'firebase/firestore';

import {
  createTestEnvironment,
  gameDocument,
  readRaw,
  secondsFromNow,
  seed,
} from './harness.mjs';

let testEnv;

before(async () => {
  testEnv = await createTestEnvironment('games');
});

after(async () => {
  await testEnv?.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await seed(testEnv, {
    'games/game-public': gameDocument({
      id: 'game-public',
      hostId: 'host',
      playerIds: ['host', 'regular'],
      maxPlayers: 10,
    }),
    'games/game-private': gameDocument({
      id: 'game-private',
      hostId: 'host',
      isPublic: false,
      playerIds: ['host'],
      queuedPlayerIds: ['waiting'],
      maxPlayers: 10,
    }),
  });
});

// MARK: - Read

test('a public run is readable by any signed-in account, and by nobody signed out', async () => {
  const stranger = testEnv.authenticatedContext('stranger').firestore();
  await assertSucceeds(getDoc(doc(stranger, 'games', 'game-public')));

  const signedOut = testEnv.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(signedOut, 'games', 'game-public')));
});

test('a private run opens by its ID for any signed-in account — the invite link', async () => {
  // The roster *and* the waitlist, and a stranger holding the ID. The read rule
  // is split (2026-10-08): `get` is the invite, and the ID is its credential.
  for (const uid of ['host', 'waiting', 'stranger']) {
    const db = testEnv.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(db, 'games', 'game-private')));
  }

  const signedOut = testEnv.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(signedOut, 'games', 'game-private')));
});

test('a run that does not exist reads as missing, not as refused', async () => {
  // A cancelled run's link has to land on "called off", not on a rules
  // failure — `GameService.fetchGame(id:)` reads a missing document as `nil`.
  // The old single `read` clause dereferenced `resource.data` and refused.
  const stranger = testEnv.authenticatedContext('stranger').firestore();
  const snapshot = await assertSucceeds(getDoc(doc(stranger, 'games', 'game-cancelled')));
  assert.equal(snapshot.exists(), false);
});

test('no query turns up a private run the caller is not on', async () => {
  // The other half of the split: `list` is unchanged, so the ID stays
  // unguessable — there is no query a stranger can run that returns it.
  // This is the whole of the privacy model for an invite-only run: no rule
  // consults `friendships`, so a friend who isn't on the roster is a stranger
  // here. Friends' private runs are deferred deliberately
  // (`context/gaps/FRIENDS.md`).
  const stranger = testEnv.authenticatedContext('stranger').firestore();

  await assertFails(getDocs(query(collection(stranger, 'games'))));
  await assertFails(getDocs(query(collection(stranger, 'games'), where('isPublic', '==', false))));
  await assertFails(getDocs(query(collection(stranger, 'games'), where('hostId', '==', 'host'))));

  // The discoverable shape is still admitted — and returns only the public run.
  const discoverable = await assertSucceeds(
    getDocs(query(collection(stranger, 'games'), where('isPublic', '==', true)))
  );
  assert.deepEqual(discoverable.docs.map((d) => d.id), ['game-public']);
});

// The public listener (`GameService.attachPublicListener`): `region in [the
// cities inside the player's radius]`, `isPublic == true`, `scheduledTime >`
// the visibility cutoff, ordered, limited. The `isPublic == true` clause is
// what lets the rules engine admit it; the city filter narrows the result and
// proves nothing about visibility, which is why a private run in a listed
// city must still stay out.
function discoveryQuery(db, cities) {
  return getDocs(
    query(
      collection(db, 'games'),
      where('region', 'in', cities),
      where('isPublic', '==', true),
      where('scheduledTime', '>', secondsFromNow(-4 * 60 * 60)),
      orderBy('scheduledTime'),
      limit(100)
    )
  );
}

test('the public list is scoped to the cities asked for, and to public runs', async () => {
  await seed(testEnv, {
    'games/game-raleigh': gameDocument({ id: 'game-raleigh', region: 'Raleigh' }),
    'games/game-cary-private': gameDocument({
      id: 'game-cary-private',
      region: 'Cary',
      isPublic: false,
    }),
  });
  const stranger = testEnv.authenticatedContext('stranger').firestore();

  // One city: the seeded public run is in Durham, the private one too.
  const durham = await assertSucceeds(discoveryQuery(stranger, ['Durham']));
  assert.deepEqual(durham.docs.map((d) => d.id), ['game-public']);

  // A radius that reaches the next city over finds its runs as well.
  const both = await assertSucceeds(discoveryQuery(stranger, ['Durham', 'Raleigh']));
  assert.deepEqual(both.docs.map((d) => d.id).sort(), ['game-public', 'game-raleigh']);

  // A city with only a private run returns nothing, not the private run.
  const cary = await assertSucceeds(discoveryQuery(stranger, ['Cary']));
  assert.deepEqual(cary.docs.map((d) => d.id), []);

  // Naming cities is not a way around the visibility clause.
  await assertFails(
    getDocs(query(collection(stranger, 'games'), where('region', 'in', ['Durham', 'Cary'])))
  );

  // Signed out, refused like every other read.
  await assertFails(discoveryQuery(testEnv.unauthenticatedContext().firestore(), ['Durham']));
});

// The Home calendar's month read (`GameService.runs(in:)`): `playerIds
// array-contains uid`, `scheduledTime >= monthStart`, `< nextMonthStart`,
// ordered, limited. A *query* is held to a stricter standard than a document
// read — the rules engine has to prove, from the query's constraints alone,
// that every document it could return is one the read rule admits. So this is
// a different question from the test above, and it needs its own answer: the
// `array-contains` on the caller's own uid is the only thing standing between
// this query and a private run it isn't on.
function monthQuery(db, uid, from, to) {
  return getDocs(
    query(
      collection(db, 'games'),
      where('playerIds', 'array-contains', uid),
      where('scheduledTime', '>=', from),
      where('scheduledTime', '<', to),
      orderBy('scheduledTime'),
      limit(200)
    )
  );
}

// The seeded runs tip off an hour from now. A window around now holds them
// wherever in a month the suite happens to run; one that opens after them
// holds nothing, which is how the range is shown to be doing work.
const MONTH_FROM = () => secondsFromNow(-60 * 60 * 24);
const MONTH_TO = () => secondsFromNow(60 * 60 * 24 * 30);

test('a member can read their month, private runs included', async () => {
  const host = testEnv.authenticatedContext('host').firestore();
  const snapshot = await assertSucceeds(monthQuery(host, 'host', MONTH_FROM(), MONTH_TO()));

  // The public run and the private one both list the host, so both come back.
  assert.deepEqual(snapshot.docs.map((d) => d.id).sort(), ['game-private', 'game-public']);

  // A window that opens after the runs tip off returns none of them.
  const later = await assertSucceeds(
    monthQuery(host, 'host', secondsFromNow(60 * 60 * 3), MONTH_TO())
  );
  assert.equal(later.size, 0);
});

test('a stranger cannot read someone else’s month, and their own comes back empty', async () => {
  const stranger = testEnv.authenticatedContext('stranger').firestore();

  // The same query shape, aimed at the host's uid: the engine cannot prove
  // that every match is public or theirs, and the private run says it isn't.
  await assertFails(monthQuery(stranger, 'host', MONTH_FROM(), MONTH_TO()));

  // Aimed at themselves it is admitted — and finds nothing, not the private run.
  const own = await assertSucceeds(monthQuery(stranger, 'stranger', MONTH_FROM(), MONTH_TO()));
  assert.equal(own.size, 0);
});

test('a waitlisted account’s month is empty: the query is on the roster, not the queue', async () => {
  // The read rule admits `queuedPlayerIds`, so this query is allowed — it just
  // doesn't match the run `waiting` is queued for. Waitlisted runs get no dot.
  const waiting = testEnv.authenticatedContext('waiting').firestore();
  const snapshot = await assertSucceeds(monthQuery(waiting, 'waiting', MONTH_FROM(), MONTH_TO()));
  assert.equal(snapshot.size, 0);
});

test('a month read is refused when signed out', async () => {
  const signedOut = testEnv.unauthenticatedContext().firestore();
  await assertFails(monthQuery(signedOut, 'host', MONTH_FROM(), MONTH_TO()));
});

// MARK: - Create

test('a run is created by its host, alone, inside every bound', async () => {
  const db = testEnv.authenticatedContext('founder').firestore();

  const base = {
    id: 'game-new',
    hostId: 'founder',
    courtId: 'court-9',
    region: 'Durham',
    scheduledTime: secondsFromNow(60 * 60),
    isPublic: true,
    maxPlayers: 10,
    status: 'open',
    playerIds: ['founder'],
    queuedPlayerIds: [],
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };

  // Hosting on someone else's behalf.
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, hostId: 'someone' }));

  // Seeding a roster at creation means writing other people's uids.
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), { ...base, playerIds: ['founder', 'friend'] })
  );
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), { ...base, queuedPlayerIds: ['friend'] })
  );

  // The `id` field mirrors the document ID so the client decodes without a
  // `@DocumentID` wrapper; nothing keeps them honest but this.
  await assertFails(setDoc(doc(db, 'games', 'game-elsewhere'), base));

  // Bounded on both sides: no runs in the past, none parked a year out.
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), { ...base, scheduledTime: secondsFromNow(-60) })
  );
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), {
      ...base,
      scheduledTime: secondsFromNow(31 * 24 * 60 * 60),
    })
  );

  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, maxPlayers: 1 }));
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, maxPlayers: 31 }));
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, courtId: '' }));

  // The court's city is what the public query filters on, so a run without
  // one could never be discovered: missing, empty, mistyped and oversized are
  // all refused.
  const { region: _region, ...withoutRegion } = base;
  await assertFails(setDoc(doc(db, 'games', 'game-new'), withoutRegion));
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, region: '' }));
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, region: 7 }));
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), { ...base, region: 'x'.repeat(101) })
  );

  // `status` is derived, never chosen — one player is not a full run.
  await assertFails(setDoc(doc(db, 'games', 'game-new'), { ...base, status: 'full' }));

  // An unlisted key on a document every signed-in account can read.
  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), { ...base, note: 'bring water' })
  );

  await assertSucceeds(setDoc(doc(db, 'games', 'game-new'), base));
});

test('a create cannot backdate itself to look older than it is', async () => {
  // `createdAt`/`updatedAt` are pinned to `request.time`, which is what makes a
  // server timestamp enforced rather than merely requested.
  const db = testEnv.authenticatedContext('founder').firestore();

  await assertFails(
    setDoc(doc(db, 'games', 'game-new'), {
      id: 'game-new',
      hostId: 'founder',
      courtId: 'court-9',
      region: 'Durham',
      scheduledTime: secondsFromNow(60 * 60),
      isPublic: true,
      maxPlayers: 10,
      status: 'open',
      playerIds: ['founder'],
      queuedPlayerIds: [],
      createdAt: secondsFromNow(-60 * 60 * 24),
      updatedAt: serverTimestamp(),
    })
  );
});

// MARK: - The membership diff

test('joining adds only the caller', async () => {
  const db = testEnv.authenticatedContext('joiner').firestore();

  await assertSucceeds(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  const game = await readRaw(testEnv, 'games/game-public');
  assert.deepEqual(game.playerIds, ['host', 'regular', 'joiner']);
});

test('an invitee joins a private run the way the app does: read, then write, in one transaction', async () => {
  // `GameService.mutateRoster` reads the run inside the transaction to check
  // capacity, so a join is a `get` before it is an update. Under the old single
  // `read` clause the read was refused and the link could open nothing.
  const db = testEnv.authenticatedContext('invitee').firestore();
  const reference = doc(db, 'games', 'game-private');

  await assertSucceeds(
    runTransaction(db, async (transaction) => {
      const snapshot = await transaction.get(reference);
      const { playerIds, queuedPlayerIds, maxPlayers } = snapshot.data();
      const joined = [...playerIds, 'invitee'];
      transaction.update(reference, {
        playerIds: joined,
        queuedPlayerIds,
        status: joined.length >= maxPlayers ? 'full' : 'open',
        updatedAt: serverTimestamp(),
      });
    })
  );

  const game = await readRaw(testEnv, 'games/game-private');
  assert.deepEqual(game.playerIds, ['host', 'invitee']);

  // And now they're on it, it's in their own runs — the listener's shape.
  const mine = await assertSucceeds(
    getDocs(query(collection(db, 'games'), where('playerIds', 'array-contains', 'invitee')))
  );
  assert.deepEqual(mine.docs.map((d) => d.id), ['game-private']);
});

test('a roster write that moves anyone but the caller is refused', async () => {
  const db = testEnv.authenticatedContext('joiner').firestore();

  // Adding a third party alongside yourself.
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner', 'stranger'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  // Joining while dropping someone else. This is also why a freed slot is never
  // handed to the first waitlisted player: promoting somebody means writing
  // their uid, and that is this exact refusal.
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'joiner'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  // Removing someone else while touching nothing of your own.
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  const game = await readRaw(testEnv, 'games/game-public');
  assert.deepEqual(game.playerIds, ['host', 'regular']);
});

test('a duplicated roster entry is refused — the hole the set diff would miss', async () => {
  const db = testEnv.authenticatedContext('joiner').firestore();

  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner', 'joiner', 'joiner', 'joiner'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  // And on the waitlist, which has its own copy of the check.
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular'],
      queuedPlayerIds: ['joiner', 'joiner'],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  const game = await readRaw(testEnv, 'games/game-public');
  assert.deepEqual(game.playerIds, ['host', 'regular']);
});

test('the rosters stay disjoint — nobody is confirmed and waitlisted at once', async () => {
  const db = testEnv.authenticatedContext('joiner').firestore();

  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner'],
      queuedPlayerIds: ['joiner'],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );
});

test('the host cannot leave their own run; a player can', async () => {
  const hostDb = testEnv.authenticatedContext('host').firestore();
  await assertFails(
    updateDoc(doc(hostDb, 'games', 'game-public'), {
      playerIds: ['regular'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );

  const playerDb = testEnv.authenticatedContext('regular').firestore();
  await assertSucceeds(
    updateDoc(doc(playerDb, 'games', 'game-public'), {
      playerIds: ['host'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );
});

test('a run cannot be overfilled, but its waitlist is unbounded', async () => {
  await seed(testEnv, {
    'games/game-full': gameDocument({
      id: 'game-full',
      hostId: 'host',
      playerIds: ['host', 'second'],
      maxPlayers: 2,
    }),
  });

  const db = testEnv.authenticatedContext('joiner').firestore();

  await assertFails(
    updateDoc(doc(db, 'games', 'game-full'), {
      playerIds: ['host', 'second', 'joiner'],
      queuedPlayerIds: [],
      status: 'full',
      updatedAt: serverTimestamp(),
    })
  );

  // The waitlist is where a full run puts you, and it has no ceiling — that is
  // `GameService.mutateRoster`'s fallback, and the rules have to admit it.
  await assertSucceeds(
    updateDoc(doc(db, 'games', 'game-full'), {
      playerIds: ['host', 'second'],
      queuedPlayerIds: ['joiner'],
      status: 'full',
      updatedAt: serverTimestamp(),
    })
  );
});

test('status has to keep agreeing with the roster it ships alongside', async () => {
  const db = testEnv.authenticatedContext('joiner').firestore();

  // Joining a run with room while claiming it is now full.
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner'],
      queuedPlayerIds: [],
      status: 'full',
      updatedAt: serverTimestamp(),
    })
  );
});

test('a roster write cannot edit the run itself', async () => {
  // There is no "edit a run" path at all: court, time, visibility, size and
  // host are immutable once created, so the only thing to secure is that a
  // join cannot smuggle one of them through.
  const db = testEnv.authenticatedContext('joiner').firestore();

  const join = {
    playerIds: ['host', 'regular', 'joiner'],
    queuedPlayerIds: [],
    status: 'open',
    updatedAt: serverTimestamp(),
  };

  for (const smuggled of [
    { courtId: 'court-elsewhere' },
    { region: 'Raleigh' },
    { scheduledTime: secondsFromNow(60 * 60 * 5) },
    { isPublic: false },
    { maxPlayers: 30 },
    { hostId: 'joiner' },
  ]) {
    await assertFails(
      updateDoc(doc(db, 'games', 'game-public'), { ...join, ...smuggled })
    );
  }
});

// MARK: - Completion

test('completion is the host’s alone, and one-way', async () => {
  const playerDb = testEnv.authenticatedContext('regular').firestore();
  await assertFails(
    updateDoc(doc(playerDb, 'games', 'game-public'), {
      status: 'completed',
      completedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );

  const hostDb = testEnv.authenticatedContext('host').firestore();
  await assertSucceeds(
    updateDoc(doc(hostDb, 'games', 'game-public'), {
      status: 'completed',
      completedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );

  // `resource.data.status != 'completed'` is what makes the second write a
  // refusal rather than a re-stamp — there is no un-complete path by design,
  // and a re-stamp would let a host walk `completedAt` forward to keep a
  // participation streak alive.
  await assertFails(
    updateDoc(doc(hostDb, 'games', 'game-public'), {
      status: 'completed',
      completedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );
});

test('a completion cannot be backdated to inflate a streak', async () => {
  const db = testEnv.authenticatedContext('host').firestore();

  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      status: 'completed',
      completedAt: secondsFromNow(-60 * 60 * 24 * 7),
      updatedAt: serverTimestamp(),
    })
  );
});

test('completing and changing the roster are separate writes', async () => {
  // The two update paths carry disjoint key allowlists precisely so one write
  // can never be both.
  const db = testEnv.authenticatedContext('host').firestore();

  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      status: 'completed',
      completedAt: serverTimestamp(),
      playerIds: ['host'],
      updatedAt: serverTimestamp(),
    })
  );
});

test('a completed run stops taking players', async () => {
  const hostDb = testEnv.authenticatedContext('host').firestore();
  await assertSucceeds(
    updateDoc(doc(hostDb, 'games', 'game-public'), {
      status: 'completed',
      completedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    })
  );

  const db = testEnv.authenticatedContext('joiner').firestore();
  await assertFails(
    updateDoc(doc(db, 'games', 'game-public'), {
      playerIds: ['host', 'regular', 'joiner'],
      queuedPlayerIds: [],
      status: 'open',
      updatedAt: serverTimestamp(),
    })
  );
});

// MARK: - Delete

test('cancelling is the host’s alone', async () => {
  const playerDb = testEnv.authenticatedContext('regular').firestore();
  await assertFails(deleteDoc(doc(playerDb, 'games', 'game-public')));

  const strangerDb = testEnv.authenticatedContext('stranger').firestore();
  await assertFails(deleteDoc(doc(strangerDb, 'games', 'game-public')));

  const hostDb = testEnv.authenticatedContext('host').firestore();
  await assertSucceeds(deleteDoc(doc(hostDb, 'games', 'game-public')));
});
