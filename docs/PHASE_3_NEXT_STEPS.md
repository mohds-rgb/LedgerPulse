# Phase 3 — Source closure and verification boundary

## Source implementation status

1. **Currency foundation (Batch 1):** completed. Currency metadata, built-in seeds, manual rational exchange rates, exact integer conversion, precision-aware formatting, schema v10 migration, and local backup format v3 are implemented.
2. **Currency-aware UI and forms (Batch 2):** completed at source level. Account/budget currency selection, precision-aware entry and formatting, and the Currencies & Exchange Rates screen are implemented.
3. **Cross-currency transfers (Batch 3 / v38):** completed at source level. Linked transfer rows preserve source/destination amounts and an immutable rational rate snapshot. Schema v11 adds nullable snapshot fields without rewriting historical rows.
4. **Currency/rate synchronization and archive support (Batch 4):** completed at source level. Custom currency and manual-rate events are durably queued, ordered in initial snapshots, replayed remotely, included in cloud archives, and permitted by Firestore Rules. Existing linked ledgers receive a metadata backfill.
5. **Backup integrity hardening:** completed at source level. Current backups validate currency references, UUID rate identifiers, rational values, and the link between each cross-currency transfer snapshot and its referenced manual rate record. Legacy v2 backups remain supported.

## Important compatibility behavior

- The six built-in currencies (USD, SYP, EUR, TRY, JPY, BHD) are seeded deterministically on each installation and are not overwritten by cloud events.
- Custom currency definitions are queued before rates and ledger records in a fresh initial snapshot.
- Existing ledgers linked by older builds receive any missing custom currency/rate metadata events even when their initial snapshot was already marked complete.
- Older v38 cross-currency transfer events can be replayed before custom-currency metadata arrives. Their stored amounts and rate snapshots are retained, then revalidated when the missing currency definitions arrive.
- Currency definitions are immutable by code, including minor-unit precision. Exchange-rate records are immutable by UUID; a new rate is a new record, and an existing identifier is never silently rewritten.
- Transfer snapshots are checked against the matching rate record, and their converted amount is checked once both currency precisions are available.
- No automatic rates, floating-point monetary calculations, or historical revaluation were introduced.

## Verification milestone — still pending

The following work remains intentionally deferred to the advanced verification stage:

1. Install/resolve the Flutter and Dart toolchain.
2. Generate Drift sources with `dart run build_runner build --delete-conflicting-outputs`.
3. Run `flutter analyze` and the complete `flutter test` suite; fix any compile, lint, or test failures.
4. Validate Firestore Rules and synchronization using the Firebase Emulator or an approved test Firebase project.
5. Exercise a multi-device scenario covering custom currency creation, manual rate sync, cross-currency transfer replay, conflict handling, and cloud archive export/restore.
6. Build and inspect the Debug APK under the previously approved application ID.

The repository currently does not include `lib/core/database/app_database.g.dart`; code generation is therefore required before analysis/tests. These steps are not represented as completed.

## Phase 3 status

**Phase 3 source implementation is complete. Operational verification remains pending.** Phase 4 must not begin until the owner approves the transition after the verification boundary is addressed.
