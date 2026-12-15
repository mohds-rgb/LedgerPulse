# Phase 3 — Next implementation batches

1. **Cross-currency transfer foundation (v38):** completed at source level. A transfer now stores source and destination minor-unit amounts plus an immutable rational rate snapshot (rate ID, numerator, denominator, source, and effective timestamp) on both linked ledger rows. Same-currency transfers retain equal amounts and no rate snapshot. The conversion uses the currency-specific scales and deterministic half-up integer arithmetic.
2. **Currency/rate sync (next):** add currency and exchange-rate event serialization, validation, dependency ordering, Firestore rules, bootstrap ordering, and cloud archive restore support before claiming custom metadata/rates sync across devices. Cross-currency transfer events carry their complete rate snapshot and validate the converted destination amount.
3. **Backup and migration hardening:** expand validation and migration coverage for custom currencies and rate history, including invalid references and duplicate rate IDs.
4. **Advanced verification milestone:** at the previously agreed point, run Drift code generation, Flutter analyze/tests, emulator checks, and a Debug APK build.

## v38 scope and limitations

- Database schema version: 11; the v10-to-v11 migration adds nullable exchange-rate snapshot columns to existing transaction rows. Existing rows remain unchanged.
- A cross-currency transfer requires an explicitly selected manual rate whose base/quote direction matches the source/destination accounts and whose effective timestamp is not later than the transfer timestamp.
- The destination amount is calculated using `ExchangeRateMath.convertMinor`; no floating-point arithmetic or automatic rate lookup is used.
- The rate snapshot is copied to both transfer rows and included in backup and transfer sync payload serialization.
- Custom currency/rate metadata synchronization is not implemented in this batch. The cross-currency transfer sync event therefore depends on both currency definitions being present on the receiving device. Built-in currency definitions are seeded locally; custom currencies require the next sync batch.
- Flutter/Dart code generation, analyze, tests, emulator validation, and APK build remain deferred. Source-level changes must not be described as runtime-verified.
