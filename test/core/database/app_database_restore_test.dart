import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/backup/ledger_backup.dart';
import 'package:ledgerpulse/core/database/app_database.dart';

LedgerBackup _emptyBackup() => LedgerBackup(
      exportedAtUtc: DateTime.utc(2026, 1, 1).toIso8601String(),
      accounts: const [],
      categories: const [],
      transactions: const [],
      revisions: const [],
      budgets: const [],
      budgetAllocations: const [],
    );

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  test(
      'rejects local restore for a cloud-linked ledger without mutation',
      () async {
    await database.into(database.syncProfiles).insert(
          SyncProfilesCompanion.insert(
            id: 'local',
            deviceId: '00000000-0000-4000-8000-000000000001',
            ownerUid: const Value('firebase-user-a'),
            lastSyncedAt: const Value(1700000000000),
            remoteCursorSeconds: const Value(1700000000),
            remoteCursorNanoseconds: const Value(123),
            remoteCursorEventId:
                const Value('00000000-0000-4000-8000-000000000002'),
            remoteBootstrapCompleted: const Value(true),
            initialSnapshotQueued: const Value(true),
          ),
        );
    await database.into(database.financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: 'account-before-restore',
            name: 'Preserved account',
            accountType: 'cash',
            currencyCode: 'USD',
            createdAt: 1700000000000,
          ),
        );
    await database.into(database.syncOutbox).insert(
          SyncOutboxCompanion.insert(
            id: '00000000-0000-4000-8000-000000000003',
            entityType: 'account',
            entityId: 'account-before-restore',
            operation: 'upsert',
            payloadJson: '{\"name\":\"Preserved account\"}',
            createdAt: 1700000000000,
          ),
        );
    await database.into(database.syncReceipts).insert(
          SyncReceiptsCompanion.insert(
            id: '00000000-0000-4000-8000-000000000004',
            acknowledgedAt: 1700000000001,
            deviceId: '00000000-0000-4000-8000-000000000001',
          ),
        );
    await database.into(database.syncEntityStates).insert(
          SyncEntityStatesCompanion.insert(
            entityType: 'account',
            entityId: 'account-before-restore',
            payloadJson: '{\"name\":\"Preserved account\"}',
            sourceEventId: '00000000-0000-4000-8000-000000000005',
            updatedAt: 1700000000002,
          ),
        );
    await database.into(database.syncConflicts).insert(
          SyncConflictsCompanion.insert(
            id: '00000000-0000-4000-8000-000000000006',
            deviceId: '00000000-0000-4000-8000-000000000001',
            entityType: 'account',
            entityId: 'account-before-restore',
            remoteEventJson: '{\"eventId\":\"remote\"}',
            remoteCreatedAt: 1700000000003,
            detectedAt: 1700000000004,
          ),
        );
    await database.into(database.syncEventHistory).insert(
          SyncEventHistoryCompanion.insert(
            id: '00000000-0000-4000-8000-000000000007',
            deviceId: '00000000-0000-4000-8000-000000000001',
            entityType: 'account',
            entityId: 'account-before-restore',
            operation: 'upsert',
            clientCreatedAt: 1700000000005,
            serverCreatedAtSeconds: 1700000000,
            serverCreatedAtNanoseconds: 5,
          ),
        );

    await expectLater(
      database.restoreBackup(_emptyBackup()),
      throwsA(isA<StateError>()),
    );

    final account = await (database.select(database.financialAccounts)
          ..where((row) => row.id.equals('account-before-restore')))
        .getSingleOrNull();
    final profile = await (database.select(database.syncProfiles)
          ..where((row) => row.id.equals('local')))
        .getSingle();

    expect(account?.name, 'Preserved account');
    expect(profile.ownerUid, 'firebase-user-a');
    expect(profile.lastSyncedAt, 1700000000000);
    expect(profile.remoteCursorSeconds, 1700000000);
    expect(profile.remoteCursorNanoseconds, 123);
    expect(profile.remoteCursorEventId,
        '00000000-0000-4000-8000-000000000002');
    expect(profile.remoteBootstrapCompleted, isTrue);
    expect(profile.initialSnapshotQueued, isTrue);
    final pendingEvents = await database.select(database.syncOutbox).get();
    expect(pendingEvents, hasLength(1));
    expect(pendingEvents.single.id,
        '00000000-0000-4000-8000-000000000003');
    expect(pendingEvents.single.status, 'pending');
    expect(pendingEvents.single.payloadJson,
        '{"name":"Preserved account"}');

    final receipts = await database.select(database.syncReceipts).get();
    expect(receipts, hasLength(1));
    expect(receipts.single.id, '00000000-0000-4000-8000-000000000004');

    final entityStates =
        await database.select(database.syncEntityStates).get();
    expect(entityStates, hasLength(1));
    expect(entityStates.single.sourceEventId,
        '00000000-0000-4000-8000-000000000005');
    expect(entityStates.single.payloadJson,
        '{"name":"Preserved account"}');

    final conflicts = await database.select(database.syncConflicts).get();
    expect(conflicts, hasLength(1));
    expect(conflicts.single.id, '00000000-0000-4000-8000-000000000006');

    final history = await database.select(database.syncEventHistory).get();
    expect(history, hasLength(1));
    expect(history.single.id, '00000000-0000-4000-8000-000000000007');

    // A rejected restore must leave the ledger usable by its original owner,
    // while continuing to reject attempts to bind it to another Firebase UID.
    final reclaimedProfile =
        await database.claimSyncIdentity('firebase-user-a');
    expect(reclaimedProfile.ownerUid, 'firebase-user-a');
    await expectLater(
      database.claimSyncIdentity('firebase-user-b'),
      throwsA(isA<StateError>()),
    );
    expect(await database.select(database.syncOutbox).get(), hasLength(1));

    // Creating a fresh local backup after the rejection must still work.
    final postRejectionBackup = await database.createBackup();
    expect(postRejectionBackup.accountCount, 1);
  });

  test(
      'allows atomic local restore when the ledger is not cloud-linked',
      () async {
    await database.into(database.financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: 'account-to-replace',
            name: 'Old account',
            accountType: 'cash',
            currencyCode: 'USD',
            createdAt: 1700000000000,
          ),
        );

    await database.restoreBackup(_emptyBackup());

    expect(await database.select(database.financialAccounts).get(), isEmpty);
    expect(await database.select(database.transactions).get(), isEmpty);
  });
  test('rejects a currency-inconsistent backup before replacing local data', () async {
    await database.into(database.financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: 'preserved-account',
            name: 'Preserved',
            accountType: 'cash',
            currencyCode: 'USD',
            createdAt: 1700000000000,
          ),
        );

    final invalidBackup = LedgerBackup(
      exportedAtUtc: DateTime.utc(2026, 1, 1).toIso8601String(),
      accounts: const [
        {
          'id': '00000000-0000-4000-8000-000000000001',
          'name': 'Euro account',
          'accountType': 'cash',
          'currencyCode': 'EUR',
          'openingBalanceMinor': 0,
          'createdAt': 1700000000000,
          'isArchived': false,
        },
      ],
      categories: const [],
      transactions: const [
        {
          'id': '00000000-0000-4000-8000-000000000002',
          'type': 'expense',
          'amountMinor': 100,
          'currencyCode': 'USD',
          'category': 'General',
          'necessityType': 'not_applicable',
          'note': null,
          'occurredAt': 1700000000000,
          'createdAt': 1700000000000,
          'accountId': '00000000-0000-4000-8000-000000000001',
          'transferId': null,
          'updatedAt': null,
          'syncStatus': 'local_only',
          'isDeleted': false,
        },
      ],
      revisions: const [],
      budgets: const [],
      budgetAllocations: const [],
      currencies: const [
        {
          'code': 'USD',
          'name': 'US Dollar',
          'localizedName': 'الدولار الأمريكي',
          'symbol': r'$',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 1,
          'createdAt': 1700000000000,
        },
        {
          'code': 'EUR',
          'name': 'Euro',
          'localizedName': 'اليورو',
          'symbol': '€',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 2,
          'createdAt': 1700000000000,
        },
      ],
    );

    await expectLater(
      database.restoreBackup(invalidBackup),
      throwsA(isA<FormatException>()),
    );
    final preserved = await (database.select(database.financialAccounts)
          ..where((row) => row.id.equals('preserved-account')))
        .getSingleOrNull();
    expect(preserved?.name, 'Preserved');
    expect(await database.select(database.transactions).get(), isEmpty);
  });

}
