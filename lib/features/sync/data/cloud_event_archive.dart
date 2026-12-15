import 'dart:collection';
import 'dart:convert';

/// Portable, owner-bound export of the immutable Firestore event stream.
///
/// This is intentionally distinct from LedgerBackup: it contains cloud event
/// envelopes and causal parent IDs, not a materialized local database snapshot.
class CloudEventArchive {
  CloudEventArchive({
    required this.uid,
    required this.exportedAtUtc,
    required this.events,
  });

  static const String formatName = 'ledgerpulse.cloud-event-archive';
  static const int currentFormatVersion = 1;
  static const int maxEvents = 5000;
  static const int maxEventBytes = 900 * 1024;
  static const int maxArchiveBytes = 50 * 1024 * 1024;

  final String uid;
  final String exportedAtUtc;
  final List<CloudArchivedEvent> events;

  int get eventCount => events.length;

  /// Conservative nominal upper estimate for Firestore cloud restore reads.
  /// Preflight reads up to N existing documents, each missing event incurs one
  /// create-only transaction read (up to N), and postflight reads up to N+1
  /// documents to detect an unexpected concurrent append. Both queries are
  /// bounded by archive size plus one sentinel; the additional allowance is
  /// deliberately conservative. A fully-present archive normally costs
  /// about 2N. Transaction retries and concurrent activity can increase usage.
  int get estimatedRestoreReads => eventCount * 3 + 2;

  /// At most one create per archive event; already-present events are skipped.
  int get estimatedRestoreWrites => eventCount;

  /// Export reads one latest-event marker plus the event pages. A boundary
  /// probe may add one more read when the 5,000-event cap is reached.
  int get estimatedExportReadsUpperBound => eventCount + 2;

  String toJson({bool pretty = true}) {
    final value = <String, dynamic>{
      'format': formatName,
      'formatVersion': currentFormatVersion,
      'uid': uid,
      'exportedAtUtc': exportedAtUtc,
      'eventCount': events.length,
      'events': events.map((event) => event.toMap()).toList(growable: false),
    };
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(value)
        : jsonEncode(value);
  }

  factory CloudEventArchive.fromJson(String source) {
    if (utf8.encode(source).length > maxArchiveBytes) {
      throw const FormatException('Cloud archive exceeds the safe 50 MiB size limit.');
    }
    late final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      rethrow;
    }
    if (decoded is! Map) {
      throw const FormatException('Cloud archive root must be a JSON object.');
    }
    final root = _stringMap(decoded, 'archive');
    if (root['format'] != formatName ||
        root['formatVersion'] != currentFormatVersion) {
      throw const FormatException('Unsupported LedgerPulse cloud archive format.');
    }
    final uid = _requiredString(root, 'uid', 128);
    final exportedAtUtc = _requiredString(root, 'exportedAtUtc', 40);
    try {
      DateTime.parse(exportedAtUtc);
    } on FormatException {
      throw const FormatException('Cloud archive timestamp is invalid.');
    }
    final declaredCount = _requiredInt(root, 'eventCount');
    final rawEvents = root['events'];
    if (rawEvents is! List || rawEvents.length != declaredCount) {
      throw const FormatException('Cloud archive event count does not match its contents.');
    }
    if (rawEvents.length > maxEvents) {
      throw const FormatException(
        'This archive exceeds the safe 5,000-event restore limit.',
      );
    }

    final events = <CloudArchivedEvent>[];
    final ids = <String>{};
    for (final rawEvent in rawEvents) {
      if (rawEvent is! Map) {
        throw const FormatException('A cloud archive event is not an object.');
      }
      final event = CloudArchivedEvent.fromMap(_stringMap(rawEvent, 'event'), uid);
      if (!ids.add(event.documentId)) {
        throw const FormatException('Cloud archive contains a duplicate event ID.');
      }
      if (utf8.encode(jsonEncode(event.toFirestorePreview())).length > maxEventBytes) {
        throw const FormatException('A cloud archive event exceeds the safe document size.');
      }
      events.add(event);
    }

    final sortedEvents = _topologicalRestoreOrder(events);
    return CloudEventArchive(
      uid: uid,
      exportedAtUtc: exportedAtUtc,
      events: sortedEvents,
    );
  }

  static List<CloudArchivedEvent> _topologicalRestoreOrder(
    List<CloudArchivedEvent> events,
  ) {
    final byId = <String, CloudArchivedEvent>{
      for (final event in events) event.documentId: event,
    };
    final indegree = <String, int>{for (final event in events) event.documentId: 0};
    final children = <String, List<String>>{};

    for (final event in events) {
      for (final parentId in event.baseEventIds) {
        final parent = byId[parentId];
        if (parent == null) {
          throw const FormatException(
            'Cloud archive is incomplete: an event references a missing parent event.',
          );
        }
        if (parent.entityType != event.entityType || parent.entityId != event.entityId) {
          throw const FormatException(
            'Cloud archive contains a causal parent from a different entity.',
          );
        }
        indegree[event.documentId] = indegree[event.documentId]! + 1;
        children.putIfAbsent(parentId, () => <String>[]).add(event.documentId);
      }
    }

    int compare(String leftId, String rightId) {
      final left = byId[leftId]!;
      final right = byId[rightId]!;
      final seconds = left.serverCreatedAtSeconds.compareTo(right.serverCreatedAtSeconds);
      if (seconds != 0) return seconds;
      final nanos = left.serverCreatedAtNanoseconds.compareTo(right.serverCreatedAtNanoseconds);
      if (nanos != 0) return nanos;
      return left.documentId.compareTo(right.documentId);
    }

    final ready = SplayTreeSet<String>(compare)
      ..addAll([
        for (final entry in indegree.entries)
          if (entry.value == 0) entry.key,
      ]);
    final ordered = <CloudArchivedEvent>[];

    while (ready.isNotEmpty) {
      final current = ready.first;
      ready.remove(current);
      ordered.add(byId[current]!);
      for (final childId in children[current] ?? const <String>[]) {
        final next = indegree[childId]! - 1;
        indegree[childId] = next;
        if (next == 0) ready.add(childId);
      }
    }

    if (ordered.length != events.length) {
      throw const FormatException('Cloud archive contains a causal event cycle.');
    }
    return ordered;
  }
}

class CloudArchivedEvent {
  CloudArchivedEvent({
    required this.documentId,
    required this.uid,
    required this.deviceId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.baseEventIds,
    required this.schemaVersion,
    required this.clientCreatedAt,
    required this.payload,
    required this.serverCreatedAtSeconds,
    required this.serverCreatedAtNanoseconds,
  });

  static const Set<String> allowedEntityTypes = {
    'account',
    'category',
    'budget',
    'budget_allocation',
    'transaction',
    'transfer',
    'transaction_revision',
    'currency',
    'exchange_rate',
  };

  final String documentId;
  final String uid;
  final String deviceId;
  final String entityType;
  final String entityId;
  final String operation;
  final List<String> baseEventIds;
  final int schemaVersion;
  final int clientCreatedAt;
  final Map<String, dynamic> payload;
  final int serverCreatedAtSeconds;
  final int serverCreatedAtNanoseconds;

  factory CloudArchivedEvent.fromMap(Map<String, dynamic> map, String archiveUid) {
    final documentId = _requiredString(map, 'documentId', 36);
    final data = map['data'];
    if (data is! Map) {
      throw const FormatException('Cloud archive event data is missing.');
    }
    final envelope = _stringMap(data, 'event data');
    const allowedFields = {
      'eventId', 'uid', 'deviceId', 'entityType', 'entityId', 'operation',
      'baseEventIds', 'schemaVersion', 'clientCreatedAt', 'payload', 'serverCreatedAt',
    };
    const requiredFields = {
      'eventId', 'uid', 'deviceId', 'entityType', 'entityId', 'operation',
      'schemaVersion', 'clientCreatedAt', 'payload', 'serverCreatedAt',
    };
    if (!allowedFields.containsAll(envelope.keys) ||
        !envelope.keys.toSet().containsAll(requiredFields)) {
      throw const FormatException('Cloud archive event contains an unsupported envelope.');
    }
    final uid = _requiredString(envelope, 'uid', 128);
    final eventId = _requiredString(envelope, 'eventId', 36);
    final deviceId = _requiredString(envelope, 'deviceId', 36);
    final entityType = _requiredString(envelope, 'entityType', 40);
    final entityId = _requiredString(envelope, 'entityId', 80);
    final operation = _requiredString(envelope, 'operation', 16);
    final schemaVersion = _requiredInt(envelope, 'schemaVersion');
    final clientCreatedAt = _requiredInt(envelope, 'clientCreatedAt');
    final rawParents = envelope['baseEventIds'] ?? const <dynamic>[];
    if (rawParents is! List || rawParents.length > 8) {
      throw const FormatException('Cloud archive event has invalid causal parents.');
    }
    final parents = <String>[];
    for (final rawParent in rawParents) {
      if (rawParent is! String || !_isUuidV4(rawParent) || parents.contains(rawParent)) {
        throw const FormatException('Cloud archive event has an invalid parent event ID.');
      }
      parents.add(rawParent);
    }
    final rawPayload = envelope['payload'];
    if (rawPayload is! Map) {
      throw const FormatException('Cloud archive event payload is invalid.');
    }
    final timestamp = envelope['serverCreatedAt'];
    if (timestamp is! Map) {
      throw const FormatException('Cloud archive event timestamp is invalid.');
    }
    final seconds = _requiredInt(timestamp, 'seconds');
    final nanoseconds = _requiredInt(timestamp, 'nanoseconds');

    if (!_isUuidV4(documentId) || !_isUuidV4(eventId) ||
        documentId != eventId || uid != archiveUid || !_isUuidV4(deviceId) ||
        parents.contains(eventId) ||
        entityId.isEmpty ||
        !allowedEntityTypes.contains(entityType) ||
        (entityType == 'currency' && !RegExp(r'^[A-Z]{3}
        seconds < 0 || nanoseconds < 0 || nanoseconds >= 1000000000) {
      throw const FormatException('Cloud archive event envelope failed validation.');
    }

    return CloudArchivedEvent(
      documentId: documentId,
      uid: uid,
      deviceId: deviceId,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIds: parents,
      schemaVersion: schemaVersion,
      clientCreatedAt: clientCreatedAt,
      payload: _stringMap(rawPayload, 'payload'),
      serverCreatedAtSeconds: seconds,
      serverCreatedAtNanoseconds: nanoseconds,
    );
  }

  Map<String, dynamic> toFirestorePreview() => {
        ..._envelopeWithoutServerTime(),
        'serverCreatedAt': {
          'seconds': serverCreatedAtSeconds,
          'nanoseconds': serverCreatedAtNanoseconds,
        },
      };

  Map<String, dynamic> toFirestoreData(Object serverTimestamp) => {
        ..._envelopeWithoutServerTime(),
        'serverCreatedAt': serverTimestamp,
      };

  Map<String, dynamic> _envelopeWithoutServerTime() => {
        'eventId': documentId,
        'uid': uid,
        'deviceId': deviceId,
        'entityType': entityType,
        'entityId': entityId,
        'operation': operation,
        'baseEventIds': baseEventIds,
        'schemaVersion': schemaVersion,
        'clientCreatedAt': clientCreatedAt,
        'payload': payload,
      };

  Map<String, dynamic> toMap() => {
        'documentId': documentId,
        'data': toFirestorePreview(),
      };

  Map<String, dynamic> comparisonMap() => _envelopeWithoutServerTime();
}

Map<String, dynamic> _stringMap(Map raw, String label) {
  final result = <String, dynamic>{};
  for (final entry in raw.entries) {
    if (entry.key is! String) {
      throw FormatException('$label contains a non-string key.');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _requiredString(Map<String, dynamic> map, String key, int maxLength) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Cloud archive field "$key" is invalid.');
  }
  return value;
}

int _requiredInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < -0x7FFFFFFFFFFFFFFF - 1 || value > 0x7FFFFFFFFFFFFFFF) {
    throw FormatException('Cloud archive field "$key" is invalid.');
  }
  return value;
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);
).hasMatch(entityId)) ||
        (entityType == 'exchange_rate' && !_isUuidV4(entityId)) ||
        !{'upsert', 'delete'}.contains(operation) ||
        ((entityType == 'currency' || entityType == 'exchange_rate') &&
            operation != 'upsert') ||
        schemaVersion != 1 ||
        seconds < 0 || nanoseconds < 0 || nanoseconds >= 1000000000) {
      throw const FormatException('Cloud archive event envelope failed validation.');
    }

    return CloudArchivedEvent(
      documentId: documentId,
      uid: uid,
      deviceId: deviceId,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      baseEventIds: parents,
      schemaVersion: schemaVersion,
      clientCreatedAt: clientCreatedAt,
      payload: _stringMap(rawPayload, 'payload'),
      serverCreatedAtSeconds: seconds,
      serverCreatedAtNanoseconds: nanoseconds,
    );
  }

  Map<String, dynamic> toFirestorePreview() => {
        ..._envelopeWithoutServerTime(),
        'serverCreatedAt': {
          'seconds': serverCreatedAtSeconds,
          'nanoseconds': serverCreatedAtNanoseconds,
        },
      };

  Map<String, dynamic> toFirestoreData(Object serverTimestamp) => {
        ..._envelopeWithoutServerTime(),
        'serverCreatedAt': serverTimestamp,
      };

  Map<String, dynamic> _envelopeWithoutServerTime() => {
        'eventId': documentId,
        'uid': uid,
        'deviceId': deviceId,
        'entityType': entityType,
        'entityId': entityId,
        'operation': operation,
        'baseEventIds': baseEventIds,
        'schemaVersion': schemaVersion,
        'clientCreatedAt': clientCreatedAt,
        'payload': payload,
      };

  Map<String, dynamic> toMap() => {
        'documentId': documentId,
        'data': toFirestorePreview(),
      };

  Map<String, dynamic> comparisonMap() => _envelopeWithoutServerTime();
}

Map<String, dynamic> _stringMap(Map raw, String label) {
  final result = <String, dynamic>{};
  for (final entry in raw.entries) {
    if (entry.key is! String) {
      throw FormatException('$label contains a non-string key.');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _requiredString(Map<String, dynamic> map, String key, int maxLength) {
  final value = map[key];
  if (value is! String || value.isEmpty || value.length > maxLength) {
    throw FormatException('Cloud archive field "$key" is invalid.');
  }
  return value;
}

int _requiredInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < -0x7FFFFFFFFFFFFFFF - 1 || value > 0x7FFFFFFFFFFFFFFF) {
    throw FormatException('Cloud archive field "$key" is invalid.');
  }
  return value;
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);
