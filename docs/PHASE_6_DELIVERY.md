# Phase 6 — Localization & UX Delivery

## Branch and scope

- Branch: `phase-6-localization-ux`
- Base: `phase-5-analytics-survival-mode`
- The phase is isolated. No merge into `main`, Phase 4, or Phase 5 is performed.
- No new paid service, subscription, API, or dependency was introduced for localization.

## Delivered at source level

- Added Flutter's official Material, Widgets, and Cupertino localization delegates.
- Registered English (`en`) and Arabic (`ar`) as supported locales.
- Added locale resolution: Arabic devices select Arabic; other device locales fall back to English.
- Added an in-app language switch in the main navigation.
- Persisted the selected language locally using an allow-listed `en`/`ar` preference file in the application support directory; only the language code is stored, never financial or account data.
- Expanded Arabic/English coverage for secondary group-management, expense/settlement request, sign-in, cloud archive, and recovery copy.
- Completed a focused shared-group UI localization pass: section headings, invitation/link dialogs, private-sharing instructions, and fallback labels now use the active language. Member names, group/invitation IDs, user descriptions, and currency codes remain unchanged as data.
- Completed a focused synchronization and cloud-recovery localization pass: account creation/sign-in, email verification, password reset, App Check notices, sync status, conflict review and resolution, and archive recovery prompts now provide Arabic/English UI copy.
- Replaced provider-authored authentication error text in the synchronization screen with a local allow-listed Firebase error-code mapping and generic fallback messages; raw provider exception messages and error details are not shown.
- Localized conflict entity labels and fixed explanatory prefixes while preserving account/category names, descriptions, currency codes, amounts, and device identifiers as original data.
- Completed a focused secondary-screen localization pass for deleted-record recovery: empty states, deleted transfer/transaction descriptions, restore confirmations, and recovery feedback now use Arabic/English copy while transaction categories remain user data.
- Completed analytics secondary-copy localization for resilience status descriptions and estimated runway labels; month values and all underlying calculations remain unchanged.
- Completed additional budget, category, and currency helper-copy localization, including budget progress/remaining labels, category archive confirmation, currency symbol/source labels, and empty exchange-rate guidance.
- Reviewed account, budget, category, currency, transaction, transfer, and group expense/settlement forms. Field labels, required/positive-amount validation feedback, save errors, and currency precision guidance use Arabic/English UI copy while preserving the original validation conditions and integer-minor-unit parsing.
- Added explicit decimal-precision helper text to category budget limits and group expense, exact-share, and settlement amount fields; no financial parsing or split arithmetic was changed.
- Corrected the manual exchange-rate positive-integer validators to receive the active `BuildContext` explicitly, so their Arabic/English validation message resolves correctly.
- Removed invalid `const` qualifiers from transaction-history and transfer empty/error widgets whose text depends on the active locale.
- Corrected locale-dependent widgets that were incorrectly marked `const`, so localized text can be resolved from the active `BuildContext`.
- Added shared locale-aware UI copy helpers in `lib/core/localization/ledger_text.dart`.
- Applied Arabic/English copy to primary navigation and key controls, dialogs, status messages, and empty/error states across overview, accounts, budgets, analytics, categories, groups, synchronization, currencies, and deleted-record recovery.
- Set Intl's default locale from the active app locale so Intl-backed dates and number grouping follow the selected language.
- Updated monetary amount formatting to use the active locale's decimal separator and localized digit formatting while retaining integer minor-unit arithmetic and the original currency code; added a focused locale-formatting test.
- Corrected locale-dependent transaction action-menu widgets that were incorrectly declared `const`, allowing their labels to resolve from the active language.
- Added widget tests for the shared English/Arabic text selector.

## Data and security boundaries

- No database schema or migration changes.
- No financial calculation, currency conversion, exchange-rate, transaction, group approval, membership, Firestore Rules, or synchronization protocol changes intended.
- User-entered content, member names, account names, transaction notes, identifiers, and server-provided values are not translated or rewritten.
- Raw exception text is not intentionally displayed in the touched transaction/account/budget/category/currency/recovery/group/sync error paths; generic user-facing errors are used instead.
- No sensitive financial or personal values are added to diagnostic output by this phase.

## RTL and LTR

Flutter's localization delegates provide locale directionality. Arabic uses RTL and English uses LTR through the active MaterialApp locale. Widgets should continue to use directional layout primitives (for example, EdgeInsetsDirectional and AlignmentDirectional) where explicit alignment or spacing is needed.

## Verification status

Runtime verification remains deferred in accordance with the project decision. The following have not been run as part of this phase:

- `flutter pub get`
- `flutter analyze`
- `flutter test`
- Android emulator/device checks
- Screenshot/layout review on narrow and wide screens
- Accessibility and screen-reader review

The widget tests are added but are not claimed as passing. Do not treat this branch as production-ready until the deferred verification stage is completed.

## Known limitations and follow-up

- This phase establishes bilingual support and localizes the primary flows and key UI copy; it is not a certified human-reviewed translation of every text literal in the application.
- Some less frequently used secondary copy outside the reviewed flows may still require translation review. User-entered content, financial values, identifiers, and server-provided values remain intentionally untranslated.
- RTL layout requires visual inspection on actual devices, especially in dense forms, charts, dialogs, and navigation.
- The current bottom navigation contains eight destinations including the language switch; its label density and touch-target spacing on narrow screens remain unverified and must be reviewed on device before release.
- Language persistence is best-effort local file storage; if the operating system denies access, the app falls back to the device language. No account sync or cloud upload is used for this preference.
- Currency symbol/code and user-defined names remain data, not translated labels.
- Date and number locale behavior depends on the Intl/Flutter localization data available in the resolved Flutter SDK.

## Security statement

This is a source-level implementation and documentation review only. No penetration test, emulator-based Firestore Rules test, concurrency test, or formal security audit was performed. No claim is made that the application is vulnerability-free or production-secure.


### Part 6 — Accessibility and interaction review

- Added localized accessibility labels and percentage values to monthly income/expense indicators, category-spending indicators, overall budget progress, and per-category budget progress. Percentage metadata uses `BigInt` integer arithmetic to avoid overflow and does not change ledger calculations.
- Added a localized semantic formatter to the Survival Mode discretionary-spending slider so assistive technologies announce the purpose and selected percentage in the active language.
- Changed analytics chart detail padding to directional start padding so the layout follows RTL/LTR direction.
- Added localized tooltips to account and budget overflow/action menus; chart semantics identify the relevant month or category and expose the corresponding percentage value. Existing primary icon actions continue to provide localized tooltips; Flutter Material controls retain their standard interactive semantics and minimum control sizing.
- Device-level screen-reader, contrast, large-text, keyboard/switch access, and touch-target checks have not been performed. In particular, the eight-destination bottom navigation still requires visual and touch-target inspection on narrow devices before release. No claim of full accessibility conformance is made.


## Part 7 — final localization coverage review

- Reviewed the feature presentation screens for remaining app-authored English UI copy, empty states, warnings, and error feedback. User-entered names/descriptions, currency codes, IDs, provider/server content, and technical identifiers remain data and are not translated.
- Localized the shared-groups setup-required, verified-account-required, access-error, and no-groups-yet states using the existing fixed-copy Arabic/English map. These states previously bypassed the localization helper through constant widgets.
- Localized the Analytics monthly metric labels (Income and Expenses) in both supported languages.
- Rechecked that group workflow error feedback remains generic and does not expose raw exception/provider details. Existing authentication errors continue to use an allow-listed mapping; financial values and identifiers are not passed through translation helpers.
- Reviewed backup/restore, account, budget, category, currency, transaction/recovery, synchronization, analytics, and group empty/error/confirmation flows. Some technical terms and product/service names intentionally remain in English (for example Firebase, App Check, JSON, and LedgerPulse) where translation would reduce clarity or alter identifiers.

### Phase 6 final status and deferred verification

- Source-level localization and UX work for the approved Phase 6 scope is complete on phase-6-localization-ux; this is not a claim of runtime or release readiness.
- Arabic/English copy coverage is broad but not certified as a complete professional translation of every low-frequency prompt or platform-generated system surface. Human language review remains recommended.
- Device verification remains deferred: RTL/LTR layout, narrow-screen navigation, chart labels, large text, contrast, screen-reader announcements, keyboard/switch navigation, and touch-target sizing must be inspected on supported devices.
- Flutter formatting, static analysis, unit/widget tests, Firebase Emulator/Rules tests, concurrency tests, and Android build/package checks have not been run under the project's agreed deferred-verification policy.
- No penetration test, independent security audit, or production-readiness assessment was performed. Phase 6 changes did not alter financial arithmetic, sync semantics, Firestore rules, or group authorization logic.
- The branch has not been merged into main or another phase branch.
