/// Exact rational exchange-rate arithmetic. A rate means:
/// 1 whole [base] currency = numerator / denominator whole [quote] currency.
/// Results are rounded half-up to the nearest target minor unit.
class ExchangeRateMath {
  const ExchangeRateMath._();

  static int convertMinor({
    required int amountMinor,
    required int baseScale,
    required int quoteScale,
    required int numerator,
    required int denominator,
  }) {
    if (amountMinor < 0 || baseScale < 0 || baseScale > 6 ||
        quoteScale < 0 || quoteScale > 6 || numerator <= 0 || denominator <= 0) {
      throw ArgumentError('Invalid amount, currency precision, or exchange rate.');
    }
    final baseFactor = BigInt.from(10).pow(baseScale);
    final quoteFactor = BigInt.from(10).pow(quoteScale);
    final scaledNumerator = BigInt.from(amountMinor) *
        BigInt.from(numerator) * quoteFactor;
    final scaledDenominator = BigInt.from(denominator) * baseFactor;
    final rounded = (scaledNumerator * BigInt.from(2) + scaledDenominator) ~/
        (scaledDenominator * BigInt.from(2));
    if (rounded > BigInt.from(0x7FFFFFFFFFFFFFFF)) {
      throw RangeError('Converted amount exceeds the supported integer range.');
    }
    return rounded.toInt();
  }
}
