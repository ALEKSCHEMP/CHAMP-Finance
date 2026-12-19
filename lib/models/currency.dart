enum ChampCurrency {
  uah('UAH', '₴'),
  usd('USD', r'$'),
  eur('EUR', '€'),
  usdt('USDT', '₮');

  const ChampCurrency(this.code, this.symbol);

  final String code;
  final String symbol;

  static ChampCurrency fromCode(String? code) {
    final normalized = (code ?? 'UAH').toUpperCase();
    return ChampCurrency.values.firstWhere(
      (c) => c.code == normalized,
      orElse: () => ChampCurrency.uah,
    );
  }
}
