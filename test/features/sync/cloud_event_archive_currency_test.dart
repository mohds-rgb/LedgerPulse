import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/sync/data/cloud_event_archive.dart';

const _deviceId = '00000000-0000-4000-8000-000000000001';
const _currencyEventId = '00000000-0000-4000-8000-000000000002';
const _rateEventId = '00000000-0000-4000-8000-000000000003';
const _rateId = '00000000-0000-4000-8000-000000000004';

CloudArchivedEvent _event({
  required String id,
  required String entityType,
  required String entityId,
  required Map<String, dynamic> payload,
  required int timestamp,
  String operation = 'upsert',
}) =>
    CloudArchivedEvent(
      documentId: id,
      uid: 'ledgerpulse-test-user',
      deviceId: _deviceId,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIds: const [],
      schemaVersion: 1,
      clientCreatedAt: timestamp,
      payload: payload,
      serverCreatedAtSeconds: timestamp,
      serverCreatedAtNanoseconds: 0,
    );

void main() {
  test('cloud archives reject delete operations for currencies and rates', () {
    final archive = CloudEventArchive(
      uid: 'ledgerpulse-test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: [
        _event(
          id: _currencyEventId,
          entityType: 'currency',
          entityId: 'CAD',
          timestamp: 10,
          operation: 'delete',
          payload: const {
            'code': 'CAD',
            'name': 'Canadian Dollar',
            'localizedName': 'الدولار الكندي',
            'symbol': r'$',
            'minorUnitScale': 2,
            'isActive': true,
            'displayOrder': 20,
            'createdAt': 1700000000000,
          },
        ),
      ],
    );
    expect(
      () => CloudEventArchive.fromJson(archive.toJson(pretty: false)),
      throwsA(isA<FormatException>()),
    );
  });

  test('cloud archives reject events that redefine built-in currencies', () {
    final archive = CloudEventArchive(
      uid: 'ledgerpulse-test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: [
        _event(
          id: _currencyEventId,
          entityType: 'currency',
          entityId: 'USD',
          timestamp: 10,
          payload: const {
            'code': 'USD',
            'name': 'US Dollar',
            'localizedName': 'الدولار الأمريكي',
            'symbol': r'$',
            'minorUnitScale': 2,
            'isActive': true,
            'displayOrder': 1,
            'createdAt': 1700000000000,
          },
        ),
      ],
    );
    expect(
      () => CloudEventArchive.fromJson(archive.toJson(pretty: false)),
      throwsA(isA<FormatException>()),
    );
  });

  test('cloud archives reject payload identities that differ from event IDs',
      () {
    final archive = CloudEventArchive(
      uid: 'ledgerpulse-test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: [
        _event(
          id: _currencyEventId,
          entityType: 'currency',
          entityId: 'CAD',
          timestamp: 10,
          payload: const {
            'code': 'USD',
            'name': 'US Dollar',
            'localizedName': 'الدولار الأمريكي',
            'symbol': r'$',
            'minorUnitScale': 2,
            'isActive': true,
            'displayOrder': 1,
            'createdAt': 1700000000000,
          },
        ),
      ],
    );
    expect(
      () => CloudEventArchive.fromJson(archive.toJson(pretty: false)),
      throwsA(isA<FormatException>()),
    );
  });

  test('cloud archives accept and preserve currency metadata before rates', () {
    final archive = CloudEventArchive(
      uid: 'ledgerpulse-test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: [
        _event(
          id: _currencyEventId,
          entityType: 'currency',
          entityId: 'CAD',
          timestamp: 10,
          payload: const {
            'code': 'CAD',
            'name': 'Canadian Dollar',
            'localizedName': 'الدولار الكندي',
            'symbol': r'$',
            'minorUnitScale': 2,
            'isActive': true,
            'displayOrder': 20,
            'createdAt': 1700000000000,
          },
        ),
        _event(
          id: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          timestamp: 11,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'CAD',
            'quoteCurrencyCode': 'USD',
            'numerator': 3,
            'denominator': 2,
            'source': 'User supplied',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
      ],
    );

    final restored = CloudEventArchive.fromJson(archive.toJson(pretty: false));
    expect(
      restored.events.map((event) => event.entityType).toList(),
      ['currency', 'exchange_rate'],
    );
    expect(restored.events.first.entityId, 'CAD');
    expect(restored.events.last.entityId, _rateId);
  });
}
