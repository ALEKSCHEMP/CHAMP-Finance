import 'currency.dart';

/// Represents a single currency exchange rate relative to UAH.
class CurrencyRate {
  const CurrencyRate({
    required this.currency,
    required this.rateToUah,
    this.source = 'default',
    this.updatedAt,
  });

  final ChampCurrency currency;
  final double rateToUah;
  final String source;
  final DateTime? updatedAt;

  CurrencyRate copyWith({
    ChampCurrency? currency,
    double? rateToUah,
    String? source,
    DateTime? updatedAt,
  }) {
    return CurrencyRate(
      currency: currency ?? this.currency,
      rateToUah: rateToUah ?? this.rateToUah,
      source: source ?? this.source,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'currency': currency.code,
        'rateToUah': rateToUah,
        'source': source,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory CurrencyRate.fromJson(Map<String, dynamic> json) {
    return CurrencyRate(
      currency: ChampCurrency.fromCode(json['currency'] as String?),
      rateToUah: (json['rateToUah'] as num?)?.toDouble() ?? 1.0,
      source: json['source'] as String? ?? 'default',
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}

/// Complete snapshot of rates against UAH (`UAH`, `USD`, `EUR`, `USDT`).
class CurrencyRatesSnapshot {
  const CurrencyRatesSnapshot({
    this.uah = 1.0,
    this.usd = 41.50,
    this.eur = 44.80,
    this.usdt = 41.65,
    this.source = 'НБУ / Рынок',
    this.updatedAt,
  });

  final double uah;
  final double usd;
  final double eur;
  final double usdt;
  final String source;
  final DateTime? updatedAt;

  double rateFor(ChampCurrency currency) {
    return switch (currency) {
      ChampCurrency.uah => uah,
      ChampCurrency.usd => usd,
      ChampCurrency.eur => eur,
      ChampCurrency.usdt => usdt,
    };
  }

  List<CurrencyRate> toRateList() => <CurrencyRate>[
        CurrencyRate(
          currency: ChampCurrency.uah,
          rateToUah: uah,
          source: source,
          updatedAt: updatedAt,
        ),
        CurrencyRate(
          currency: ChampCurrency.usd,
          rateToUah: usd,
          source: source,
          updatedAt: updatedAt,
        ),
        CurrencyRate(
          currency: ChampCurrency.eur,
          rateToUah: eur,
          source: source,
          updatedAt: updatedAt,
        ),
        CurrencyRate(
          currency: ChampCurrency.usdt,
          rateToUah: usdt,
          source: source,
          updatedAt: updatedAt,
        ),
      ];

  double convert(double amount, ChampCurrency from, ChampCurrency to) {
    if (from == to) return amount;
    final fromRate = rateFor(from);
    final toRate = rateFor(to);
    if (toRate == 0) return amount;
    return (amount * fromRate) / toRate;
  }

  CurrencyRatesSnapshot copyWith({
    double? uah,
    double? usd,
    double? eur,
    double? usdt,
    String? source,
    DateTime? updatedAt,
  }) {
    return CurrencyRatesSnapshot(
      uah: uah ?? this.uah,
      usd: usd ?? this.usd,
      eur: eur ?? this.eur,
      usdt: usdt ?? this.usdt,
      source: source ?? this.source,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'UAH': uah,
        'USD': usd,
        'EUR': eur,
        'USDT': usdt,
        'source': source,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory CurrencyRatesSnapshot.fromJson(Map<String, dynamic> json) {
    return CurrencyRatesSnapshot(
      uah: (json['UAH'] as num?)?.toDouble() ?? 1.0,
      usd: (json['USD'] as num?)?.toDouble() ?? 41.50,
      eur: (json['EUR'] as num?)?.toDouble() ?? 44.80,
      usdt: (json['USDT'] as num?)?.toDouble() ?? 41.65,
      source: json['source'] as String? ?? 'НБУ / Рынок',
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}
