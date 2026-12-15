import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../backup/ledger_backup.dart';
import 'tables/budget_allocations.dart';
import 'tables/budgets.dart';
import 'tables/financial_accounts.dart';
import 'tables/financial_categories.dart';
import 'tables/transaction_revisions.dart';
import 'tables/transactions.dart';
import 'tables/sync_outbox.dart';
import 'tables/sync_profiles.dart';
import 'tables/sync_receipts.dart';
import 'tables/sync_entity_states.dart';
import 'tables/sync_conflicts.dart';
import 'tables/sync_event_history.dart';
import 'tables/currencies.dart';
import 'tables/exchange_rates.dart';
import '../currency/exchange_rate_math.dart';

part 'app_database.g.dart';

enum RemoteSyncDisposition { applied, alreadyCurrent, conflict, skippedOwnDevice }

/// A remote event references another ledger entity that has not been applied
/// locally yet. Retrying the same ordered page cannot pass the blocked cursor.
class RemoteEntityDependencyMissing implements Exception {
  const RemoteEntityDependencyMissing({
    required this.entityType,
    required this.entityId,
  });

  final String entityType;
  final String entityId;

  @override
  String toString() =>
      'Remote event is blocked: required $entityType ($entityId) is missing locally. ';
}

class BudgetProgress {
  const BudgetProgress({
    required this.budget,
    required this.allocations,
    required this.spentMinor,
    required this.spentByCategory,
  });

  final SpendingBudget budget;
  final List<BudgetAllocation> allocations;
  final int spentMinor;
  final Map<String, int> spentByCategory;

  int get remainingMinor => budget.limitMinor - spentMinor;
  bool get isOverLimit => spentMinor > budget.limitMinor;
}

@DriftDatabase(
  tables: [
    Budgets,
    BudgetAllocations,
    FinancialAccounts,
    FinancialCategories,
    Transactions,
    TransactionRevisions,
    SyncOutbox,
    SyncProfiles,
    SyncReceipts,
    SyncEntityStates,
    SyncConflicts,
    SyncEventHistory,
    Currencies,
    ExchangeRates,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase({QueryExecutor? executor})
      : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 11;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seedDefaultCurrencies();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(financialAccounts);
            await m.createTable(financialCategories);
            await m.createTable(transactionRevisions);
            await m.addColumn(transactions, transactions.accountId);
            await m.addColumn(transactions, transactions.transferId);
            await m.addColumn(transactions, transactions.updatedAt);
          }
          if (from < 3) {
            await m.createTable(budgets);
            await m.createTable(budgetAllocations);
          }
          if (from < 4) {
            await m.createTable(syncOutbox);
            await m.createTable(syncProfiles);
            await m.createTable(syncReceipts);
          }
          if (from < 5) {
            // For v3 and older, sync_profiles/sync_outbox are created from the
            // current table definitions above and already contain new columns.
            // The previously delivered v4 database has existing tables without
            // these fields, so add them only when upgrading from v4.
            if (from >= 4) {
              await m.addColumn(syncProfiles, syncProfiles.remoteCursorSeconds);
              await m.addColumn(syncProfiles, syncProfiles.remoteCursorNanoseconds);
              await m.addColumn(syncProfiles, syncProfiles.remoteCursorEventId);
            }
            await m.createTable(syncEntityStates);
            await m.createTable(syncConflicts);
          }
          // Schema v5 briefly existed with entity states but without server
          // timestamp columns. A v4 database creates the current full table
          // above, so it must not attempt to add those columns a second time.
          if (from >= 5 && from < 6) {
            await m.addColumn(syncEntityStates, syncEntityStates.serverCreatedAtSeconds);
            await m.addColumn(syncEntityStates, syncEntityStates.serverCreatedAtNanoseconds);
          }
          if (from >= 4 && from < 7) {
            await m.addColumn(syncOutbox, syncOutbox.baseEventIdsJson);
          }
          if (from < 8) {
            await m.createTable(syncEventHistory);
          }
          if (from >= 4 && from < 9) {
            await m.addColumn(syncProfiles, syncProfiles.remoteBootstrapCompleted);
          }
          if (from < 10) {
            await m.createTable(currencies);
            await m.createTable(exchangeRates);
            await _seedDefaultCurrencies();
          }
          if (from < 11) {
            await m.addColumn(transactions, transactions.exchangeRateId);
            await m.addColumn(transactions, transactions.exchangeRateNumerator);
            await m.addColumn(transactions, transactions.exchangeRateDenominator);
            await m.addColumn(transactions, transactions.exchangeRateSource);
            await m.addColumn(transactions, transactions.exchangeRateEffectiveAt);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<void> _seedDefaultCurrencies() async {
    const defaults = <({String code, String name, String localized, String symbol, int scale, int order})>[
      (code: 'USD', name: 'US Dollar', localized: 'الدولار الأمريكي', symbol: r'$', scale: 2, order: 1),
      (code: 'SYP', name: 'Syrian Pound', localized: 'الليرة السورية', symbol: 'ل.س', scale: 2, order: 2),
      (code: 'EUR', name: 'Euro', localized: 'اليورو', symbol: '€', scale: 2, order: 3),
      (code: 'TRY', name: 'Turkish Lira', localized: 'الليرة التركية', symbol: '₺', scale: 2, order: 4),
      (code: 'JPY', name: 'Japanese Yen', localized: 'الين الياباني', symbol: '¥', scale: 0, order: 5),
      (code: 'BHD', name: 'Bahraini Dinar', localized: 'الدينار البحريني', symbol: '.د.ب', scale: 3, order: 6),
    ];
    for (final item in defaults) {
      await into(currencies).insertOnConflictUpdate(CurrenciesCompanion.insert(
        code: item.code, name: item.name, localizedName: item.localized,
        symbol: item.symbol, minorUnitScale: item.scale,
        displayOrder: Value(item.order), createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    }
  }

  Future<LedgerCurrency> getCurrency(String code) =>
      (select(currencies)..where((row) => row.code.equals(code.trim().toUpperCase()))).getSingle();

  Future<List<LedgerCurrency>> listCurrencies({bool activeOnly = true}) =>
      (select(currencies)..where((row) => activeOnly ? row.isActive.equals(true) : const Constant(true))..orderBy([(row) => OrderingTerm.asc(row.displayOrder), (row) => OrderingTerm.asc(row.code)])).get();

  Future<void> addCurrency({required String code, required String name,
    required String localizedName, required String symbol, required int minorUnitScale}) async {
    final normalized = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(normalized) || name.trim().isEmpty ||
        localizedName.trim().isEmpty || symbol.trim().isEmpty || minorUnitScale < 0 || minorUnitScale > 6) {
      throw ArgumentError('Currency details or minor-unit precision are invalid.');
    }
    await into(currencies).insert(CurrenciesCompanion.insert(
      code: normalized, name: name.trim(), localizedName: localizedName.trim(),
      symbol: symbol.trim(), minorUnitScale: minorUnitScale,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  Future<void> addManualExchangeRate({required String baseCurrencyCode,
    required String quoteCurrencyCode, required int numerator,
    required int denominator, required String source, required DateTime effectiveAt}) async {
    final base = baseCurrencyCode.trim().toUpperCase();
    final quote = quoteCurrencyCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(base) ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(quote) || base == quote ||
        numerator <= 0 || denominator <= 0 ||
        numerator > _maxSqliteInteger || denominator > _maxSqliteInteger ||
        source.trim().isEmpty || source.trim().length > 120) {
      throw ArgumentError('A distinct currency pair, positive rational rate, and source are required.');
    }
    final known = (await select(currencies).get()).map((c) => c.code).toSet();
    if (!known.contains(base) || !known.contains(quote)) {
      throw StateError('Both currencies must exist before recording an exchange rate.');
    }
    await into(exchangeRates).insert(ExchangeRatesCompanion.insert(
      id: const Uuid().v4(), baseCurrencyCode: base, quoteCurrencyCode: quote,
      numerator: numerator, denominator: denominator, source: source.trim(),
      effectiveAt: effectiveAt.millisecondsSinceEpoch,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  Future<List<ManualExchangeRate>> listManualExchangeRates() =>
      (select(exchangeRates)..orderBy([(row) => OrderingTerm.desc(row.effectiveAt), (row) => OrderingTerm.desc(row.createdAt)])).get();

  Future<int> convertCurrencyMinor({required int amountMinor,
    required String baseCurrencyCode, required String quoteCurrencyCode,
    required ManualExchangeRate rate}) async {
    final base = await (select(currencies)..where((row) => row.code.equals(baseCurrencyCode))).getSingle();
    final quote = await (select(currencies)..where((row) => row.code.equals(quoteCurrencyCode))).getSingle();
    if (rate.baseCurrencyCode != base.code || rate.quoteCurrencyCode != quote.code) {
      throw StateError('The selected exchange rate does not match the requested currency direction.');
    }
    return ExchangeRateMath.convertMinor(amountMinor: amountMinor,
      baseScale: base.minorUnitScale, quoteScale: quote.minorUnitScale,
      numerator: rate.numerator, denominator: rate.denominator);
  }

  /// Binds this local ledger to exactly one Firebase user. This prevents a
  /// second account on the same device from accidentally uploading the first
  /// account's private financial data.
  Future<SyncProfile> claimSyncIdentity(String uid) async {
    if (uid.trim().isEmpty) throw ArgumentError('A Firebase UID is required.');
    return transaction(() async {
      var profile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingleOrNull();
      if (profile == null) {
        await into(syncProfiles).insert(SyncProfilesCompanion.insert(
          id: 'local',
          deviceId: const Uuid().v4(),
        ));
        profile = await (select(syncProfiles)
              ..where((row) => row.id.equals('local')))
            .getSingle();
      }
      if (profile.ownerUid != null && profile.ownerUid != uid) {
        throw StateError(
          'This local ledger is already linked to a different account. '
          'Export a backup and use a separate app data profile before switching accounts.',
        );
      }
      if (profile.ownerUid == null) {
        await (update(syncProfiles)..where((row) => row.id.equals('local')))
            .write(SyncProfilesCompanion(
          ownerUid: Value(uid),
          linkedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ));
      }

      profile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingle();
      if (!profile.initialSnapshotQueued) {
        final existingEvents = await select(syncOutbox).get();
        bool alreadyQueued(String type, String id) => existingEvents.any(
              (event) => event.entityType == type && event.entityId == id,
            );

        for (final row in await select(financialAccounts).get()) {
          if (!alreadyQueued('account', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'account',
              entityId: row.id,
              payload: _accountToMap(row),
            );
          }
        }
        for (final row in await select(financialCategories).get()) {
          if (!alreadyQueued('category', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'category',
              entityId: row.id,
              payload: _categoryToMap(row),
            );
          }
        }
        for (final row in await select(budgets).get()) {
          if (!alreadyQueued('budget', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'budget',
              entityId: row.id,
              payload: _budgetToMap(row),
            );
          }
        }
        for (final row in await select(budgetAllocations).get()) {
          if (!alreadyQueued('budget_allocation', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'budget_allocation',
              entityId: row.id,
              payload: _allocationToMap(row),
            );
          }
        }

        final transactionRows = await select(transactions).get();
        final handledTransfers = <String>{};
        for (final row in transactionRows) {
          if (row.transferId != null) {
            final transferId = row.transferId!;
            if (handledTransfers.add(transferId) &&
                !alreadyQueued('transfer', transferId)) {
              final pair = transactionRows
                  .where((candidate) => candidate.transferId == transferId)
                  .toList(growable: false);
              if (pair.length != 2 ||
                  pair.map((candidate) => candidate.id).toSet().length != 2 ||
                  pair.map((candidate) => candidate.type).toSet().length != 2) {
                throw StateError(
                  'A local transfer pair is incomplete or inconsistent; resolve it before enabling cloud sync.',
                );
              }
              await _enqueueSyncEvent(
                entityType: 'transfer',
                entityId: transferId,
                payload: {
                  'transactions': pair.map(_transactionToMap).toList(),
                },
              );
            }
          } else if (!alreadyQueued('transaction', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'transaction',
              entityId: row.id,
              payload: {'transaction': _transactionToMap(row)},
            );
          }
        }
        for (final row in await select(transactionRevisions).get()) {
          if (!alreadyQueued('transaction_revision', row.id)) {
            await _enqueueSyncEvent(
              entityType: 'transaction_revision',
              entityId: row.id,
              payload: _revisionToMap(row),
            );
          }
        }
        await (update(syncProfiles)..where((row) => row.id.equals('local')))
            .write(const SyncProfilesCompanion(
          initialSnapshotQueued: Value(true),
        ));
      }
      return (select(syncProfiles)..where((row) => row.id.equals('local')))
          .getSingle();
    });
  }

  Future<SyncProfile?> getSyncProfile() => (select(syncProfiles)
        ..where((row) => row.id.equals('local')))
      .getSingleOrNull();

  Future<void> markRemoteBootstrapCompleted() async {
    final changed = await (update(syncProfiles)
          ..where((row) => row.id.equals('local')))
        .write(const SyncProfilesCompanion(
      remoteBootstrapCompleted: Value(true),
    ));
    if (changed == 0) throw StateError('Sync device profile is missing.');
  }

  Stream<List<SyncConflict>> watchPendingSyncConflicts() =>
      (select(syncConflicts)
            ..where((row) => row.status.equals('pending'))
            ..orderBy([(row) => OrderingTerm.asc(row.remoteCreatedAt)]))
          .watch();

  Future<int> countPendingSyncConflicts() async {
    final count = countAll();
    final query = selectOnly(syncConflicts)
      ..addColumns([count])
      ..where(syncConflicts.status.equals('pending'));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Applies one remote event or records a user-resolvable conflict. The
  /// cursor update is in the same SQLite transaction, so a crash cannot move
  /// the cursor past an event that was not durably applied or retained.
  Future<RemoteSyncDisposition> applyRemoteSyncEvent({
    required Map<String, dynamic> event,
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    return transaction(() async {
      final eventId = _requiredSyncString(event, 'eventId', maxLength: 36);
      final deviceId = _requiredSyncString(event, 'deviceId', maxLength: 36);
      if (!_isUuidV4(eventId) || !_isUuidV4(deviceId)) {
        throw const FormatException('Remote event and device IDs must be UUID v4 values.');
      }
      final entityType = _requiredSyncString(event, 'entityType', maxLength: 40);
      final entityId = _requiredSyncString(event, 'entityId', maxLength: 80);
      final operation = _requiredSyncString(event, 'operation', maxLength: 16);
      final baseEventIds = _readBaseEventIds(event['baseEventIds']);
      if (baseEventIds.contains(eventId)) {
        throw const FormatException('A sync event cannot be its own parent.');
      }
      final schemaVersion = _requiredSyncInt(event, 'schemaVersion');
      if (schemaVersion != 1) {
        throw FormatException('Unsupported remote event schema version: $schemaVersion');
      }
      final payload = _requiredSyncMap(event, 'payload');
      final profile = await getSyncProfile();
      if (profile == null) throw StateError('Sync device profile is missing.');

      final clientCreatedAt = _requiredSyncInt(event, 'clientCreatedAt');
      await _recordSyncEventHistory(
        eventId: eventId,
        deviceId: deviceId,
        entityType: entityType,
        entityId: entityId,
        baseEventIds: baseEventIds,
        operation: operation,
        clientCreatedAt: clientCreatedAt,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      final previouslyReviewedConflict = await (select(syncConflicts)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (previouslyReviewedConflict != null) {
        await _advanceRemoteCursor(
          seconds: serverCreatedAtSeconds,
          nanoseconds: serverCreatedAtNanoseconds,
          eventId: eventId,
        );
        return previouslyReviewedConflict.status == 'pending'
            ? RemoteSyncDisposition.conflict
            : RemoteSyncDisposition.alreadyCurrent;
      }
      if (deviceId == profile.deviceId) {
        await _advanceRemoteCursor(
          seconds: serverCreatedAtSeconds,
          nanoseconds: serverCreatedAtNanoseconds,
          eventId: eventId,
        );
        return RemoteSyncDisposition.skippedOwnDevice;
      }

      if (!{'account', 'category', 'budget', 'budget_allocation', 'transaction',
        'transfer', 'transaction_revision'}.contains(entityType)) {
        throw FormatException('Unsupported remote entity type: $entityType');
      }
      if (!{'upsert', 'delete'}.contains(operation)) {
        throw FormatException('Unsupported remote operation: $operation');
      }

      final remoteState = operation == 'delete'
          ? _deletedSyncState
          : _normalizedSyncState(entityType, payload);
      final remoteJson = _canonicalSyncJson(remoteState);
      final currentState = await _readLocalSyncSnapshot(entityType, entityId);
      final currentJson = currentState == null ? null : _canonicalSyncJson(currentState);
      final baseline = await (select(syncEntityStates)
            ..where((row) => row.entityType.equals(entityType) &
                row.entityId.equals(entityId)))
          .getSingleOrNull();
      final hasPendingLocalEvent = await (select(syncOutbox)
            ..where((row) => row.status.isIn(['pending', 'conflicted']) &
                row.entityType.equals(entityType) &
                row.entityId.equals(entityId)))
          .getSingleOrNull() != null;

      // Detect causality from immutable event-parent links instead of relying
      // on wall-clock order. Explicit conflict resolutions can have two parents.
      var remoteIsOlder = false;
      var baseDiverged = false;
      if (baseline != null) {
        remoteIsOlder = await _isSyncEventAncestor(
          ancestorId: eventId,
          descendantId: baseline.sourceEventId,
          entityType: entityType,
          entityId: entityId,
        );
        if (!remoteIsOlder) {
          var baselineIsAncestor = false;
          for (final parentId in baseEventIds) {
            if (await _isSyncEventAncestor(
              ancestorId: baseline.sourceEventId,
              descendantId: parentId,
              entityType: entityType,
              entityId: entityId,
            )) {
              baselineIsAncestor = true;
              break;
            }
          }
          if (!baselineIsAncestor) {
            final baselineHistory = await (select(syncEventHistory)
                  ..where((row) => row.id.equals(baseline.sourceEventId)))
                .getSingleOrNull();
            final legacySameDeviceLater = baseEventIds.isEmpty &&
                baselineHistory != null &&
                baselineHistory.deviceId == deviceId &&
                clientCreatedAt > baselineHistory.clientCreatedAt;
            if (!legacySameDeviceLater) baseDiverged = true;
          }
        }
      }
      if (remoteIsOlder) {
        await _advanceRemoteCursor(
          seconds: serverCreatedAtSeconds,
          nanoseconds: serverCreatedAtNanoseconds,
          eventId: eventId,
        );
        return RemoteSyncDisposition.alreadyCurrent;
      }

      final remoteEqualsLocal = operation == 'upsert' &&
          currentJson != null && currentJson == remoteJson;
      if (remoteEqualsLocal) {
        if (hasPendingLocalEvent) {
          await (update(syncOutbox)
                ..where((row) => row.status.isIn(['pending', 'conflicted']) &
                    row.entityType.equals(entityType) &
                    row.entityId.equals(entityId)))
              .write(const SyncOutboxCompanion(status: Value('superseded')));
        }
        await _storeRemoteBaseline(
          entityType: entityType,
          entityId: entityId,
          payloadJson: remoteJson,
          eventId: eventId,
          serverCreatedAtSeconds: serverCreatedAtSeconds,
          serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
        );
        await _advanceRemoteCursor(
          seconds: serverCreatedAtSeconds,
          nanoseconds: serverCreatedAtNanoseconds,
          eventId: eventId,
        );
        return RemoteSyncDisposition.alreadyCurrent;
      }

      final localDiffersFromBaseline = currentState == null
          ? baseline != null && baseline.payloadJson != _canonicalSyncJson(_deletedSyncState)
          : baseline == null || currentJson != baseline.payloadJson;
      if (hasPendingLocalEvent || localDiffersFromBaseline || baseDiverged) {
        final remoteCreatedAt = serverCreatedAtSeconds * 1000000 +
            (serverCreatedAtNanoseconds ~/ 1000);
        final envelope = <String, dynamic>{
          'eventId': eventId,
          'deviceId': deviceId,
          'entityType': entityType,
          'entityId': entityId,
          'operation': operation,
          'baseEventIds': baseEventIds,
          'schemaVersion': schemaVersion,
          'clientCreatedAt': clientCreatedAt,
          'remoteCreatedAtSeconds': serverCreatedAtSeconds,
          'remoteCreatedAtNanoseconds': serverCreatedAtNanoseconds,
          'payload': payload,
        };
        await into(syncConflicts).insertOnConflictUpdate(
          SyncConflictsCompanion.insert(
            id: eventId,
            deviceId: deviceId,
            entityType: entityType,
            entityId: entityId,
            localPayloadJson: Value(currentJson),
            remoteEventJson: jsonEncode(envelope),
            remoteCreatedAt: remoteCreatedAt,
            detectedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await (update(syncOutbox)
              ..where((row) => row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals(entityType) &
                  row.entityId.equals(entityId)))
            .write(const SyncOutboxCompanion(status: Value('conflicted')));
        if (entityType == 'transaction') {
          await (update(transactions)
                ..where((row) => row.id.equals(entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('pending')));
        } else if (entityType == 'transfer') {
          await (update(transactions)
                ..where((row) => row.transferId.equals(entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('pending')));
        }
        await _advanceRemoteCursor(
          seconds: serverCreatedAtSeconds,
          nanoseconds: serverCreatedAtNanoseconds,
          eventId: eventId,
        );
        return RemoteSyncDisposition.conflict;
      }

      await _applyRemoteSyncPayload(
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        payload: payload,
      );
      await _storeRemoteBaseline(
        entityType: entityType,
        entityId: entityId,
        payloadJson: remoteJson,
        eventId: eventId,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      await _advanceRemoteCursor(
        seconds: serverCreatedAtSeconds,
        nanoseconds: serverCreatedAtNanoseconds,
        eventId: eventId,
      );
      return RemoteSyncDisposition.applied;
    });
  }

  /// Conflict resolution is explicit. Choosing the local version supersedes
  /// queued stale events and emits one fresh snapshot; choosing cloud applies
  /// the remote event and supersedes local pending events for that entity.
  Future<void> resolveSyncConflict({
    required String conflictId,
    required bool useCloudVersion,
  }) async {
    await transaction(() async {
      final conflict = await (select(syncConflicts)
            ..where((row) => row.id.equals(conflictId) &
                row.status.equals('pending')))
          .getSingleOrNull();
      if (conflict == null) throw StateError('Pending sync conflict not found.');
      final decodedEnvelope = jsonDecode(conflict.remoteEventJson);
      if (decodedEnvelope is! Map) {
        throw FormatException('Stored sync conflict envelope is invalid.');
      }
      final envelope = Map<String, dynamic>.from(decodedEnvelope);
      final entityType = conflict.entityType;
      final entityId = conflict.entityId;
      if (!_isUuidV4(conflict.id) ||
          _requiredSyncString(envelope, 'eventId', maxLength: 36) != conflict.id ||
          _requiredSyncString(envelope, 'entityType', maxLength: 40) != entityType ||
          _requiredSyncString(envelope, 'entityId', maxLength: 36) != entityId) {
        throw StateError(
          'Stored sync conflict identity does not match its remote event. '
          'No local data was changed.',
        );
      }
      final remotePayload = _requiredSyncMap(envelope, 'payload');
      final operation = _requiredSyncString(envelope, 'operation', maxLength: 16);
      if (!{'upsert', 'delete'}.contains(operation) ||
          (operation == 'delete' && entityType != 'budget_allocation')) {
        throw FormatException('Stored sync conflict operation is invalid.');
      }
      final remoteSeconds = _requiredSyncInt(envelope, 'remoteCreatedAtSeconds');
      final remoteNanoseconds = _requiredSyncInt(envelope, 'remoteCreatedAtNanoseconds');
      if (remoteSeconds < 0 || remoteNanoseconds < 0 || remoteNanoseconds >= 1000000000) {
        throw FormatException('Stored sync conflict timestamp is invalid.');
      }

      // Capture the local branch tip before holding its queued records as
      // superseded. It is also needed to preserve an intentional local delete
      // when the corresponding row no longer exists in SQLite.
      final localBranchTip = await (select(syncOutbox)
            ..where((row) => row.status.isIn(['pending', 'conflicted']) &
                row.entityType.equals(entityType) &
                row.entityId.equals(entityId))
            ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
            ..limit(1))
          .getSingleOrNull();

      // Mark this conflict resolved inside the same SQLite transaction before
      // enqueueing a merge event. Other unresolved conflicts still keep it held.
      await (update(syncConflicts)..where((row) => row.id.equals(conflictId)))
          .write(SyncConflictsCompanion(
        status: const Value('resolved'),
        resolution: Value(useCloudVersion ? 'cloud' : 'local'),
      ));
      await (update(syncOutbox)
            ..where((row) => row.status.isIn(['pending', 'conflicted']) &
                row.entityType.equals(entityType) &
                row.entityId.equals(entityId)))
          .write(const SyncOutboxCompanion(status: Value('superseded')));

      if (useCloudVersion) {
        await _applyRemoteSyncPayload(
          entityType: entityType,
          entityId: entityId,
          operation: operation,
          payload: remotePayload,
        );
        await _storeRemoteBaseline(
          entityType: entityType,
          entityId: entityId,
          payloadJson: _canonicalSyncJson(
            operation == 'delete'
                ? _deletedSyncState
                : _normalizedSyncState(entityType, remotePayload),
          ),
          eventId: conflictId,
          serverCreatedAtSeconds: _requiredSyncInt(envelope, 'remoteCreatedAtSeconds'),
          serverCreatedAtNanoseconds: _requiredSyncInt(envelope, 'remoteCreatedAtNanoseconds'),
        );
      } else {
        final localSnapshot = await _readLocalSyncSnapshot(entityType, entityId);
        String localOperation = 'upsert';
        Map<String, dynamic>? localPayload = localSnapshot;
        if (localPayload == null && localBranchTip?.operation == 'delete') {
          final decoded = jsonDecode(localBranchTip!.payloadJson);
          if (decoded is Map<String, dynamic>) {
            localPayload = decoded;
            localOperation = 'delete';
          }
        }
        if (localPayload == null) {
          throw StateError(
            'The local version no longer exists and no local delete event can be restored. '
            'Choose the cloud version or restore a backup.',
          );
        }
        final currentBaseline = await (select(syncEntityStates)
              ..where((row) => row.entityType.equals(entityType) &
                  row.entityId.equals(entityId)))
            .getSingleOrNull();
        // Only reference parent events that are already in the cloud history.
        // An unuploaded local outbox row is represented by this fresh snapshot,
        // not as a dangling parent ID that another device cannot resolve.
        final mergeParents = <String>{
          if (currentBaseline != null) currentBaseline.sourceEventId,
          conflictId,
        }.toList(growable: false);
        await _enqueueSyncEvent(
          entityType: entityType,
          entityId: entityId,
          payload: localPayload,
          operation: localOperation,
          baseEventIds: mergeParents,
        );
      }
    });
  }

  Future<void> _recordSyncEventHistory({
    required String eventId,
    required String deviceId,
    required String entityType,
    required String entityId,
    required List<String> baseEventIds,
    required String operation,
    required int clientCreatedAt,
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    final existing = await (select(syncEventHistory)
          ..where((row) => row.id.equals(eventId)))
        .getSingleOrNull();
    if (existing != null) {
      if (existing.deviceId != deviceId ||
          existing.entityType != entityType ||
          existing.entityId != entityId ||
          _canonicalSyncJson(_readBaseEventIds(existing.baseEventIdsJson)) !=
              _canonicalSyncJson(baseEventIds) ||
          existing.operation != operation ||
          existing.clientCreatedAt != clientCreatedAt) {
        throw StateError('A sync event ID was reused with different lineage metadata.');
      }
      // An owner may restore a verified archive after the cloud event stream
      // was lost. Firestore requires serverCreatedAt to be a fresh server
      // timestamp on re-creation, so the immutable event ID/lineage remains
      // authoritative while this transport timestamp is refreshed locally.
      if (existing.serverCreatedAtSeconds != serverCreatedAtSeconds ||
          existing.serverCreatedAtNanoseconds != serverCreatedAtNanoseconds) {
        await (update(syncEventHistory)..where((row) => row.id.equals(eventId)))
            .write(SyncEventHistoryCompanion(
          serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
          serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
        ));
      }
      return;
    }
    await into(syncEventHistory).insert(SyncEventHistoryCompanion.insert(
      id: eventId,
      deviceId: deviceId,
      entityType: entityType,
      entityId: entityId,
      baseEventIdsJson: Value(baseEventIds.isEmpty ? null : jsonEncode(baseEventIds)),
      operation: operation,
      clientCreatedAt: clientCreatedAt,
      serverCreatedAtSeconds: serverCreatedAtSeconds,
      serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
    ));
  }

  Future<bool> _isSyncEventAncestor({
    required String ancestorId,
    required String descendantId,
    required String entityType,
    required String entityId,
  }) async {
    final visited = <String>{};
    final pending = <String>[descendantId];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      if (current == ancestorId) return true;
      if (!visited.add(current)) continue;
      final row = await (select(syncEventHistory)
            ..where((item) => item.id.equals(current) &
                item.entityType.equals(entityType) &
                item.entityId.equals(entityId)))
          .getSingleOrNull();
      if (row == null) continue;
      pending.addAll(_readBaseEventIds(row.baseEventIdsJson));
    }
    return false;
  }

  Future<void> _advanceRemoteCursor({
    required int seconds,
    required int nanoseconds,
    required String eventId,
  }) async {
    if (seconds < 0 || nanoseconds < 0 || nanoseconds > 999999999 ||
        !_isUuidV4(eventId)) {
      throw const FormatException('The remote sync cursor is invalid.');
    }

    // Multiple foreground/resume/connectivity sync triggers can overlap.
    // A slower page must never move the durable cursor behind a page that
    // another sync operation has already committed. Firestore ordering is
    // (serverCreatedAt, documentId), so compare the complete tuple.
    final profile = await (select(syncProfiles)
          ..where((row) => row.id.equals('local')))
        .getSingleOrNull();
    if (profile == null) throw StateError('Sync device profile is missing.');

    final hasSeconds = profile.remoteCursorSeconds != null;
    final hasNanoseconds = profile.remoteCursorNanoseconds != null;
    final hasEventId = profile.remoteCursorEventId != null;
    if (hasSeconds != hasNanoseconds || hasSeconds != hasEventId) {
      throw StateError('The stored remote sync cursor is incomplete.');
    }

    if (hasSeconds) {
      final currentSeconds = profile.remoteCursorSeconds!;
      final currentNanoseconds = profile.remoteCursorNanoseconds!;
      final currentEventId = profile.remoteCursorEventId!;
      final isEarlier = seconds < currentSeconds ||
          (seconds == currentSeconds && nanoseconds < currentNanoseconds) ||
          (seconds == currentSeconds && nanoseconds == currentNanoseconds &&
              eventId.compareTo(currentEventId) < 0);
      if (isEarlier) return;
    }

    await (update(syncProfiles)..where((row) => row.id.equals('local'))).write(
      SyncProfilesCompanion(
        remoteCursorSeconds: Value(seconds),
        remoteCursorNanoseconds: Value(nanoseconds),
        remoteCursorEventId: Value(eventId),
      ),
    );
  }

  Future<void> _storeRemoteBaseline({
    required String entityType,
    required String entityId,
    required String payloadJson,
    required String eventId,
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    await into(syncEntityStates).insertOnConflictUpdate(
      SyncEntityStatesCompanion.insert(
        entityType: entityType,
        entityId: entityId,
        payloadJson: payloadJson,
        sourceEventId: eventId,
        serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
        serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<Map<String, dynamic>?> _readLocalSyncSnapshot(
    String entityType,
    String entityId,
  ) async {
    switch (entityType) {
      case 'currency':
        final row = await (select(currencies)..where((item) => item.code.equals(entityId))).getSingleOrNull();
        return row == null ? null : _currencyToMap(row);
      case 'exchange_rate':
        final row = await (select(exchangeRates)..where((item) => item.id.equals(entityId))).getSingleOrNull();
        return row == null ? null : _exchangeRateToMap(row);
      case 'account':
        final row = await (select(financialAccounts)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : _accountToMap(row);
      case 'category':
        final row = await (select(financialCategories)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : _categoryToMap(row);
      case 'budget':
        final row = await (select(budgets)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : _budgetToMap(row);
      case 'budget_allocation':
        final row = await (select(budgetAllocations)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : _allocationToMap(row);
      case 'transaction':
        final row = await (select(transactions)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : {'transaction': _transactionToMap(row)};
      case 'transfer':
        final rows = await (select(transactions)
              ..where((item) => item.transferId.equals(entityId))
              ..orderBy([(item) => OrderingTerm.asc(item.id)]))
            .get();
        if (rows.isEmpty) return null;
        if (rows.length != 2 ||
            rows.map((row) => row.id).toSet().length != 2 ||
            rows.map((row) => row.type).toSet().length != 2 ||
            !rows.every((row) => row.type == 'transfer_in' || row.type == 'transfer_out')) {
          throw StateError('A local transfer pair is incomplete or inconsistent.');
        }
        return {'transactions': rows.map(_transactionToMap).toList(growable: false)};
      case 'transaction_revision':
        final row = await (select(transactionRevisions)
              ..where((item) => item.id.equals(entityId)))
            .getSingleOrNull();
        return row == null ? null : _revisionToMap(row);
      default:
        throw FormatException('Unsupported sync entity: $entityType');
    }
  }

  Future<void> _applyRemoteSyncPayload({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
  }) async {
    if (operation == 'delete') {
      if (entityType != 'budget_allocation') {
        throw FormatException('Remote delete is not supported for $entityType.');
      }
      final allocation = _requiredSyncString(payload, 'id', maxLength: 36);
      if (allocation != entityId) throw FormatException('Remote allocation ID mismatch.');
      await (delete(budgetAllocations)..where((row) => row.id.equals(entityId))).go();
      return;
    }

    switch (entityType) {
      case 'currency':
        if (_requiredSyncString(payload, 'code', maxLength: 3) != entityId ||
            !RegExp(r'^[A-Z]{3}
          throw FormatException('Remote account ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote account currency is invalid.');
        }
        await into(financialAccounts).insertOnConflictUpdate(
          FinancialAccountsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            accountType: _requiredSyncString(payload, 'accountType', maxLength: 24),
            currencyCode: currency,
            openingBalanceMinor: Value(_requiredSyncInt(payload, 'openingBalanceMinor')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'category':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote category ID mismatch.');
        }
        await into(financialCategories).insertOnConflictUpdate(
          FinancialCategoriesCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            kind: _requiredSyncString(payload, 'kind', maxLength: 16),
            necessityType: _requiredSyncString(payload, 'necessityType', maxLength: 20),
            isSystem: Value(_requiredSyncBool(payload, 'isSystem')),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'budget':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote budget ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote budget currency is invalid.');
        }
        await into(budgets).insertOnConflictUpdate(
          BudgetsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            currencyCode: currency,
            periodType: _requiredSyncString(payload, 'periodType', maxLength: 16),
            startAt: _requiredSyncInt(payload, 'startAt'),
            endAt: _requiredSyncInt(payload, 'endAt'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'budget_allocation':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote allocation ID mismatch.');
        }
        final budgetId = _requiredSyncString(payload, 'budgetId', maxLength: 36);
        final parent = await (select(budgets)..where((row) => row.id.equals(budgetId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'budget', entityId: budgetId);
        }
        await into(budgetAllocations).insertOnConflictUpdate(
          BudgetAllocationsCompanion.insert(
            id: entityId,
            budgetId: budgetId,
            categoryName: _requiredSyncString(payload, 'categoryName', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'transaction':
        final row = _requiredSyncMap(payload, 'transaction');
        if (_requiredSyncString(row, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote transaction ID mismatch.');
        }
        await _upsertRemoteTransaction(row);
        break;
      case 'transfer':
        final values = payload['transactions'];
        if (values is! List || values.length != 2) {
          throw FormatException('A remote transfer must contain exactly two rows.');
        }
        final rows = values.map((value) {
          if (value is! Map) throw FormatException('Remote transfer row is invalid.');
          return Map<String, dynamic>.from(value);
        }).toList(growable: false);
        final transferIds = rows.map((row) => _requiredSyncString(row, 'transferId', maxLength: 36)).toSet();
        if (transferIds.length != 1 ||
            transferIds.single != entityId ||
            !_isUuidV4(transferIds.single)) {
          throw FormatException('Remote transfer ID mismatch.');
        }
        final transactionIds = rows
            .map((row) => _requiredSyncString(row, 'id', maxLength: 36))
            .toSet();
        if (transactionIds.length != 2 ||
            transactionIds.any((id) => !_isUuidV4(id))) {
          throw FormatException('Remote transfer must contain two distinct UUID v4 ledger rows.');
        }
        final outgoing = rows.where((row) => row['type'] == 'transfer_out').toList();
        final incoming = rows.where((row) => row['type'] == 'transfer_in').toList();
        if (outgoing.length != 1 || incoming.length != 1) {
          throw FormatException('Remote transfer pair is incomplete.');
        }
        final out = outgoing.single;
        final input = incoming.single;
        final outAccountId = _requiredSyncString(out, 'accountId', maxLength: 36);
        final inAccountId = _requiredSyncString(input, 'accountId', maxLength: 36);
        if (!_isUuidV4(outAccountId) ||
            !_isUuidV4(inAccountId) ||
            outAccountId == inAccountId) {
          throw FormatException('Remote transfer must reference two distinct valid accounts.');
        }
        final sourceCurrency = _requiredSyncString(out, 'currencyCode', maxLength: 3);
        final destinationCurrency = _requiredSyncString(input, 'currencyCode', maxLength: 3);
        final sourceAmount = _requiredPositiveSyncInt(out, 'amountMinor');
        final destinationAmount = _requiredPositiveSyncInt(input, 'amountMinor');
        final rateKeys = const [
          'exchangeRateId', 'exchangeRateNumerator', 'exchangeRateDenominator',
          'exchangeRateSource', 'exchangeRateEffectiveAt',
        ];
        final sourceRate = {for (final key in rateKeys) key: out[key]};
        final destinationRate = {for (final key in rateKeys) key: input[key]};
        if (_canonicalSyncJson(sourceRate) != _canonicalSyncJson(destinationRate) ||
            _requiredSyncInt(out, 'occurredAt') != _requiredSyncInt(input, 'occurredAt') ||
            _requiredSyncString(out, 'accountId', maxLength: 36) == _requiredSyncString(input, 'accountId', maxLength: 36) ||
            _requiredSyncBool(out, 'isDeleted') != _requiredSyncBool(input, 'isDeleted')) {
          throw FormatException('Remote transfer pair values are inconsistent.');
        }
        if (sourceCurrency == destinationCurrency) {
          if (sourceAmount != destinationAmount || rateKeys.any((key) => out[key] != null)) {
            throw FormatException('Same-currency transfer amounts or rate snapshot are invalid.');
          }
        } else {
          final rateId = _requiredSyncString(out, 'exchangeRateId', maxLength: 36);
          if (!_isUuidV4(rateId) ||
              _requiredPositiveSyncInt(out, 'exchangeRateNumerator') <= 0 ||
              _requiredPositiveSyncInt(out, 'exchangeRateDenominator') <= 0 ||
              _requiredSyncString(out, 'exchangeRateSource', maxLength: 120).isEmpty ||
              _requiredSyncInt(out, 'exchangeRateEffectiveAt') > _requiredSyncInt(out, 'occurredAt')) {
            throw FormatException('Cross-currency transfer rate snapshot is invalid.');
          }
          final base = await (select(currencies)..where((c) => c.code.equals(sourceCurrency))).getSingleOrNull();
          final quote = await (select(currencies)..where((c) => c.code.equals(destinationCurrency))).getSingleOrNull();
          if (base == null || quote == null) {
            throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: '$sourceCurrency/$destinationCurrency');
          }
          final expected = ExchangeRateMath.convertMinor(
            amountMinor: sourceAmount,
            baseScale: base.minorUnitScale,
            quoteScale: quote.minorUnitScale,
            numerator: _requiredPositiveSyncInt(out, 'exchangeRateNumerator'),
            denominator: _requiredPositiveSyncInt(out, 'exchangeRateDenominator'),
          );
          if (expected != destinationAmount) {
            throw FormatException('Cross-currency transfer destination amount does not match its immutable rate snapshot.');
          }
        }
        for (final row in rows) {
          await _upsertRemoteTransaction(row);
        }
        break;
      case 'transaction_revision':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote revision ID mismatch.');
        }
        final transactionId = _requiredSyncString(payload, 'transactionId', maxLength: 36);
        final parent = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'transaction', entityId: transactionId);
        }
        await into(transactionRevisions).insertOnConflictUpdate(
          TransactionRevisionsCompanion.insert(
            id: entityId,
            transactionId: transactionId,
            changedAt: _requiredSyncInt(payload, 'changedAt'),
            previousAmountMinor: _requiredSyncInt(payload, 'previousAmountMinor'),
            previousCategory: _requiredSyncString(payload, 'previousCategory', maxLength: 80),
            previousNote: Value(payload['previousNote'] as String?),
            reason: Value(payload['reason'] as String?),
          ),
        );
        break;
      default:
        throw FormatException('Unsupported remote entity type: $entityType');
    }
  }

  Future<void> _upsertRemoteTransaction(Map<String, dynamic> row) async {
    final id = _requiredSyncString(row, 'id', maxLength: 36);
    final type = _requiredSyncString(row, 'type', maxLength: 20);
    if (!{'income', 'expense', 'transfer_in', 'transfer_out'}.contains(type)) {
      throw FormatException('Remote transaction type is invalid.');
    }
    final transferId = row['transferId'];
    final isTransferRow = type == 'transfer_in' || type == 'transfer_out';
    if (isTransferRow != (transferId is String && _isUuidV4(transferId))) {
      throw FormatException('Remote transaction transfer linkage is invalid.');
    }
    if (!isTransferRow && transferId != null) {
      throw FormatException('A non-transfer transaction cannot reference a transfer ID.');
    }
    final amount = _requiredPositiveSyncInt(row, 'amountMinor');
    final currency = _requiredSyncString(row, 'currencyCode', maxLength: 3);
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw FormatException('Remote transaction currency is invalid.');
    }
    final accountId = row['accountId'] as String?;
    if (accountId != null) {
      final account = await (select(financialAccounts)
            ..where((item) => item.id.equals(accountId)))
          .getSingleOrNull();
      if (account == null) {
        throw RemoteEntityDependencyMissing(entityType: 'account', entityId: accountId);
      }
      if (account.currencyCode != currency) {
        throw FormatException('Remote transaction currency does not match its account currency.');
      }
    }
    await into(transactions).insertOnConflictUpdate(
      TransactionsCompanion.insert(
        id: id,
        type: type,
        amountMinor: amount,
        currencyCode: currency,
        category: _requiredSyncString(row, 'category', maxLength: 80),
        necessityType: _requiredSyncString(row, 'necessityType', maxLength: 20),
        note: Value(row['note'] as String?),
        occurredAt: _requiredSyncInt(row, 'occurredAt'),
        createdAt: _requiredSyncInt(row, 'createdAt'),
        accountId: Value(accountId),
        transferId: Value(transferId as String?),
        updatedAt: Value(row['updatedAt'] as int?),
        syncStatus: const Value('synced'),
        isDeleted: Value(_requiredSyncBool(row, 'isDeleted')),
        exchangeRateId: Value(row['exchangeRateId'] as String?),
        exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
        exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
        exchangeRateSource: Value(row['exchangeRateSource'] as String?),
        exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
      ),
    );
  }


  Stream<int> watchPendingSyncCount() {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<int> countPendingSyncEvents() async {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<SyncOutboxEvent>> loadPendingSyncEvents({int limit = 100}) =>
      (select(syncOutbox)
            ..where((row) => row.status.equals('pending'))
            // Alphabetical entity order sends currency metadata before
            // rates and ledger records that depend on it.
            ..orderBy([
              (row) => OrderingTerm.asc(row.entityType),
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(limit))
          .get();

  Future<void> markSyncEventUploaded(
    String eventId, {
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null) return;
      // The network upload runs outside this SQLite transaction. During that
      // interval an inbound pull or explicit conflict resolution may have
      // changed this row to conflicted/superseded. Never let the late upload
      // acknowledgement revive it or replace a newer entity baseline.
      if (event.status != 'pending') return;
      final profile = await getSyncProfile();
      if (profile == null) throw StateError('Sync device profile is missing.');
      final now = DateTime.now().millisecondsSinceEpoch;
      await (update(syncOutbox)..where((row) => row.id.equals(eventId))).write(
        const SyncOutboxCompanion(
          status: Value('synced'),
          lastError: Value(null),
        ),
      );
      await into(syncReceipts).insert(
        SyncReceiptsCompanion.insert(
          id: eventId,
          acknowledgedAt: now,
          deviceId: profile.deviceId,
        ),
        mode: InsertMode.insertOrIgnore,
      );
      await _recordSyncEventHistory(
        eventId: event.id,
        deviceId: profile.deviceId,
        entityType: event.entityType,
        entityId: event.entityId,
        baseEventIds: _readBaseEventIds(event.baseEventIdsJson),
        operation: event.operation,
        clientCreatedAt: event.createdAt,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      final uploadedPayload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
      await into(syncEntityStates).insertOnConflictUpdate(
        SyncEntityStatesCompanion.insert(
          entityType: event.entityType,
          entityId: event.entityId,
          payloadJson: _canonicalSyncJson(
            event.operation == 'delete'
                ? _deletedSyncState
                : _normalizedSyncState(event.entityType, uploadedPayload),
          ),
          sourceEventId: event.id,
          serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
          serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
          updatedAt: now,
        ),
      );
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(SyncProfilesCompanion(lastSyncedAt: Value(now)));

      if (event.entityType == 'transaction') {
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transaction') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          await (update(transactions)
                ..where((row) => row.id.equals(event.entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('synced')));
        }
      } else if (event.entityType == 'transfer') {
        final payload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
        final rows = payload['transactions'] as List<dynamic>? ?? const [];
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transfer') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          for (final value in rows) {
            if (value is Map && value['id'] is String) {
              await (update(transactions)
                    ..where((row) => row.id.equals(value['id'] as String)))
                  .write(const TransactionsCompanion(syncStatus: Value('synced')));
            }
          }
        }
      }
    });
  }

  Future<void> markSyncEventFailed(String eventId, Object error) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null || event.status != 'pending') return;
      // A network failure can arrive after an inbound event or conflict
      // resolution has moved this row out of the pending state. Do not attach
      // retry metadata to a conflicted/superseded/synced event.
      final message = error.toString();
      await (update(syncOutbox)
            ..where((row) => row.id.equals(eventId) &
                row.status.equals('pending')))
          .write(
        SyncOutboxCompanion(
          attempts: Value(event.attempts + 1),
          lastError: Value(message.length > 500 ? message.substring(0, 500) : message),
        ),
      );
    });
  }

  Future<void> _enqueueSyncEvent({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    String operation = 'upsert',
    List<String>? baseEventIds,
  }) async {
    // Keep a strictly increasing per-device event timestamp. Millisecond
    // collisions would otherwise be ordered by random UUIDs and could reverse
    // two edits to the same record during a later replay.
    final previous = await (select(syncOutbox)
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    var createdAt = DateTime.now().millisecondsSinceEpoch;
    if (previous != null && createdAt <= previous.createdAt) {
      createdAt = previous.createdAt + 1;
    }
    final previousEntityEvent = await (select(syncOutbox)
          ..where((row) => row.status.isIn(['pending', 'conflicted']) &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    final baseline = await (select(syncEntityStates)
          ..where((row) => row.entityType.equals(entityType) &
              row.entityId.equals(entityId)))
        .getSingleOrNull();
    final unresolvedConflicts = await (select(syncConflicts)
          ..where((row) => row.status.equals('pending') &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.asc(row.remoteCreatedAt)]))
        .get();
    final parents = <String>{
      ...(baseEventIds ?? <String>[
        if (previousEntityEvent != null) previousEntityEvent.id
        else if (baseline != null) baseline.sourceEventId,
      ]),
      ...unresolvedConflicts.map((conflict) => conflict.id),
    };
    if (parents.length > 8) {
      throw StateError(
        'Too many unresolved branches exist for this record. Resolve existing conflicts before editing it again.',
      );
    }
    if (parents.any((id) => !_isUuidV4(id))) {
      throw ArgumentError('A sync event parent ID must be a UUID v4 value.');
    }
    final heldByConflict =
        previousEntityEvent?.status == 'conflicted' || unresolvedConflicts.isNotEmpty;
    await into(syncOutbox).insert(SyncOutboxCompanion.insert(
      id: const Uuid().v4(),
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIdsJson: Value(parents.isEmpty ? null : jsonEncode(parents.toList(growable: false))),
      payloadJson: jsonEncode(payload),
      createdAt: createdAt,
      status: Value(heldByConflict ? 'conflicted' : 'pending'),
    ));
  }

  Stream<List<LedgerTransaction>> watchRecentTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.occurredAt)]))
          .watch();

  Stream<List<LedgerTransaction>> watchDeletedTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(true))
            ..orderBy([
              (row) => OrderingTerm.desc(row.updatedAt),
              (row) => OrderingTerm.desc(row.occurredAt),
            ]))
          .watch();

  Stream<List<TransactionRevision>> watchTransactionRevisions(
    String transactionId,
  ) =>
      (select(transactionRevisions)
            ..where((row) => row.transactionId.equals(transactionId))
            ..orderBy([(row) => OrderingTerm.desc(row.changedAt)]))
          .watch();

  Stream<List<FinancialAccount>> watchAccounts() =>
      (select(financialAccounts)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch();

  Stream<List<SpendingBudget>> watchBudgets() =>
      (select(budgets)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.startAt)]))
          .watch();

  Stream<List<BudgetAllocation>> watchBudgetAllocations(String budgetId) =>
      (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId))
            ..orderBy([(row) => OrderingTerm.asc(row.categoryName)]))
          .watch();

  Stream<List<FinancialCategory>> watchCategories({String? kind}) {
    final query = select(financialCategories)
      ..where((row) =>
          row.isArchived.equals(false) &
          (kind == null ? const Constant(true) : row.kind.equals(kind)))
      ..orderBy([(row) => OrderingTerm.asc(row.name)]);
    return query.watch();
  }

  Future<void> createAccount({
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'cash', 'bank', 'wallet', 'other'}.contains(accountType)) {
      throw ArgumentError('Unsupported account type.');
    }
    if (openingBalanceMinor < _minSqliteInteger ||
        openingBalanceMinor > _maxSqliteInteger) {
      throw ArgumentError('Opening balance is outside the supported range.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialAccounts).insert(FinancialAccountsCompanion.insert(
        id: id,
        name: normalizedName,
        accountType: accountType,
        currencyCode: currency,
        openingBalanceMinor: Value(openingBalanceMinor),
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'accountType': accountType,
          'currencyCode': currency,
          'openingBalanceMinor': openingBalanceMinor,
          'createdAt': createdAt,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> renameAccount({
    required String accountId,
    required String name,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    await transaction(() async {
      final changed = await (update(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .write(FinancialAccountsCompanion(name: Value(normalizedName)));
      if (changed == 0) throw StateError('Account not found or archived.');
      final account = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(account),
      );
    });
  }

  Future<void> createBudget({
    required String name,
    required int limitMinor,
    required String currencyCode,
    required String periodType,
    required DateTime startAt,
    required DateTime endAt,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Budget name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Budget limit must be within the supported positive range.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'weekly', 'monthly'}.contains(periodType)) {
      throw ArgumentError('Unsupported budget period.');
    }
    final start = DateTime(startAt.year, startAt.month, startAt.day);
    final end = DateTime(endAt.year, endAt.month, endAt.day, 23, 59, 59, 999);
    if (!end.isAfter(start)) {
      throw ArgumentError('Budget end date must be after its start date.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = const Uuid().v4();
    await transaction(() async {
      await into(budgets).insert(BudgetsCompanion.insert(
        id: id,
        name: normalizedName,
        limitMinor: limitMinor,
        currencyCode: currency,
        periodType: periodType,
        startAt: start.millisecondsSinceEpoch,
        endAt: end.millisecondsSinceEpoch,
        createdAt: now,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'limitMinor': limitMinor,
          'currencyCode': currency,
          'periodType': periodType,
          'startAt': start.millisecondsSinceEpoch,
          'endAt': end.millisecondsSinceEpoch,
          'createdAt': now,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> addBudgetAllocation({
    required String budgetId,
    required String categoryName,
    required int limitMinor,
  }) async {
    final normalizedCategory = categoryName.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Category allocation must be within the supported positive range.');
    }
    await transaction(() async {
      final budget = await (select(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (budget == null) throw StateError('Budget not found or archived.');

      final existing = await (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId)))
          .get();
      if (existing.any((row) =>
          row.categoryName.toLowerCase() == normalizedCategory.toLowerCase())) {
        throw StateError('This category already has an allocation.');
      }
      var allocated = 0;
      for (final row in existing) {
        allocated = _checkedMoneyAdd(allocated, row.limitMinor);
      }
      if (limitMinor > budget.limitMinor - allocated) {
        throw StateError('Category allocations cannot exceed the overall budget.');
      }
      final allocationId = const Uuid().v4();
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      await into(budgetAllocations).insert(BudgetAllocationsCompanion.insert(
        id: allocationId,
        budgetId: budgetId,
        categoryName: normalizedCategory,
        limitMinor: limitMinor,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        payload: {
          'id': allocationId,
          'budgetId': budgetId,
          'categoryName': normalizedCategory,
          'limitMinor': limitMinor,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> removeBudgetAllocation(String allocationId) async {
    await transaction(() async {
      final current = await (select(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Budget allocation not found.');
      await (delete(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .go();
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        operation: 'delete',
        payload: _allocationToMap(current),
      );
    });
  }

  Future<void> archiveBudget(String budgetId) async {
    await transaction(() async {
      final changed = await (update(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .write(const BudgetsCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Budget not found or already archived.');
      }
      final budget = await (select(budgets)
            ..where((row) => row.id.equals(budgetId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: budgetId,
        payload: _budgetToMap(budget),
      );
    });
  }

  Future<BudgetProgress> calculateBudgetProgress(String budgetId) async {
    final budget = await (select(budgets)
          ..where((row) => row.id.equals(budgetId)))
        .getSingle();
    final expenses = await (select(transactions)
          ..where((row) =>
              row.isDeleted.equals(false) &
              row.type.equals('expense') &
              row.currencyCode.equals(budget.currencyCode) &
              row.occurredAt.isBiggerOrEqualValue(budget.startAt) &
              row.occurredAt.isSmallerOrEqualValue(budget.endAt)))
        .get();
    final allocations = await (select(budgetAllocations)
          ..where((row) => row.budgetId.equals(budgetId)))
        .get();
    var totalSpent = 0;
    final spentByCategory = <String, int>{};
    for (final expense in expenses) {
      totalSpent = _checkedMoneyAdd(totalSpent, expense.amountMinor);
      final key = expense.category.toLowerCase();
      spentByCategory.update(
        key,
        (current) => _checkedMoneyAdd(current, expense.amountMinor),
        ifAbsent: () => expense.amountMinor,
      );
    }
    return BudgetProgress(
      budget: budget,
      allocations: allocations,
      spentMinor: totalSpent,
      spentByCategory: spentByCategory,
    );
  }

  Future<void> createCategory({
    required String name,
    required String kind,
    required String necessityType,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (!{'income', 'expense'}.contains(kind)) {
      throw ArgumentError('Category kind must be income or expense.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final duplicates = await (select(financialCategories)
          ..where((row) =>
              row.isArchived.equals(false) &
              row.kind.equals(kind) &
              row.name.equals(normalizedName)))
        .get();
    if (duplicates.isNotEmpty) {
      throw StateError('A category with this name already exists.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialCategories).insert(FinancialCategoriesCompanion.insert(
        id: id,
        name: normalizedName,
        kind: kind,
        necessityType: necessityType,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'kind': kind,
          'necessityType': necessityType,
          'isSystem': false,
          'isArchived': false,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> addTransaction(TransactionsCompanion entry) async {
    final type = entry.type.value;
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError(
        'Use addFinancialEntry or transfer so the complete ledger event is recorded.',
      );
    }
    final transactionId = entry.id.value;
    await transaction(() async {
      await into(transactions).insert(entry);
      await (update(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .write(const TransactionsCompanion(syncStatus: Value('pending')));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  Future<void> addFinancialEntry({
    required String accountId,
    required String type,
    required int amountMinor,
    required String currencyCode,
    required String category,
    required String necessityType,
    String? note,
    DateTime? occurredAt,
  }) async {
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError('Entry type must be income or expense.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = category.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final requestedCurrency = currencyCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(requestedCurrency)) {
      throw ArgumentError('Currency code must be three letters.');
    }

    final timestamp = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalizedNote = note?.trim();
    await transaction(() async {
      final account = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (account == null) {
        throw StateError('Account not found or archived.');
      }
      if (account.currencyCode != requestedCurrency) {
        throw StateError('Entry currency must match the account currency.');
      }
      final transactionId = const Uuid().v4();
      await into(transactions).insert(TransactionsCompanion.insert(
        id: transactionId,
        type: type,
        amountMinor: amountMinor,
        currencyCode: account.currencyCode,
        category: normalizedCategory,
        necessityType: necessityType,
        note: normalizedNote == null || normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: timestamp,
        createdAt: now,
        accountId: Value(accountId),
        syncStatus: const Value('pending'),
      ));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  /// A transfer is stored as two linked ledger rows, never as income/expense.
  Future<void> transfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String note,
    String? exchangeRateId,
    DateTime? occurredAt,
  }) async {
    if (fromAccountId == toAccountId) {
      throw ArgumentError('Source and destination accounts must differ.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final occurred = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final transferId = const Uuid().v4();
    final outgoingId = const Uuid().v4();
    final incomingId = const Uuid().v4();
    final normalizedNote = note.trim();

    await transaction(() async {
      final source = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(fromAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      final destination = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(toAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (source == null || destination == null) {
        throw StateError('Both accounts must exist and be active.');
      }
      final isCrossCurrency = source.currencyCode != destination.currencyCode;
      ManualExchangeRate? selectedRate;
      var destinationAmountMinor = amountMinor;
      if (isCrossCurrency) {
        if (exchangeRateId == null) {
          throw StateError('A manual exchange rate must be selected for a cross-currency transfer.');
        }
        selectedRate = await (select(exchangeRates)
              ..where((row) => row.id.equals(exchangeRateId)))
            .getSingleOrNull();
        if (selectedRate == null ||
            selectedRate.baseCurrencyCode != source.currencyCode ||
            selectedRate.quoteCurrencyCode != destination.currencyCode ||
            selectedRate.effectiveAt > occurred) {
          throw StateError('The selected manual rate does not match the transfer direction or date.');
        }
        destinationAmountMinor = await convertCurrencyMinor(
          amountMinor: amountMinor,
          baseCurrencyCode: source.currencyCode,
          quoteCurrencyCode: destination.currencyCode,
          rate: selectedRate,
        );
        if (destinationAmountMinor <= 0) {
          throw StateError('The converted destination amount must be positive.');
        }
      } else if (exchangeRateId != null) {
        throw ArgumentError('An exchange rate is not applicable to a same-currency transfer.');
      }

      await into(transactions).insert(TransactionsCompanion.insert(
        id: outgoingId,
        type: 'transfer_out',
        amountMinor: amountMinor,
        currencyCode: source.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(fromAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      await into(transactions).insert(TransactionsCompanion.insert(
        id: incomingId,
        type: 'transfer_in',
        amountMinor: destinationAmountMinor,
        currencyCode: destination.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(toAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      final pair = await (select(transactions)
            ..where((row) => row.transferId.equals(transferId)))
          .get();
      await _enqueueSyncEvent(
        entityType: 'transfer',
        entityId: transferId,
        payload: {'transactions': pair.map(_transactionToMap).toList()},
      );
    });
  }

  /// Balance = opening balance + income + incoming transfers - expenses - outgoing transfers.
  Future<int> calculateAccountBalance(String accountId) async {
    final account = await (select(financialAccounts)
          ..where((row) => row.id.equals(accountId)))
        .getSingle();
    final rows = await (select(transactions)
          ..where((row) =>
              row.accountId.equals(accountId) & row.isDeleted.equals(false)))
        .get();
    var balance = account.openingBalanceMinor;
    for (final row in rows) {
      switch (row.type) {
        case 'income':
        case 'transfer_in':
          balance = _checkedMoneyAdd(balance, row.amountMinor);
          break;
        case 'expense':
        case 'transfer_out':
          balance = _checkedMoneyAdd(balance, -row.amountMinor);
          break;
      }
    }
    return balance;
  }

  Future<void> archiveAccount(String accountId) async {
    await transaction(() async {
      final current = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Account not found.');

      final rows = await (select(transactions)
            ..where((row) =>
                row.accountId.equals(accountId) & row.isDeleted.equals(false)))
          .get();
      var balance = current.openingBalanceMinor;
      for (final row in rows) {
        switch (row.type) {
          case 'income':
          case 'transfer_in':
            balance = _checkedMoneyAdd(balance, row.amountMinor);
            break;
          case 'expense':
          case 'transfer_out':
            balance = _checkedMoneyAdd(balance, -row.amountMinor);
            break;
        }
      }
      if (balance != 0) {
        throw StateError(
          'An account can only be archived when its balance is zero.',
        );
      }
      await (update(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .write(const FinancialAccountsCompanion(isArchived: Value(true)));
      final archived = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(archived),
      );
    });
  }

  /// Stores previous financial values before applying an edit.
  /// Transfer rows are immutable here to preserve the linked pair invariant.
  Future<void> reviseTransaction({
    required String transactionId,
    required int newAmountMinor,
    required String newCategory,
    String? newNote,
    String? reason,
  }) async {
    if (newAmountMinor <= 0 || newAmountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = newCategory.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError(
          'Transfers cannot be edited separately. Delete the linked transfer and create a new one.',
        );
      }
      final revisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: revisionId,
          transactionId: transactionId,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: Value(reason?.trim().isEmpty == true ? null : reason?.trim()),
        ),
      );
      final normalizedNote = newNote?.trim();
      await (update(transactions)..where((row) => row.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(newAmountMinor),
          category: Value(normalizedCategory),
          note: Value(
            normalizedNote == null || normalizedNote.isEmpty
                ? null
                : normalizedNote,
          ),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final revised = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(revised)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: revisionId,
        payload: _revisionToMap(revision),
      );
    });
  }

  /// Deleting one side of a transfer would corrupt the ledger, so both rows
  /// are soft-deleted together inside one SQLite transaction.
  Future<void> softDeleteTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final query = update(transactions);
      if (current.transferId != null) {
        await (query
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (query..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final deleted = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(deleted)},
        );
      }
    });
  }

  /// Restores an ordinary deleted transaction or both rows of a deleted
  /// transfer. A partially deleted transfer is rejected rather than guessed.
  Future<void> restoreDeletedTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingleOrNull();
      if (current == null || !current.isDeleted) {
        throw StateError('Deleted transaction not found.');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final updateQuery = update(transactions);
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        final outgoing = pair.where((row) => row.type == 'transfer_out');
        final incoming = pair.where((row) => row.type == 'transfer_in');
        final validPair = pair.length == 2 &&
            pair.every((row) => row.isDeleted) &&
            outgoing.length == 1 &&
            incoming.length == 1 &&
            outgoing.single.accountId != incoming.single.accountId &&
            outgoing.single.amountMinor == incoming.single.amountMinor &&
            outgoing.single.currencyCode == incoming.single.currencyCode &&
            outgoing.single.occurredAt == incoming.single.occurredAt;
        if (!validPair) {
          throw StateError('The linked transfer pair is incomplete or inconsistent.');
        }
        await (updateQuery
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (updateQuery..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final restored = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(restored)},
        );
      }
    });
  }

  /// Reverts a regular transaction to a prior revision while recording the
  /// currently visible values as a new revision. Transfer rows remain immutable.
  Future<void> revertTransactionToRevision(String revisionId) async {
    await transaction(() async {
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingleOrNull();
      if (revision == null) throw StateError('Revision not found.');

      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(revision.transactionId) &
                row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Active transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError('Transfer history cannot be reverted row by row.');
      }

      final newRevisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: newRevisionId,
          transactionId: current.id,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: const Value('Snapshot before restoring an earlier revision.'),
        ),
      );

      await (update(transactions)..where((row) => row.id.equals(current.id)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(revision.previousAmountMinor),
          category: Value(revision.previousCategory),
          note: Value(revision.previousNote),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final restored = await (select(transactions)
            ..where((row) => row.id.equals(current.id)))
          .getSingle();
      final newRevision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(newRevisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: current.id,
        payload: {'transaction': _transactionToMap(restored)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: newRevisionId,
        payload: _revisionToMap(newRevision),
      );
    });
  }

  Future<void> archiveCategory(String categoryId) async {
    await transaction(() async {
      final changed = await (update(financialCategories)
            ..where((row) =>
                row.id.equals(categoryId) &
                row.isArchived.equals(false) &
                row.isSystem.equals(false)))
          .write(const FinancialCategoriesCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Category not found or cannot be archived.');
      }
      final archived = await (select(financialCategories)
            ..where((row) => row.id.equals(categoryId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: categoryId,
        payload: _categoryToMap(archived),
      );
    });
  }

  Future<int> transactionCount() async {
    final count = countAll();
    final query = selectOnly(transactions)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Creates a consistent snapshot of every local record, including archived
  /// accounts/categories, soft-deleted transactions, and revision history.
  Future<LedgerBackup> createBackup() async {
    return transaction(() async {
      final budgetRows = await select(budgets).get();
      final allocationRows = await select(budgetAllocations).get();
      final accountRows = await select(financialAccounts).get();
      final categoryRows = await select(financialCategories).get();
      final transactionRows = await select(transactions).get();
      final revisionRows = await select(transactionRevisions).get();
      final currencyRows = await select(currencies).get();
      final exchangeRateRows = await select(exchangeRates).get();

      final snapshot = LedgerBackup(
        exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
        accounts: accountRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'accountType': row.accountType,
                  'currencyCode': row.currencyCode,
                  'openingBalanceMinor': row.openingBalanceMinor,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        categories: categoryRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'kind': row.kind,
                  'necessityType': row.necessityType,
                  'isSystem': row.isSystem,
                  'isArchived': row.isArchived,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        transactions: transactionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'type': row.type,
                  'amountMinor': row.amountMinor,
                  'currencyCode': row.currencyCode,
                  'category': row.category,
                  'necessityType': row.necessityType,
                  'note': row.note,
                  'occurredAt': row.occurredAt,
                  'createdAt': row.createdAt,
                  'accountId': row.accountId,
                  'transferId': row.transferId,
                  'updatedAt': row.updatedAt,
                              'isDeleted': row.isDeleted,
                })
            .toList(growable: false),
        revisions: revisionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'transactionId': row.transactionId,
                  'changedAt': row.changedAt,
                  'previousAmountMinor': row.previousAmountMinor,
                  'previousCategory': row.previousCategory,
                  'previousNote': row.previousNote,
                  'reason': row.reason,
                })
            .toList(growable: false),
        budgets: budgetRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'limitMinor': row.limitMinor,
                  'currencyCode': row.currencyCode,
                  'periodType': row.periodType,
                  'startAt': row.startAt,
                  'endAt': row.endAt,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        budgetAllocations: allocationRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'budgetId': row.budgetId,
                  'categoryName': row.categoryName,
                  'limitMinor': row.limitMinor,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        currencies: currencyRows.map((row) => <String, dynamic>{
          'code': row.code, 'name': row.name, 'localizedName': row.localizedName,
          'symbol': row.symbol, 'minorUnitScale': row.minorUnitScale,
          'isActive': row.isActive, 'displayOrder': row.displayOrder,
          'createdAt': row.createdAt,
        }).toList(growable: false),
        exchangeRates: exchangeRateRows.map((row) => <String, dynamic>{
          'id': row.id, 'baseCurrencyCode': row.baseCurrencyCode,
          'quoteCurrencyCode': row.quoteCurrencyCode, 'numerator': row.numerator,
          'denominator': row.denominator, 'source': row.source,
          'effectiveAt': row.effectiveAt, 'createdAt': row.createdAt,
        }).toList(growable: false),
      );
      return LedgerBackup.fromMap(snapshot.toMap());
    });
  }

  /// Replaces local data atomically after the caller validates and confirms
  /// the selected backup. If any insert fails, SQLite rolls the replacement
  /// back and the previous local data remains intact.
  Future<void> restoreBackup(LedgerBackup backup) async {
    final validatedBackup = LedgerBackup.fromMap(backup.toMap());
    await transaction(() async {
      // A local JSON backup contains ledger rows, not the cloud event history,
      // causal lineage, receipts, or conflict baselines. Replacing a cloud-linked
      // ledger and clearing those tables would make the next bootstrap replay
      // old cloud events over the restored snapshot. Fail closed before deleting
      // anything; linked ledgers must use the cloud archive workflow instead.
      final syncProfile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingleOrNull();
      if (syncProfile?.ownerUid != null) {
        throw StateError(
          'Local backup replacement is unavailable while this ledger is linked '
          'to a Firebase account. Use the cloud archive restore workflow or '
          'restore this backup in a separate local app data profile.',
        );
      }

      await delete(exchangeRates).go();
      await delete(currencies).go();
      await delete(budgetAllocations).go();
      await delete(budgets).go();
      await delete(transactionRevisions).go();
      await delete(transactions).go();
      await delete(financialCategories).go();
      await delete(financialAccounts).go();
      await delete(syncOutbox).go();
      await delete(syncReceipts).go();
      await delete(syncEntityStates).go();
      await delete(syncConflicts).go();
      await delete(syncEventHistory).go();
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(const SyncProfilesCompanion(
        initialSnapshotQueued: Value(false),
        lastSyncedAt: Value(null),
        remoteCursorSeconds: Value(null),
        remoteCursorNanoseconds: Value(null),
        remoteCursorEventId: Value(null),
        remoteBootstrapCompleted: Value(false),
      ));

      for (final row in validatedBackup.currencies) {
        await into(currencies).insert(CurrenciesCompanion.insert(
          code: row['code'] as String, name: row['name'] as String,
          localizedName: row['localizedName'] as String, symbol: row['symbol'] as String,
          minorUnitScale: row['minorUnitScale'] as int,
          isActive: Value(row['isActive'] as bool),
          displayOrder: Value(row['displayOrder'] as int), createdAt: row['createdAt'] as int,
        ));
      }
      if (validatedBackup.currencies.isEmpty) await _seedDefaultCurrencies();
      for (final row in validatedBackup.exchangeRates) {
        await into(exchangeRates).insert(ExchangeRatesCompanion.insert(
          id: row['id'] as String, baseCurrencyCode: row['baseCurrencyCode'] as String,
          quoteCurrencyCode: row['quoteCurrencyCode'] as String,
          numerator: row['numerator'] as int, denominator: row['denominator'] as int,
          source: row['source'] as String, effectiveAt: row['effectiveAt'] as int,
          createdAt: row['createdAt'] as int,
        ));
      }

      for (final row in validatedBackup.accounts) {
        await into(financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            accountType: row['accountType'] as String,
            currencyCode: row['currencyCode'] as String,
            openingBalanceMinor: Value(row['openingBalanceMinor'] as int),
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgets) {
        await into(budgets).insert(
          BudgetsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            limitMinor: row['limitMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            periodType: row['periodType'] as String,
            startAt: row['startAt'] as int,
            endAt: row['endAt'] as int,
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgetAllocations) {
        await into(budgetAllocations).insert(
          BudgetAllocationsCompanion.insert(
            id: row['id'] as String,
            budgetId: row['budgetId'] as String,
            categoryName: row['categoryName'] as String,
            limitMinor: row['limitMinor'] as int,
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.categories) {
        await into(financialCategories).insert(
          FinancialCategoriesCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: row['kind'] as String,
            necessityType: row['necessityType'] as String,
            isSystem: Value(row['isSystem'] as bool),
            isArchived: Value(row['isArchived'] as bool),
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.transactions) {
        await into(transactions).insert(
          TransactionsCompanion.insert(
            id: row['id'] as String,
            type: row['type'] as String,
            amountMinor: row['amountMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            category: row['category'] as String,
            necessityType: row['necessityType'] as String,
            note: Value(row['note'] as String?),
            occurredAt: row['occurredAt'] as int,
            createdAt: row['createdAt'] as int,
            accountId: Value(row['accountId'] as String?),
            transferId: Value(row['transferId'] as String?),
            updatedAt: Value(row['updatedAt'] as int?),
            syncStatus: Value(row['syncStatus'] as String),
            isDeleted: Value(row['isDeleted'] as bool),
            exchangeRateId: Value(row['exchangeRateId'] as String?),
            exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
            exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
            exchangeRateSource: Value(row['exchangeRateSource'] as String?),
            exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
          ),
        );
      }

      for (final row in validatedBackup.revisions) {
        await into(transactionRevisions).insert(
          TransactionRevisionsCompanion.insert(
            id: row['id'] as String,
            transactionId: row['transactionId'] as String,
            changedAt: row['changedAt'] as int,
            previousAmountMinor: row['previousAmountMinor'] as int,
            previousCategory: row['previousCategory'] as String,
            previousNote: Value(row['previousNote'] as String?),
            reason: Value(row['reason'] as String?),
          ),
        );
      }
    });
  }
}


Map<String, dynamic> _currencyToMap(LedgerCurrency row) => {
      'code': row.code,
      'name': row.name,
      'localizedName': row.localizedName,
      'symbol': row.symbol,
      'minorUnitScale': row.minorUnitScale,
      'isActive': row.isActive,
      'displayOrder': row.displayOrder,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _exchangeRateToMap(ManualExchangeRate row) => {
      'id': row.id,
      'baseCurrencyCode': row.baseCurrencyCode,
      'quoteCurrencyCode': row.quoteCurrencyCode,
      'numerator': row.numerator,
      'denominator': row.denominator,
      'source': row.source,
      'effectiveAt': row.effectiveAt,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _accountToMap(FinancialAccount row) => {
      'id': row.id,
      'name': row.name,
      'accountType': row.accountType,
      'currencyCode': row.currencyCode,
      'openingBalanceMinor': row.openingBalanceMinor,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _categoryToMap(FinancialCategory row) => {
      'id': row.id,
      'name': row.name,
      'kind': row.kind,
      'necessityType': row.necessityType,
      'isSystem': row.isSystem,
      'isArchived': row.isArchived,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _budgetToMap(SpendingBudget row) => {
      'id': row.id,
      'name': row.name,
      'limitMinor': row.limitMinor,
      'currencyCode': row.currencyCode,
      'periodType': row.periodType,
      'startAt': row.startAt,
      'endAt': row.endAt,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _allocationToMap(BudgetAllocation row) => {
      'id': row.id,
      'budgetId': row.budgetId,
      'categoryName': row.categoryName,
      'limitMinor': row.limitMinor,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _transactionToMap(LedgerTransaction row) => {
      'id': row.id,
      'type': row.type,
      'amountMinor': row.amountMinor,
      'currencyCode': row.currencyCode,
      'category': row.category,
      'necessityType': row.necessityType,
      'note': row.note,
      'occurredAt': row.occurredAt,
      'createdAt': row.createdAt,
      'accountId': row.accountId,
      'transferId': row.transferId,
      'updatedAt': row.updatedAt,
      'isDeleted': row.isDeleted,
      'exchangeRateId': row.exchangeRateId,
      'exchangeRateNumerator': row.exchangeRateNumerator,
      'exchangeRateDenominator': row.exchangeRateDenominator,
      'exchangeRateSource': row.exchangeRateSource,
      'exchangeRateEffectiveAt': row.exchangeRateEffectiveAt,
    };

Map<String, dynamic> _revisionToMap(TransactionRevision row) => {
      'id': row.id,
      'transactionId': row.transactionId,
      'changedAt': row.changedAt,
      'previousAmountMinor': row.previousAmountMinor,
      'previousCategory': row.previousCategory,
      'previousNote': row.previousNote,
      'reason': row.reason,
    };



const Map<String, dynamic> _deletedSyncState = {'_ledgerpulseDeleted': true};

Map<String, dynamic> _normalizedSyncState(
  String entityType,
  Map<String, dynamic> payload,
) {
  Map<String, dynamic> cleanTransaction(Object? value) {
    if (value is! Map) throw FormatException('Transaction sync payload is invalid.');
    final row = Map<String, dynamic>.from(value);
    row.remove('syncStatus');
    return row;
  }

  if (entityType == 'transaction') {
    return {'transaction': cleanTransaction(payload['transaction'])};
  }
  if (entityType == 'transfer') {
    final values = payload['transactions'];
    if (values is! List) throw FormatException('Transfer sync payload is invalid.');
    final rows = values.map(cleanTransaction).toList(growable: false)
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return {'transactions': rows};
  }
  return Map<String, dynamic>.from(payload);
}

String _canonicalSyncJson(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false)
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return <String, dynamic>{
        for (final entry in entries)
          entry.key.toString(): normalize(entry.value),
      };
    }
    if (node is Iterable) {
      final items = node.map(normalize).toList(growable: false);
      if (items.every((item) => item is Map && item['id'] is String)) {
        items.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
      }
      return items;
    }
    return node;
  }
  return jsonEncode(normalize(value));
}

String _requiredSyncString(
  Map<String, dynamic> map,
  String key, {
  required int maxLength,
}) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Remote field "$key" is invalid.');
  }
  return value;
}

int _requiredSyncInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < _minSqliteInteger || value > _maxSqliteInteger) {
    throw FormatException('Remote field "$key" is outside the supported integer range.');
  }
  return value;
}

int _requiredPositiveSyncInt(Map<String, dynamic> map, String key) {
  final value = _requiredSyncInt(map, key);
  if (value <= 0) throw FormatException('Remote field "$key" must be positive.');
  return value;
}

bool _requiredSyncBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('Remote field "$key" must be boolean.');
  return value;
}

Map<String, dynamic> _requiredSyncMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) throw FormatException('Remote field "$key" must be an object.');
  return Map<String, dynamic>.from(value);
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

List<String> _readBaseEventIds(Object? raw) {
  if (raw == null) return const <String>[];
  Object? value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      throw const FormatException('Stored sync event parents are not valid JSON.');
    }
  }
  if (value is! List || value.length > 8) {
    throw const FormatException('Sync event parents must be a list of at most eight UUIDs.');
  }
  final result = <String>[];
  for (final parent in value) {
    if (parent is! String || !_isUuidV4(parent)) {
      throw const FormatException('A sync event parent ID must be a UUID v4 value.');
    }
    if (result.contains(parent)) {
      throw const FormatException('A sync event cannot repeat a parent ID.');
    }
    result.add(parent);
  }
  return List<String>.unmodifiable(result);
}

const int _maxSqliteInteger = 0x7FFFFFFFFFFFFFFF;
const int _minSqliteInteger = -0x7FFFFFFFFFFFFFFF - 1;

int _checkedMoneyAdd(int current, int delta) {
  if (delta > 0 && current > _maxSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  if (delta < 0 && current < _minSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  return current + delta;
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'ledgerpulse.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
).hasMatch(entityId)) {
          throw FormatException('Remote currency code does not match its event identity.');
        }
        final scale = _requiredSyncInt(payload, 'minorUnitScale');
        if (scale < 0 || scale > 6) throw FormatException('Remote currency precision is invalid.');
        await into(currencies).insertOnConflictUpdate(CurrenciesCompanion.insert(
          code: entityId,
          name: _requiredSyncString(payload, 'name', maxLength: 80),
          localizedName: _requiredSyncString(payload, 'localizedName', maxLength: 80),
          symbol: _requiredSyncString(payload, 'symbol', maxLength: 12),
          minorUnitScale: scale,
          isActive: Value(_requiredSyncBool(payload, 'isActive')),
          displayOrder: Value(_requiredSyncInt(payload, 'displayOrder')),
          createdAt: _requiredSyncInt(payload, 'createdAt'),
        ));
        break;
      case 'exchange_rate':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId || !_isUuidV4(entityId)) {
          throw FormatException('Remote exchange-rate ID does not match its event identity.');
        }
        final baseCode = _requiredSyncString(payload, 'baseCurrencyCode', maxLength: 3);
        final quoteCode = _requiredSyncString(payload, 'quoteCurrencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}
          throw FormatException('Remote account ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote account currency is invalid.');
        }
        await into(financialAccounts).insertOnConflictUpdate(
          FinancialAccountsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            accountType: _requiredSyncString(payload, 'accountType', maxLength: 24),
            currencyCode: currency,
            openingBalanceMinor: Value(_requiredSyncInt(payload, 'openingBalanceMinor')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'category':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote category ID mismatch.');
        }
        await into(financialCategories).insertOnConflictUpdate(
          FinancialCategoriesCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            kind: _requiredSyncString(payload, 'kind', maxLength: 16),
            necessityType: _requiredSyncString(payload, 'necessityType', maxLength: 20),
            isSystem: Value(_requiredSyncBool(payload, 'isSystem')),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'budget':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote budget ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote budget currency is invalid.');
        }
        await into(budgets).insertOnConflictUpdate(
          BudgetsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            currencyCode: currency,
            periodType: _requiredSyncString(payload, 'periodType', maxLength: 16),
            startAt: _requiredSyncInt(payload, 'startAt'),
            endAt: _requiredSyncInt(payload, 'endAt'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'budget_allocation':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote allocation ID mismatch.');
        }
        final budgetId = _requiredSyncString(payload, 'budgetId', maxLength: 36);
        final parent = await (select(budgets)..where((row) => row.id.equals(budgetId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'budget', entityId: budgetId);
        }
        await into(budgetAllocations).insertOnConflictUpdate(
          BudgetAllocationsCompanion.insert(
            id: entityId,
            budgetId: budgetId,
            categoryName: _requiredSyncString(payload, 'categoryName', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'transaction':
        final row = _requiredSyncMap(payload, 'transaction');
        if (_requiredSyncString(row, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote transaction ID mismatch.');
        }
        await _upsertRemoteTransaction(row);
        break;
      case 'transfer':
        final values = payload['transactions'];
        if (values is! List || values.length != 2) {
          throw FormatException('A remote transfer must contain exactly two rows.');
        }
        final rows = values.map((value) {
          if (value is! Map) throw FormatException('Remote transfer row is invalid.');
          return Map<String, dynamic>.from(value);
        }).toList(growable: false);
        final transferIds = rows.map((row) => _requiredSyncString(row, 'transferId', maxLength: 36)).toSet();
        if (transferIds.length != 1 ||
            transferIds.single != entityId ||
            !_isUuidV4(transferIds.single)) {
          throw FormatException('Remote transfer ID mismatch.');
        }
        final transactionIds = rows
            .map((row) => _requiredSyncString(row, 'id', maxLength: 36))
            .toSet();
        if (transactionIds.length != 2 ||
            transactionIds.any((id) => !_isUuidV4(id))) {
          throw FormatException('Remote transfer must contain two distinct UUID v4 ledger rows.');
        }
        final outgoing = rows.where((row) => row['type'] == 'transfer_out').toList();
        final incoming = rows.where((row) => row['type'] == 'transfer_in').toList();
        if (outgoing.length != 1 || incoming.length != 1) {
          throw FormatException('Remote transfer pair is incomplete.');
        }
        final out = outgoing.single;
        final input = incoming.single;
        final outAccountId = _requiredSyncString(out, 'accountId', maxLength: 36);
        final inAccountId = _requiredSyncString(input, 'accountId', maxLength: 36);
        if (!_isUuidV4(outAccountId) ||
            !_isUuidV4(inAccountId) ||
            outAccountId == inAccountId) {
          throw FormatException('Remote transfer must reference two distinct valid accounts.');
        }
        final sourceCurrency = _requiredSyncString(out, 'currencyCode', maxLength: 3);
        final destinationCurrency = _requiredSyncString(input, 'currencyCode', maxLength: 3);
        final sourceAmount = _requiredPositiveSyncInt(out, 'amountMinor');
        final destinationAmount = _requiredPositiveSyncInt(input, 'amountMinor');
        final rateKeys = const [
          'exchangeRateId', 'exchangeRateNumerator', 'exchangeRateDenominator',
          'exchangeRateSource', 'exchangeRateEffectiveAt',
        ];
        final sourceRate = {for (final key in rateKeys) key: out[key]};
        final destinationRate = {for (final key in rateKeys) key: input[key]};
        if (_canonicalSyncJson(sourceRate) != _canonicalSyncJson(destinationRate) ||
            _requiredSyncInt(out, 'occurredAt') != _requiredSyncInt(input, 'occurredAt') ||
            _requiredSyncString(out, 'accountId', maxLength: 36) == _requiredSyncString(input, 'accountId', maxLength: 36) ||
            _requiredSyncBool(out, 'isDeleted') != _requiredSyncBool(input, 'isDeleted')) {
          throw FormatException('Remote transfer pair values are inconsistent.');
        }
        if (sourceCurrency == destinationCurrency) {
          if (sourceAmount != destinationAmount || rateKeys.any((key) => out[key] != null)) {
            throw FormatException('Same-currency transfer amounts or rate snapshot are invalid.');
          }
        } else {
          final rateId = _requiredSyncString(out, 'exchangeRateId', maxLength: 36);
          if (!_isUuidV4(rateId) ||
              _requiredPositiveSyncInt(out, 'exchangeRateNumerator') <= 0 ||
              _requiredPositiveSyncInt(out, 'exchangeRateDenominator') <= 0 ||
              _requiredSyncString(out, 'exchangeRateSource', maxLength: 120).isEmpty ||
              _requiredSyncInt(out, 'exchangeRateEffectiveAt') > _requiredSyncInt(out, 'occurredAt')) {
            throw FormatException('Cross-currency transfer rate snapshot is invalid.');
          }
          final base = await (select(currencies)..where((c) => c.code.equals(sourceCurrency))).getSingleOrNull();
          final quote = await (select(currencies)..where((c) => c.code.equals(destinationCurrency))).getSingleOrNull();
          if (base == null || quote == null) {
            throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: '$sourceCurrency/$destinationCurrency');
          }
          final expected = ExchangeRateMath.convertMinor(
            amountMinor: sourceAmount,
            baseScale: base.minorUnitScale,
            quoteScale: quote.minorUnitScale,
            numerator: _requiredPositiveSyncInt(out, 'exchangeRateNumerator'),
            denominator: _requiredPositiveSyncInt(out, 'exchangeRateDenominator'),
          );
          if (expected != destinationAmount) {
            throw FormatException('Cross-currency transfer destination amount does not match its immutable rate snapshot.');
          }
        }
        for (final row in rows) {
          await _upsertRemoteTransaction(row);
        }
        break;
      case 'transaction_revision':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote revision ID mismatch.');
        }
        final transactionId = _requiredSyncString(payload, 'transactionId', maxLength: 36);
        final parent = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'transaction', entityId: transactionId);
        }
        await into(transactionRevisions).insertOnConflictUpdate(
          TransactionRevisionsCompanion.insert(
            id: entityId,
            transactionId: transactionId,
            changedAt: _requiredSyncInt(payload, 'changedAt'),
            previousAmountMinor: _requiredSyncInt(payload, 'previousAmountMinor'),
            previousCategory: _requiredSyncString(payload, 'previousCategory', maxLength: 80),
            previousNote: Value(payload['previousNote'] as String?),
            reason: Value(payload['reason'] as String?),
          ),
        );
        break;
      default:
        throw FormatException('Unsupported remote entity type: $entityType');
    }
  }

  Future<void> _upsertRemoteTransaction(Map<String, dynamic> row) async {
    final id = _requiredSyncString(row, 'id', maxLength: 36);
    final type = _requiredSyncString(row, 'type', maxLength: 20);
    if (!{'income', 'expense', 'transfer_in', 'transfer_out'}.contains(type)) {
      throw FormatException('Remote transaction type is invalid.');
    }
    final transferId = row['transferId'];
    final isTransferRow = type == 'transfer_in' || type == 'transfer_out';
    if (isTransferRow != (transferId is String && _isUuidV4(transferId))) {
      throw FormatException('Remote transaction transfer linkage is invalid.');
    }
    if (!isTransferRow && transferId != null) {
      throw FormatException('A non-transfer transaction cannot reference a transfer ID.');
    }
    final amount = _requiredPositiveSyncInt(row, 'amountMinor');
    final currency = _requiredSyncString(row, 'currencyCode', maxLength: 3);
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw FormatException('Remote transaction currency is invalid.');
    }
    final accountId = row['accountId'] as String?;
    if (accountId != null) {
      final account = await (select(financialAccounts)
            ..where((item) => item.id.equals(accountId)))
          .getSingleOrNull();
      if (account == null) {
        throw RemoteEntityDependencyMissing(entityType: 'account', entityId: accountId);
      }
      if (account.currencyCode != currency) {
        throw FormatException('Remote transaction currency does not match its account currency.');
      }
    }
    await into(transactions).insertOnConflictUpdate(
      TransactionsCompanion.insert(
        id: id,
        type: type,
        amountMinor: amount,
        currencyCode: currency,
        category: _requiredSyncString(row, 'category', maxLength: 80),
        necessityType: _requiredSyncString(row, 'necessityType', maxLength: 20),
        note: Value(row['note'] as String?),
        occurredAt: _requiredSyncInt(row, 'occurredAt'),
        createdAt: _requiredSyncInt(row, 'createdAt'),
        accountId: Value(accountId),
        transferId: Value(transferId as String?),
        updatedAt: Value(row['updatedAt'] as int?),
        syncStatus: const Value('synced'),
        isDeleted: Value(_requiredSyncBool(row, 'isDeleted')),
        exchangeRateId: Value(row['exchangeRateId'] as String?),
        exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
        exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
        exchangeRateSource: Value(row['exchangeRateSource'] as String?),
        exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
      ),
    );
  }


  Stream<int> watchPendingSyncCount() {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<int> countPendingSyncEvents() async {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<SyncOutboxEvent>> loadPendingSyncEvents({int limit = 100}) =>
      (select(syncOutbox)
            ..where((row) => row.status.equals('pending'))
            ..orderBy([
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(limit))
          .get();

  Future<void> markSyncEventUploaded(
    String eventId, {
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null) return;
      // The network upload runs outside this SQLite transaction. During that
      // interval an inbound pull or explicit conflict resolution may have
      // changed this row to conflicted/superseded. Never let the late upload
      // acknowledgement revive it or replace a newer entity baseline.
      if (event.status != 'pending') return;
      final profile = await getSyncProfile();
      if (profile == null) throw StateError('Sync device profile is missing.');
      final now = DateTime.now().millisecondsSinceEpoch;
      await (update(syncOutbox)..where((row) => row.id.equals(eventId))).write(
        const SyncOutboxCompanion(
          status: Value('synced'),
          lastError: Value(null),
        ),
      );
      await into(syncReceipts).insert(
        SyncReceiptsCompanion.insert(
          id: eventId,
          acknowledgedAt: now,
          deviceId: profile.deviceId,
        ),
        mode: InsertMode.insertOrIgnore,
      );
      await _recordSyncEventHistory(
        eventId: event.id,
        deviceId: profile.deviceId,
        entityType: event.entityType,
        entityId: event.entityId,
        baseEventIds: _readBaseEventIds(event.baseEventIdsJson),
        operation: event.operation,
        clientCreatedAt: event.createdAt,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      final uploadedPayload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
      await into(syncEntityStates).insertOnConflictUpdate(
        SyncEntityStatesCompanion.insert(
          entityType: event.entityType,
          entityId: event.entityId,
          payloadJson: _canonicalSyncJson(
            event.operation == 'delete'
                ? _deletedSyncState
                : _normalizedSyncState(event.entityType, uploadedPayload),
          ),
          sourceEventId: event.id,
          serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
          serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
          updatedAt: now,
        ),
      );
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(SyncProfilesCompanion(lastSyncedAt: Value(now)));

      if (event.entityType == 'transaction') {
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transaction') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          await (update(transactions)
                ..where((row) => row.id.equals(event.entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('synced')));
        }
      } else if (event.entityType == 'transfer') {
        final payload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
        final rows = payload['transactions'] as List<dynamic>? ?? const [];
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transfer') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          for (final value in rows) {
            if (value is Map && value['id'] is String) {
              await (update(transactions)
                    ..where((row) => row.id.equals(value['id'] as String)))
                  .write(const TransactionsCompanion(syncStatus: Value('synced')));
            }
          }
        }
      }
    });
  }

  Future<void> markSyncEventFailed(String eventId, Object error) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null || event.status != 'pending') return;
      // A network failure can arrive after an inbound event or conflict
      // resolution has moved this row out of the pending state. Do not attach
      // retry metadata to a conflicted/superseded/synced event.
      final message = error.toString();
      await (update(syncOutbox)
            ..where((row) => row.id.equals(eventId) &
                row.status.equals('pending')))
          .write(
        SyncOutboxCompanion(
          attempts: Value(event.attempts + 1),
          lastError: Value(message.length > 500 ? message.substring(0, 500) : message),
        ),
      );
    });
  }

  Future<void> _enqueueSyncEvent({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    String operation = 'upsert',
    List<String>? baseEventIds,
  }) async {
    // Keep a strictly increasing per-device event timestamp. Millisecond
    // collisions would otherwise be ordered by random UUIDs and could reverse
    // two edits to the same record during a later replay.
    final previous = await (select(syncOutbox)
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    var createdAt = DateTime.now().millisecondsSinceEpoch;
    if (previous != null && createdAt <= previous.createdAt) {
      createdAt = previous.createdAt + 1;
    }
    final previousEntityEvent = await (select(syncOutbox)
          ..where((row) => row.status.isIn(['pending', 'conflicted']) &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    final baseline = await (select(syncEntityStates)
          ..where((row) => row.entityType.equals(entityType) &
              row.entityId.equals(entityId)))
        .getSingleOrNull();
    final unresolvedConflicts = await (select(syncConflicts)
          ..where((row) => row.status.equals('pending') &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.asc(row.remoteCreatedAt)]))
        .get();
    final parents = <String>{
      ...(baseEventIds ?? <String>[
        if (previousEntityEvent != null) previousEntityEvent.id
        else if (baseline != null) baseline.sourceEventId,
      ]),
      ...unresolvedConflicts.map((conflict) => conflict.id),
    };
    if (parents.length > 8) {
      throw StateError(
        'Too many unresolved branches exist for this record. Resolve existing conflicts before editing it again.',
      );
    }
    if (parents.any((id) => !_isUuidV4(id))) {
      throw ArgumentError('A sync event parent ID must be a UUID v4 value.');
    }
    final heldByConflict =
        previousEntityEvent?.status == 'conflicted' || unresolvedConflicts.isNotEmpty;
    await into(syncOutbox).insert(SyncOutboxCompanion.insert(
      id: const Uuid().v4(),
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIdsJson: Value(parents.isEmpty ? null : jsonEncode(parents.toList(growable: false))),
      payloadJson: jsonEncode(payload),
      createdAt: createdAt,
      status: Value(heldByConflict ? 'conflicted' : 'pending'),
    ));
  }

  Stream<List<LedgerTransaction>> watchRecentTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.occurredAt)]))
          .watch();

  Stream<List<LedgerTransaction>> watchDeletedTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(true))
            ..orderBy([
              (row) => OrderingTerm.desc(row.updatedAt),
              (row) => OrderingTerm.desc(row.occurredAt),
            ]))
          .watch();

  Stream<List<TransactionRevision>> watchTransactionRevisions(
    String transactionId,
  ) =>
      (select(transactionRevisions)
            ..where((row) => row.transactionId.equals(transactionId))
            ..orderBy([(row) => OrderingTerm.desc(row.changedAt)]))
          .watch();

  Stream<List<FinancialAccount>> watchAccounts() =>
      (select(financialAccounts)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch();

  Stream<List<SpendingBudget>> watchBudgets() =>
      (select(budgets)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.startAt)]))
          .watch();

  Stream<List<BudgetAllocation>> watchBudgetAllocations(String budgetId) =>
      (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId))
            ..orderBy([(row) => OrderingTerm.asc(row.categoryName)]))
          .watch();

  Stream<List<FinancialCategory>> watchCategories({String? kind}) {
    final query = select(financialCategories)
      ..where((row) =>
          row.isArchived.equals(false) &
          (kind == null ? const Constant(true) : row.kind.equals(kind)))
      ..orderBy([(row) => OrderingTerm.asc(row.name)]);
    return query.watch();
  }

  Future<void> createAccount({
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'cash', 'bank', 'wallet', 'other'}.contains(accountType)) {
      throw ArgumentError('Unsupported account type.');
    }
    if (openingBalanceMinor < _minSqliteInteger ||
        openingBalanceMinor > _maxSqliteInteger) {
      throw ArgumentError('Opening balance is outside the supported range.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialAccounts).insert(FinancialAccountsCompanion.insert(
        id: id,
        name: normalizedName,
        accountType: accountType,
        currencyCode: currency,
        openingBalanceMinor: Value(openingBalanceMinor),
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'accountType': accountType,
          'currencyCode': currency,
          'openingBalanceMinor': openingBalanceMinor,
          'createdAt': createdAt,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> renameAccount({
    required String accountId,
    required String name,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    await transaction(() async {
      final changed = await (update(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .write(FinancialAccountsCompanion(name: Value(normalizedName)));
      if (changed == 0) throw StateError('Account not found or archived.');
      final account = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(account),
      );
    });
  }

  Future<void> createBudget({
    required String name,
    required int limitMinor,
    required String currencyCode,
    required String periodType,
    required DateTime startAt,
    required DateTime endAt,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Budget name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Budget limit must be within the supported positive range.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'weekly', 'monthly'}.contains(periodType)) {
      throw ArgumentError('Unsupported budget period.');
    }
    final start = DateTime(startAt.year, startAt.month, startAt.day);
    final end = DateTime(endAt.year, endAt.month, endAt.day, 23, 59, 59, 999);
    if (!end.isAfter(start)) {
      throw ArgumentError('Budget end date must be after its start date.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = const Uuid().v4();
    await transaction(() async {
      await into(budgets).insert(BudgetsCompanion.insert(
        id: id,
        name: normalizedName,
        limitMinor: limitMinor,
        currencyCode: currency,
        periodType: periodType,
        startAt: start.millisecondsSinceEpoch,
        endAt: end.millisecondsSinceEpoch,
        createdAt: now,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'limitMinor': limitMinor,
          'currencyCode': currency,
          'periodType': periodType,
          'startAt': start.millisecondsSinceEpoch,
          'endAt': end.millisecondsSinceEpoch,
          'createdAt': now,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> addBudgetAllocation({
    required String budgetId,
    required String categoryName,
    required int limitMinor,
  }) async {
    final normalizedCategory = categoryName.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Category allocation must be within the supported positive range.');
    }
    await transaction(() async {
      final budget = await (select(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (budget == null) throw StateError('Budget not found or archived.');

      final existing = await (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId)))
          .get();
      if (existing.any((row) =>
          row.categoryName.toLowerCase() == normalizedCategory.toLowerCase())) {
        throw StateError('This category already has an allocation.');
      }
      var allocated = 0;
      for (final row in existing) {
        allocated = _checkedMoneyAdd(allocated, row.limitMinor);
      }
      if (limitMinor > budget.limitMinor - allocated) {
        throw StateError('Category allocations cannot exceed the overall budget.');
      }
      final allocationId = const Uuid().v4();
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      await into(budgetAllocations).insert(BudgetAllocationsCompanion.insert(
        id: allocationId,
        budgetId: budgetId,
        categoryName: normalizedCategory,
        limitMinor: limitMinor,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        payload: {
          'id': allocationId,
          'budgetId': budgetId,
          'categoryName': normalizedCategory,
          'limitMinor': limitMinor,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> removeBudgetAllocation(String allocationId) async {
    await transaction(() async {
      final current = await (select(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Budget allocation not found.');
      await (delete(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .go();
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        operation: 'delete',
        payload: _allocationToMap(current),
      );
    });
  }

  Future<void> archiveBudget(String budgetId) async {
    await transaction(() async {
      final changed = await (update(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .write(const BudgetsCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Budget not found or already archived.');
      }
      final budget = await (select(budgets)
            ..where((row) => row.id.equals(budgetId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: budgetId,
        payload: _budgetToMap(budget),
      );
    });
  }

  Future<BudgetProgress> calculateBudgetProgress(String budgetId) async {
    final budget = await (select(budgets)
          ..where((row) => row.id.equals(budgetId)))
        .getSingle();
    final expenses = await (select(transactions)
          ..where((row) =>
              row.isDeleted.equals(false) &
              row.type.equals('expense') &
              row.currencyCode.equals(budget.currencyCode) &
              row.occurredAt.isBiggerOrEqualValue(budget.startAt) &
              row.occurredAt.isSmallerOrEqualValue(budget.endAt)))
        .get();
    final allocations = await (select(budgetAllocations)
          ..where((row) => row.budgetId.equals(budgetId)))
        .get();
    var totalSpent = 0;
    final spentByCategory = <String, int>{};
    for (final expense in expenses) {
      totalSpent = _checkedMoneyAdd(totalSpent, expense.amountMinor);
      final key = expense.category.toLowerCase();
      spentByCategory.update(
        key,
        (current) => _checkedMoneyAdd(current, expense.amountMinor),
        ifAbsent: () => expense.amountMinor,
      );
    }
    return BudgetProgress(
      budget: budget,
      allocations: allocations,
      spentMinor: totalSpent,
      spentByCategory: spentByCategory,
    );
  }

  Future<void> createCategory({
    required String name,
    required String kind,
    required String necessityType,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (!{'income', 'expense'}.contains(kind)) {
      throw ArgumentError('Category kind must be income or expense.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final duplicates = await (select(financialCategories)
          ..where((row) =>
              row.isArchived.equals(false) &
              row.kind.equals(kind) &
              row.name.equals(normalizedName)))
        .get();
    if (duplicates.isNotEmpty) {
      throw StateError('A category with this name already exists.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialCategories).insert(FinancialCategoriesCompanion.insert(
        id: id,
        name: normalizedName,
        kind: kind,
        necessityType: necessityType,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'kind': kind,
          'necessityType': necessityType,
          'isSystem': false,
          'isArchived': false,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> addTransaction(TransactionsCompanion entry) async {
    final type = entry.type.value;
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError(
        'Use addFinancialEntry or transfer so the complete ledger event is recorded.',
      );
    }
    final transactionId = entry.id.value;
    await transaction(() async {
      await into(transactions).insert(entry);
      await (update(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .write(const TransactionsCompanion(syncStatus: Value('pending')));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  Future<void> addFinancialEntry({
    required String accountId,
    required String type,
    required int amountMinor,
    required String currencyCode,
    required String category,
    required String necessityType,
    String? note,
    DateTime? occurredAt,
  }) async {
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError('Entry type must be income or expense.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = category.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final requestedCurrency = currencyCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(requestedCurrency)) {
      throw ArgumentError('Currency code must be three letters.');
    }

    final timestamp = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalizedNote = note?.trim();
    await transaction(() async {
      final account = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (account == null) {
        throw StateError('Account not found or archived.');
      }
      if (account.currencyCode != requestedCurrency) {
        throw StateError('Entry currency must match the account currency.');
      }
      final transactionId = const Uuid().v4();
      await into(transactions).insert(TransactionsCompanion.insert(
        id: transactionId,
        type: type,
        amountMinor: amountMinor,
        currencyCode: account.currencyCode,
        category: normalizedCategory,
        necessityType: necessityType,
        note: normalizedNote == null || normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: timestamp,
        createdAt: now,
        accountId: Value(accountId),
        syncStatus: const Value('pending'),
      ));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  /// A transfer is stored as two linked ledger rows, never as income/expense.
  Future<void> transfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String note,
    String? exchangeRateId,
    DateTime? occurredAt,
  }) async {
    if (fromAccountId == toAccountId) {
      throw ArgumentError('Source and destination accounts must differ.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final occurred = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final transferId = const Uuid().v4();
    final outgoingId = const Uuid().v4();
    final incomingId = const Uuid().v4();
    final normalizedNote = note.trim();

    await transaction(() async {
      final source = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(fromAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      final destination = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(toAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (source == null || destination == null) {
        throw StateError('Both accounts must exist and be active.');
      }
      final isCrossCurrency = source.currencyCode != destination.currencyCode;
      ManualExchangeRate? selectedRate;
      var destinationAmountMinor = amountMinor;
      if (isCrossCurrency) {
        if (exchangeRateId == null) {
          throw StateError('A manual exchange rate must be selected for a cross-currency transfer.');
        }
        selectedRate = await (select(exchangeRates)
              ..where((row) => row.id.equals(exchangeRateId)))
            .getSingleOrNull();
        if (selectedRate == null ||
            selectedRate.baseCurrencyCode != source.currencyCode ||
            selectedRate.quoteCurrencyCode != destination.currencyCode ||
            selectedRate.effectiveAt > occurred) {
          throw StateError('The selected manual rate does not match the transfer direction or date.');
        }
        destinationAmountMinor = await convertCurrencyMinor(
          amountMinor: amountMinor,
          baseCurrencyCode: source.currencyCode,
          quoteCurrencyCode: destination.currencyCode,
          rate: selectedRate,
        );
        if (destinationAmountMinor <= 0) {
          throw StateError('The converted destination amount must be positive.');
        }
      } else if (exchangeRateId != null) {
        throw ArgumentError('An exchange rate is not applicable to a same-currency transfer.');
      }

      await into(transactions).insert(TransactionsCompanion.insert(
        id: outgoingId,
        type: 'transfer_out',
        amountMinor: amountMinor,
        currencyCode: source.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(fromAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      await into(transactions).insert(TransactionsCompanion.insert(
        id: incomingId,
        type: 'transfer_in',
        amountMinor: destinationAmountMinor,
        currencyCode: destination.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(toAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      final pair = await (select(transactions)
            ..where((row) => row.transferId.equals(transferId)))
          .get();
      await _enqueueSyncEvent(
        entityType: 'transfer',
        entityId: transferId,
        payload: {'transactions': pair.map(_transactionToMap).toList()},
      );
    });
  }

  /// Balance = opening balance + income + incoming transfers - expenses - outgoing transfers.
  Future<int> calculateAccountBalance(String accountId) async {
    final account = await (select(financialAccounts)
          ..where((row) => row.id.equals(accountId)))
        .getSingle();
    final rows = await (select(transactions)
          ..where((row) =>
              row.accountId.equals(accountId) & row.isDeleted.equals(false)))
        .get();
    var balance = account.openingBalanceMinor;
    for (final row in rows) {
      switch (row.type) {
        case 'income':
        case 'transfer_in':
          balance = _checkedMoneyAdd(balance, row.amountMinor);
          break;
        case 'expense':
        case 'transfer_out':
          balance = _checkedMoneyAdd(balance, -row.amountMinor);
          break;
      }
    }
    return balance;
  }

  Future<void> archiveAccount(String accountId) async {
    await transaction(() async {
      final current = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Account not found.');

      final rows = await (select(transactions)
            ..where((row) =>
                row.accountId.equals(accountId) & row.isDeleted.equals(false)))
          .get();
      var balance = current.openingBalanceMinor;
      for (final row in rows) {
        switch (row.type) {
          case 'income':
          case 'transfer_in':
            balance = _checkedMoneyAdd(balance, row.amountMinor);
            break;
          case 'expense':
          case 'transfer_out':
            balance = _checkedMoneyAdd(balance, -row.amountMinor);
            break;
        }
      }
      if (balance != 0) {
        throw StateError(
          'An account can only be archived when its balance is zero.',
        );
      }
      await (update(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .write(const FinancialAccountsCompanion(isArchived: Value(true)));
      final archived = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(archived),
      );
    });
  }

  /// Stores previous financial values before applying an edit.
  /// Transfer rows are immutable here to preserve the linked pair invariant.
  Future<void> reviseTransaction({
    required String transactionId,
    required int newAmountMinor,
    required String newCategory,
    String? newNote,
    String? reason,
  }) async {
    if (newAmountMinor <= 0 || newAmountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = newCategory.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError(
          'Transfers cannot be edited separately. Delete the linked transfer and create a new one.',
        );
      }
      final revisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: revisionId,
          transactionId: transactionId,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: Value(reason?.trim().isEmpty == true ? null : reason?.trim()),
        ),
      );
      final normalizedNote = newNote?.trim();
      await (update(transactions)..where((row) => row.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(newAmountMinor),
          category: Value(normalizedCategory),
          note: Value(
            normalizedNote == null || normalizedNote.isEmpty
                ? null
                : normalizedNote,
          ),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final revised = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(revised)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: revisionId,
        payload: _revisionToMap(revision),
      );
    });
  }

  /// Deleting one side of a transfer would corrupt the ledger, so both rows
  /// are soft-deleted together inside one SQLite transaction.
  Future<void> softDeleteTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final query = update(transactions);
      if (current.transferId != null) {
        await (query
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (query..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final deleted = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(deleted)},
        );
      }
    });
  }

  /// Restores an ordinary deleted transaction or both rows of a deleted
  /// transfer. A partially deleted transfer is rejected rather than guessed.
  Future<void> restoreDeletedTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingleOrNull();
      if (current == null || !current.isDeleted) {
        throw StateError('Deleted transaction not found.');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final updateQuery = update(transactions);
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        final outgoing = pair.where((row) => row.type == 'transfer_out');
        final incoming = pair.where((row) => row.type == 'transfer_in');
        final validPair = pair.length == 2 &&
            pair.every((row) => row.isDeleted) &&
            outgoing.length == 1 &&
            incoming.length == 1 &&
            outgoing.single.accountId != incoming.single.accountId &&
            outgoing.single.amountMinor == incoming.single.amountMinor &&
            outgoing.single.currencyCode == incoming.single.currencyCode &&
            outgoing.single.occurredAt == incoming.single.occurredAt;
        if (!validPair) {
          throw StateError('The linked transfer pair is incomplete or inconsistent.');
        }
        await (updateQuery
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (updateQuery..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final restored = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(restored)},
        );
      }
    });
  }

  /// Reverts a regular transaction to a prior revision while recording the
  /// currently visible values as a new revision. Transfer rows remain immutable.
  Future<void> revertTransactionToRevision(String revisionId) async {
    await transaction(() async {
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingleOrNull();
      if (revision == null) throw StateError('Revision not found.');

      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(revision.transactionId) &
                row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Active transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError('Transfer history cannot be reverted row by row.');
      }

      final newRevisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: newRevisionId,
          transactionId: current.id,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: const Value('Snapshot before restoring an earlier revision.'),
        ),
      );

      await (update(transactions)..where((row) => row.id.equals(current.id)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(revision.previousAmountMinor),
          category: Value(revision.previousCategory),
          note: Value(revision.previousNote),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final restored = await (select(transactions)
            ..where((row) => row.id.equals(current.id)))
          .getSingle();
      final newRevision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(newRevisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: current.id,
        payload: {'transaction': _transactionToMap(restored)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: newRevisionId,
        payload: _revisionToMap(newRevision),
      );
    });
  }

  Future<void> archiveCategory(String categoryId) async {
    await transaction(() async {
      final changed = await (update(financialCategories)
            ..where((row) =>
                row.id.equals(categoryId) &
                row.isArchived.equals(false) &
                row.isSystem.equals(false)))
          .write(const FinancialCategoriesCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Category not found or cannot be archived.');
      }
      final archived = await (select(financialCategories)
            ..where((row) => row.id.equals(categoryId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: categoryId,
        payload: _categoryToMap(archived),
      );
    });
  }

  Future<int> transactionCount() async {
    final count = countAll();
    final query = selectOnly(transactions)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Creates a consistent snapshot of every local record, including archived
  /// accounts/categories, soft-deleted transactions, and revision history.
  Future<LedgerBackup> createBackup() async {
    return transaction(() async {
      final budgetRows = await select(budgets).get();
      final allocationRows = await select(budgetAllocations).get();
      final accountRows = await select(financialAccounts).get();
      final categoryRows = await select(financialCategories).get();
      final transactionRows = await select(transactions).get();
      final revisionRows = await select(transactionRevisions).get();
      final currencyRows = await select(currencies).get();
      final exchangeRateRows = await select(exchangeRates).get();

      final snapshot = LedgerBackup(
        exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
        accounts: accountRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'accountType': row.accountType,
                  'currencyCode': row.currencyCode,
                  'openingBalanceMinor': row.openingBalanceMinor,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        categories: categoryRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'kind': row.kind,
                  'necessityType': row.necessityType,
                  'isSystem': row.isSystem,
                  'isArchived': row.isArchived,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        transactions: transactionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'type': row.type,
                  'amountMinor': row.amountMinor,
                  'currencyCode': row.currencyCode,
                  'category': row.category,
                  'necessityType': row.necessityType,
                  'note': row.note,
                  'occurredAt': row.occurredAt,
                  'createdAt': row.createdAt,
                  'accountId': row.accountId,
                  'transferId': row.transferId,
                  'updatedAt': row.updatedAt,
                              'isDeleted': row.isDeleted,
                })
            .toList(growable: false),
        revisions: revisionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'transactionId': row.transactionId,
                  'changedAt': row.changedAt,
                  'previousAmountMinor': row.previousAmountMinor,
                  'previousCategory': row.previousCategory,
                  'previousNote': row.previousNote,
                  'reason': row.reason,
                })
            .toList(growable: false),
        budgets: budgetRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'limitMinor': row.limitMinor,
                  'currencyCode': row.currencyCode,
                  'periodType': row.periodType,
                  'startAt': row.startAt,
                  'endAt': row.endAt,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        budgetAllocations: allocationRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'budgetId': row.budgetId,
                  'categoryName': row.categoryName,
                  'limitMinor': row.limitMinor,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        currencies: currencyRows.map((row) => <String, dynamic>{
          'code': row.code, 'name': row.name, 'localizedName': row.localizedName,
          'symbol': row.symbol, 'minorUnitScale': row.minorUnitScale,
          'isActive': row.isActive, 'displayOrder': row.displayOrder,
          'createdAt': row.createdAt,
        }).toList(growable: false),
        exchangeRates: exchangeRateRows.map((row) => <String, dynamic>{
          'id': row.id, 'baseCurrencyCode': row.baseCurrencyCode,
          'quoteCurrencyCode': row.quoteCurrencyCode, 'numerator': row.numerator,
          'denominator': row.denominator, 'source': row.source,
          'effectiveAt': row.effectiveAt, 'createdAt': row.createdAt,
        }).toList(growable: false),
      );
      return LedgerBackup.fromMap(snapshot.toMap());
    });
  }

  /// Replaces local data atomically after the caller validates and confirms
  /// the selected backup. If any insert fails, SQLite rolls the replacement
  /// back and the previous local data remains intact.
  Future<void> restoreBackup(LedgerBackup backup) async {
    final validatedBackup = LedgerBackup.fromMap(backup.toMap());
    await transaction(() async {
      // A local JSON backup contains ledger rows, not the cloud event history,
      // causal lineage, receipts, or conflict baselines. Replacing a cloud-linked
      // ledger and clearing those tables would make the next bootstrap replay
      // old cloud events over the restored snapshot. Fail closed before deleting
      // anything; linked ledgers must use the cloud archive workflow instead.
      final syncProfile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingleOrNull();
      if (syncProfile?.ownerUid != null) {
        throw StateError(
          'Local backup replacement is unavailable while this ledger is linked '
          'to a Firebase account. Use the cloud archive restore workflow or '
          'restore this backup in a separate local app data profile.',
        );
      }

      await delete(exchangeRates).go();
      await delete(currencies).go();
      await delete(budgetAllocations).go();
      await delete(budgets).go();
      await delete(transactionRevisions).go();
      await delete(transactions).go();
      await delete(financialCategories).go();
      await delete(financialAccounts).go();
      await delete(syncOutbox).go();
      await delete(syncReceipts).go();
      await delete(syncEntityStates).go();
      await delete(syncConflicts).go();
      await delete(syncEventHistory).go();
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(const SyncProfilesCompanion(
        initialSnapshotQueued: Value(false),
        lastSyncedAt: Value(null),
        remoteCursorSeconds: Value(null),
        remoteCursorNanoseconds: Value(null),
        remoteCursorEventId: Value(null),
        remoteBootstrapCompleted: Value(false),
      ));

      for (final row in validatedBackup.currencies) {
        await into(currencies).insert(CurrenciesCompanion.insert(
          code: row['code'] as String, name: row['name'] as String,
          localizedName: row['localizedName'] as String, symbol: row['symbol'] as String,
          minorUnitScale: row['minorUnitScale'] as int,
          isActive: Value(row['isActive'] as bool),
          displayOrder: Value(row['displayOrder'] as int), createdAt: row['createdAt'] as int,
        ));
      }
      if (validatedBackup.currencies.isEmpty) await _seedDefaultCurrencies();
      for (final row in validatedBackup.exchangeRates) {
        await into(exchangeRates).insert(ExchangeRatesCompanion.insert(
          id: row['id'] as String, baseCurrencyCode: row['baseCurrencyCode'] as String,
          quoteCurrencyCode: row['quoteCurrencyCode'] as String,
          numerator: row['numerator'] as int, denominator: row['denominator'] as int,
          source: row['source'] as String, effectiveAt: row['effectiveAt'] as int,
          createdAt: row['createdAt'] as int,
        ));
      }

      for (final row in validatedBackup.accounts) {
        await into(financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            accountType: row['accountType'] as String,
            currencyCode: row['currencyCode'] as String,
            openingBalanceMinor: Value(row['openingBalanceMinor'] as int),
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgets) {
        await into(budgets).insert(
          BudgetsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            limitMinor: row['limitMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            periodType: row['periodType'] as String,
            startAt: row['startAt'] as int,
            endAt: row['endAt'] as int,
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgetAllocations) {
        await into(budgetAllocations).insert(
          BudgetAllocationsCompanion.insert(
            id: row['id'] as String,
            budgetId: row['budgetId'] as String,
            categoryName: row['categoryName'] as String,
            limitMinor: row['limitMinor'] as int,
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.categories) {
        await into(financialCategories).insert(
          FinancialCategoriesCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: row['kind'] as String,
            necessityType: row['necessityType'] as String,
            isSystem: Value(row['isSystem'] as bool),
            isArchived: Value(row['isArchived'] as bool),
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.transactions) {
        await into(transactions).insert(
          TransactionsCompanion.insert(
            id: row['id'] as String,
            type: row['type'] as String,
            amountMinor: row['amountMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            category: row['category'] as String,
            necessityType: row['necessityType'] as String,
            note: Value(row['note'] as String?),
            occurredAt: row['occurredAt'] as int,
            createdAt: row['createdAt'] as int,
            accountId: Value(row['accountId'] as String?),
            transferId: Value(row['transferId'] as String?),
            updatedAt: Value(row['updatedAt'] as int?),
            syncStatus: Value(row['syncStatus'] as String),
            isDeleted: Value(row['isDeleted'] as bool),
            exchangeRateId: Value(row['exchangeRateId'] as String?),
            exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
            exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
            exchangeRateSource: Value(row['exchangeRateSource'] as String?),
            exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
          ),
        );
      }

      for (final row in validatedBackup.revisions) {
        await into(transactionRevisions).insert(
          TransactionRevisionsCompanion.insert(
            id: row['id'] as String,
            transactionId: row['transactionId'] as String,
            changedAt: row['changedAt'] as int,
            previousAmountMinor: row['previousAmountMinor'] as int,
            previousCategory: row['previousCategory'] as String,
            previousNote: Value(row['previousNote'] as String?),
            reason: Value(row['reason'] as String?),
          ),
        );
      }
    });
  }
}


Map<String, dynamic> _accountToMap(FinancialAccount row) => {
      'id': row.id,
      'name': row.name,
      'accountType': row.accountType,
      'currencyCode': row.currencyCode,
      'openingBalanceMinor': row.openingBalanceMinor,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _categoryToMap(FinancialCategory row) => {
      'id': row.id,
      'name': row.name,
      'kind': row.kind,
      'necessityType': row.necessityType,
      'isSystem': row.isSystem,
      'isArchived': row.isArchived,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _budgetToMap(SpendingBudget row) => {
      'id': row.id,
      'name': row.name,
      'limitMinor': row.limitMinor,
      'currencyCode': row.currencyCode,
      'periodType': row.periodType,
      'startAt': row.startAt,
      'endAt': row.endAt,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _allocationToMap(BudgetAllocation row) => {
      'id': row.id,
      'budgetId': row.budgetId,
      'categoryName': row.categoryName,
      'limitMinor': row.limitMinor,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _transactionToMap(LedgerTransaction row) => {
      'id': row.id,
      'type': row.type,
      'amountMinor': row.amountMinor,
      'currencyCode': row.currencyCode,
      'category': row.category,
      'necessityType': row.necessityType,
      'note': row.note,
      'occurredAt': row.occurredAt,
      'createdAt': row.createdAt,
      'accountId': row.accountId,
      'transferId': row.transferId,
      'updatedAt': row.updatedAt,
      'isDeleted': row.isDeleted,
      'exchangeRateId': row.exchangeRateId,
      'exchangeRateNumerator': row.exchangeRateNumerator,
      'exchangeRateDenominator': row.exchangeRateDenominator,
      'exchangeRateSource': row.exchangeRateSource,
      'exchangeRateEffectiveAt': row.exchangeRateEffectiveAt,
    };

Map<String, dynamic> _revisionToMap(TransactionRevision row) => {
      'id': row.id,
      'transactionId': row.transactionId,
      'changedAt': row.changedAt,
      'previousAmountMinor': row.previousAmountMinor,
      'previousCategory': row.previousCategory,
      'previousNote': row.previousNote,
      'reason': row.reason,
    };



const Map<String, dynamic> _deletedSyncState = {'_ledgerpulseDeleted': true};

Map<String, dynamic> _normalizedSyncState(
  String entityType,
  Map<String, dynamic> payload,
) {
  Map<String, dynamic> cleanTransaction(Object? value) {
    if (value is! Map) throw FormatException('Transaction sync payload is invalid.');
    final row = Map<String, dynamic>.from(value);
    row.remove('syncStatus');
    return row;
  }

  if (entityType == 'transaction') {
    return {'transaction': cleanTransaction(payload['transaction'])};
  }
  if (entityType == 'transfer') {
    final values = payload['transactions'];
    if (values is! List) throw FormatException('Transfer sync payload is invalid.');
    final rows = values.map(cleanTransaction).toList(growable: false)
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return {'transactions': rows};
  }
  return Map<String, dynamic>.from(payload);
}

String _canonicalSyncJson(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false)
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return <String, dynamic>{
        for (final entry in entries)
          entry.key.toString(): normalize(entry.value),
      };
    }
    if (node is Iterable) {
      final items = node.map(normalize).toList(growable: false);
      if (items.every((item) => item is Map && item['id'] is String)) {
        items.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
      }
      return items;
    }
    return node;
  }
  return jsonEncode(normalize(value));
}

String _requiredSyncString(
  Map<String, dynamic> map,
  String key, {
  required int maxLength,
}) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Remote field "$key" is invalid.');
  }
  return value;
}

int _requiredSyncInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < _minSqliteInteger || value > _maxSqliteInteger) {
    throw FormatException('Remote field "$key" is outside the supported integer range.');
  }
  return value;
}

int _requiredPositiveSyncInt(Map<String, dynamic> map, String key) {
  final value = _requiredSyncInt(map, key);
  if (value <= 0) throw FormatException('Remote field "$key" must be positive.');
  return value;
}

bool _requiredSyncBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('Remote field "$key" must be boolean.');
  return value;
}

Map<String, dynamic> _requiredSyncMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) throw FormatException('Remote field "$key" must be an object.');
  return Map<String, dynamic>.from(value);
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

List<String> _readBaseEventIds(Object? raw) {
  if (raw == null) return const <String>[];
  Object? value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      throw const FormatException('Stored sync event parents are not valid JSON.');
    }
  }
  if (value is! List || value.length > 8) {
    throw const FormatException('Sync event parents must be a list of at most eight UUIDs.');
  }
  final result = <String>[];
  for (final parent in value) {
    if (parent is! String || !_isUuidV4(parent)) {
      throw const FormatException('A sync event parent ID must be a UUID v4 value.');
    }
    if (result.contains(parent)) {
      throw const FormatException('A sync event cannot repeat a parent ID.');
    }
    result.add(parent);
  }
  return List<String>.unmodifiable(result);
}

const int _maxSqliteInteger = 0x7FFFFFFFFFFFFFFF;
const int _minSqliteInteger = -0x7FFFFFFFFFFFFFFF - 1;

int _checkedMoneyAdd(int current, int delta) {
  if (delta > 0 && current > _maxSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  if (delta < 0 && current < _minSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  return current + delta;
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'ledgerpulse.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
).hasMatch(baseCode) ||
            !RegExp(r'^[A-Z]{3}
          throw FormatException('Remote account ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote account currency is invalid.');
        }
        await into(financialAccounts).insertOnConflictUpdate(
          FinancialAccountsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            accountType: _requiredSyncString(payload, 'accountType', maxLength: 24),
            currencyCode: currency,
            openingBalanceMinor: Value(_requiredSyncInt(payload, 'openingBalanceMinor')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'category':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote category ID mismatch.');
        }
        await into(financialCategories).insertOnConflictUpdate(
          FinancialCategoriesCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            kind: _requiredSyncString(payload, 'kind', maxLength: 16),
            necessityType: _requiredSyncString(payload, 'necessityType', maxLength: 20),
            isSystem: Value(_requiredSyncBool(payload, 'isSystem')),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'budget':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote budget ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote budget currency is invalid.');
        }
        await into(budgets).insertOnConflictUpdate(
          BudgetsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            currencyCode: currency,
            periodType: _requiredSyncString(payload, 'periodType', maxLength: 16),
            startAt: _requiredSyncInt(payload, 'startAt'),
            endAt: _requiredSyncInt(payload, 'endAt'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'budget_allocation':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote allocation ID mismatch.');
        }
        final budgetId = _requiredSyncString(payload, 'budgetId', maxLength: 36);
        final parent = await (select(budgets)..where((row) => row.id.equals(budgetId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'budget', entityId: budgetId);
        }
        await into(budgetAllocations).insertOnConflictUpdate(
          BudgetAllocationsCompanion.insert(
            id: entityId,
            budgetId: budgetId,
            categoryName: _requiredSyncString(payload, 'categoryName', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'transaction':
        final row = _requiredSyncMap(payload, 'transaction');
        if (_requiredSyncString(row, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote transaction ID mismatch.');
        }
        await _upsertRemoteTransaction(row);
        break;
      case 'transfer':
        final values = payload['transactions'];
        if (values is! List || values.length != 2) {
          throw FormatException('A remote transfer must contain exactly two rows.');
        }
        final rows = values.map((value) {
          if (value is! Map) throw FormatException('Remote transfer row is invalid.');
          return Map<String, dynamic>.from(value);
        }).toList(growable: false);
        final transferIds = rows.map((row) => _requiredSyncString(row, 'transferId', maxLength: 36)).toSet();
        if (transferIds.length != 1 ||
            transferIds.single != entityId ||
            !_isUuidV4(transferIds.single)) {
          throw FormatException('Remote transfer ID mismatch.');
        }
        final transactionIds = rows
            .map((row) => _requiredSyncString(row, 'id', maxLength: 36))
            .toSet();
        if (transactionIds.length != 2 ||
            transactionIds.any((id) => !_isUuidV4(id))) {
          throw FormatException('Remote transfer must contain two distinct UUID v4 ledger rows.');
        }
        final outgoing = rows.where((row) => row['type'] == 'transfer_out').toList();
        final incoming = rows.where((row) => row['type'] == 'transfer_in').toList();
        if (outgoing.length != 1 || incoming.length != 1) {
          throw FormatException('Remote transfer pair is incomplete.');
        }
        final out = outgoing.single;
        final input = incoming.single;
        final outAccountId = _requiredSyncString(out, 'accountId', maxLength: 36);
        final inAccountId = _requiredSyncString(input, 'accountId', maxLength: 36);
        if (!_isUuidV4(outAccountId) ||
            !_isUuidV4(inAccountId) ||
            outAccountId == inAccountId) {
          throw FormatException('Remote transfer must reference two distinct valid accounts.');
        }
        final sourceCurrency = _requiredSyncString(out, 'currencyCode', maxLength: 3);
        final destinationCurrency = _requiredSyncString(input, 'currencyCode', maxLength: 3);
        final sourceAmount = _requiredPositiveSyncInt(out, 'amountMinor');
        final destinationAmount = _requiredPositiveSyncInt(input, 'amountMinor');
        final rateKeys = const [
          'exchangeRateId', 'exchangeRateNumerator', 'exchangeRateDenominator',
          'exchangeRateSource', 'exchangeRateEffectiveAt',
        ];
        final sourceRate = {for (final key in rateKeys) key: out[key]};
        final destinationRate = {for (final key in rateKeys) key: input[key]};
        if (_canonicalSyncJson(sourceRate) != _canonicalSyncJson(destinationRate) ||
            _requiredSyncInt(out, 'occurredAt') != _requiredSyncInt(input, 'occurredAt') ||
            _requiredSyncString(out, 'accountId', maxLength: 36) == _requiredSyncString(input, 'accountId', maxLength: 36) ||
            _requiredSyncBool(out, 'isDeleted') != _requiredSyncBool(input, 'isDeleted')) {
          throw FormatException('Remote transfer pair values are inconsistent.');
        }
        if (sourceCurrency == destinationCurrency) {
          if (sourceAmount != destinationAmount || rateKeys.any((key) => out[key] != null)) {
            throw FormatException('Same-currency transfer amounts or rate snapshot are invalid.');
          }
        } else {
          final rateId = _requiredSyncString(out, 'exchangeRateId', maxLength: 36);
          if (!_isUuidV4(rateId) ||
              _requiredPositiveSyncInt(out, 'exchangeRateNumerator') <= 0 ||
              _requiredPositiveSyncInt(out, 'exchangeRateDenominator') <= 0 ||
              _requiredSyncString(out, 'exchangeRateSource', maxLength: 120).isEmpty ||
              _requiredSyncInt(out, 'exchangeRateEffectiveAt') > _requiredSyncInt(out, 'occurredAt')) {
            throw FormatException('Cross-currency transfer rate snapshot is invalid.');
          }
          final base = await (select(currencies)..where((c) => c.code.equals(sourceCurrency))).getSingleOrNull();
          final quote = await (select(currencies)..where((c) => c.code.equals(destinationCurrency))).getSingleOrNull();
          if (base == null || quote == null) {
            throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: '$sourceCurrency/$destinationCurrency');
          }
          final expected = ExchangeRateMath.convertMinor(
            amountMinor: sourceAmount,
            baseScale: base.minorUnitScale,
            quoteScale: quote.minorUnitScale,
            numerator: _requiredPositiveSyncInt(out, 'exchangeRateNumerator'),
            denominator: _requiredPositiveSyncInt(out, 'exchangeRateDenominator'),
          );
          if (expected != destinationAmount) {
            throw FormatException('Cross-currency transfer destination amount does not match its immutable rate snapshot.');
          }
        }
        for (final row in rows) {
          await _upsertRemoteTransaction(row);
        }
        break;
      case 'transaction_revision':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote revision ID mismatch.');
        }
        final transactionId = _requiredSyncString(payload, 'transactionId', maxLength: 36);
        final parent = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'transaction', entityId: transactionId);
        }
        await into(transactionRevisions).insertOnConflictUpdate(
          TransactionRevisionsCompanion.insert(
            id: entityId,
            transactionId: transactionId,
            changedAt: _requiredSyncInt(payload, 'changedAt'),
            previousAmountMinor: _requiredSyncInt(payload, 'previousAmountMinor'),
            previousCategory: _requiredSyncString(payload, 'previousCategory', maxLength: 80),
            previousNote: Value(payload['previousNote'] as String?),
            reason: Value(payload['reason'] as String?),
          ),
        );
        break;
      default:
        throw FormatException('Unsupported remote entity type: $entityType');
    }
  }

  Future<void> _upsertRemoteTransaction(Map<String, dynamic> row) async {
    final id = _requiredSyncString(row, 'id', maxLength: 36);
    final type = _requiredSyncString(row, 'type', maxLength: 20);
    if (!{'income', 'expense', 'transfer_in', 'transfer_out'}.contains(type)) {
      throw FormatException('Remote transaction type is invalid.');
    }
    final transferId = row['transferId'];
    final isTransferRow = type == 'transfer_in' || type == 'transfer_out';
    if (isTransferRow != (transferId is String && _isUuidV4(transferId))) {
      throw FormatException('Remote transaction transfer linkage is invalid.');
    }
    if (!isTransferRow && transferId != null) {
      throw FormatException('A non-transfer transaction cannot reference a transfer ID.');
    }
    final amount = _requiredPositiveSyncInt(row, 'amountMinor');
    final currency = _requiredSyncString(row, 'currencyCode', maxLength: 3);
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw FormatException('Remote transaction currency is invalid.');
    }
    final accountId = row['accountId'] as String?;
    if (accountId != null) {
      final account = await (select(financialAccounts)
            ..where((item) => item.id.equals(accountId)))
          .getSingleOrNull();
      if (account == null) {
        throw RemoteEntityDependencyMissing(entityType: 'account', entityId: accountId);
      }
      if (account.currencyCode != currency) {
        throw FormatException('Remote transaction currency does not match its account currency.');
      }
    }
    await into(transactions).insertOnConflictUpdate(
      TransactionsCompanion.insert(
        id: id,
        type: type,
        amountMinor: amount,
        currencyCode: currency,
        category: _requiredSyncString(row, 'category', maxLength: 80),
        necessityType: _requiredSyncString(row, 'necessityType', maxLength: 20),
        note: Value(row['note'] as String?),
        occurredAt: _requiredSyncInt(row, 'occurredAt'),
        createdAt: _requiredSyncInt(row, 'createdAt'),
        accountId: Value(accountId),
        transferId: Value(transferId as String?),
        updatedAt: Value(row['updatedAt'] as int?),
        syncStatus: const Value('synced'),
        isDeleted: Value(_requiredSyncBool(row, 'isDeleted')),
        exchangeRateId: Value(row['exchangeRateId'] as String?),
        exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
        exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
        exchangeRateSource: Value(row['exchangeRateSource'] as String?),
        exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
      ),
    );
  }


  Stream<int> watchPendingSyncCount() {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<int> countPendingSyncEvents() async {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<SyncOutboxEvent>> loadPendingSyncEvents({int limit = 100}) =>
      (select(syncOutbox)
            ..where((row) => row.status.equals('pending'))
            ..orderBy([
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(limit))
          .get();

  Future<void> markSyncEventUploaded(
    String eventId, {
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null) return;
      // The network upload runs outside this SQLite transaction. During that
      // interval an inbound pull or explicit conflict resolution may have
      // changed this row to conflicted/superseded. Never let the late upload
      // acknowledgement revive it or replace a newer entity baseline.
      if (event.status != 'pending') return;
      final profile = await getSyncProfile();
      if (profile == null) throw StateError('Sync device profile is missing.');
      final now = DateTime.now().millisecondsSinceEpoch;
      await (update(syncOutbox)..where((row) => row.id.equals(eventId))).write(
        const SyncOutboxCompanion(
          status: Value('synced'),
          lastError: Value(null),
        ),
      );
      await into(syncReceipts).insert(
        SyncReceiptsCompanion.insert(
          id: eventId,
          acknowledgedAt: now,
          deviceId: profile.deviceId,
        ),
        mode: InsertMode.insertOrIgnore,
      );
      await _recordSyncEventHistory(
        eventId: event.id,
        deviceId: profile.deviceId,
        entityType: event.entityType,
        entityId: event.entityId,
        baseEventIds: _readBaseEventIds(event.baseEventIdsJson),
        operation: event.operation,
        clientCreatedAt: event.createdAt,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      final uploadedPayload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
      await into(syncEntityStates).insertOnConflictUpdate(
        SyncEntityStatesCompanion.insert(
          entityType: event.entityType,
          entityId: event.entityId,
          payloadJson: _canonicalSyncJson(
            event.operation == 'delete'
                ? _deletedSyncState
                : _normalizedSyncState(event.entityType, uploadedPayload),
          ),
          sourceEventId: event.id,
          serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
          serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
          updatedAt: now,
        ),
      );
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(SyncProfilesCompanion(lastSyncedAt: Value(now)));

      if (event.entityType == 'transaction') {
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transaction') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          await (update(transactions)
                ..where((row) => row.id.equals(event.entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('synced')));
        }
      } else if (event.entityType == 'transfer') {
        final payload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
        final rows = payload['transactions'] as List<dynamic>? ?? const [];
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transfer') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          for (final value in rows) {
            if (value is Map && value['id'] is String) {
              await (update(transactions)
                    ..where((row) => row.id.equals(value['id'] as String)))
                  .write(const TransactionsCompanion(syncStatus: Value('synced')));
            }
          }
        }
      }
    });
  }

  Future<void> markSyncEventFailed(String eventId, Object error) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null || event.status != 'pending') return;
      // A network failure can arrive after an inbound event or conflict
      // resolution has moved this row out of the pending state. Do not attach
      // retry metadata to a conflicted/superseded/synced event.
      final message = error.toString();
      await (update(syncOutbox)
            ..where((row) => row.id.equals(eventId) &
                row.status.equals('pending')))
          .write(
        SyncOutboxCompanion(
          attempts: Value(event.attempts + 1),
          lastError: Value(message.length > 500 ? message.substring(0, 500) : message),
        ),
      );
    });
  }

  Future<void> _enqueueSyncEvent({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    String operation = 'upsert',
    List<String>? baseEventIds,
  }) async {
    // Keep a strictly increasing per-device event timestamp. Millisecond
    // collisions would otherwise be ordered by random UUIDs and could reverse
    // two edits to the same record during a later replay.
    final previous = await (select(syncOutbox)
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    var createdAt = DateTime.now().millisecondsSinceEpoch;
    if (previous != null && createdAt <= previous.createdAt) {
      createdAt = previous.createdAt + 1;
    }
    final previousEntityEvent = await (select(syncOutbox)
          ..where((row) => row.status.isIn(['pending', 'conflicted']) &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    final baseline = await (select(syncEntityStates)
          ..where((row) => row.entityType.equals(entityType) &
              row.entityId.equals(entityId)))
        .getSingleOrNull();
    final unresolvedConflicts = await (select(syncConflicts)
          ..where((row) => row.status.equals('pending') &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.asc(row.remoteCreatedAt)]))
        .get();
    final parents = <String>{
      ...(baseEventIds ?? <String>[
        if (previousEntityEvent != null) previousEntityEvent.id
        else if (baseline != null) baseline.sourceEventId,
      ]),
      ...unresolvedConflicts.map((conflict) => conflict.id),
    };
    if (parents.length > 8) {
      throw StateError(
        'Too many unresolved branches exist for this record. Resolve existing conflicts before editing it again.',
      );
    }
    if (parents.any((id) => !_isUuidV4(id))) {
      throw ArgumentError('A sync event parent ID must be a UUID v4 value.');
    }
    final heldByConflict =
        previousEntityEvent?.status == 'conflicted' || unresolvedConflicts.isNotEmpty;
    await into(syncOutbox).insert(SyncOutboxCompanion.insert(
      id: const Uuid().v4(),
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIdsJson: Value(parents.isEmpty ? null : jsonEncode(parents.toList(growable: false))),
      payloadJson: jsonEncode(payload),
      createdAt: createdAt,
      status: Value(heldByConflict ? 'conflicted' : 'pending'),
    ));
  }

  Stream<List<LedgerTransaction>> watchRecentTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.occurredAt)]))
          .watch();

  Stream<List<LedgerTransaction>> watchDeletedTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(true))
            ..orderBy([
              (row) => OrderingTerm.desc(row.updatedAt),
              (row) => OrderingTerm.desc(row.occurredAt),
            ]))
          .watch();

  Stream<List<TransactionRevision>> watchTransactionRevisions(
    String transactionId,
  ) =>
      (select(transactionRevisions)
            ..where((row) => row.transactionId.equals(transactionId))
            ..orderBy([(row) => OrderingTerm.desc(row.changedAt)]))
          .watch();

  Stream<List<FinancialAccount>> watchAccounts() =>
      (select(financialAccounts)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch();

  Stream<List<SpendingBudget>> watchBudgets() =>
      (select(budgets)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.startAt)]))
          .watch();

  Stream<List<BudgetAllocation>> watchBudgetAllocations(String budgetId) =>
      (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId))
            ..orderBy([(row) => OrderingTerm.asc(row.categoryName)]))
          .watch();

  Stream<List<FinancialCategory>> watchCategories({String? kind}) {
    final query = select(financialCategories)
      ..where((row) =>
          row.isArchived.equals(false) &
          (kind == null ? const Constant(true) : row.kind.equals(kind)))
      ..orderBy([(row) => OrderingTerm.asc(row.name)]);
    return query.watch();
  }

  Future<void> createAccount({
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'cash', 'bank', 'wallet', 'other'}.contains(accountType)) {
      throw ArgumentError('Unsupported account type.');
    }
    if (openingBalanceMinor < _minSqliteInteger ||
        openingBalanceMinor > _maxSqliteInteger) {
      throw ArgumentError('Opening balance is outside the supported range.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialAccounts).insert(FinancialAccountsCompanion.insert(
        id: id,
        name: normalizedName,
        accountType: accountType,
        currencyCode: currency,
        openingBalanceMinor: Value(openingBalanceMinor),
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'accountType': accountType,
          'currencyCode': currency,
          'openingBalanceMinor': openingBalanceMinor,
          'createdAt': createdAt,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> renameAccount({
    required String accountId,
    required String name,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    await transaction(() async {
      final changed = await (update(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .write(FinancialAccountsCompanion(name: Value(normalizedName)));
      if (changed == 0) throw StateError('Account not found or archived.');
      final account = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(account),
      );
    });
  }

  Future<void> createBudget({
    required String name,
    required int limitMinor,
    required String currencyCode,
    required String periodType,
    required DateTime startAt,
    required DateTime endAt,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Budget name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Budget limit must be within the supported positive range.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'weekly', 'monthly'}.contains(periodType)) {
      throw ArgumentError('Unsupported budget period.');
    }
    final start = DateTime(startAt.year, startAt.month, startAt.day);
    final end = DateTime(endAt.year, endAt.month, endAt.day, 23, 59, 59, 999);
    if (!end.isAfter(start)) {
      throw ArgumentError('Budget end date must be after its start date.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = const Uuid().v4();
    await transaction(() async {
      await into(budgets).insert(BudgetsCompanion.insert(
        id: id,
        name: normalizedName,
        limitMinor: limitMinor,
        currencyCode: currency,
        periodType: periodType,
        startAt: start.millisecondsSinceEpoch,
        endAt: end.millisecondsSinceEpoch,
        createdAt: now,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'limitMinor': limitMinor,
          'currencyCode': currency,
          'periodType': periodType,
          'startAt': start.millisecondsSinceEpoch,
          'endAt': end.millisecondsSinceEpoch,
          'createdAt': now,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> addBudgetAllocation({
    required String budgetId,
    required String categoryName,
    required int limitMinor,
  }) async {
    final normalizedCategory = categoryName.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Category allocation must be within the supported positive range.');
    }
    await transaction(() async {
      final budget = await (select(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (budget == null) throw StateError('Budget not found or archived.');

      final existing = await (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId)))
          .get();
      if (existing.any((row) =>
          row.categoryName.toLowerCase() == normalizedCategory.toLowerCase())) {
        throw StateError('This category already has an allocation.');
      }
      var allocated = 0;
      for (final row in existing) {
        allocated = _checkedMoneyAdd(allocated, row.limitMinor);
      }
      if (limitMinor > budget.limitMinor - allocated) {
        throw StateError('Category allocations cannot exceed the overall budget.');
      }
      final allocationId = const Uuid().v4();
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      await into(budgetAllocations).insert(BudgetAllocationsCompanion.insert(
        id: allocationId,
        budgetId: budgetId,
        categoryName: normalizedCategory,
        limitMinor: limitMinor,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        payload: {
          'id': allocationId,
          'budgetId': budgetId,
          'categoryName': normalizedCategory,
          'limitMinor': limitMinor,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> removeBudgetAllocation(String allocationId) async {
    await transaction(() async {
      final current = await (select(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Budget allocation not found.');
      await (delete(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .go();
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        operation: 'delete',
        payload: _allocationToMap(current),
      );
    });
  }

  Future<void> archiveBudget(String budgetId) async {
    await transaction(() async {
      final changed = await (update(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .write(const BudgetsCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Budget not found or already archived.');
      }
      final budget = await (select(budgets)
            ..where((row) => row.id.equals(budgetId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: budgetId,
        payload: _budgetToMap(budget),
      );
    });
  }

  Future<BudgetProgress> calculateBudgetProgress(String budgetId) async {
    final budget = await (select(budgets)
          ..where((row) => row.id.equals(budgetId)))
        .getSingle();
    final expenses = await (select(transactions)
          ..where((row) =>
              row.isDeleted.equals(false) &
              row.type.equals('expense') &
              row.currencyCode.equals(budget.currencyCode) &
              row.occurredAt.isBiggerOrEqualValue(budget.startAt) &
              row.occurredAt.isSmallerOrEqualValue(budget.endAt)))
        .get();
    final allocations = await (select(budgetAllocations)
          ..where((row) => row.budgetId.equals(budgetId)))
        .get();
    var totalSpent = 0;
    final spentByCategory = <String, int>{};
    for (final expense in expenses) {
      totalSpent = _checkedMoneyAdd(totalSpent, expense.amountMinor);
      final key = expense.category.toLowerCase();
      spentByCategory.update(
        key,
        (current) => _checkedMoneyAdd(current, expense.amountMinor),
        ifAbsent: () => expense.amountMinor,
      );
    }
    return BudgetProgress(
      budget: budget,
      allocations: allocations,
      spentMinor: totalSpent,
      spentByCategory: spentByCategory,
    );
  }

  Future<void> createCategory({
    required String name,
    required String kind,
    required String necessityType,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (!{'income', 'expense'}.contains(kind)) {
      throw ArgumentError('Category kind must be income or expense.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final duplicates = await (select(financialCategories)
          ..where((row) =>
              row.isArchived.equals(false) &
              row.kind.equals(kind) &
              row.name.equals(normalizedName)))
        .get();
    if (duplicates.isNotEmpty) {
      throw StateError('A category with this name already exists.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialCategories).insert(FinancialCategoriesCompanion.insert(
        id: id,
        name: normalizedName,
        kind: kind,
        necessityType: necessityType,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'kind': kind,
          'necessityType': necessityType,
          'isSystem': false,
          'isArchived': false,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> addTransaction(TransactionsCompanion entry) async {
    final type = entry.type.value;
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError(
        'Use addFinancialEntry or transfer so the complete ledger event is recorded.',
      );
    }
    final transactionId = entry.id.value;
    await transaction(() async {
      await into(transactions).insert(entry);
      await (update(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .write(const TransactionsCompanion(syncStatus: Value('pending')));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  Future<void> addFinancialEntry({
    required String accountId,
    required String type,
    required int amountMinor,
    required String currencyCode,
    required String category,
    required String necessityType,
    String? note,
    DateTime? occurredAt,
  }) async {
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError('Entry type must be income or expense.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = category.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final requestedCurrency = currencyCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(requestedCurrency)) {
      throw ArgumentError('Currency code must be three letters.');
    }

    final timestamp = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalizedNote = note?.trim();
    await transaction(() async {
      final account = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (account == null) {
        throw StateError('Account not found or archived.');
      }
      if (account.currencyCode != requestedCurrency) {
        throw StateError('Entry currency must match the account currency.');
      }
      final transactionId = const Uuid().v4();
      await into(transactions).insert(TransactionsCompanion.insert(
        id: transactionId,
        type: type,
        amountMinor: amountMinor,
        currencyCode: account.currencyCode,
        category: normalizedCategory,
        necessityType: necessityType,
        note: normalizedNote == null || normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: timestamp,
        createdAt: now,
        accountId: Value(accountId),
        syncStatus: const Value('pending'),
      ));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  /// A transfer is stored as two linked ledger rows, never as income/expense.
  Future<void> transfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String note,
    String? exchangeRateId,
    DateTime? occurredAt,
  }) async {
    if (fromAccountId == toAccountId) {
      throw ArgumentError('Source and destination accounts must differ.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final occurred = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final transferId = const Uuid().v4();
    final outgoingId = const Uuid().v4();
    final incomingId = const Uuid().v4();
    final normalizedNote = note.trim();

    await transaction(() async {
      final source = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(fromAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      final destination = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(toAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (source == null || destination == null) {
        throw StateError('Both accounts must exist and be active.');
      }
      final isCrossCurrency = source.currencyCode != destination.currencyCode;
      ManualExchangeRate? selectedRate;
      var destinationAmountMinor = amountMinor;
      if (isCrossCurrency) {
        if (exchangeRateId == null) {
          throw StateError('A manual exchange rate must be selected for a cross-currency transfer.');
        }
        selectedRate = await (select(exchangeRates)
              ..where((row) => row.id.equals(exchangeRateId)))
            .getSingleOrNull();
        if (selectedRate == null ||
            selectedRate.baseCurrencyCode != source.currencyCode ||
            selectedRate.quoteCurrencyCode != destination.currencyCode ||
            selectedRate.effectiveAt > occurred) {
          throw StateError('The selected manual rate does not match the transfer direction or date.');
        }
        destinationAmountMinor = await convertCurrencyMinor(
          amountMinor: amountMinor,
          baseCurrencyCode: source.currencyCode,
          quoteCurrencyCode: destination.currencyCode,
          rate: selectedRate,
        );
        if (destinationAmountMinor <= 0) {
          throw StateError('The converted destination amount must be positive.');
        }
      } else if (exchangeRateId != null) {
        throw ArgumentError('An exchange rate is not applicable to a same-currency transfer.');
      }

      await into(transactions).insert(TransactionsCompanion.insert(
        id: outgoingId,
        type: 'transfer_out',
        amountMinor: amountMinor,
        currencyCode: source.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(fromAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      await into(transactions).insert(TransactionsCompanion.insert(
        id: incomingId,
        type: 'transfer_in',
        amountMinor: destinationAmountMinor,
        currencyCode: destination.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(toAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      final pair = await (select(transactions)
            ..where((row) => row.transferId.equals(transferId)))
          .get();
      await _enqueueSyncEvent(
        entityType: 'transfer',
        entityId: transferId,
        payload: {'transactions': pair.map(_transactionToMap).toList()},
      );
    });
  }

  /// Balance = opening balance + income + incoming transfers - expenses - outgoing transfers.
  Future<int> calculateAccountBalance(String accountId) async {
    final account = await (select(financialAccounts)
          ..where((row) => row.id.equals(accountId)))
        .getSingle();
    final rows = await (select(transactions)
          ..where((row) =>
              row.accountId.equals(accountId) & row.isDeleted.equals(false)))
        .get();
    var balance = account.openingBalanceMinor;
    for (final row in rows) {
      switch (row.type) {
        case 'income':
        case 'transfer_in':
          balance = _checkedMoneyAdd(balance, row.amountMinor);
          break;
        case 'expense':
        case 'transfer_out':
          balance = _checkedMoneyAdd(balance, -row.amountMinor);
          break;
      }
    }
    return balance;
  }

  Future<void> archiveAccount(String accountId) async {
    await transaction(() async {
      final current = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Account not found.');

      final rows = await (select(transactions)
            ..where((row) =>
                row.accountId.equals(accountId) & row.isDeleted.equals(false)))
          .get();
      var balance = current.openingBalanceMinor;
      for (final row in rows) {
        switch (row.type) {
          case 'income':
          case 'transfer_in':
            balance = _checkedMoneyAdd(balance, row.amountMinor);
            break;
          case 'expense':
          case 'transfer_out':
            balance = _checkedMoneyAdd(balance, -row.amountMinor);
            break;
        }
      }
      if (balance != 0) {
        throw StateError(
          'An account can only be archived when its balance is zero.',
        );
      }
      await (update(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .write(const FinancialAccountsCompanion(isArchived: Value(true)));
      final archived = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(archived),
      );
    });
  }

  /// Stores previous financial values before applying an edit.
  /// Transfer rows are immutable here to preserve the linked pair invariant.
  Future<void> reviseTransaction({
    required String transactionId,
    required int newAmountMinor,
    required String newCategory,
    String? newNote,
    String? reason,
  }) async {
    if (newAmountMinor <= 0 || newAmountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = newCategory.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError(
          'Transfers cannot be edited separately. Delete the linked transfer and create a new one.',
        );
      }
      final revisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: revisionId,
          transactionId: transactionId,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: Value(reason?.trim().isEmpty == true ? null : reason?.trim()),
        ),
      );
      final normalizedNote = newNote?.trim();
      await (update(transactions)..where((row) => row.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(newAmountMinor),
          category: Value(normalizedCategory),
          note: Value(
            normalizedNote == null || normalizedNote.isEmpty
                ? null
                : normalizedNote,
          ),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final revised = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(revised)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: revisionId,
        payload: _revisionToMap(revision),
      );
    });
  }

  /// Deleting one side of a transfer would corrupt the ledger, so both rows
  /// are soft-deleted together inside one SQLite transaction.
  Future<void> softDeleteTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final query = update(transactions);
      if (current.transferId != null) {
        await (query
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (query..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final deleted = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(deleted)},
        );
      }
    });
  }

  /// Restores an ordinary deleted transaction or both rows of a deleted
  /// transfer. A partially deleted transfer is rejected rather than guessed.
  Future<void> restoreDeletedTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingleOrNull();
      if (current == null || !current.isDeleted) {
        throw StateError('Deleted transaction not found.');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final updateQuery = update(transactions);
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        final outgoing = pair.where((row) => row.type == 'transfer_out');
        final incoming = pair.where((row) => row.type == 'transfer_in');
        final validPair = pair.length == 2 &&
            pair.every((row) => row.isDeleted) &&
            outgoing.length == 1 &&
            incoming.length == 1 &&
            outgoing.single.accountId != incoming.single.accountId &&
            outgoing.single.amountMinor == incoming.single.amountMinor &&
            outgoing.single.currencyCode == incoming.single.currencyCode &&
            outgoing.single.occurredAt == incoming.single.occurredAt;
        if (!validPair) {
          throw StateError('The linked transfer pair is incomplete or inconsistent.');
        }
        await (updateQuery
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (updateQuery..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final restored = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(restored)},
        );
      }
    });
  }

  /// Reverts a regular transaction to a prior revision while recording the
  /// currently visible values as a new revision. Transfer rows remain immutable.
  Future<void> revertTransactionToRevision(String revisionId) async {
    await transaction(() async {
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingleOrNull();
      if (revision == null) throw StateError('Revision not found.');

      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(revision.transactionId) &
                row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Active transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError('Transfer history cannot be reverted row by row.');
      }

      final newRevisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: newRevisionId,
          transactionId: current.id,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: const Value('Snapshot before restoring an earlier revision.'),
        ),
      );

      await (update(transactions)..where((row) => row.id.equals(current.id)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(revision.previousAmountMinor),
          category: Value(revision.previousCategory),
          note: Value(revision.previousNote),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final restored = await (select(transactions)
            ..where((row) => row.id.equals(current.id)))
          .getSingle();
      final newRevision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(newRevisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: current.id,
        payload: {'transaction': _transactionToMap(restored)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: newRevisionId,
        payload: _revisionToMap(newRevision),
      );
    });
  }

  Future<void> archiveCategory(String categoryId) async {
    await transaction(() async {
      final changed = await (update(financialCategories)
            ..where((row) =>
                row.id.equals(categoryId) &
                row.isArchived.equals(false) &
                row.isSystem.equals(false)))
          .write(const FinancialCategoriesCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Category not found or cannot be archived.');
      }
      final archived = await (select(financialCategories)
            ..where((row) => row.id.equals(categoryId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: categoryId,
        payload: _categoryToMap(archived),
      );
    });
  }

  Future<int> transactionCount() async {
    final count = countAll();
    final query = selectOnly(transactions)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Creates a consistent snapshot of every local record, including archived
  /// accounts/categories, soft-deleted transactions, and revision history.
  Future<LedgerBackup> createBackup() async {
    return transaction(() async {
      final budgetRows = await select(budgets).get();
      final allocationRows = await select(budgetAllocations).get();
      final accountRows = await select(financialAccounts).get();
      final categoryRows = await select(financialCategories).get();
      final transactionRows = await select(transactions).get();
      final revisionRows = await select(transactionRevisions).get();
      final currencyRows = await select(currencies).get();
      final exchangeRateRows = await select(exchangeRates).get();

      final snapshot = LedgerBackup(
        exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
        accounts: accountRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'accountType': row.accountType,
                  'currencyCode': row.currencyCode,
                  'openingBalanceMinor': row.openingBalanceMinor,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        categories: categoryRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'kind': row.kind,
                  'necessityType': row.necessityType,
                  'isSystem': row.isSystem,
                  'isArchived': row.isArchived,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        transactions: transactionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'type': row.type,
                  'amountMinor': row.amountMinor,
                  'currencyCode': row.currencyCode,
                  'category': row.category,
                  'necessityType': row.necessityType,
                  'note': row.note,
                  'occurredAt': row.occurredAt,
                  'createdAt': row.createdAt,
                  'accountId': row.accountId,
                  'transferId': row.transferId,
                  'updatedAt': row.updatedAt,
                              'isDeleted': row.isDeleted,
                })
            .toList(growable: false),
        revisions: revisionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'transactionId': row.transactionId,
                  'changedAt': row.changedAt,
                  'previousAmountMinor': row.previousAmountMinor,
                  'previousCategory': row.previousCategory,
                  'previousNote': row.previousNote,
                  'reason': row.reason,
                })
            .toList(growable: false),
        budgets: budgetRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'limitMinor': row.limitMinor,
                  'currencyCode': row.currencyCode,
                  'periodType': row.periodType,
                  'startAt': row.startAt,
                  'endAt': row.endAt,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        budgetAllocations: allocationRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'budgetId': row.budgetId,
                  'categoryName': row.categoryName,
                  'limitMinor': row.limitMinor,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        currencies: currencyRows.map((row) => <String, dynamic>{
          'code': row.code, 'name': row.name, 'localizedName': row.localizedName,
          'symbol': row.symbol, 'minorUnitScale': row.minorUnitScale,
          'isActive': row.isActive, 'displayOrder': row.displayOrder,
          'createdAt': row.createdAt,
        }).toList(growable: false),
        exchangeRates: exchangeRateRows.map((row) => <String, dynamic>{
          'id': row.id, 'baseCurrencyCode': row.baseCurrencyCode,
          'quoteCurrencyCode': row.quoteCurrencyCode, 'numerator': row.numerator,
          'denominator': row.denominator, 'source': row.source,
          'effectiveAt': row.effectiveAt, 'createdAt': row.createdAt,
        }).toList(growable: false),
      );
      return LedgerBackup.fromMap(snapshot.toMap());
    });
  }

  /// Replaces local data atomically after the caller validates and confirms
  /// the selected backup. If any insert fails, SQLite rolls the replacement
  /// back and the previous local data remains intact.
  Future<void> restoreBackup(LedgerBackup backup) async {
    final validatedBackup = LedgerBackup.fromMap(backup.toMap());
    await transaction(() async {
      // A local JSON backup contains ledger rows, not the cloud event history,
      // causal lineage, receipts, or conflict baselines. Replacing a cloud-linked
      // ledger and clearing those tables would make the next bootstrap replay
      // old cloud events over the restored snapshot. Fail closed before deleting
      // anything; linked ledgers must use the cloud archive workflow instead.
      final syncProfile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingleOrNull();
      if (syncProfile?.ownerUid != null) {
        throw StateError(
          'Local backup replacement is unavailable while this ledger is linked '
          'to a Firebase account. Use the cloud archive restore workflow or '
          'restore this backup in a separate local app data profile.',
        );
      }

      await delete(exchangeRates).go();
      await delete(currencies).go();
      await delete(budgetAllocations).go();
      await delete(budgets).go();
      await delete(transactionRevisions).go();
      await delete(transactions).go();
      await delete(financialCategories).go();
      await delete(financialAccounts).go();
      await delete(syncOutbox).go();
      await delete(syncReceipts).go();
      await delete(syncEntityStates).go();
      await delete(syncConflicts).go();
      await delete(syncEventHistory).go();
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(const SyncProfilesCompanion(
        initialSnapshotQueued: Value(false),
        lastSyncedAt: Value(null),
        remoteCursorSeconds: Value(null),
        remoteCursorNanoseconds: Value(null),
        remoteCursorEventId: Value(null),
        remoteBootstrapCompleted: Value(false),
      ));

      for (final row in validatedBackup.currencies) {
        await into(currencies).insert(CurrenciesCompanion.insert(
          code: row['code'] as String, name: row['name'] as String,
          localizedName: row['localizedName'] as String, symbol: row['symbol'] as String,
          minorUnitScale: row['minorUnitScale'] as int,
          isActive: Value(row['isActive'] as bool),
          displayOrder: Value(row['displayOrder'] as int), createdAt: row['createdAt'] as int,
        ));
      }
      if (validatedBackup.currencies.isEmpty) await _seedDefaultCurrencies();
      for (final row in validatedBackup.exchangeRates) {
        await into(exchangeRates).insert(ExchangeRatesCompanion.insert(
          id: row['id'] as String, baseCurrencyCode: row['baseCurrencyCode'] as String,
          quoteCurrencyCode: row['quoteCurrencyCode'] as String,
          numerator: row['numerator'] as int, denominator: row['denominator'] as int,
          source: row['source'] as String, effectiveAt: row['effectiveAt'] as int,
          createdAt: row['createdAt'] as int,
        ));
      }

      for (final row in validatedBackup.accounts) {
        await into(financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            accountType: row['accountType'] as String,
            currencyCode: row['currencyCode'] as String,
            openingBalanceMinor: Value(row['openingBalanceMinor'] as int),
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgets) {
        await into(budgets).insert(
          BudgetsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            limitMinor: row['limitMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            periodType: row['periodType'] as String,
            startAt: row['startAt'] as int,
            endAt: row['endAt'] as int,
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgetAllocations) {
        await into(budgetAllocations).insert(
          BudgetAllocationsCompanion.insert(
            id: row['id'] as String,
            budgetId: row['budgetId'] as String,
            categoryName: row['categoryName'] as String,
            limitMinor: row['limitMinor'] as int,
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.categories) {
        await into(financialCategories).insert(
          FinancialCategoriesCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: row['kind'] as String,
            necessityType: row['necessityType'] as String,
            isSystem: Value(row['isSystem'] as bool),
            isArchived: Value(row['isArchived'] as bool),
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.transactions) {
        await into(transactions).insert(
          TransactionsCompanion.insert(
            id: row['id'] as String,
            type: row['type'] as String,
            amountMinor: row['amountMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            category: row['category'] as String,
            necessityType: row['necessityType'] as String,
            note: Value(row['note'] as String?),
            occurredAt: row['occurredAt'] as int,
            createdAt: row['createdAt'] as int,
            accountId: Value(row['accountId'] as String?),
            transferId: Value(row['transferId'] as String?),
            updatedAt: Value(row['updatedAt'] as int?),
            syncStatus: Value(row['syncStatus'] as String),
            isDeleted: Value(row['isDeleted'] as bool),
            exchangeRateId: Value(row['exchangeRateId'] as String?),
            exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
            exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
            exchangeRateSource: Value(row['exchangeRateSource'] as String?),
            exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
          ),
        );
      }

      for (final row in validatedBackup.revisions) {
        await into(transactionRevisions).insert(
          TransactionRevisionsCompanion.insert(
            id: row['id'] as String,
            transactionId: row['transactionId'] as String,
            changedAt: row['changedAt'] as int,
            previousAmountMinor: row['previousAmountMinor'] as int,
            previousCategory: row['previousCategory'] as String,
            previousNote: Value(row['previousNote'] as String?),
            reason: Value(row['reason'] as String?),
          ),
        );
      }
    });
  }
}


Map<String, dynamic> _accountToMap(FinancialAccount row) => {
      'id': row.id,
      'name': row.name,
      'accountType': row.accountType,
      'currencyCode': row.currencyCode,
      'openingBalanceMinor': row.openingBalanceMinor,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _categoryToMap(FinancialCategory row) => {
      'id': row.id,
      'name': row.name,
      'kind': row.kind,
      'necessityType': row.necessityType,
      'isSystem': row.isSystem,
      'isArchived': row.isArchived,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _budgetToMap(SpendingBudget row) => {
      'id': row.id,
      'name': row.name,
      'limitMinor': row.limitMinor,
      'currencyCode': row.currencyCode,
      'periodType': row.periodType,
      'startAt': row.startAt,
      'endAt': row.endAt,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _allocationToMap(BudgetAllocation row) => {
      'id': row.id,
      'budgetId': row.budgetId,
      'categoryName': row.categoryName,
      'limitMinor': row.limitMinor,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _transactionToMap(LedgerTransaction row) => {
      'id': row.id,
      'type': row.type,
      'amountMinor': row.amountMinor,
      'currencyCode': row.currencyCode,
      'category': row.category,
      'necessityType': row.necessityType,
      'note': row.note,
      'occurredAt': row.occurredAt,
      'createdAt': row.createdAt,
      'accountId': row.accountId,
      'transferId': row.transferId,
      'updatedAt': row.updatedAt,
      'isDeleted': row.isDeleted,
      'exchangeRateId': row.exchangeRateId,
      'exchangeRateNumerator': row.exchangeRateNumerator,
      'exchangeRateDenominator': row.exchangeRateDenominator,
      'exchangeRateSource': row.exchangeRateSource,
      'exchangeRateEffectiveAt': row.exchangeRateEffectiveAt,
    };

Map<String, dynamic> _revisionToMap(TransactionRevision row) => {
      'id': row.id,
      'transactionId': row.transactionId,
      'changedAt': row.changedAt,
      'previousAmountMinor': row.previousAmountMinor,
      'previousCategory': row.previousCategory,
      'previousNote': row.previousNote,
      'reason': row.reason,
    };



const Map<String, dynamic> _deletedSyncState = {'_ledgerpulseDeleted': true};

Map<String, dynamic> _normalizedSyncState(
  String entityType,
  Map<String, dynamic> payload,
) {
  Map<String, dynamic> cleanTransaction(Object? value) {
    if (value is! Map) throw FormatException('Transaction sync payload is invalid.');
    final row = Map<String, dynamic>.from(value);
    row.remove('syncStatus');
    return row;
  }

  if (entityType == 'transaction') {
    return {'transaction': cleanTransaction(payload['transaction'])};
  }
  if (entityType == 'transfer') {
    final values = payload['transactions'];
    if (values is! List) throw FormatException('Transfer sync payload is invalid.');
    final rows = values.map(cleanTransaction).toList(growable: false)
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return {'transactions': rows};
  }
  return Map<String, dynamic>.from(payload);
}

String _canonicalSyncJson(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false)
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return <String, dynamic>{
        for (final entry in entries)
          entry.key.toString(): normalize(entry.value),
      };
    }
    if (node is Iterable) {
      final items = node.map(normalize).toList(growable: false);
      if (items.every((item) => item is Map && item['id'] is String)) {
        items.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
      }
      return items;
    }
    return node;
  }
  return jsonEncode(normalize(value));
}

String _requiredSyncString(
  Map<String, dynamic> map,
  String key, {
  required int maxLength,
}) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Remote field "$key" is invalid.');
  }
  return value;
}

int _requiredSyncInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < _minSqliteInteger || value > _maxSqliteInteger) {
    throw FormatException('Remote field "$key" is outside the supported integer range.');
  }
  return value;
}

int _requiredPositiveSyncInt(Map<String, dynamic> map, String key) {
  final value = _requiredSyncInt(map, key);
  if (value <= 0) throw FormatException('Remote field "$key" must be positive.');
  return value;
}

bool _requiredSyncBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('Remote field "$key" must be boolean.');
  return value;
}

Map<String, dynamic> _requiredSyncMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) throw FormatException('Remote field "$key" must be an object.');
  return Map<String, dynamic>.from(value);
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

List<String> _readBaseEventIds(Object? raw) {
  if (raw == null) return const <String>[];
  Object? value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      throw const FormatException('Stored sync event parents are not valid JSON.');
    }
  }
  if (value is! List || value.length > 8) {
    throw const FormatException('Sync event parents must be a list of at most eight UUIDs.');
  }
  final result = <String>[];
  for (final parent in value) {
    if (parent is! String || !_isUuidV4(parent)) {
      throw const FormatException('A sync event parent ID must be a UUID v4 value.');
    }
    if (result.contains(parent)) {
      throw const FormatException('A sync event cannot repeat a parent ID.');
    }
    result.add(parent);
  }
  return List<String>.unmodifiable(result);
}

const int _maxSqliteInteger = 0x7FFFFFFFFFFFFFFF;
const int _minSqliteInteger = -0x7FFFFFFFFFFFFFFF - 1;

int _checkedMoneyAdd(int current, int delta) {
  if (delta > 0 && current > _maxSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  if (delta < 0 && current < _minSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  return current + delta;
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'ledgerpulse.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
).hasMatch(quoteCode) || baseCode == quoteCode) {
          throw FormatException('Remote exchange-rate currency pair is invalid.');
        }
        final baseCurrency = await (select(currencies)..where((row) => row.code.equals(baseCode))).getSingleOrNull();
        final quoteCurrency = await (select(currencies)..where((row) => row.code.equals(quoteCode))).getSingleOrNull();
        if (baseCurrency == null) throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: baseCode);
        if (quoteCurrency == null) throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: quoteCode);
        await into(exchangeRates).insertOnConflictUpdate(ExchangeRatesCompanion.insert(
          id: entityId,
          baseCurrencyCode: baseCode,
          quoteCurrencyCode: quoteCode,
          numerator: _requiredPositiveSyncInt(payload, 'numerator'),
          denominator: _requiredPositiveSyncInt(payload, 'denominator'),
          source: _requiredSyncString(payload, 'source', maxLength: 120),
          effectiveAt: _requiredSyncInt(payload, 'effectiveAt'),
          createdAt: _requiredSyncInt(payload, 'createdAt'),
        ));
        break;
      case 'account':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote account ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote account currency is invalid.');
        }
        await into(financialAccounts).insertOnConflictUpdate(
          FinancialAccountsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            accountType: _requiredSyncString(payload, 'accountType', maxLength: 24),
            currencyCode: currency,
            openingBalanceMinor: Value(_requiredSyncInt(payload, 'openingBalanceMinor')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'category':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote category ID mismatch.');
        }
        await into(financialCategories).insertOnConflictUpdate(
          FinancialCategoriesCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            kind: _requiredSyncString(payload, 'kind', maxLength: 16),
            necessityType: _requiredSyncString(payload, 'necessityType', maxLength: 20),
            isSystem: Value(_requiredSyncBool(payload, 'isSystem')),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'budget':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote budget ID mismatch.');
        }
        final currency = _requiredSyncString(payload, 'currencyCode', maxLength: 3);
        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
          throw FormatException('Remote budget currency is invalid.');
        }
        await into(budgets).insertOnConflictUpdate(
          BudgetsCompanion.insert(
            id: entityId,
            name: _requiredSyncString(payload, 'name', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            currencyCode: currency,
            periodType: _requiredSyncString(payload, 'periodType', maxLength: 16),
            startAt: _requiredSyncInt(payload, 'startAt'),
            endAt: _requiredSyncInt(payload, 'endAt'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
            isArchived: Value(_requiredSyncBool(payload, 'isArchived')),
          ),
        );
        break;
      case 'budget_allocation':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote allocation ID mismatch.');
        }
        final budgetId = _requiredSyncString(payload, 'budgetId', maxLength: 36);
        final parent = await (select(budgets)..where((row) => row.id.equals(budgetId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'budget', entityId: budgetId);
        }
        await into(budgetAllocations).insertOnConflictUpdate(
          BudgetAllocationsCompanion.insert(
            id: entityId,
            budgetId: budgetId,
            categoryName: _requiredSyncString(payload, 'categoryName', maxLength: 80),
            limitMinor: _requiredPositiveSyncInt(payload, 'limitMinor'),
            createdAt: _requiredSyncInt(payload, 'createdAt'),
          ),
        );
        break;
      case 'transaction':
        final row = _requiredSyncMap(payload, 'transaction');
        if (_requiredSyncString(row, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote transaction ID mismatch.');
        }
        await _upsertRemoteTransaction(row);
        break;
      case 'transfer':
        final values = payload['transactions'];
        if (values is! List || values.length != 2) {
          throw FormatException('A remote transfer must contain exactly two rows.');
        }
        final rows = values.map((value) {
          if (value is! Map) throw FormatException('Remote transfer row is invalid.');
          return Map<String, dynamic>.from(value);
        }).toList(growable: false);
        final transferIds = rows.map((row) => _requiredSyncString(row, 'transferId', maxLength: 36)).toSet();
        if (transferIds.length != 1 ||
            transferIds.single != entityId ||
            !_isUuidV4(transferIds.single)) {
          throw FormatException('Remote transfer ID mismatch.');
        }
        final transactionIds = rows
            .map((row) => _requiredSyncString(row, 'id', maxLength: 36))
            .toSet();
        if (transactionIds.length != 2 ||
            transactionIds.any((id) => !_isUuidV4(id))) {
          throw FormatException('Remote transfer must contain two distinct UUID v4 ledger rows.');
        }
        final outgoing = rows.where((row) => row['type'] == 'transfer_out').toList();
        final incoming = rows.where((row) => row['type'] == 'transfer_in').toList();
        if (outgoing.length != 1 || incoming.length != 1) {
          throw FormatException('Remote transfer pair is incomplete.');
        }
        final out = outgoing.single;
        final input = incoming.single;
        final outAccountId = _requiredSyncString(out, 'accountId', maxLength: 36);
        final inAccountId = _requiredSyncString(input, 'accountId', maxLength: 36);
        if (!_isUuidV4(outAccountId) ||
            !_isUuidV4(inAccountId) ||
            outAccountId == inAccountId) {
          throw FormatException('Remote transfer must reference two distinct valid accounts.');
        }
        final sourceCurrency = _requiredSyncString(out, 'currencyCode', maxLength: 3);
        final destinationCurrency = _requiredSyncString(input, 'currencyCode', maxLength: 3);
        final sourceAmount = _requiredPositiveSyncInt(out, 'amountMinor');
        final destinationAmount = _requiredPositiveSyncInt(input, 'amountMinor');
        final rateKeys = const [
          'exchangeRateId', 'exchangeRateNumerator', 'exchangeRateDenominator',
          'exchangeRateSource', 'exchangeRateEffectiveAt',
        ];
        final sourceRate = {for (final key in rateKeys) key: out[key]};
        final destinationRate = {for (final key in rateKeys) key: input[key]};
        if (_canonicalSyncJson(sourceRate) != _canonicalSyncJson(destinationRate) ||
            _requiredSyncInt(out, 'occurredAt') != _requiredSyncInt(input, 'occurredAt') ||
            _requiredSyncString(out, 'accountId', maxLength: 36) == _requiredSyncString(input, 'accountId', maxLength: 36) ||
            _requiredSyncBool(out, 'isDeleted') != _requiredSyncBool(input, 'isDeleted')) {
          throw FormatException('Remote transfer pair values are inconsistent.');
        }
        if (sourceCurrency == destinationCurrency) {
          if (sourceAmount != destinationAmount || rateKeys.any((key) => out[key] != null)) {
            throw FormatException('Same-currency transfer amounts or rate snapshot are invalid.');
          }
        } else {
          final rateId = _requiredSyncString(out, 'exchangeRateId', maxLength: 36);
          if (!_isUuidV4(rateId) ||
              _requiredPositiveSyncInt(out, 'exchangeRateNumerator') <= 0 ||
              _requiredPositiveSyncInt(out, 'exchangeRateDenominator') <= 0 ||
              _requiredSyncString(out, 'exchangeRateSource', maxLength: 120).isEmpty ||
              _requiredSyncInt(out, 'exchangeRateEffectiveAt') > _requiredSyncInt(out, 'occurredAt')) {
            throw FormatException('Cross-currency transfer rate snapshot is invalid.');
          }
          final base = await (select(currencies)..where((c) => c.code.equals(sourceCurrency))).getSingleOrNull();
          final quote = await (select(currencies)..where((c) => c.code.equals(destinationCurrency))).getSingleOrNull();
          if (base == null || quote == null) {
            throw RemoteEntityDependencyMissing(entityType: 'currency', entityId: '$sourceCurrency/$destinationCurrency');
          }
          final expected = ExchangeRateMath.convertMinor(
            amountMinor: sourceAmount,
            baseScale: base.minorUnitScale,
            quoteScale: quote.minorUnitScale,
            numerator: _requiredPositiveSyncInt(out, 'exchangeRateNumerator'),
            denominator: _requiredPositiveSyncInt(out, 'exchangeRateDenominator'),
          );
          if (expected != destinationAmount) {
            throw FormatException('Cross-currency transfer destination amount does not match its immutable rate snapshot.');
          }
        }
        for (final row in rows) {
          await _upsertRemoteTransaction(row);
        }
        break;
      case 'transaction_revision':
        if (_requiredSyncString(payload, 'id', maxLength: 36) != entityId) {
          throw FormatException('Remote revision ID mismatch.');
        }
        final transactionId = _requiredSyncString(payload, 'transactionId', maxLength: 36);
        final parent = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingleOrNull();
        if (parent == null) {
          throw RemoteEntityDependencyMissing(entityType: 'transaction', entityId: transactionId);
        }
        await into(transactionRevisions).insertOnConflictUpdate(
          TransactionRevisionsCompanion.insert(
            id: entityId,
            transactionId: transactionId,
            changedAt: _requiredSyncInt(payload, 'changedAt'),
            previousAmountMinor: _requiredSyncInt(payload, 'previousAmountMinor'),
            previousCategory: _requiredSyncString(payload, 'previousCategory', maxLength: 80),
            previousNote: Value(payload['previousNote'] as String?),
            reason: Value(payload['reason'] as String?),
          ),
        );
        break;
      default:
        throw FormatException('Unsupported remote entity type: $entityType');
    }
  }

  Future<void> _upsertRemoteTransaction(Map<String, dynamic> row) async {
    final id = _requiredSyncString(row, 'id', maxLength: 36);
    final type = _requiredSyncString(row, 'type', maxLength: 20);
    if (!{'income', 'expense', 'transfer_in', 'transfer_out'}.contains(type)) {
      throw FormatException('Remote transaction type is invalid.');
    }
    final transferId = row['transferId'];
    final isTransferRow = type == 'transfer_in' || type == 'transfer_out';
    if (isTransferRow != (transferId is String && _isUuidV4(transferId))) {
      throw FormatException('Remote transaction transfer linkage is invalid.');
    }
    if (!isTransferRow && transferId != null) {
      throw FormatException('A non-transfer transaction cannot reference a transfer ID.');
    }
    final amount = _requiredPositiveSyncInt(row, 'amountMinor');
    final currency = _requiredSyncString(row, 'currencyCode', maxLength: 3);
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw FormatException('Remote transaction currency is invalid.');
    }
    final accountId = row['accountId'] as String?;
    if (accountId != null) {
      final account = await (select(financialAccounts)
            ..where((item) => item.id.equals(accountId)))
          .getSingleOrNull();
      if (account == null) {
        throw RemoteEntityDependencyMissing(entityType: 'account', entityId: accountId);
      }
      if (account.currencyCode != currency) {
        throw FormatException('Remote transaction currency does not match its account currency.');
      }
    }
    await into(transactions).insertOnConflictUpdate(
      TransactionsCompanion.insert(
        id: id,
        type: type,
        amountMinor: amount,
        currencyCode: currency,
        category: _requiredSyncString(row, 'category', maxLength: 80),
        necessityType: _requiredSyncString(row, 'necessityType', maxLength: 20),
        note: Value(row['note'] as String?),
        occurredAt: _requiredSyncInt(row, 'occurredAt'),
        createdAt: _requiredSyncInt(row, 'createdAt'),
        accountId: Value(accountId),
        transferId: Value(transferId as String?),
        updatedAt: Value(row['updatedAt'] as int?),
        syncStatus: const Value('synced'),
        isDeleted: Value(_requiredSyncBool(row, 'isDeleted')),
        exchangeRateId: Value(row['exchangeRateId'] as String?),
        exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
        exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
        exchangeRateSource: Value(row['exchangeRateSource'] as String?),
        exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
      ),
    );
  }


  Stream<int> watchPendingSyncCount() {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<int> countPendingSyncEvents() async {
    final count = countAll();
    final query = selectOnly(syncOutbox)
      ..addColumns([count])
      ..where(syncOutbox.status.equals('pending'));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<SyncOutboxEvent>> loadPendingSyncEvents({int limit = 100}) =>
      (select(syncOutbox)
            ..where((row) => row.status.equals('pending'))
            ..orderBy([
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(limit))
          .get();

  Future<void> markSyncEventUploaded(
    String eventId, {
    required int serverCreatedAtSeconds,
    required int serverCreatedAtNanoseconds,
  }) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null) return;
      // The network upload runs outside this SQLite transaction. During that
      // interval an inbound pull or explicit conflict resolution may have
      // changed this row to conflicted/superseded. Never let the late upload
      // acknowledgement revive it or replace a newer entity baseline.
      if (event.status != 'pending') return;
      final profile = await getSyncProfile();
      if (profile == null) throw StateError('Sync device profile is missing.');
      final now = DateTime.now().millisecondsSinceEpoch;
      await (update(syncOutbox)..where((row) => row.id.equals(eventId))).write(
        const SyncOutboxCompanion(
          status: Value('synced'),
          lastError: Value(null),
        ),
      );
      await into(syncReceipts).insert(
        SyncReceiptsCompanion.insert(
          id: eventId,
          acknowledgedAt: now,
          deviceId: profile.deviceId,
        ),
        mode: InsertMode.insertOrIgnore,
      );
      await _recordSyncEventHistory(
        eventId: event.id,
        deviceId: profile.deviceId,
        entityType: event.entityType,
        entityId: event.entityId,
        baseEventIds: _readBaseEventIds(event.baseEventIdsJson),
        operation: event.operation,
        clientCreatedAt: event.createdAt,
        serverCreatedAtSeconds: serverCreatedAtSeconds,
        serverCreatedAtNanoseconds: serverCreatedAtNanoseconds,
      );
      final uploadedPayload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
      await into(syncEntityStates).insertOnConflictUpdate(
        SyncEntityStatesCompanion.insert(
          entityType: event.entityType,
          entityId: event.entityId,
          payloadJson: _canonicalSyncJson(
            event.operation == 'delete'
                ? _deletedSyncState
                : _normalizedSyncState(event.entityType, uploadedPayload),
          ),
          sourceEventId: event.id,
          serverCreatedAtSeconds: Value(serverCreatedAtSeconds),
          serverCreatedAtNanoseconds: Value(serverCreatedAtNanoseconds),
          updatedAt: now,
        ),
      );
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(SyncProfilesCompanion(lastSyncedAt: Value(now)));

      if (event.entityType == 'transaction') {
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transaction') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          await (update(transactions)
                ..where((row) => row.id.equals(event.entityId)))
              .write(const TransactionsCompanion(syncStatus: Value('synced')));
        }
      } else if (event.entityType == 'transfer') {
        final payload = jsonDecode(event.payloadJson) as Map<String, dynamic>;
        final rows = payload['transactions'] as List<dynamic>? ?? const [];
        final stillPending = await (select(syncOutbox)
              ..where((row) =>
                  row.status.isIn(['pending', 'conflicted']) &
                  row.entityType.equals('transfer') &
                  row.entityId.equals(event.entityId)))
            .get();
        if (stillPending.isEmpty) {
          for (final value in rows) {
            if (value is Map && value['id'] is String) {
              await (update(transactions)
                    ..where((row) => row.id.equals(value['id'] as String)))
                  .write(const TransactionsCompanion(syncStatus: Value('synced')));
            }
          }
        }
      }
    });
  }

  Future<void> markSyncEventFailed(String eventId, Object error) async {
    await transaction(() async {
      final event = await (select(syncOutbox)
            ..where((row) => row.id.equals(eventId)))
          .getSingleOrNull();
      if (event == null || event.status != 'pending') return;
      // A network failure can arrive after an inbound event or conflict
      // resolution has moved this row out of the pending state. Do not attach
      // retry metadata to a conflicted/superseded/synced event.
      final message = error.toString();
      await (update(syncOutbox)
            ..where((row) => row.id.equals(eventId) &
                row.status.equals('pending')))
          .write(
        SyncOutboxCompanion(
          attempts: Value(event.attempts + 1),
          lastError: Value(message.length > 500 ? message.substring(0, 500) : message),
        ),
      );
    });
  }

  Future<void> _enqueueSyncEvent({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    String operation = 'upsert',
    List<String>? baseEventIds,
  }) async {
    // Keep a strictly increasing per-device event timestamp. Millisecond
    // collisions would otherwise be ordered by random UUIDs and could reverse
    // two edits to the same record during a later replay.
    final previous = await (select(syncOutbox)
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    var createdAt = DateTime.now().millisecondsSinceEpoch;
    if (previous != null && createdAt <= previous.createdAt) {
      createdAt = previous.createdAt + 1;
    }
    final previousEntityEvent = await (select(syncOutbox)
          ..where((row) => row.status.isIn(['pending', 'conflicted']) &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    final baseline = await (select(syncEntityStates)
          ..where((row) => row.entityType.equals(entityType) &
              row.entityId.equals(entityId)))
        .getSingleOrNull();
    final unresolvedConflicts = await (select(syncConflicts)
          ..where((row) => row.status.equals('pending') &
              row.entityType.equals(entityType) &
              row.entityId.equals(entityId))
          ..orderBy([(row) => OrderingTerm.asc(row.remoteCreatedAt)]))
        .get();
    final parents = <String>{
      ...(baseEventIds ?? <String>[
        if (previousEntityEvent != null) previousEntityEvent.id
        else if (baseline != null) baseline.sourceEventId,
      ]),
      ...unresolvedConflicts.map((conflict) => conflict.id),
    };
    if (parents.length > 8) {
      throw StateError(
        'Too many unresolved branches exist for this record. Resolve existing conflicts before editing it again.',
      );
    }
    if (parents.any((id) => !_isUuidV4(id))) {
      throw ArgumentError('A sync event parent ID must be a UUID v4 value.');
    }
    final heldByConflict =
        previousEntityEvent?.status == 'conflicted' || unresolvedConflicts.isNotEmpty;
    await into(syncOutbox).insert(SyncOutboxCompanion.insert(
      id: const Uuid().v4(),
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIdsJson: Value(parents.isEmpty ? null : jsonEncode(parents.toList(growable: false))),
      payloadJson: jsonEncode(payload),
      createdAt: createdAt,
      status: Value(heldByConflict ? 'conflicted' : 'pending'),
    ));
  }

  Stream<List<LedgerTransaction>> watchRecentTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.occurredAt)]))
          .watch();

  Stream<List<LedgerTransaction>> watchDeletedTransactions() =>
      (select(transactions)
            ..where((row) => row.isDeleted.equals(true))
            ..orderBy([
              (row) => OrderingTerm.desc(row.updatedAt),
              (row) => OrderingTerm.desc(row.occurredAt),
            ]))
          .watch();

  Stream<List<TransactionRevision>> watchTransactionRevisions(
    String transactionId,
  ) =>
      (select(transactionRevisions)
            ..where((row) => row.transactionId.equals(transactionId))
            ..orderBy([(row) => OrderingTerm.desc(row.changedAt)]))
          .watch();

  Stream<List<FinancialAccount>> watchAccounts() =>
      (select(financialAccounts)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch();

  Stream<List<SpendingBudget>> watchBudgets() =>
      (select(budgets)
            ..where((row) => row.isArchived.equals(false))
            ..orderBy([(row) => OrderingTerm.desc(row.startAt)]))
          .watch();

  Stream<List<BudgetAllocation>> watchBudgetAllocations(String budgetId) =>
      (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId))
            ..orderBy([(row) => OrderingTerm.asc(row.categoryName)]))
          .watch();

  Stream<List<FinancialCategory>> watchCategories({String? kind}) {
    final query = select(financialCategories)
      ..where((row) =>
          row.isArchived.equals(false) &
          (kind == null ? const Constant(true) : row.kind.equals(kind)))
      ..orderBy([(row) => OrderingTerm.asc(row.name)]);
    return query.watch();
  }

  Future<void> createAccount({
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'cash', 'bank', 'wallet', 'other'}.contains(accountType)) {
      throw ArgumentError('Unsupported account type.');
    }
    if (openingBalanceMinor < _minSqliteInteger ||
        openingBalanceMinor > _maxSqliteInteger) {
      throw ArgumentError('Opening balance is outside the supported range.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialAccounts).insert(FinancialAccountsCompanion.insert(
        id: id,
        name: normalizedName,
        accountType: accountType,
        currencyCode: currency,
        openingBalanceMinor: Value(openingBalanceMinor),
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'accountType': accountType,
          'currencyCode': currency,
          'openingBalanceMinor': openingBalanceMinor,
          'createdAt': createdAt,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> renameAccount({
    required String accountId,
    required String name,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Account name must contain 1–80 characters.');
    }
    await transaction(() async {
      final changed = await (update(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .write(FinancialAccountsCompanion(name: Value(normalizedName)));
      if (changed == 0) throw StateError('Account not found or archived.');
      final account = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(account),
      );
    });
  }

  Future<void> createBudget({
    required String name,
    required int limitMinor,
    required String currencyCode,
    required String periodType,
    required DateTime startAt,
    required DateTime endAt,
  }) async {
    final normalizedName = name.trim();
    final currency = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Budget name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Budget limit must be within the supported positive range.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError('Currency code must be three letters.');
    }
    if (!{'weekly', 'monthly'}.contains(periodType)) {
      throw ArgumentError('Unsupported budget period.');
    }
    final start = DateTime(startAt.year, startAt.month, startAt.day);
    final end = DateTime(endAt.year, endAt.month, endAt.day, 23, 59, 59, 999);
    if (!end.isAfter(start)) {
      throw ArgumentError('Budget end date must be after its start date.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = const Uuid().v4();
    await transaction(() async {
      await into(budgets).insert(BudgetsCompanion.insert(
        id: id,
        name: normalizedName,
        limitMinor: limitMinor,
        currencyCode: currency,
        periodType: periodType,
        startAt: start.millisecondsSinceEpoch,
        endAt: end.millisecondsSinceEpoch,
        createdAt: now,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'limitMinor': limitMinor,
          'currencyCode': currency,
          'periodType': periodType,
          'startAt': start.millisecondsSinceEpoch,
          'endAt': end.millisecondsSinceEpoch,
          'createdAt': now,
          'isArchived': false,
        },
      );
    });
  }

  Future<void> addBudgetAllocation({
    required String budgetId,
    required String categoryName,
    required int limitMinor,
  }) async {
    final normalizedCategory = categoryName.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (limitMinor <= 0 || limitMinor > _maxSqliteInteger) {
      throw ArgumentError('Category allocation must be within the supported positive range.');
    }
    await transaction(() async {
      final budget = await (select(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (budget == null) throw StateError('Budget not found or archived.');

      final existing = await (select(budgetAllocations)
            ..where((row) => row.budgetId.equals(budgetId)))
          .get();
      if (existing.any((row) =>
          row.categoryName.toLowerCase() == normalizedCategory.toLowerCase())) {
        throw StateError('This category already has an allocation.');
      }
      var allocated = 0;
      for (final row in existing) {
        allocated = _checkedMoneyAdd(allocated, row.limitMinor);
      }
      if (limitMinor > budget.limitMinor - allocated) {
        throw StateError('Category allocations cannot exceed the overall budget.');
      }
      final allocationId = const Uuid().v4();
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      await into(budgetAllocations).insert(BudgetAllocationsCompanion.insert(
        id: allocationId,
        budgetId: budgetId,
        categoryName: normalizedCategory,
        limitMinor: limitMinor,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        payload: {
          'id': allocationId,
          'budgetId': budgetId,
          'categoryName': normalizedCategory,
          'limitMinor': limitMinor,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> removeBudgetAllocation(String allocationId) async {
    await transaction(() async {
      final current = await (select(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Budget allocation not found.');
      await (delete(budgetAllocations)
            ..where((row) => row.id.equals(allocationId)))
          .go();
      await _enqueueSyncEvent(
        entityType: 'budget_allocation',
        entityId: allocationId,
        operation: 'delete',
        payload: _allocationToMap(current),
      );
    });
  }

  Future<void> archiveBudget(String budgetId) async {
    await transaction(() async {
      final changed = await (update(budgets)
            ..where((row) =>
                row.id.equals(budgetId) & row.isArchived.equals(false)))
          .write(const BudgetsCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Budget not found or already archived.');
      }
      final budget = await (select(budgets)
            ..where((row) => row.id.equals(budgetId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'budget',
        entityId: budgetId,
        payload: _budgetToMap(budget),
      );
    });
  }

  Future<BudgetProgress> calculateBudgetProgress(String budgetId) async {
    final budget = await (select(budgets)
          ..where((row) => row.id.equals(budgetId)))
        .getSingle();
    final expenses = await (select(transactions)
          ..where((row) =>
              row.isDeleted.equals(false) &
              row.type.equals('expense') &
              row.currencyCode.equals(budget.currencyCode) &
              row.occurredAt.isBiggerOrEqualValue(budget.startAt) &
              row.occurredAt.isSmallerOrEqualValue(budget.endAt)))
        .get();
    final allocations = await (select(budgetAllocations)
          ..where((row) => row.budgetId.equals(budgetId)))
        .get();
    var totalSpent = 0;
    final spentByCategory = <String, int>{};
    for (final expense in expenses) {
      totalSpent = _checkedMoneyAdd(totalSpent, expense.amountMinor);
      final key = expense.category.toLowerCase();
      spentByCategory.update(
        key,
        (current) => _checkedMoneyAdd(current, expense.amountMinor),
        ifAbsent: () => expense.amountMinor,
      );
    }
    return BudgetProgress(
      budget: budget,
      allocations: allocations,
      spentMinor: totalSpent,
      spentByCategory: spentByCategory,
    );
  }

  Future<void> createCategory({
    required String name,
    required String kind,
    required String necessityType,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName.length > 80) {
      throw ArgumentError('Category name must contain 1–80 characters.');
    }
    if (!{'income', 'expense'}.contains(kind)) {
      throw ArgumentError('Category kind must be income or expense.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final duplicates = await (select(financialCategories)
          ..where((row) =>
              row.isArchived.equals(false) &
              row.kind.equals(kind) &
              row.name.equals(normalizedName)))
        .get();
    if (duplicates.isNotEmpty) {
      throw StateError('A category with this name already exists.');
    }
    final id = const Uuid().v4();
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    await transaction(() async {
      await into(financialCategories).insert(FinancialCategoriesCompanion.insert(
        id: id,
        name: normalizedName,
        kind: kind,
        necessityType: necessityType,
        createdAt: createdAt,
      ));
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: id,
        payload: {
          'id': id,
          'name': normalizedName,
          'kind': kind,
          'necessityType': necessityType,
          'isSystem': false,
          'isArchived': false,
          'createdAt': createdAt,
        },
      );
    });
  }

  Future<void> addTransaction(TransactionsCompanion entry) async {
    final type = entry.type.value;
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError(
        'Use addFinancialEntry or transfer so the complete ledger event is recorded.',
      );
    }
    final transactionId = entry.id.value;
    await transaction(() async {
      await into(transactions).insert(entry);
      await (update(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .write(const TransactionsCompanion(syncStatus: Value('pending')));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  Future<void> addFinancialEntry({
    required String accountId,
    required String type,
    required int amountMinor,
    required String currencyCode,
    required String category,
    required String necessityType,
    String? note,
    DateTime? occurredAt,
  }) async {
    if (!{'income', 'expense'}.contains(type)) {
      throw ArgumentError('Entry type must be income or expense.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = category.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    if (!{'essential', 'discretionary', 'not_applicable'}
        .contains(necessityType)) {
      throw ArgumentError('Unsupported necessity type.');
    }
    final requestedCurrency = currencyCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(requestedCurrency)) {
      throw ArgumentError('Currency code must be three letters.');
    }

    final timestamp = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalizedNote = note?.trim();
    await transaction(() async {
      final account = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(accountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (account == null) {
        throw StateError('Account not found or archived.');
      }
      if (account.currencyCode != requestedCurrency) {
        throw StateError('Entry currency must match the account currency.');
      }
      final transactionId = const Uuid().v4();
      await into(transactions).insert(TransactionsCompanion.insert(
        id: transactionId,
        type: type,
        amountMinor: amountMinor,
        currencyCode: account.currencyCode,
        category: normalizedCategory,
        necessityType: necessityType,
        note: normalizedNote == null || normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: timestamp,
        createdAt: now,
        accountId: Value(accountId),
        syncStatus: const Value('pending'),
      ));
      final saved = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(saved)},
      );
    });
  }

  /// A transfer is stored as two linked ledger rows, never as income/expense.
  Future<void> transfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String note,
    String? exchangeRateId,
    DateTime? occurredAt,
  }) async {
    if (fromAccountId == toAccountId) {
      throw ArgumentError('Source and destination accounts must differ.');
    }
    if (amountMinor <= 0 || amountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final occurred = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    final transferId = const Uuid().v4();
    final outgoingId = const Uuid().v4();
    final incomingId = const Uuid().v4();
    final normalizedNote = note.trim();

    await transaction(() async {
      final source = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(fromAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      final destination = await (select(financialAccounts)
            ..where((row) =>
                row.id.equals(toAccountId) & row.isArchived.equals(false)))
          .getSingleOrNull();
      if (source == null || destination == null) {
        throw StateError('Both accounts must exist and be active.');
      }
      final isCrossCurrency = source.currencyCode != destination.currencyCode;
      ManualExchangeRate? selectedRate;
      var destinationAmountMinor = amountMinor;
      if (isCrossCurrency) {
        if (exchangeRateId == null) {
          throw StateError('A manual exchange rate must be selected for a cross-currency transfer.');
        }
        selectedRate = await (select(exchangeRates)
              ..where((row) => row.id.equals(exchangeRateId)))
            .getSingleOrNull();
        if (selectedRate == null ||
            selectedRate.baseCurrencyCode != source.currencyCode ||
            selectedRate.quoteCurrencyCode != destination.currencyCode ||
            selectedRate.effectiveAt > occurred) {
          throw StateError('The selected manual rate does not match the transfer direction or date.');
        }
        destinationAmountMinor = await convertCurrencyMinor(
          amountMinor: amountMinor,
          baseCurrencyCode: source.currencyCode,
          quoteCurrencyCode: destination.currencyCode,
          rate: selectedRate,
        );
        if (destinationAmountMinor <= 0) {
          throw StateError('The converted destination amount must be positive.');
        }
      } else if (exchangeRateId != null) {
        throw ArgumentError('An exchange rate is not applicable to a same-currency transfer.');
      }

      await into(transactions).insert(TransactionsCompanion.insert(
        id: outgoingId,
        type: 'transfer_out',
        amountMinor: amountMinor,
        currencyCode: source.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(fromAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      await into(transactions).insert(TransactionsCompanion.insert(
        id: incomingId,
        type: 'transfer_in',
        amountMinor: destinationAmountMinor,
        currencyCode: destination.currencyCode,
        category: 'Transfer',
        necessityType: 'not_applicable',
        note: normalizedNote.isEmpty
            ? const Value.absent()
            : Value(normalizedNote),
        occurredAt: occurred,
        createdAt: now,
        accountId: Value(toAccountId),
        transferId: Value(transferId),
        exchangeRateId: selectedRate == null ? const Value.absent() : Value(selectedRate.id),
        exchangeRateNumerator: selectedRate == null ? const Value.absent() : Value(selectedRate.numerator),
        exchangeRateDenominator: selectedRate == null ? const Value.absent() : Value(selectedRate.denominator),
        exchangeRateSource: selectedRate == null ? const Value.absent() : Value(selectedRate.source),
        exchangeRateEffectiveAt: selectedRate == null ? const Value.absent() : Value(selectedRate.effectiveAt),
        syncStatus: const Value('pending'),
      ));
      final pair = await (select(transactions)
            ..where((row) => row.transferId.equals(transferId)))
          .get();
      await _enqueueSyncEvent(
        entityType: 'transfer',
        entityId: transferId,
        payload: {'transactions': pair.map(_transactionToMap).toList()},
      );
    });
  }

  /// Balance = opening balance + income + incoming transfers - expenses - outgoing transfers.
  Future<int> calculateAccountBalance(String accountId) async {
    final account = await (select(financialAccounts)
          ..where((row) => row.id.equals(accountId)))
        .getSingle();
    final rows = await (select(transactions)
          ..where((row) =>
              row.accountId.equals(accountId) & row.isDeleted.equals(false)))
        .get();
    var balance = account.openingBalanceMinor;
    for (final row in rows) {
      switch (row.type) {
        case 'income':
        case 'transfer_in':
          balance = _checkedMoneyAdd(balance, row.amountMinor);
          break;
        case 'expense':
        case 'transfer_out':
          balance = _checkedMoneyAdd(balance, -row.amountMinor);
          break;
      }
    }
    return balance;
  }

  Future<void> archiveAccount(String accountId) async {
    await transaction(() async {
      final current = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingleOrNull();
      if (current == null) throw StateError('Account not found.');

      final rows = await (select(transactions)
            ..where((row) =>
                row.accountId.equals(accountId) & row.isDeleted.equals(false)))
          .get();
      var balance = current.openingBalanceMinor;
      for (final row in rows) {
        switch (row.type) {
          case 'income':
          case 'transfer_in':
            balance = _checkedMoneyAdd(balance, row.amountMinor);
            break;
          case 'expense':
          case 'transfer_out':
            balance = _checkedMoneyAdd(balance, -row.amountMinor);
            break;
        }
      }
      if (balance != 0) {
        throw StateError(
          'An account can only be archived when its balance is zero.',
        );
      }
      await (update(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .write(const FinancialAccountsCompanion(isArchived: Value(true)));
      final archived = await (select(financialAccounts)
            ..where((row) => row.id.equals(accountId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'account',
        entityId: accountId,
        payload: _accountToMap(archived),
      );
    });
  }

  /// Stores previous financial values before applying an edit.
  /// Transfer rows are immutable here to preserve the linked pair invariant.
  Future<void> reviseTransaction({
    required String transactionId,
    required int newAmountMinor,
    required String newCategory,
    String? newNote,
    String? reason,
  }) async {
    if (newAmountMinor <= 0 || newAmountMinor > _maxSqliteInteger) {
      throw ArgumentError('Amount must be within the supported positive range.');
    }
    final normalizedCategory = newCategory.trim();
    if (normalizedCategory.isEmpty || normalizedCategory.length > 80) {
      throw ArgumentError('Category must contain 1–80 characters.');
    }
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError(
          'Transfers cannot be edited separately. Delete the linked transfer and create a new one.',
        );
      }
      final revisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: revisionId,
          transactionId: transactionId,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: Value(reason?.trim().isEmpty == true ? null : reason?.trim()),
        ),
      );
      final normalizedNote = newNote?.trim();
      await (update(transactions)..where((row) => row.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(newAmountMinor),
          category: Value(normalizedCategory),
          note: Value(
            normalizedNote == null || normalizedNote.isEmpty
                ? null
                : normalizedNote,
          ),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final revised = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingle();
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: transactionId,
        payload: {'transaction': _transactionToMap(revised)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: revisionId,
        payload: _revisionToMap(revision),
      );
    });
  }

  /// Deleting one side of a transfer would corrupt the ledger, so both rows
  /// are soft-deleted together inside one SQLite transaction.
  Future<void> softDeleteTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(transactionId) & row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final query = update(transactions);
      if (current.transferId != null) {
        await (query
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (query..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(true),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final deleted = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(deleted)},
        );
      }
    });
  }

  /// Restores an ordinary deleted transaction or both rows of a deleted
  /// transfer. A partially deleted transfer is rejected rather than guessed.
  Future<void> restoreDeletedTransaction(String transactionId) async {
    await transaction(() async {
      final current = await (select(transactions)
            ..where((row) => row.id.equals(transactionId)))
          .getSingleOrNull();
      if (current == null || !current.isDeleted) {
        throw StateError('Deleted transaction not found.');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final updateQuery = update(transactions);
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        final outgoing = pair.where((row) => row.type == 'transfer_out');
        final incoming = pair.where((row) => row.type == 'transfer_in');
        final validPair = pair.length == 2 &&
            pair.every((row) => row.isDeleted) &&
            outgoing.length == 1 &&
            incoming.length == 1 &&
            outgoing.single.accountId != incoming.single.accountId &&
            outgoing.single.amountMinor == incoming.single.amountMinor &&
            outgoing.single.currencyCode == incoming.single.currencyCode &&
            outgoing.single.occurredAt == incoming.single.occurredAt;
        if (!validPair) {
          throw StateError('The linked transfer pair is incomplete or inconsistent.');
        }
        await (updateQuery
              ..where((row) => row.transferId.equals(current.transferId!)))
            .write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      } else {
        await (updateQuery..where((row) => row.id.equals(transactionId))).write(
          TransactionsCompanion(
            isDeleted: const Value(false),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      if (current.transferId != null) {
        final pair = await (select(transactions)
              ..where((row) => row.transferId.equals(current.transferId!)))
            .get();
        await _enqueueSyncEvent(
          entityType: 'transfer',
          entityId: current.transferId!,
          payload: {'transactions': pair.map(_transactionToMap).toList()},
        );
      } else {
        final restored = await (select(transactions)
              ..where((row) => row.id.equals(transactionId)))
            .getSingle();
        await _enqueueSyncEvent(
          entityType: 'transaction',
          entityId: transactionId,
          payload: {'transaction': _transactionToMap(restored)},
        );
      }
    });
  }

  /// Reverts a regular transaction to a prior revision while recording the
  /// currently visible values as a new revision. Transfer rows remain immutable.
  Future<void> revertTransactionToRevision(String revisionId) async {
    await transaction(() async {
      final revision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(revisionId)))
          .getSingleOrNull();
      if (revision == null) throw StateError('Revision not found.');

      final current = await (select(transactions)
            ..where((row) =>
                row.id.equals(revision.transactionId) &
                row.isDeleted.equals(false)))
          .getSingleOrNull();
      if (current == null) throw StateError('Active transaction not found.');
      if (current.transferId != null ||
          current.type == 'transfer_in' ||
          current.type == 'transfer_out') {
        throw StateError('Transfer history cannot be reverted row by row.');
      }

      final newRevisionId = const Uuid().v4();
      await into(transactionRevisions).insert(
        TransactionRevisionsCompanion.insert(
          id: newRevisionId,
          transactionId: current.id,
          changedAt: DateTime.now().millisecondsSinceEpoch,
          previousAmountMinor: current.amountMinor,
          previousCategory: current.category,
          previousNote: Value(current.note),
          reason: const Value('Snapshot before restoring an earlier revision.'),
        ),
      );

      await (update(transactions)..where((row) => row.id.equals(current.id)))
          .write(
        TransactionsCompanion(
          amountMinor: Value(revision.previousAmountMinor),
          category: Value(revision.previousCategory),
          note: Value(revision.previousNote),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const Value('pending'),
        ),
      );
      final restored = await (select(transactions)
            ..where((row) => row.id.equals(current.id)))
          .getSingle();
      final newRevision = await (select(transactionRevisions)
            ..where((row) => row.id.equals(newRevisionId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'transaction',
        entityId: current.id,
        payload: {'transaction': _transactionToMap(restored)},
      );
      await _enqueueSyncEvent(
        entityType: 'transaction_revision',
        entityId: newRevisionId,
        payload: _revisionToMap(newRevision),
      );
    });
  }

  Future<void> archiveCategory(String categoryId) async {
    await transaction(() async {
      final changed = await (update(financialCategories)
            ..where((row) =>
                row.id.equals(categoryId) &
                row.isArchived.equals(false) &
                row.isSystem.equals(false)))
          .write(const FinancialCategoriesCompanion(isArchived: Value(true)));
      if (changed == 0) {
        throw StateError('Category not found or cannot be archived.');
      }
      final archived = await (select(financialCategories)
            ..where((row) => row.id.equals(categoryId)))
          .getSingle();
      await _enqueueSyncEvent(
        entityType: 'category',
        entityId: categoryId,
        payload: _categoryToMap(archived),
      );
    });
  }

  Future<int> transactionCount() async {
    final count = countAll();
    final query = selectOnly(transactions)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Creates a consistent snapshot of every local record, including archived
  /// accounts/categories, soft-deleted transactions, and revision history.
  Future<LedgerBackup> createBackup() async {
    return transaction(() async {
      final budgetRows = await select(budgets).get();
      final allocationRows = await select(budgetAllocations).get();
      final accountRows = await select(financialAccounts).get();
      final categoryRows = await select(financialCategories).get();
      final transactionRows = await select(transactions).get();
      final revisionRows = await select(transactionRevisions).get();
      final currencyRows = await select(currencies).get();
      final exchangeRateRows = await select(exchangeRates).get();

      final snapshot = LedgerBackup(
        exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
        accounts: accountRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'accountType': row.accountType,
                  'currencyCode': row.currencyCode,
                  'openingBalanceMinor': row.openingBalanceMinor,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        categories: categoryRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'kind': row.kind,
                  'necessityType': row.necessityType,
                  'isSystem': row.isSystem,
                  'isArchived': row.isArchived,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        transactions: transactionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'type': row.type,
                  'amountMinor': row.amountMinor,
                  'currencyCode': row.currencyCode,
                  'category': row.category,
                  'necessityType': row.necessityType,
                  'note': row.note,
                  'occurredAt': row.occurredAt,
                  'createdAt': row.createdAt,
                  'accountId': row.accountId,
                  'transferId': row.transferId,
                  'updatedAt': row.updatedAt,
                              'isDeleted': row.isDeleted,
                })
            .toList(growable: false),
        revisions: revisionRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'transactionId': row.transactionId,
                  'changedAt': row.changedAt,
                  'previousAmountMinor': row.previousAmountMinor,
                  'previousCategory': row.previousCategory,
                  'previousNote': row.previousNote,
                  'reason': row.reason,
                })
            .toList(growable: false),
        budgets: budgetRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'name': row.name,
                  'limitMinor': row.limitMinor,
                  'currencyCode': row.currencyCode,
                  'periodType': row.periodType,
                  'startAt': row.startAt,
                  'endAt': row.endAt,
                  'createdAt': row.createdAt,
                  'isArchived': row.isArchived,
                })
            .toList(growable: false),
        budgetAllocations: allocationRows
            .map((row) => <String, dynamic>{
                  'id': row.id,
                  'budgetId': row.budgetId,
                  'categoryName': row.categoryName,
                  'limitMinor': row.limitMinor,
                  'createdAt': row.createdAt,
                })
            .toList(growable: false),
        currencies: currencyRows.map((row) => <String, dynamic>{
          'code': row.code, 'name': row.name, 'localizedName': row.localizedName,
          'symbol': row.symbol, 'minorUnitScale': row.minorUnitScale,
          'isActive': row.isActive, 'displayOrder': row.displayOrder,
          'createdAt': row.createdAt,
        }).toList(growable: false),
        exchangeRates: exchangeRateRows.map((row) => <String, dynamic>{
          'id': row.id, 'baseCurrencyCode': row.baseCurrencyCode,
          'quoteCurrencyCode': row.quoteCurrencyCode, 'numerator': row.numerator,
          'denominator': row.denominator, 'source': row.source,
          'effectiveAt': row.effectiveAt, 'createdAt': row.createdAt,
        }).toList(growable: false),
      );
      return LedgerBackup.fromMap(snapshot.toMap());
    });
  }

  /// Replaces local data atomically after the caller validates and confirms
  /// the selected backup. If any insert fails, SQLite rolls the replacement
  /// back and the previous local data remains intact.
  Future<void> restoreBackup(LedgerBackup backup) async {
    final validatedBackup = LedgerBackup.fromMap(backup.toMap());
    await transaction(() async {
      // A local JSON backup contains ledger rows, not the cloud event history,
      // causal lineage, receipts, or conflict baselines. Replacing a cloud-linked
      // ledger and clearing those tables would make the next bootstrap replay
      // old cloud events over the restored snapshot. Fail closed before deleting
      // anything; linked ledgers must use the cloud archive workflow instead.
      final syncProfile = await (select(syncProfiles)
            ..where((row) => row.id.equals('local')))
          .getSingleOrNull();
      if (syncProfile?.ownerUid != null) {
        throw StateError(
          'Local backup replacement is unavailable while this ledger is linked '
          'to a Firebase account. Use the cloud archive restore workflow or '
          'restore this backup in a separate local app data profile.',
        );
      }

      await delete(exchangeRates).go();
      await delete(currencies).go();
      await delete(budgetAllocations).go();
      await delete(budgets).go();
      await delete(transactionRevisions).go();
      await delete(transactions).go();
      await delete(financialCategories).go();
      await delete(financialAccounts).go();
      await delete(syncOutbox).go();
      await delete(syncReceipts).go();
      await delete(syncEntityStates).go();
      await delete(syncConflicts).go();
      await delete(syncEventHistory).go();
      await (update(syncProfiles)..where((row) => row.id.equals('local')))
          .write(const SyncProfilesCompanion(
        initialSnapshotQueued: Value(false),
        lastSyncedAt: Value(null),
        remoteCursorSeconds: Value(null),
        remoteCursorNanoseconds: Value(null),
        remoteCursorEventId: Value(null),
        remoteBootstrapCompleted: Value(false),
      ));

      for (final row in validatedBackup.currencies) {
        await into(currencies).insert(CurrenciesCompanion.insert(
          code: row['code'] as String, name: row['name'] as String,
          localizedName: row['localizedName'] as String, symbol: row['symbol'] as String,
          minorUnitScale: row['minorUnitScale'] as int,
          isActive: Value(row['isActive'] as bool),
          displayOrder: Value(row['displayOrder'] as int), createdAt: row['createdAt'] as int,
        ));
      }
      if (validatedBackup.currencies.isEmpty) await _seedDefaultCurrencies();
      for (final row in validatedBackup.exchangeRates) {
        await into(exchangeRates).insert(ExchangeRatesCompanion.insert(
          id: row['id'] as String, baseCurrencyCode: row['baseCurrencyCode'] as String,
          quoteCurrencyCode: row['quoteCurrencyCode'] as String,
          numerator: row['numerator'] as int, denominator: row['denominator'] as int,
          source: row['source'] as String, effectiveAt: row['effectiveAt'] as int,
          createdAt: row['createdAt'] as int,
        ));
      }

      for (final row in validatedBackup.accounts) {
        await into(financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            accountType: row['accountType'] as String,
            currencyCode: row['currencyCode'] as String,
            openingBalanceMinor: Value(row['openingBalanceMinor'] as int),
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgets) {
        await into(budgets).insert(
          BudgetsCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            limitMinor: row['limitMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            periodType: row['periodType'] as String,
            startAt: row['startAt'] as int,
            endAt: row['endAt'] as int,
            createdAt: row['createdAt'] as int,
            isArchived: Value(row['isArchived'] as bool),
          ),
        );
      }

      for (final row in validatedBackup.budgetAllocations) {
        await into(budgetAllocations).insert(
          BudgetAllocationsCompanion.insert(
            id: row['id'] as String,
            budgetId: row['budgetId'] as String,
            categoryName: row['categoryName'] as String,
            limitMinor: row['limitMinor'] as int,
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.categories) {
        await into(financialCategories).insert(
          FinancialCategoriesCompanion.insert(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: row['kind'] as String,
            necessityType: row['necessityType'] as String,
            isSystem: Value(row['isSystem'] as bool),
            isArchived: Value(row['isArchived'] as bool),
            createdAt: row['createdAt'] as int,
          ),
        );
      }

      for (final row in validatedBackup.transactions) {
        await into(transactions).insert(
          TransactionsCompanion.insert(
            id: row['id'] as String,
            type: row['type'] as String,
            amountMinor: row['amountMinor'] as int,
            currencyCode: row['currencyCode'] as String,
            category: row['category'] as String,
            necessityType: row['necessityType'] as String,
            note: Value(row['note'] as String?),
            occurredAt: row['occurredAt'] as int,
            createdAt: row['createdAt'] as int,
            accountId: Value(row['accountId'] as String?),
            transferId: Value(row['transferId'] as String?),
            updatedAt: Value(row['updatedAt'] as int?),
            syncStatus: Value(row['syncStatus'] as String),
            isDeleted: Value(row['isDeleted'] as bool),
            exchangeRateId: Value(row['exchangeRateId'] as String?),
            exchangeRateNumerator: Value(row['exchangeRateNumerator'] as int?),
            exchangeRateDenominator: Value(row['exchangeRateDenominator'] as int?),
            exchangeRateSource: Value(row['exchangeRateSource'] as String?),
            exchangeRateEffectiveAt: Value(row['exchangeRateEffectiveAt'] as int?),
          ),
        );
      }

      for (final row in validatedBackup.revisions) {
        await into(transactionRevisions).insert(
          TransactionRevisionsCompanion.insert(
            id: row['id'] as String,
            transactionId: row['transactionId'] as String,
            changedAt: row['changedAt'] as int,
            previousAmountMinor: row['previousAmountMinor'] as int,
            previousCategory: row['previousCategory'] as String,
            previousNote: Value(row['previousNote'] as String?),
            reason: Value(row['reason'] as String?),
          ),
        );
      }
    });
  }
}


Map<String, dynamic> _accountToMap(FinancialAccount row) => {
      'id': row.id,
      'name': row.name,
      'accountType': row.accountType,
      'currencyCode': row.currencyCode,
      'openingBalanceMinor': row.openingBalanceMinor,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _categoryToMap(FinancialCategory row) => {
      'id': row.id,
      'name': row.name,
      'kind': row.kind,
      'necessityType': row.necessityType,
      'isSystem': row.isSystem,
      'isArchived': row.isArchived,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _budgetToMap(SpendingBudget row) => {
      'id': row.id,
      'name': row.name,
      'limitMinor': row.limitMinor,
      'currencyCode': row.currencyCode,
      'periodType': row.periodType,
      'startAt': row.startAt,
      'endAt': row.endAt,
      'createdAt': row.createdAt,
      'isArchived': row.isArchived,
    };

Map<String, dynamic> _allocationToMap(BudgetAllocation row) => {
      'id': row.id,
      'budgetId': row.budgetId,
      'categoryName': row.categoryName,
      'limitMinor': row.limitMinor,
      'createdAt': row.createdAt,
    };

Map<String, dynamic> _transactionToMap(LedgerTransaction row) => {
      'id': row.id,
      'type': row.type,
      'amountMinor': row.amountMinor,
      'currencyCode': row.currencyCode,
      'category': row.category,
      'necessityType': row.necessityType,
      'note': row.note,
      'occurredAt': row.occurredAt,
      'createdAt': row.createdAt,
      'accountId': row.accountId,
      'transferId': row.transferId,
      'updatedAt': row.updatedAt,
      'isDeleted': row.isDeleted,
      'exchangeRateId': row.exchangeRateId,
      'exchangeRateNumerator': row.exchangeRateNumerator,
      'exchangeRateDenominator': row.exchangeRateDenominator,
      'exchangeRateSource': row.exchangeRateSource,
      'exchangeRateEffectiveAt': row.exchangeRateEffectiveAt,
    };

Map<String, dynamic> _revisionToMap(TransactionRevision row) => {
      'id': row.id,
      'transactionId': row.transactionId,
      'changedAt': row.changedAt,
      'previousAmountMinor': row.previousAmountMinor,
      'previousCategory': row.previousCategory,
      'previousNote': row.previousNote,
      'reason': row.reason,
    };



const Map<String, dynamic> _deletedSyncState = {'_ledgerpulseDeleted': true};

Map<String, dynamic> _normalizedSyncState(
  String entityType,
  Map<String, dynamic> payload,
) {
  Map<String, dynamic> cleanTransaction(Object? value) {
    if (value is! Map) throw FormatException('Transaction sync payload is invalid.');
    final row = Map<String, dynamic>.from(value);
    row.remove('syncStatus');
    return row;
  }

  if (entityType == 'transaction') {
    return {'transaction': cleanTransaction(payload['transaction'])};
  }
  if (entityType == 'transfer') {
    final values = payload['transactions'];
    if (values is! List) throw FormatException('Transfer sync payload is invalid.');
    final rows = values.map(cleanTransaction).toList(growable: false)
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return {'transactions': rows};
  }
  return Map<String, dynamic>.from(payload);
}

String _canonicalSyncJson(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false)
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return <String, dynamic>{
        for (final entry in entries)
          entry.key.toString(): normalize(entry.value),
      };
    }
    if (node is Iterable) {
      final items = node.map(normalize).toList(growable: false);
      if (items.every((item) => item is Map && item['id'] is String)) {
        items.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
      }
      return items;
    }
    return node;
  }
  return jsonEncode(normalize(value));
}

String _requiredSyncString(
  Map<String, dynamic> map,
  String key, {
  required int maxLength,
}) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Remote field "$key" is invalid.');
  }
  return value;
}

int _requiredSyncInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < _minSqliteInteger || value > _maxSqliteInteger) {
    throw FormatException('Remote field "$key" is outside the supported integer range.');
  }
  return value;
}

int _requiredPositiveSyncInt(Map<String, dynamic> map, String key) {
  final value = _requiredSyncInt(map, key);
  if (value <= 0) throw FormatException('Remote field "$key" must be positive.');
  return value;
}

bool _requiredSyncBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('Remote field "$key" must be boolean.');
  return value;
}

Map<String, dynamic> _requiredSyncMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) throw FormatException('Remote field "$key" must be an object.');
  return Map<String, dynamic>.from(value);
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

List<String> _readBaseEventIds(Object? raw) {
  if (raw == null) return const <String>[];
  Object? value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      throw const FormatException('Stored sync event parents are not valid JSON.');
    }
  }
  if (value is! List || value.length > 8) {
    throw const FormatException('Sync event parents must be a list of at most eight UUIDs.');
  }
  final result = <String>[];
  for (final parent in value) {
    if (parent is! String || !_isUuidV4(parent)) {
      throw const FormatException('A sync event parent ID must be a UUID v4 value.');
    }
    if (result.contains(parent)) {
      throw const FormatException('A sync event cannot repeat a parent ID.');
    }
    result.add(parent);
  }
  return List<String>.unmodifiable(result);
}

const int _maxSqliteInteger = 0x7FFFFFFFFFFFFFFF;
const int _minSqliteInteger = -0x7FFFFFFFFFFFFFFF - 1;

int _checkedMoneyAdd(int current, int delta) {
  if (delta > 0 && current > _maxSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  if (delta < 0 && current < _minSqliteInteger - delta) {
    throw StateError('The calculated amount exceeds the supported range.');
  }
  return current + delta;
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'ledgerpulse.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
