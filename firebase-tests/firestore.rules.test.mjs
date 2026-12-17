import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const PROJECT_ID = 'demo-ledgerpulse';
const ALICE = 'ledgerpulse-user-a';
const BOB = 'ledgerpulse-user-b';
const EVENT_ID = '123e4567-e89b-42d3-a456-426614174000';
const DEVICE_ID = '123e4567-e89b-42d3-a456-426614174001';
const PARENT_ID = '123e4567-e89b-42d3-a456-426614174002';

let testEnvironment;

function eventPath(uid, eventId = EVENT_ID) {
  return `users/${uid}/syncEvents/${eventId}`;
}

function validEvent(uid, eventId = EVENT_ID, overrides = {}) {
  return {
    eventId,
    uid,
    deviceId: DEVICE_ID,
    entityType: 'account',
    entityId: 'account-1',
    operation: 'upsert',
    schemaVersion: 1,
    clientCreatedAt: 1_700_000_000_000,
    payload: { name: 'Cash' },
    serverCreatedAt: serverTimestamp(),
    ...overrides,
  };
}

function verifiedDb(uid) {
  return testEnvironment.authenticatedContext(uid, {
    email_verified: true,
  }).firestore();
}

before(async () => {
  const rules = await readFile(
    new URL('../firestore.rules', import.meta.url),
    'utf8',
  );
  testEnvironment = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules },
  });
});

after(async () => {
  await testEnvironment?.cleanup();
});

beforeEach(async () => {
  await testEnvironment.clearFirestore();
});

test('unauthenticated clients cannot read a private sync stream', async () => {
  const db = testEnvironment.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(db, eventPath(ALICE))));
});

test('unverified users cannot read or create sync events', async () => {
  const db = testEnvironment.authenticatedContext(ALICE, {
    email_verified: false,
  }).firestore();
  await assertFails(getDoc(doc(db, eventPath(ALICE))));
  await assertFails(setDoc(doc(db, eventPath(ALICE)), validEvent(ALICE)));
});

test('a verified user can create and read their own valid sync event', async () => {
  const db = verifiedDb(ALICE);
  const reference = doc(db, eventPath(ALICE));
  await assertSucceeds(setDoc(reference, validEvent(ALICE)));
  const snapshot = await assertSucceeds(getDoc(reference));
  assert.equal(snapshot.exists(), true);
  assert.equal(snapshot.data().uid, ALICE);
});

test('a user cannot read another user\'s sync event', async () => {
  const aliceDb = verifiedDb(ALICE);
  await assertSucceeds(
    setDoc(doc(aliceDb, eventPath(ALICE)), validEvent(ALICE)),
  );

  const bobDb = verifiedDb(BOB);
  await assertFails(getDoc(doc(bobDb, eventPath(ALICE))));
});

test('sync events are immutable after creation', async () => {
  const db = verifiedDb(ALICE);
  const reference = doc(db, eventPath(ALICE));
  await assertSucceeds(setDoc(reference, validEvent(ALICE)));
  await assertFails(updateDoc(reference, { 'payload.name': 'Changed' }));
  await assertFails(deleteDoc(reference));
});

test('event uid must match the authenticated path owner', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(doc(db, eventPath(ALICE)), validEvent(BOB)),
  );
});

test('event and device identifiers must be UUID v4 values', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { deviceId: 'not-a-uuid' }),
    ),
  );
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { eventId: 'not-a-uuid' }),
    ),
  );
});

test('duplicate causal parent IDs are rejected', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        baseEventIds: [PARENT_ID, PARENT_ID],
      }),
    ),
  );
});

test('client-supplied timestamps cannot replace the server timestamp', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { serverCreatedAt: 1_700_000_000_000 }),
    ),
  );
});

test('built-in currency codes cannot be re-added as custom currencies', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        entityType: 'currency',
        entityId: 'USD',
        payload: {
          code: 'USD',
          name: 'US Dollar',
          localizedName: 'US Dollar',
          symbol: '$',
          minorUnitScale: 2,
          isActive: true,
          displayOrder: 1,
          createdAt: 1_700_000_000_000,
        },
      }),
    ),
  );
});

test('a valid custom currency event is accepted', async () => {
  const db = verifiedDb(ALICE);
  await assertSucceeds(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        entityType: 'currency',
        entityId: 'CAD',
        payload: {
          code: 'CAD',
          name: 'Canadian Dollar',
          localizedName: 'الدولار الكندي',
          symbol: '$',
          minorUnitScale: 2,
          isActive: true,
          displayOrder: 100,
          createdAt: 1_700_000_000_000,
        },
      }),
    ),
  );
});

test('unlisted cloud data paths remain denied by default', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(getDoc(doc(db, `users/${ALICE}/privateProfile/main`)));
});
