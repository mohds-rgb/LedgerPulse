# Phase 8 Part 4 — Firestore Rules Emulator Verification

## Scope and environment

- Workflow: `.github/workflows/firestore-rules-emulator.yml`
- Successful run: **#4**, ID `50120766542`, commit `4b95211c4ef3196bd0c03614ef2b6495aeef0a17`.
- Emulator project ID: `demo-ledgerpulse` (demo-only; no production Firebase project, credentials, billing, or user data).
- Firestore Emulator: standard edition, port 8080.
- Toolchain: Node.js 24.12.0, Java Temurin 25.0.5.
- Test dependencies are development-only and pinned in `firebase-tests/package.json` plus `firebase-tests/package-lock.json`; lockfile commit: `b50cb36a873fcebbf90b5cf5dc048ec301b8a83e`.
- The workflow uses immutable action SHAs, runs `npm audit --audit-level=high`, and commits the generated lockfile only after successful tests.

## Result

**25/25 Firestore Rules tests passed** in the local emulator. Coverage includes:

1. Unauthenticated access to private sync streams is denied.
2. Unverified users cannot read or create sync events.
3. Verified users can create and read their own valid sync events.
4. Cross-user sync-event reads are denied.
5. Sync events are immutable after creation.
6. Event UID must match the authenticated owner.
7. Event/device identifiers must be UUID v4.
8. Duplicate causal parent IDs are rejected.
9. Client-supplied server timestamps are rejected.
10. Built-in currency codes cannot be re-added as custom currencies.
11. Valid custom-currency events are accepted.
12. Unlisted cloud data paths are denied by default.
13. Active group members can read their group; outsiders cannot.
14. Removed members lose group/member-list access.
15. Only group managers can read pending invitations.
16. Only group managers can create invitations.
17. Active members can create their own valid expense proposals.
18. Non-members cannot create group proposals.
19. Ordinary members cannot approve/reject proposals.
20. Group managers can reject pending proposals.
21. Admins cannot promote another member to admin.
22. Only the group owner can promote a member to admin.
23. Manual participants cannot be promoted to admin.
24. Group managers cannot write a balance without a linked approved entry.
25. Ordinary members cannot update group balances.

The emulator suite tests Firestore Security Rules using simulated authenticated token claims. It does **not** validate Firebase Authentication Console policy, MFA enrollment, App Check enforcement, production credentials, or real multi-device network behavior.

## Node test-toolchain audit

- `npm audit --audit-level=high` completed successfully: **no high or critical findings**.
- npm reported **7 moderate advisories** in transitive test-tool dependencies. The lockfile contains vulnerable nested `glob@10.5.0` and `minimatch@9.0.9` under `archiver-utils` and `exegesis`; top-level `glob@14.0.9` and `minimatch@11.0.15` are newer.
- These packages are used only by the CI emulator tooling and are not included in the Flutter application.
- No cross-major npm overrides were forced: replacing old nested CommonJS dependency lines with newer major versions without validating their consumers could break the Firebase CLI. Keep the seven moderate advisories visible as a development-tool supply-chain follow-up; do not describe the npm toolchain as vulnerability-free.

## Remaining Rules and finance gaps

- This is an initial authorization suite, not the complete group lifecycle matrix. Group creation, invitation acceptance/revocation, manual-member linking/removal transactions, list-query edge cases, and full transaction/concurrency behavior still need dedicated tests.
- The balance rule checks that an update is associated with an approved entry and that the member is included. It does **not** independently recompute the exact expected balance delta or prove that all split amounts sum to the expense total.
- Therefore the critical group-accounting finding LP-SEC-01 remains open. A group manager can still be the source of truth for balance values after a valid entry is linked. Do not use group balances/settlements as authoritative real-money records until a trusted validator exists or the feature is disabled for that use.
- Two-client synchronization, concurrent approvals, restore during concurrent writes, and production Firebase Console settings remain unverified.

## Disposition

The emulator test harness is now operational and its first 25 authorization tests pass. This closes the initial Firestore Rules syntax/authorization test gap only. It does not close group financial integrity, production Firebase configuration, concurrency, local database encryption, Android device validation, or independent penetration testing.
