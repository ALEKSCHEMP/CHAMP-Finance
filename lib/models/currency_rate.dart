import 'currency.dart';

/// Отдельная запись курса валюты относительно гривны (UAH).
class CurrencyRate {
  const CurrencyRate({
    required this.currency,
    required this.rateToUah,
    this.buyRateToUah,
    this.sellRateToUah,
    this.source = 'default',
    this.updatedAt,
  });

  final ChampCurrency currency;
  final double rateToUah;
  final double? buyRateToUah;
  final double? sellRateToUah;
  final String source;
  final DateTime? updatedAt;

  CurrencyRate copyWith({
    ChampCurrency? currency,
    double? rateToUah,
    double? buyRateToUah,
    double? sellRateToUah,
    String? source,
    DateTime? updatedAt,
  }) {
    return CurrencyRate(
      currency: currency ?? this.currency,
      rateToUah: rateToUah ?? this.rateToUah,
      buyRateToUah: buyRateToUah ?? this.buyRateToUah,
      sellRateToUah: sellRateToUah ?? this.sellRateToUah,
      source: source ?? this.source,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'currency': currency.code,
        'rateToUah': rateToUah,
        if (buyRateToUah != null) 'buyRateToUah': buyRateToUah,
        if (sellRateToUah != null) 'sellRateToUah': sellRateToUah,
        'source': source,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory CurrencyRate.fromJson(Map<String, dynamic> json) {
    return CurrencyRate(
      currency: ChampCurrency.fromCode(json['currency'] as String?),
      rateToUah: (json['rateToUah'] as num?)?.toDouble() ?? 1.0,
      buyRateToUah: (json['buyRateToUah'] as num?)?.toDouble(),
      sellRateToUah: (json['sellRateToUah'] as num?)?.toDouble(),
      source: json['source'] as String? ?? 'default',
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}

/// Полный снимок курсов валют к UAH (`UAH`, `USD`, `EUR`, `USDT`)
/// с деталями котировок Monobank (покупка/продажа), официальными курсами НБУ
/// и флагом работы из офлайн-кэша.
class CurrencyRatesSnapshot {
  const CurrencyRatesSnapshot({
    this.uah = 1.0,
    this.usd = 41.50,
    this.eur = 44.80,
    this.usdt = 41.65,
    this.usdBuy,
    this.usdSell,
    this.eurBuy,
    this.eurSell,
    this.nbuUsd,
    this.nbuEur,
    this.source = 'НБУ / Рынок',
    this.isOfflineCache = false,
    this.updatedAt,
  });

  final double uah;
  final double usd;
  final double eur;
  final double usdt;

  /// Банковские курсы Monobank (покупка / продажа) для USD и EUR к UAH.
  final double? usdBuy;
  final double? usdSell;
  final double? eurBuy;
  final double? eurSell;

  /// Официальные курсы НБУ для USD и EUR к UAH.
  final double? nbuUsd;
  final double? nbuEur;

  /// Текстовая метка источника (например: `Monobank / НБУ`, `НБУ`, `Ручная настройка`).
  final String source;

  /// Признак того, что текущие курсы загружены из локального офлайн-кэша
  /// (при отсутствии сети, ошибке API или ответе HTTP 429).
  final bool isOfflineCache;

  /// Время последнего успешного обновления курсов.
  final DateTime? updatedAt;

  double rateFor(ChampCurrency currency) {
    return switch (currency) {
      ChampCurrency.uah => uah,
      ChampCurrency.usd => usd,
      ChampCurrency.eur => eur,
      ChampCurrency.usdt => usdt,
    };
  }

  /// Форматированное время обновления в формате `HH:mm` или `null`, если время не задано.
  String? get formattedUpdatedTime {
    final dt = updatedAt;
    if (dt == null) return null;
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// Компактная строка статуса для шапки и карточки Net Worth.
  String get statusBadgeText {
    final time = formattedUpdatedTime;
    if (isOfflineCache) {
      return time != null ? 'Офлайн-кэш • $time' : 'Офлайн-кэш';
    }
    return time != null ? '$source • $time' : source;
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
          buyRateToUah: usdBuy,
          sellRateToUah: usdSell,
          source: source,
          updatedAt: updatedAt,
        ),
        CurrencyRate(
          currency: ChampCurrency.eur,
          rateToUah: eur,
          buyRateToUah: eurBuy,
          sellRateToUah: eurSell,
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
    double? usdBuy,
    double? usdSell,
    double? eurBuy,
    double? eurSell,
    double? nbuUsd,
    double? nbuEur,
    String? source,
    bool? isOfflineCache,
    DateTime? updatedAt,
  }) {
    return CurrencyRatesSnapshot(
      uah: uah ?? this.uah,
      usd: usd ?? this.usd,
      eur: eur ?? this.eur,
      usdt: usdt ?? this.usdt,
      usdBuy: usdBuy ?? this.usdBuy,
      usdSell: usdSell ?? this.usdSell,
      eurBuy: eurBuy ?? this.eurBuy,
      eurSell: eurSell ?? this.eurSell,
      nbuUsd: nbuUsd ?? this.nbuUsd,
      nbuEur: nbuEur ?? this.nbuEur,
      source: source ?? this.source,
      isOfflineCache: isOfflineCache ?? this.isOfflineCache,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'UAH': uah,
        'USD': usd,
        'EUR': eur,
        'USDT': usdt,
        if (usdBuy != null) 'usdBuy': usdBuy,
        if (usdSell != null) 'usdSell': usdSell,
        if (eurBuy != null) 'eurBuy': eurBuy,
        if (eurSell != null) 'eurSell': eurSell,
        if (nbuUsd != null) 'nbuUsd': nbuUsd,
        if (nbuEur != null) 'nbuEur': nbuEur,
        'source': source,
        'isOfflineCache': isOfflineCache,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory CurrencyRatesSnapshot.fromJson(Map<String, dynamic> json) {
    return CurrencyRatesSnapshot(
      uah: (json['UAH'] as num?)?.toDouble() ?? 1.0,
      usd: (json['USD'] as num?)?.toDouble() ?? 41.50,
      eur: (json['EUR'] as num?)?.toDouble() ?? 44.80,
      usdt: (json['USDT'] as num?)?.toDouble() ?? 41.65,
      usdBuy: (json['usdBuy'] as num?)?.toDouble(),
      usdSell: (json['usdSell'] as num?)?.toDouble(),
      eurBuy: (json['eurBuy'] as num?)?.toDouble(),
      eurSell: (json['eurSell'] as num?)?.toDouble(),
      nbuUsd: (json['nbuUsd'] as num?)?.toDouble(),
      nbuEur: (json['nbuEur'] as num?)?.toDouble(),
      source: json['source'] as String? ?? 'НБУ / Рынок',
      isOfflineCache: json['isOfflineCache'] as bool? ?? false,
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}
