# LedgerPulse — Phase 3 Batch 4: currency and exchange-rate synchronization

## Implemented at source level

- Added `currency` and `exchange_rate` to the local sync event allowlist.
- Adding a custom currency or manual exchange rate now writes the local record and its durable outbox event in the same SQLite transaction.
- Currency and rate serializers include all fields required to reproduce the local metadata and exact rational rate.
- Initial cloud snapshots enqueue custom currency definitions first, then manual rates, then accounts, budgets, and ledger records.
- Existing linked ledgers are backfilled with missing currency/rate metadata events even when their initial snapshot was already marked complete by an older build.
- The six built-in currencies remain deterministic local seeds and are not overwritten by cloud currency events.
- Currency definitions are immutable by code; in particular, synchronized metadata cannot silently change a currency's minor-unit precision and reinterpret historical amounts.
- Remote currency payloads validate the code, names, symbol, precision, and metadata fields. Remote rates validate UUID identity, currency-code shape, positive numerator/denominator, source, and timestamps.
- Currency/rate cloud events are append-only upserts. Firestore Rules and cloud archive validation reject delete operations for these entity types.
- Exchange-rate rows are inserted without conflict-update semantics, so a later event cannot silently rewrite an existing rate UUID.
- Transfer rate snapshots are cross-checked against a synchronized manual-rate record whenever either side arrives; when currency scales are available, exact destination-amount arithmetic is also checked.
- Accounts and budgets created locally must reference an active currency already present in the ledger.
- Remote replay remains compatible with older v38 transfer events that may precede custom-currency metadata. If a transfer arrives before a custom currency definition, the immutable amounts and rate snapshot are retained; when the missing currency metadata arrives, affected cross-currency transfers are revalidated using exact integer arithmetic.
- Cloud event archives accept the new event types and validate their entity identifiers and allowed operations.
- Firestore Rules allow the new entity types while retaining per-user ownership, verified-email access, append-only event history, and deny-by-default behavior. Currency and rate payload fields, identifiers, precision, rational values, and allowed operations are validated at the rules boundary.
- Local backup format remains v3. Current backups with referenced currencies must include their currency metadata. Exchange-rate IDs and currency pairs are validated, and each cross-currency transfer snapshot must match its referenced manual rate record.

## Tests added or expanded

- Durable outbox events for custom currencies and manual rates.
- Initial snapshot ordering for currencies, rates, and accounts.
- Remote application of currency and rate events.
- Safe handling of out-of-order currency metadata.
- Deferred transfer validation when currency metadata arrives later.
- Rejection of inconsistent deferred transfer amounts.
- Protection against changing an existing currency's minor-unit precision or rewriting a manual exchange-rate UUID.
- Cross-checking transfer snapshots against rate records whether the transfer or rate event arrives first.
- Local backup round-trip for custom currencies and rates.
- Backup validation for missing currency metadata, duplicate rate IDs, and transfer-to-rate snapshot consistency, while preserving legacy v2 imports.
- Cloud archive acceptance of currency/rate events and rejection of delete operations and built-in currency redefinitions.

## Compatibility and boundaries

- Drift schema remains version 11; this batch adds no database table or column.
- Backup format remains version 3; legacy format v2 / backup schema 3 remains importable without currency metadata.
- No floating-point monetary arithmetic, automatic exchange-rate provider, or fabricated rate was introduced.
- No historical transaction or transfer amount is recalculated.
- Firebase Spark remains the intended free-tier target; no paid Firebase feature or billing change was introduced.

## Verification status

The source and test cases are committed, but the Flutter toolchain and Firebase Emulator checks remain deferred under the project plan. The repository does not currently contain the generated `app_database.g.dart` file, so Drift code generation is required before Flutter analysis or tests can run.

This delivery is **source-level complete, not runtime-verified**. Do not treat Phase 3 as production-ready until code generation, Flutter analysis/tests, Firestore Rules validation, multi-device synchronization checks, and the later Debug APK milestone have been completed.
