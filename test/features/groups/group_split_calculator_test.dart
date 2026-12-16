import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/groups/domain/group_split_calculator.dart';

void main() {
  group('GroupSplitCalculator.equal', () {
    test('allocates every minor unit and resolves remainder deterministically', () {
      final split = GroupSplitCalculator.equal(
        amountMinor: 100,
        memberIds: ['member-c', 'member-a', 'member-b'],
      );
      expect(split, {'member-a': 34, 'member-b': 33, 'member-c': 33});
      expect(split.values.reduce((a, b) => a + b), 100);
    });

    test('does not use floating point for large safe integer amounts', () {
      final amount = GroupSplitCalculator.maxSafeMinor;
      final split = GroupSplitCalculator.equal(
        amountMinor: amount,
        memberIds: ['a', 'b', 'c'],
      );
      expect(split.values.fold<int>(0, (sum, value) => sum + value), amount);
    });

    test('rejects duplicate participant identifiers', () {
      expect(
        () => GroupSplitCalculator.equal(amountMinor: 10, memberIds: ['a', 'a']),
        throwsArgumentError,
      );
    });
  });

  group('GroupSplitCalculator.weighted', () {
    test('uses largest remainder and remains deterministic', () {
      final split = GroupSplitCalculator.weighted(
        amountMinor: 10,
        weights: {'b': 1, 'a': 2},
      );
      expect(split, {'a': 7, 'b': 3});
      expect(split.values.reduce((a, b) => a + b), 10);
    });

    test('rejects non-positive weights', () {
      expect(
        () => GroupSplitCalculator.weighted(
          amountMinor: 10,
          weights: {'a': 1, 'b': 0},
        ),
        throwsArgumentError,
      );
    });
  });

  test('exact allocation validation rejects any mismatch', () {
    expect(
      () => GroupSplitCalculator.validateExact(
        amountMinor: 100,
        allocations: {'a': 40, 'b': 59},
      ),
      throwsArgumentError,
    );
    expect(
      () => GroupSplitCalculator.validateExact(
        amountMinor: 100,
        allocations: {'a': 40, 'b': 60},
      ),
      returnsNormally,
    );
  });

  test('exact allocation validation rejects oversized or non-canonical member IDs', () {
    expect(
      () => GroupSplitCalculator.validateExact(
        amountMinor: 10,
        allocations: {List<String>.filled(81, 'a').join(): 10},
      ),
      throwsArgumentError,
    );
    expect(
      () => GroupSplitCalculator.validateExact(
        amountMinor: 10,
        allocations: {' member-a': 10},
      ),
      throwsArgumentError,
    );
  });

  test('exact allocation validation rejects more than the group member limit', () {
    final allocations = {
      for (var i = 0; i < GroupSplitCalculator.maxParticipants + 1; i++)
        'member-$i': i == 0 ? 10 : 0,
    };
    expect(
      () => GroupSplitCalculator.validateExact(
        amountMinor: 10,
        allocations: allocations,
      ),
      throwsArgumentError,
    );
  });
}
