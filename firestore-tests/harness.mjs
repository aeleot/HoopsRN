// Shared setup for the Firestore rules suite.
//
// `hooprTests/FirestoreRulesParityTests` reads `firestore.rules` as text and
// checks that the constants mirrored into Swift still agree with it. That is a
// different job from this one, and it says so in its own doc comment: it is not
// a rules evaluator. **This is the evaluator.** A `firebase deploy --dry-run`
// proves the file compiles; only the emulator can prove a write is refused.
//
// Every helper here does one of two things:
//
//  - **Seeding** — writes state a client could never legally write, with rules
//    disabled, so a test can start from a claimed ticket or an accepted
//    friendship without first performing the actions that produce them.
//  - **Acting** — writes through the real rules as a named uid, so the
//    assertion is about the ruleset and nothing else.
//
// Keeping those two apart is the whole discipline: a test that seeds through
// the rules is really testing the seed, and one that acts with rules disabled
// is testing nothing at all.

import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { Timestamp, doc, serverTimestamp, writeBatch } from 'firebase/firestore';

const here = dirname(fileURLToPath(import.meta.url));
const repositoryRoot = join(here, '..');

const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8080';

/** The command that starts what this suite needs. Named in the failure below. */
const START_COMMAND = 'npm run test:rules';

/**
 * Fails loudly when the emulator isn't there.
 *
 * A rules suite that silently passes without an emulator is worse than no rules
 * suite: it reports green for a ruleset it never evaluated, which is exactly
 * the false confidence this harness exists to remove. So the check is a hard
 * failure naming the command, not a skip.
 */
async function requireEmulator() {
  const [host, port] = EMULATOR_HOST.split(':');
  try {
    await fetch(`http://${host}:${port}/`, { signal: AbortSignal.timeout(2000) });
  } catch (error) {
    throw new Error(
      `No Firestore emulator answering on ${EMULATOR_HOST}.\n` +
        `Run the suite with:\n\n    ${START_COMMAND}\n\n` +
        '(that starts the emulator, runs these tests against it, and shuts it down again).\n' +
        `Underlying error: ${error.message}`
    );
  }
}

/**
 * A test environment loaded with **this repository's** `firestore.rules`, read
 * off disk rather than from a copy — the same `#filePath` trick the Swift
 * parity test uses, and for the same reason: a suite testing its own private
 * copy of the rules would keep passing after the deployed ones changed.
 *
 * **Every test file must pass its own `name`.** `node --test` runs files in
 * parallel processes, and the emulator is one shared server: with a single
 * project ID, one file's `clearFirestore()` deletes another file's fixtures
 * mid-run, and the damage surfaces as a rules `Null value error` on a document
 * that was seeded a moment earlier — a failure that reads as a rules bug and
 * isn't one. Projects are separate namespaces in the emulator, so a project per
 * file makes the files independent of each other and of the runner's
 * concurrency. `singleProjectMode` is off in `firebase.json` for exactly this.
 */
export async function createTestEnvironment(name) {
  await requireEmulator();

  const [host, port] = EMULATOR_HOST.split(':');

  return initializeTestEnvironment({
    projectId: `hoopsrn-test-${name}`,
    firestore: {
      rules: readFileSync(join(repositoryRoot, 'firestore.rules'), 'utf8'),
      host,
      port: Number(port),
    },
  });
}

// MARK: - Document builders
//
// Field-for-field with the Swift models, because a document shaped differently
// from what the app writes would test a ruleset nothing exercises. Each takes
// overrides so a test can bend exactly the one field it is about.

export function squadDocument(overrides = {}) {
  const id = overrides.id ?? 'squad-home';
  return {
    id,
    name: 'Rim Reapers',
    nameLower: 'rim reapers',
    leaderId: 'leader-home',
    memberIds: ['leader-home'],
    format: '3v3',
    iconKey: 'basketball.fill',
    colorKey: 'orange',
    region: 'Durham',
    // **Backdated, not "now".** `matchTickets`' create rule now floors on
    // `squad().createdAt` being at least five seconds old — a burst-rate
    // guard against an account minting fresh squads and queueing each one
    // instantly, see `firestore.rules`. A squad seeded a millisecond before a
    // test queues it would trip that floor on every test that isn't
    // specifically exercising it, which is nearly all of them: this fixture
    // represents an *established* squad unless a test overrides it to prove
    // otherwise.
    createdAt: secondsFromNow(-60),
    updatedAt: secondsFromNow(-60),
    ...overrides,
  };
}

export function ticketDocument(overrides = {}) {
  const squadId = overrides.squadId ?? 'squad-home';
  return {
    squadId,
    leaderId: 'leader-home',
    squadName: 'Rim Reapers',
    memberIds: ['leader-home'],
    format: '3v3',
    region: 'Durham',
    courtIds: ['court-1', 'court-2'],
    windowStart: secondsFromNow(60 * 60),
    windowEnd: secondsFromNow(60 * 60 * 5),
    wins: 0,
    losses: 0,
    status: 'open',
    // Same reasoning as `squadDocument`'s `createdAt`: `matchTickets`' delete
    // rule now floors on the ticket itself being at least five seconds old,
    // so a ticket seeded as "just created" would trip that floor the instant
    // any test tried to leave the queue with it.
    createdAt: secondsFromNow(-60),
    expiresAt: secondsFromNow(60 * 60 * 2),
    ...overrides,
  };
}

/**
 * `SeasonGameService.commitMatch` in JavaScript — the three documents the real
 * transaction touches, in one atomic commit.
 *
 * **Atomic is the whole point, so the test has to be atomic too.** A match is
 * now made by one write that creates the `seasonGames` document and spends
 * *both* `matchTickets`, and the rules make each of the three prove the others:
 * the game demands that both tickets end this commit `matched` and pointing at
 * it, and each ticket demands that the game exist afterwards and cast it in the
 * right role. Written one at a time, every one of them is refused — which is
 * exactly what stops a squad being taken out of the pool without getting a
 * match, or getting a match without leaving the pool.
 *
 * A batched write rather than a transaction because these tests have nothing to
 * read first; `getAfter()` sees both the same way.
 *
 * The `overrides` exist so a test can break one leg on purpose — leave a ticket
 * unspent, point one at a different match — and watch the rules refuse the lot.
 */
export function commitMatch(db, game, overrides = {}) {
  const gameId = overrides.gameId ?? game.id;
  const homeSquadId = overrides.homeSquadId ?? game.homeSquadId;
  const awaySquadId = overrides.awaySquadId ?? game.awaySquadId;

  const batch = writeBatch(db);

  if (overrides.skipGame !== true) {
    batch.set(doc(db, 'seasonGames', gameId), game);
  }

  if (overrides.skipHomeTicket !== true) {
    batch.update(doc(db, 'matchTickets', homeSquadId), {
      status: 'matched',
      claimedBy: overrides.claimedBy ?? awaySquadId,
      claimedAt: serverTimestamp(),
      matchedGameId: overrides.homeMatchedGameId ?? gameId,
    });
  }

  if (overrides.skipAwayTicket !== true) {
    batch.update(doc(db, 'matchTickets', awaySquadId), {
      status: 'matched',
      matchedGameId: overrides.awayMatchedGameId ?? gameId,
    });
  }

  return batch.commit();
}

/**
 * A scheduled run, shaped exactly as `GameService.createGame` writes one.
 *
 * `status` is derived from the roster rather than defaulted, because the rules
 * derive it too — a fixture that stored `open` next to a full roster would be
 * refused by `statusMatchesRoster()` on the first update a test attempted, and
 * the failure would look like the update's fault.
 *
 * Backdated timestamps, like `squadDocument`: this is a run that already
 * exists. A test creating one *through* the rules passes `serverTimestamp()`
 * instead, since create pins both to `request.time`.
 */
export function gameDocument(overrides = {}) {
  const id = overrides.id ?? 'game-1';
  const hostId = overrides.hostId ?? 'host';
  const playerIds = overrides.playerIds ?? [hostId];
  const maxPlayers = overrides.maxPlayers ?? 10;

  return {
    id,
    hostId,
    courtId: 'court-1',
    region: 'Durham',
    scheduledTime: secondsFromNow(60 * 60),
    isPublic: true,
    maxPlayers,
    status: playerIds.length >= maxPlayers ? 'full' : 'open',
    playerIds,
    queuedPlayerIds: [],
    createdAt: secondsFromNow(-60),
    updatedAt: secondsFromNow(-60),
    ...overrides,
  };
}

/**
 * A profile, with every key the create allowlist admits and nothing else.
 *
 * The "nothing else" is the point: `email` was once written here, read by
 * nothing, and visible to every signed-in account, because `users` is world-
 * readable and Firestore has no field-level read ACLs. A fixture carrying a
 * stray key would quietly stop testing that allowlist.
 */
export function profileDocument(overrides = {}) {
  const id = overrides.id ?? 'owner';

  return {
    id,
    userName: 'Elliot',
    userNameLower: 'elliot',
    homeCourtId: 'court-1',
    preferredRadius: 10,
    favoriteCourtIds: [],
    createdAt: secondsFromNow(-60),
    updatedAt: secondsFromNow(-60),
    ...overrides,
  };
}

export function friendshipDocument(uidA, uidB, status = 'accepted') {
  const [first, second] = orderedPair(uidA, uidB);
  return {
    uidA: first,
    uidB: second,
    requestedBy: first,
    status,
    createdAt: Timestamp.now(),
    updatedAt: Timestamp.now(),
  };
}

export function inviteDocument(squadId, uid, invitedBy) {
  return {
    squadId,
    uid,
    invitedBy,
    createdAt: Timestamp.now(),
  };
}

/** `Friendship.id(for:_:)` in Swift, and `friendshipId()` in the rules. */
export function orderedPair(uidA, uidB) {
  return uidA < uidB ? [uidA, uidB] : [uidB, uidA];
}

export function friendshipId(uidA, uidB) {
  return orderedPair(uidA, uidB).join('_');
}

export function secondsFromNow(seconds) {
  return Timestamp.fromMillis(Date.now() + seconds * 1000);
}

/**
 * Writes documents with the rules switched off.
 *
 * `docs` is a flat map of `'collection/id'` to data, which keeps a test's
 * fixture readable as a list of what exists rather than as a page of awaits.
 */
export async function seed(testEnv, docs) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const { doc, setDoc } = await import('firebase/firestore');
    for (const [path, data] of Object.entries(docs)) {
      const [collection, id] = path.split('/');
      await setDoc(doc(db, collection, id), data);
    }
  });
}

/** Reads a document past the rules, for asserting what a contested write left. */
export async function readRaw(testEnv, path) {
  let data = null;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const { doc, getDoc } = await import('firebase/firestore');
    const [collection, id] = path.split('/');
    const snapshot = await getDoc(doc(db, collection, id));
    data = snapshot.exists() ? snapshot.data() : null;
  });
  return data;
}
