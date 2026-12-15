# Phase 1 accounting UI expansion — delivery notes

Delivery date: 2026-12-14

## Delivered in this archive

- App navigation across Overview, Accounts, Budgets, and Categories.
- Account creation with opening balance, renaming, balance display, and guarded archiving.
- Income and expense entry linked to an active account.
- Built-in and custom category selection.
- Custom income/expense category creation and archiving.
- Same-currency transfers between accounts.
- Transaction editing with a revision snapshot.
- Soft deletion for ledger entries.
- Paired soft deletion for transfers so that both transfer sides stay consistent.
- Recovery screen for soft-deleted transactions, with paired restoration for transfers.
- Transaction revision-history view and safe revert that records the pre-revert values as another revision.
- Versioned JSON backup creation and restoration for accounts, categories, budgets and allocations, transactions, transfer links, and revisions.
- Backup import validation (including SQLite integer-range checks) and atomic database replacement, with explicit destructive-action confirmation.
- Weekly and monthly budget records with optional category allocations, spending progress, and over-limit indicators.
- Database migration from schema version 2 to version 3 for budget storage.
- Transactional account checks for entry creation, transfer creation, and zero-balance account archiving.
- Corrected the previous transaction-edit bug that could write a note into the category field.
- Documentation updated to reflect implemented and deferred features.

## Cost and dependency impact

Added `file_picker` (MIT-licensed Flutter package) for local backup file selection/saving. No subscription, paid service, API, hosting, or billing activation was added. The local-only SQLite/Drift design remains in place.

## Not verified in this environment

Flutter and Dart executables were not available in the current execution environment. Therefore this delivery has not been run through:

- `flutter pub get`
- Drift `build_runner` code generation
- `dart analyze`
- Flutter tests
- Android APK build

The delimiter and relative-import source checks passed, but these are not substitutes for Dart analysis or a Flutter build. `app_database.g.dart` remains a generated local file and is intentionally not included.

## Backup privacy boundary

Backups are plain JSON in this MVP and are not encrypted. They include sensitive financial records; users must store them privately. Restore rejects unsupported format/database versions, validates transfer pairs and account references, and replaces current local data atomically only after explicit confirmation.

## Current implementation boundary

This is an expanded Phase 1 development source package, not a production-ready or release-verified APK. Multi-currency precision and exchange rates, shared groups and settlements, analytics, Survival Mode, authentication/cloud synchronization, localization, and release verification remain future work.
