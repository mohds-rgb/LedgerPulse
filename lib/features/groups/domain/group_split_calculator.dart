/// Exact, deterministic allocation for shared group expenses.
///
/// All values are integer minor units. No floating-point arithmetic is used.
class GroupSplitCalculator {
  GroupSplitCalculator._();

  static const int maxSafeMinor = 9007199254740991;
  static const int maxParticipants = 50;

  /// Splits an amount equally. Any remainder is assigned one minor unit at a
  /// time in stable member-ID order, so every device produces the same result.
  static Map<String, int> equal({
    required int amountMinor,
    required Iterable<String> memberIds,
  }) {
    _validateAmount(amountMinor);
    final ids = _normalizeIds(memberIds);
    if (ids.isEmpty) throw ArgumentError('At least one participant is required.');
    final base = amountMinor ~/ ids.length;
    final remainder = amountMinor % ids.length;
    return {
      for (var i = 0; i < ids.length; i++) ids[i]: base + (i < remainder ? 1 : 0),
    };
  }

  /// Splits by positive integer weights using largest remainder allocation.
  /// Ties are resolved by member ID, never by map insertion order.
  static Map<String, int> weighted({
    required int amountMinor,
    required Map<String, int> weights,
  }) {
    _validateAmount(amountMinor);
    final ids = _normalizeIds(weights.keys);
    if (ids.isEmpty) throw ArgumentError('At least one participant is required.');
    final totalWeight = ids.fold<BigInt>(
      BigInt.zero,
      (sum, id) {
        final weight = weights[id];
        if (weight == null || weight <= 0) {
          throw ArgumentError('Every participant weight must be a positive integer.');
        }
        return sum + BigInt.from(weight);
      },
    );
    final amount = BigInt.from(amountMinor);
    final allocations = <String, int>{};
    final remainders = <({String id, BigInt remainder})>[];
    var assigned = 0;
    for (final id in ids) {
      final product = amount * BigInt.from(weights[id]!);
      final quotient = product ~/ totalWeight;
      final remainder = product % totalWeight;
      final value = quotient.toInt();
      allocations[id] = value;
      assigned += value;
      remainders.add((id: id, remainder: remainder));
    }
    remainders.sort((a, b) {
      final byRemainder = b.remainder.compareTo(a.remainder);
      return byRemainder != 0 ? byRemainder : a.id.compareTo(b.id);
    });
    final unitsLeft = amountMinor - assigned;
    for (var i = 0; i < unitsLeft; i++) {
      final id = remainders[i].id;
      allocations[id] = allocations[id]! + 1;
    }
    return {for (final id in ids) id: allocations[id]!};
  }

  static void validateExact({
    required int amountMinor,
    required Map<String, int> allocations,
  }) {
    _validateAmount(amountMinor);
    if (allocations.isEmpty || allocations.length > maxParticipants) {
      throw ArgumentError('Split must contain between 1 and $maxParticipants participants.');
    }
    var total = BigInt.zero;
    for (final entry in allocations.entries) {
      if (entry.key.trim().isEmpty || entry.key != entry.key.trim() ||
          entry.key.length > 80 || entry.value < 0) {
        throw ArgumentError('Split member IDs and amounts are invalid.');
      }
      total += BigInt.from(entry.value);
    }
    if (total != BigInt.from(amountMinor)) {
      throw ArgumentError('Split allocations must equal the expense amount exactly.');
    }
  }

  static List<String> _normalizeIds(Iterable<String> memberIds) {
    final ids = memberIds.toSet().toList()..sort();
    if (ids.length != memberIds.length || ids.length > maxParticipants ||
        ids.any((id) => id.trim().isEmpty || id.length > 80)) {
      throw ArgumentError('Participant IDs must be unique, non-empty, and limited to $maxParticipants.');
    }
    return ids;
  }

  static void _validateAmount(int amountMinor) {
    if (amountMinor <= 0 || amountMinor > maxSafeMinor) {
      throw ArgumentError('Amount must be a positive safe integer in minor units.');
    }
  }
}
