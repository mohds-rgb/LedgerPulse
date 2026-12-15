# Phase 3 — Currency and exchange-rate foundation (Batch 1)

## Included
- Currency metadata table with code, English/localized names, symbol, minor-unit scale, active state, and display order.
- Seeded deterministic metadata for USD (2 decimals), SYP (2), EUR (2), TRY (2), JPY (0), and BHD (3). No exchange rates are seeded or inferred.
- Manual exchange-rate table stores a rational value (`numerator / denominator`), base/quote direction, source, effective timestamp, and creation timestamp.
- Exact integer/BigInt conversion with explicit half-up rounding to the nearest target minor unit.
- Money formatting accepts currency-specific decimal precision while preserving the existing USD default for call sites not yet migrated.
- Database schema migration from v9 to v10 creates the two tables and seeds currency metadata without modifying historical amounts or currency codes.
- Local JSON backup format v3 includes currency metadata and manual rates. Legacy format v2 / backup schema 3 remains importable; missing currency metadata is reconstructed from deterministic defaults.

## Important boundaries
- No live exchange-rate provider or network request is used. Rates must be entered manually and must include a source and effective date.
- Historical transactions remain in their original account currency and amount. Rate edits never revalue prior records.
- Account/transaction currency equality remains unchanged. Cross-currency transfer workflow and persisted conversion snapshots are not part of this batch.
- Currency and rate cloud synchronization is not yet implemented. Custom currencies and rates must not be treated as synchronized across devices; this is a required follow-up before multi-device currency support is declared complete.
- Currency selection in account/budget creation screens and precision-aware display integration are scheduled for the next UI batch.
- Operational Flutter analysis, tests, emulator verification, and APK build remain deferred under the owner's existing instruction.

## Follow-up

Custom currency and manual exchange-rate synchronization, originally listed as a follow-up, was implemented at source level in Phase 3 Batch 4. See `docs/PHASE_3_BATCH_4_DELIVERY.md`. Runtime verification remains deferred.
