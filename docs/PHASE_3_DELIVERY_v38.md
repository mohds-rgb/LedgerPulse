# LedgerPulse — Phase 3 Batch 3 (v38)

## Cross-currency transfer foundation

- Added nullable exchange-rate snapshot fields to transaction rows.
- Increased Drift schema version from 10 to 11 and added a forward migration that preserves existing ledger records.
- Extended `AppDatabase.transfer` with an optional manual `exchangeRateId`.
- Same-currency transfers keep their prior behavior and reject an irrelevant rate ID.
- Cross-currency transfers require an existing manual rate with exact source/target direction and an effective timestamp no later than the transfer.
- Destination minor units are calculated using currency precision and exact rational arithmetic.
- Both linked rows store the same rate snapshot. The amounts may differ only for cross-currency transfers.
- Transfer sync payloads serialize the snapshot; remote validation checks pair consistency and recomputes the destination amount.
- Local backup restore preserves snapshot fields and backup validation distinguishes same-currency and cross-currency pairs.

## Verification

- Source and ZIP structural checks only.
- Flutter analyze, Drift generation, tests, Firebase Emulator checks, and APK build were not run (deferred per project decision).
- Currency and manual-rate metadata sync is not included yet; custom currencies must exist on the receiving device before a cross-currency transfer event can be applied.

## Follow-up

Currency and manual-rate metadata synchronization, cloud archive compatibility, and backup integrity hardening were implemented in Phase 3 Batch 4. See `docs/PHASE_3_BATCH_4_DELIVERY.md`. Runtime verification remains deferred.
