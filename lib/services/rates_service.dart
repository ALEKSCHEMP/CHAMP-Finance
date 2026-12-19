import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/currency.dart';
import '../models/currency_rate.dart';
import 'storage_service.dart';

/// Разобранные официальные курсы НБУ (USD и EUR к UAH).
class NbuParsedRates {
  const NbuParsedRates({this.usd, this.eur});

  final double? usd;
  final double? eur;

  bool get hasAny => usd != null || eur != null;
}

/// Разобранные банковские котировки Monobank (покупка/продажа USD/UAH и EUR/UAH).
class MonobankParsedRates {
  const MonobankParsedRates({
    this.usdBuy,
    this.usdSell,
    this.eurBuy,
    this.eurSell,
  });

  final double? usdBuy;
  final double? usdSell;
  final double? eurBuy;
  final double? eurSell;

  bool get hasAny =>
      usdBuy != null || usdSell != null || eurBuy != null || eurSell != null;
}

/// Результат обновления курсов валют с флагами источника, троттлинга и офлайн-кэша.
class RatesFetchResult {
  const RatesFetchResult({
    required this.snapshot,
    required this.didUpdateFromNetwork,
    required this.usedOfflineCache,
    required this.monobankThrottled,
    required this.monobankRateLimited,
    required this.statusMessage,
  });

  final CurrencyRatesSnapshot snapshot;
  final bool didUpdateFromNetwork;
  final bool usedOfflineCache;
  final bool monobankThrottled;
  final bool monobankRateLimited;
  final String statusMessage;
}

/// Сервис курсов валют CHAMP Finance.
///
/// Объединяет живые курсы:
/// - НБУ (`bank.gov.ua`): официальные курсы USD и EUR к UAH;
/// - Monobank (`api.monobank.ua`): коммерческие курсы покупки/продажи USD (840 -> 980) и EUR (978 -> 980)
///   с жестким троттлингом не чаще 1 раза в 5 минут;
/// - WhiteBIT (`whitebit.com/api/v4/public/ticker`): рыночный курс USDT/UAH
///   с резервной привязкой к коммерческому курсу USD.
///
/// При потере сети или HTTP 429 безопасно возвращает последний успешный офлайн-кэш из StorageService.
class RatesService {
  RatesService({
    http.Client? httpClient,
    StorageService? storageService,
    DateTime Function()? nowProvider,
  })  : _client = httpClient ?? http.Client(),
        _storage = storageService,
        _now = nowProvider ?? DateTime.now;

  final http.Client _client;
  final StorageService? _storage;
  final DateTime Function() _now;

  /// Время последнего запроса к Monobank API в памяти (дополняет SharedPreferences).
  DateTime? _lastMonobankRequestAt;

  /// Жесткий лимит частоты обращений к публичному API Monobank (5 минут).
  static const Duration monobankThrottleDuration = Duration(minutes: 5);

  static final Uri nbuApiUri = Uri(
    scheme: 'https',
    host: 'bank.gov.ua',
    path: '/NBUStatService/v1/statdirectory/exchange',
    queryParameters: <String, String>{'json': ''},
  );

  static final Uri monobankApiUri = Uri(
    scheme: 'https',
    host: 'api.monobank.ua',
    path: '/bank/currency',
  );

  static final Uri whiteBitTickerUri = Uri(
    scheme: 'https',
    host: 'whitebit.com',
    path: '/api/v4/public/ticker',
  );

  /// Базовые резервные курсы (UAH = 1.00), если кэш еще пуст и сети нет.
  static const CurrencyRatesSnapshot defaultRates = CurrencyRatesSnapshot(
    uah: 1.0,
    usd: 41.50,
    eur: 44.80,
    usdt: 41.65,
    source: 'НБУ / Рынок',
  );

  double convert({
    required double amount,
    required ChampCurrency from,
    required ChampCurrency to,
    CurrencyRatesSnapshot rates = defaultRates,
  }) {
    return rates.convert(amount, from, to);
  }

  /// Проверяет, истек ли 5-минутный интервал троттлинга для Monobank API.
  bool canQueryMonobank() {
    final last = _resolveLastMonobankFetchAt();
    if (last == null) return true;
    return _now().toUtc().difference(last.toUtc()) >= monobankThrottleDuration;
  }

  /// Возвращает оставшееся время до следующего разрешенного запроса к Monobank API.
  Duration remainingMonobankThrottle() {
    final last = _resolveLastMonobankFetchAt();
    if (last == null) return Duration.zero;
    final elapsed = _now().toUtc().difference(last.toUtc());
    if (elapsed >= monobankThrottleDuration) return Duration.zero;
    return monobankThrottleDuration - elapsed;
  }

  DateTime? _resolveLastMonobankFetchAt() {
    final stored = _storage?.loadLastMonobankFetchAt();
    if (_lastMonobankRequestAt == null) return stored;
    if (stored == null) return _lastMonobankRequestAt;
    return _lastMonobankRequestAt!.isAfter(stored)
        ? _lastMonobankRequestAt
        : stored;
  }

  Future<void> _recordMonobankAttempt() async {
    final ts = _now().toUtc();
    _lastMonobankRequestAt = ts;
    await _storage?.saveLastMonobankFetchAt(ts);
  }

  /// Парсит JSON-ответ API НБУ (`cc == 'USD' | 'EUR'`, поле `rate`).
  static NbuParsedRates parseNbuResponse(String body) {
    final payload = jsonDecode(body);
    if (payload is! List) return const NbuParsedRates();

    double? usd;
    double? eur;
    for (final item in payload) {
      if (item is! Map<String, dynamic>) continue;
      final cc = (item['cc'] as String?)?.toUpperCase();
      final rate = (item['rate'] as num?)?.toDouble();
      if (rate == null || rate <= 0) continue;
      if (cc == 'USD') usd = _round2(rate);
      if (cc == 'EUR') eur = _round2(rate);
    }
    return NbuParsedRates(usd: usd, eur: eur);
  }

  /// Парсит JSON-ответ Monobank API для пар USD/UAH (840 -> 980) и EUR/UAH (978 -> 980).
  static MonobankParsedRates parseMonobankResponse(String body) {
    final payload = jsonDecode(body);
    if (payload is! List) return const MonobankParsedRates();

    double? usdBuy;
    double? usdSell;
    double? eurBuy;
    double? eurSell;

    for (final item in payload) {
      if (item is! Map<String, dynamic>) continue;
      final codeA = (item['currencyCodeA'] as num?)?.toInt();
      final codeB = (item['currencyCodeB'] as num?)?.toInt();
      if (codeB != 980) continue;

      final buy = (item['rateBuy'] as num?)?.toDouble();
      final sell = (item['rateSell'] as num?)?.toDouble();
      final cross = (item['rateCross'] as num?)?.toDouble();

      if (codeA == 840) {
        if (buy != null && buy > 0) usdBuy = _round2(buy);
        if (sell != null && sell > 0) {
          usdSell = _round2(sell);
        } else if (cross != null && cross > 0) {
          usdSell = _round2(cross);
        }
      } else if (codeA == 978) {
        if (buy != null && buy > 0) eurBuy = _round2(buy);
        if (sell != null && sell > 0) {
          eurSell = _round2(sell);
        } else if (cross != null && cross > 0) {
          eurSell = _round2(cross);
        }
      }
    }

    return MonobankParsedRates(
      usdBuy: usdBuy,
      usdSell: usdSell,
      eurBuy: eurBuy,
      eurSell: eurSell,
    );
  }

  /// Парсит курс пары `USDT_UAH` из публичного тикера WhiteBIT API v4.
  static double? parseWhiteBitUsdtResponse(String body) {
    final payload = jsonDecode(body);
    if (payload is! Map<String, dynamic>) return null;
    final pair = payload['USDT_UAH'];
    if (pair is! Map<String, dynamic>) return null;

    final rawLast = pair['last_price'];
    final parsed = rawLast is num
        ? rawLast.toDouble()
        : double.tryParse(rawLast?.toString() ?? '');
    if (parsed == null || parsed <= 0) return null;
    return _round2(parsed);
  }

  /// Симуляция рыночного колебания для ручного тестирования в модальном окне.
  CurrencyRatesSnapshot simulateMarketJitter(
    CurrencyRatesSnapshot current, {
    Random? random,
  }) {
    final rng = random ?? Random();
    double jitter() => (rng.nextDouble() - 0.5) * 0.35;

    return current.copyWith(
      usd: _round2((current.usd + jitter()).clamp(1.0, 999.0)),
      eur: _round2((current.eur + jitter()).clamp(1.0, 999.0)),
      usdt: _round2((current.usdt + jitter()).clamp(1.0, 999.0)),
      source: 'Симуляция рынка',
      isOfflineCache: false,
      updatedAt: _now(),
    );
  }

  /// Загружает официальные курсы USD и EUR из API НБУ.
  Future<NbuParsedRates?> fetchNbuRates({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final response = await _client.get(nbuApiUri).timeout(timeout);
      if (response.statusCode != 200) return null;
      final parsed = parseNbuResponse(response.body);
      return parsed.hasAny ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  /// Загружает банковские курсы покупки/продажи из Monobank API с учетом троттлинга.
  /// Возвращает запись `(rates, wasThrottled, wasRateLimited)`.
  Future<({MonobankParsedRates? rates, bool throttled, bool rateLimited})>
      fetchMonobankRates({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (!canQueryMonobank()) {
      return (rates: null, throttled: true, rateLimited: false);
    }

    await _recordMonobankAttempt();

    try {
      final response = await _client.get(monobankApiUri).timeout(timeout);
      if (response.statusCode == 429) {
        return (rates: null, throttled: false, rateLimited: true);
      }
      if (response.statusCode != 200) {
        return (rates: null, throttled: false, rateLimited: false);
      }
      final parsed = parseMonobankResponse(response.body);
      return (
        rates: parsed.hasAny ? parsed : null,
        throttled: false,
        rateLimited: false,
      );
    } catch (_) {
      return (rates: null, throttled: false, rateLimited: false);
    }
  }

  /// Загружает рыночный курс USDT/UAH из публичного API WhiteBIT.
  Future<double?> fetchWhiteBitUsdtRate({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      final response = await _client.get(whiteBitTickerUri).timeout(timeout);
      if (response.statusCode != 200) return null;
      return parseWhiteBitUsdtResponse(response.body);
    } catch (_) {
      return null;
    }
  }

  /// Комплексное обновление курсов: НБУ + Monobank (с троттлингом 5 мин) + WhiteBIT USDT.
  /// При успехе кэширует снимок в StorageService; при сбое сети/429 откатывается на офлайн-кэш.
  Future<RatesFetchResult> fetchLiveRates({
    CurrencyRatesSnapshot? fallback,
  }) async {
    final cached = _storage?.loadCachedRates();
    final baseline = cached ?? fallback ?? defaultRates;

    final nbuFuture = fetchNbuRates();
    final monoFuture = fetchMonobankRates();
    final whiteBitFuture = fetchWhiteBitUsdtRate();

    final nbu = await nbuFuture;
    final monoOutcome = await monoFuture;
    final whiteBitUsdt = await whiteBitFuture;

    final mono = monoOutcome.rates;
    final hasAnyLive = nbu != null || mono != null || whiteBitUsdt != null;

    if (!hasAnyLive) {
      final offlineSnapshot = baseline.copyWith(isOfflineCache: true);
      final reason = monoOutcome.rateLimited
          ? 'Monobank API: лимит запросов (429). Активен офлайн-кэш'
          : monoOutcome.throttled
              ? 'Monobank в троттлинге (5 мин), сеть недоступна. Офлайн-кэш'
              : 'Нет связи с серверами курсов. Используется офлайн-кэш';
      return RatesFetchResult(
        snapshot: offlineSnapshot,
        didUpdateFromNetwork: false,
        usedOfflineCache: true,
        monobankThrottled: monoOutcome.throttled,
        monobankRateLimited: monoOutcome.rateLimited,
        statusMessage: reason,
      );
    }

    // Сохраняем прошлые котировки Monobank, если в этом цикле Monobank был в троттлинге.
    final usdBuy = mono?.usdBuy ?? baseline.usdBuy;
    final usdSell = mono?.usdSell ?? baseline.usdSell;
    final eurBuy = mono?.eurBuy ?? baseline.eurBuy;
    final eurSell = mono?.eurSell ?? baseline.eurSell;
    final nbuUsd = nbu?.usd ?? baseline.nbuUsd;
    final nbuEur = nbu?.eur ?? baseline.nbuEur;

    // Приоритет коммерческого курса продажи Monobank для конвертации, далее НБУ, далее кэш.
    final resolvedUsd = mono?.usdSell ??
        (monoOutcome.throttled ? baseline.usdSell : null) ??
        nbu?.usd ??
        baseline.usd;
    final resolvedEur = mono?.eurSell ??
        (monoOutcome.throttled ? baseline.eurSell : null) ??
        nbu?.eur ??
        baseline.eur;

    // USDT: приоритет WhiteBIT, иначе привязка к коммерческому курсу USD (+0.15 к НБУ).
    final resolvedUsdt = whiteBitUsdt ??
        (usdSell != null ? _round2(usdSell) : _round2(resolvedUsd + 0.15));

    final sources = <String>[];
    if (mono != null || (monoOutcome.throttled && usdSell != null)) {
      sources.add('Monobank');
    }
    if (nbu != null) {
      sources.add('НБУ');
    }
    if (whiteBitUsdt != null && sources.isEmpty) {
      sources.add('WhiteBIT');
    }
    final sourceLabel =
        sources.isEmpty ? baseline.source : sources.join(' / ');

    final updatedSnapshot = CurrencyRatesSnapshot(
      uah: 1.0,
      usd: resolvedUsd,
      eur: resolvedEur,
      usdt: resolvedUsdt,
      usdBuy: usdBuy,
      usdSell: usdSell,
      eurBuy: eurBuy,
      eurSell: eurSell,
      nbuUsd: nbuUsd,
      nbuEur: nbuEur,
      source: sourceLabel,
      isOfflineCache: false,
      updatedAt: _now(),
    );

    await _storage?.saveCachedRates(updatedSnapshot);

    final statusMsg = monoOutcome.rateLimited
        ? 'Курсы НБУ обновлены (Monobank: лимит 429, сохранен кэш)'
        : monoOutcome.throttled
            ? 'Курсы обновлены ($sourceLabel • кэш Monobank < 5 мин)'
            : 'Курсы обновлены: $sourceLabel';

    return RatesFetchResult(
      snapshot: updatedSnapshot,
      didUpdateFromNetwork: true,
      usedOfflineCache: false,
      monobankThrottled: monoOutcome.throttled,
      monobankRateLimited: monoOutcome.rateLimited,
      statusMessage: statusMsg,
    );
  }

  /// Совместимый хелпер, возвращающий сразу снимок курсов (живой или офлайн-кэш).
  Future<CurrencyRatesSnapshot> fetchLiveOrFallback({
    CurrencyRatesSnapshot fallback = defaultRates,
  }) async {
    final result = await fetchLiveRates(fallback: fallback);
    return result.snapshot;
  }

  static double _round2(double value) =>
      double.parse(value.toStringAsFixed(2));

  void dispose() {
    _client.close();
  }
}
