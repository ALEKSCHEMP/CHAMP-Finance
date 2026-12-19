import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/currency.dart';
import '../models/currency_rate.dart';

/// Exchange rates service for CHAMP Finance.
///
/// Ships with realistic UAH/USD/EUR/USDT defaults and includes ready-to-use
/// adapters for the National Bank of Ukraine (NBU) and Monobank public APIs
/// with safe fallback when offline or rate-limited.
class RatesService {
  RatesService({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  final http.Client _client;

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

  /// Default baseline rates (UAH = 1.00).
  static const CurrencyRatesSnapshot defaultRates = CurrencyRatesSnapshot(
    uah: 1.0,
    usd: 41.50,
    eur: 44.80,
    usdt: 41.65,
    source: 'НБУ / Рынок (default)',
  );

  double convert({
    required double amount,
    required ChampCurrency from,
    required ChampCurrency to,
    CurrencyRatesSnapshot rates = defaultRates,
  }) {
    return rates.convert(amount, from, to);
  }

  /// Simulates live market fluctuation around current rates (mirrors prototype UX).
  CurrencyRatesSnapshot simulateMarketJitter(
    CurrencyRatesSnapshot current, {
    Random? random,
  }) {
    final rng = random ?? Random();
    double jitter() => (rng.nextDouble() - 0.5) * 0.35;

    return current.copyWith(
      usd: double.parse((current.usd + jitter()).clamp(1.0, 999.0).toStringAsFixed(2)),
      eur: double.parse((current.eur + jitter()).clamp(1.0, 999.0).toStringAsFixed(2)),
      usdt: double.parse((current.usdt + jitter()).clamp(1.0, 999.0).toStringAsFixed(2)),
      source: 'Симуляция рынка',
      updatedAt: DateTime.now(),
    );
  }

  /// Fetches official USD and EUR rates from the National Bank of Ukraine API.
  /// Returns `null` if the network call fails so callers can gracefully fall back.
  Future<CurrencyRatesSnapshot?> fetchNbuRates({
    CurrencyRatesSnapshot fallback = defaultRates,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final response = await _client.get(nbuApiUri).timeout(timeout);
      if (response.statusCode != 200) return null;

      final payload = jsonDecode(response.body);
      if (payload is! List) return null;

      double? usd;
      double? eur;
      for (final item in payload) {
        if (item is! Map<String, dynamic>) continue;
        final cc = (item['cc'] as String?)?.toUpperCase();
        final rate = (item['rate'] as num?)?.toDouble();
        if (rate == null || rate <= 0) continue;
        if (cc == 'USD') usd = double.parse(rate.toStringAsFixed(2));
        if (cc == 'EUR') eur = double.parse(rate.toStringAsFixed(2));
      }

      if (usd == null && eur == null) return null;

      final resolvedUsd = usd ?? fallback.usd;
      return fallback.copyWith(
        usd: resolvedUsd,
        eur: eur ?? fallback.eur,
        // Estimate USDT close to USD market spread when NBU doesn't publish crypto.
        usdt: double.parse((resolvedUsd + 0.15).toStringAsFixed(2)),
        source: 'НБУ API',
        updatedAt: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Fetches USD/UAH and EUR/UAH market rates from Monobank public currency API.
  /// ISO-4217 numeric codes: UAH = 980, USD = 840, EUR = 978.
  Future<CurrencyRatesSnapshot?> fetchMonobankRates({
    CurrencyRatesSnapshot fallback = defaultRates,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final response = await _client.get(monobankApiUri).timeout(timeout);
      if (response.statusCode != 200) return null;

      final payload = jsonDecode(response.body);
      if (payload is! List) return null;

      double? usd;
      double? eur;
      for (final item in payload) {
        if (item is! Map<String, dynamic>) continue;
        final codeA = (item['currencyCodeA'] as num?)?.toInt();
        final codeB = (item['currencyCodeB'] as num?)?.toInt();
        if (codeB != 980) continue;

        final rateSell = (item['rateSell'] as num?)?.toDouble();
        final rateCross = (item['rateCross'] as num?)?.toDouble();
        final rate = rateSell ?? rateCross;
        if (rate == null || rate <= 0) continue;

        if (codeA == 840) usd = double.parse(rate.toStringAsFixed(2));
        if (codeA == 978) eur = double.parse(rate.toStringAsFixed(2));
      }

      if (usd == null && eur == null) return null;

      final resolvedUsd = usd ?? fallback.usd;
      return fallback.copyWith(
        usd: resolvedUsd,
        eur: eur ?? fallback.eur,
        usdt: double.parse((resolvedUsd + 0.15).toStringAsFixed(2)),
        source: 'Monobank API',
        updatedAt: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Attempts live Monobank API first, then NBU API, falling back to [fallback].
  Future<CurrencyRatesSnapshot> fetchLiveOrFallback({
    CurrencyRatesSnapshot fallback = defaultRates,
  }) async {
    final mono = await fetchMonobankRates(fallback: fallback);
    if (mono != null) return mono;

    final nbu = await fetchNbuRates(fallback: fallback);
    if (nbu != null) return nbu;

    return fallback;
  }

  void dispose() {
    _client.close();
  }
}
