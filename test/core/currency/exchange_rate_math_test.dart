import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/currency/exchange_rate_math.dart';

void main() {
  group('ExchangeRateMath', () {
    test('converts across different minor-unit scales exactly', () {
      expect(ExchangeRateMath.convertMinor(
        amountMinor: 10000,
        baseScale: 2,
        quoteScale: 0,
        numerator: 15000,
        denominator: 1,
      ), 1500000);
    });

    test('rounds half-up to the nearest target minor unit', () {
      expect(ExchangeRateMath.convertMinor(
        amountMinor: 1,
        baseScale: 2,
        quoteScale: 2,
        numerator: 1,
        denominator: 2,
      ), 1);
    });

    test('converts a source amount into a different currency with exact scale factors', () {
      // 12.34 units at 3/2 = 18.51 units; target scale is 3.
      expect(ExchangeRateMath.convertMinor(
        amountMinor: 1234,
        baseScale: 2,
        quoteScale: 3,
        numerator: 3,
        denominator: 2,
      ), 18510);
    });

    test('rejects invalid rates and precision', () {
      expect(() => ExchangeRateMath.convertMinor(
        amountMinor: 100,
        baseScale: 2,
        quoteScale: 2,
        numerator: 0,
        denominator: 1,
      ), throwsArgumentError);
    });
  });
}
