# Phase 7 — Security test matrix (Part 5)

## Purpose and status

This document defines the security-focused regression cases for LedgerPulse and records the source-level hardening completed in Part 5.

**Execution status:** the Dart tests listed below are authored but have not been executed. Firebase Emulator rules tests, concurrency integration tests, Flutter analysis, dependency resolution, device tests, and builds have not been run. This matrix is a test specification and source-review aid, not evidence that the controls pass at runtime.

## Part 5 source changes

- Exact group split validation now rejects member identifiers that are empty, padded with surrounding whitespace, or longer than 80 characters.
- Exact group split validation continues to cap the participant count at 50 and require the sum of all non-negative allocations to equal the proposal amount exactly.
- Settlement validation now rejects debtor or creditor balances outside the application's safe integer minor-unit range before checking direction and overpayment.
- Added regression tests for oversized/non-canonical participant IDs, participant-count overflow, and out-of-range settlement balances.

## Automated Dart regression tests (authored; not run)

| Area | Test file | Required behavior |
|---|---|---|
| Expense splitting | `test/features/groups/group_split_calculator_test.dart` | Deterministic equal/weighted splits; exact total; safe integer handling; reject duplicate, oversized, padded, empty, or excessive participant IDs; reject non-positive weights and mismatched allocations. |
| Group balance replay | `test/features/groups/group_balance_calculator_test.dart` | Exact expense/settlement replay; reject malformed split totals, unsupported values, and balance overflow; reject settlements that overpay or have invalid debtor/creditor direction; reject unsafe input balances. |
| Local cloud-operation queue | `test/core/providers/cloud_operation_queue_test.dart` | Operations execute in submission order; a failed operation does not permanently block later queued work. |
| Encrypted export envelope | `test/core/backup/encrypted_backup_envelope_test.dart` | Authenticated round-trip; no plaintext payload; wrong password, tampering, payload-type mismatch, and unsupported KDF parameters are rejected. |
| Authentication error privacy | `test/features/auth/auth_error_message_test.dart` | Sign-in error variants do not reveal account existence; registration and unknown provider errors do not expose provider exception text. |

## Firebase Emulator Rules test matrix (required at advanced verification)

These cases require a disposable Firebase test project and Emulator Suite. They are not represented as passing tests in this repository yet.

### Authentication and private sync events

1. Unauthenticated clients cannot read or create private sync events.
2. An authenticated but unverified account cannot read or create private sync events.
3. A verified user can read only their own sync-event namespace.
4. A user cannot create an event with another UID, a mismatched event ID, an invalid device UUID, an unsupported entity type, or an oversized/invalid payload.
5. A sync event cannot be updated or deleted after creation.
6. Unmatched document paths are denied by the final recursive deny rule.

### Shared-group isolation and roles

1. A non-member cannot read a group, its members, balances, invitations, proposals, or approved entries.
2. A removed member cannot perform new reads or writes after removal.
3. A normal member cannot promote members, remove other members, or change group settings.
4. An admin cannot change the owner role or promote a manual participant to admin.
5. Only the owner can grant or revoke admin role, subject to the existing owner protections.
6. A manual participant cannot authenticate, invite, or exercise manager privileges.
7. A group member cannot read or mutate another user's private ledger namespace.
8. A new member cannot join without a valid, unexpired, email-bound invitation.
9. Invitation reuse, wrong-email acceptance, expired acceptance, and unauthorized invitation revocation are denied.
10. Linking a manual participant to a verified account preserves the manual ledger identity and cannot be performed without the matching accepted invitation.

### Group accounting and concurrency

1. Pending proposals do not create approved entries or change balances.
2. Rejected proposals do not create approved entries or change balances.
3. An approved proposal creates one immutable approved entry and updates each affected balance atomically.
4. Replaying an approval request cannot create a second approved entry or apply balance deltas twice.
5. Two concurrent decisions for the same proposal result in at most one successful approval/rejection transition.
6. Two concurrent proposals affecting the same balance do not silently overwrite each other's balance changes.
7. A proposal with mismatched split totals, invalid participant IDs, unsupported currency, invalid amount, or inactive participants is rejected.
8. A settlement cannot exceed either the debtor's outstanding debt or the creditor's outstanding credit.
9. Approved entries and balance history cannot be edited or deleted by clients.
10. Attempted balance writes not linked to the matching approved entry are denied.

**Known trust limitation:** current Firestore Rules validate roles, document shapes, proposal linkage, and bounded values, but they do not independently recompute every split total and balance delta. The client currently performs the accounting calculation inside a Firestore transaction. Emulator tests can verify the implemented rules, but cannot turn this client-trusted accounting model into a trusted server-side ledger. This remains a critical release gate for real-value group finance.

### Restore, synchronization, and cross-device behavior

1. Duplicate event uploads are idempotent and do not duplicate ledger effects.
2. A restore with a mismatched account UID or malformed causal metadata is rejected.
3. Restore postflight verification detects missing, altered, or extra event records.
4. A concurrent event arriving during restore is preserved or causes a safe abort; it is never silently discarded.
5. Revoked membership blocks future server access, while the product's privacy copy accurately states that previously downloaded local data cannot be remotely erased.
6. Tests explicitly distinguish the in-process operation queue from cross-process and cross-device concurrency; no distributed-lock guarantee is assumed.

## Release gates and evidence

- Run `flutter pub get`, `flutter analyze`, and the complete `flutter test` suite using the approved Flutter toolchain.
- Add and run Firebase Emulator tests for the rules matrix above with verified and unverified identities and at least two concurrent clients.
- Exercise restore, duplicate upload, approval replay, membership revocation, and offline/online transitions on disposable test data.
- Review test output and emulator logs for accidental financial or personal data disclosure.
- Do not enable production App Check enforcement, change Firebase billing plans, or add paid infrastructure as part of this matrix.
- Do not claim production readiness or vulnerability-free status based only on unit tests or emulator tests; independent security assessment remains separate.

## Part 5 completion checklist

- [x] Reviewed existing group split, balance replay, and local operation queue tests.
- [x] Hardened exact split member identifier validation.
- [x] Hardened settlement input balance range validation.
- [x] Added regression tests for both hardening changes.
- [x] Documented the Firebase Rules, authorization, accounting, restore, and concurrency test matrix.
- [ ] Dart tests and static analysis executed — deferred; not run.
- [ ] Firebase Emulator Rules and multi-client concurrency tests executed — deferred; not run.
- [ ] Independent penetration test — not performed.
