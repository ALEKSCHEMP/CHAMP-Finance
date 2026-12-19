import '../../models/currency.dart';

class MoneyFormatter {
  const MoneyFormatter._();

  /// Formats [amount] with Russian/Ukrainian space-separated thousands and 2 decimals,
  /// matching `toLocaleString('ru-RU')` from the HTML prototype.
  static String format(
    double amount,
    ChampCurrency currency, {
    bool showSymbol = true,
  }) {
    final isNegative = amount < 0;
    final absVal = amount.abs();
    final fixed = absVal.toStringAsFixed(2);
    final parts = fixed.split('.');
    final intPart = parts[0];
    final decPart = parts[1];

    final buffer = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final remaining = intPart.length - i;
      buffer.write(intPart[i]);
      if (remaining > 1 && remaining % 3 == 1) {
        buffer.write('\u00A0');
      }
    }

    final formatted = '${isNegative ? '-' : ''}$buffer,$decPart';
    return showSymbol ? '$formatted ${currency.symbol}' : formatted;
  }

  /// Formats [DateTime] as `YYYY-MM-DD`.
  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
