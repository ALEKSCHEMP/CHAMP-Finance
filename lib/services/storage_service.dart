import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/money_formatter.dart';
import '../models/models.dart';
import 'rates_service.dart';

/// Local-first persistence layer using SharedPreferences + full JSON export/import.
/// Pre-populates the 7 core Ukrainian accounts when no saved state exists.
class StorageService {
  StorageService(this._prefs);

  static const String storageKey = 'champ_finance_ua_v1';

  final SharedPreferences _prefs;

  /// Creates the default CHAMP Finance state with all 7 UA accounts and initial history.
  static ChampAppState createDefaultState({DateTime? now}) {
    final current = now ?? DateTime.now();
    final today = MoneyFormatter.formatIsoDate(current);
    final yesterday = MoneyFormatter.formatIsoDate(
      current.subtract(const Duration(days: 1)),
    );
    final twoDaysAgo = MoneyFormatter.formatIsoDate(
      current.subtract(const Duration(days: 2)),
    );

    return ChampAppState(
      isDark: true,
      baseCurrency: ChampCurrency.uah,
      analyticsTab: AnalyticsTab.categories,
      rates: RatesService.defaultRates,
      savingsRule: const SavingsRule(
        roundUpEnabled: true,
        roundUpStep: 50,
        incomeSaveEnabled: true,
        incomeSavePercent: 10,
        totalAutoSavedUah: 1420.00,
      ),
      accounts: const <Account>[
        Account(
          id: 'mono_black',
          name: 'Monobank Black',
          bank: 'monobank',
          type: AccountType.card,
          currency: ChampCurrency.uah,
          balance: 48650.00,
          subtitle: 'Кредитная карта',
        ),
        Account(
          id: 'mono_white',
          name: 'Monobank White',
          bank: 'monobank',
          type: AccountType.card,
          currency: ChampCurrency.uah,
          balance: 14200.00,
          subtitle: 'Дебетовая карта',
        ),
        Account(
          id: 'privat_credit',
          name: 'ПриватБанк Универсальная',
          bank: 'PrivatBank',
          type: AccountType.credit,
          currency: ChampCurrency.uah,
          creditLimit: 50000.00,
          balance: 41500.00, // Доступные средства (использовано 8 500 ₴)
        ),
        Account(
          id: 'privat_envelope',
          name: 'ПриватБанк Конверт',
          bank: 'PrivatBank',
          type: AccountType.envelope,
          currency: ChampCurrency.uah,
          balance: 26400.00,
          goal: 50000.00,
        ),
        Account(
          id: 'cash_uah',
          name: 'Наличные UAH',
          bank: 'Наличные',
          type: AccountType.cash,
          currency: ChampCurrency.uah,
          balance: 9500.00,
        ),
        Account(
          id: 'cash_eur',
          name: 'Наличные EUR',
          bank: 'Наличные',
          type: AccountType.cash,
          currency: ChampCurrency.eur,
          balance: 1150.00,
        ),
        Account(
          id: 'whitebit_usdt',
          name: 'WhiteBIT USDT',
          bank: 'WhiteBIT',
          type: AccountType.crypto,
          currency: ChampCurrency.usdt,
          balance: 2840.50,
        ),
      ],
      transactions: <Transaction>[
        Transaction(
          id: 'tx_1',
          date: today,
          type: TransactionType.expense,
          accountId: 'mono_black',
          amount: 845.00,
          currency: ChampCurrency.uah,
          category: 'Продукты',
          description: 'Супермаркет Сільпо',
        ),
        Transaction(
          id: 'tx_2',
          date: today,
          type: TransactionType.expense,
          accountId: 'mono_black',
          amount: 120.00,
          currency: ChampCurrency.uah,
          category: 'Кафе и рестораны',
          description: 'Спешелти кофейня (Флэт Уайт)',
        ),
        Transaction(
          id: 'tx_3',
          date: yesterday,
          type: TransactionType.income,
          accountId: 'whitebit_usdt',
          amount: 1500.00,
          currency: ChampCurrency.usdt,
          category: 'Зарплата / Фриланс',
          description: 'Контракт UI/UX разработка',
        ),
        Transaction(
          id: 'tx_4',
          date: yesterday,
          type: TransactionType.expense,
          accountId: 'privat_credit',
          amount: 3200.00,
          currency: ChampCurrency.uah,
          category: 'Шопинг и техника',
          description: 'Аксессуары для рабочего стола',
        ),
        Transaction(
          id: 'tx_5',
          date: twoDaysAgo,
          type: TransactionType.expense,
          accountId: 'mono_white',
          amount: 460.00,
          currency: ChampCurrency.uah,
          category: 'Транспорт и такси',
          description: 'Uklon по городу',
        ),
        Transaction(
          id: 'tx_6',
          date: twoDaysAgo,
          type: TransactionType.transfer,
          accountId: 'mono_black',
          toAccountId: 'privat_envelope',
          amount: 2000.00,
          currency: ChampCurrency.uah,
          toCurrency: ChampCurrency.uah,
          convertedAmount: 2000.00,
          category: 'Накопления',
          description: 'Пополнение резервного конверта',
        ),
      ],
    );
  }

  ChampAppState loadState() {
    final raw = _prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      return createDefaultState();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final loaded = ChampAppState.fromJson(decoded);
        if (loaded.accounts.isNotEmpty) {
          return loaded;
        }
      }
    } catch (_) {
      // Fall back cleanly if stored payload is corrupted.
    }
    return createDefaultState();
  }

  Future<bool> saveState(ChampAppState state) {
    final raw = jsonEncode(state.toJson());
    return _prefs.setString(storageKey, raw);
  }

  Future<bool> clearState() {
    return _prefs.remove(storageKey);
  }

  /// Exports current state as pretty-printed JSON for backup/transfer.
  String exportJson(ChampAppState state) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(state.toJson());
  }

  /// Validates and parses an imported JSON backup string.
  /// Throws [FormatException] if invalid or missing accounts.
  ChampAppState importJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Ожидается JSON-объект состояния CHAMP Finance');
    }
    final parsed = ChampAppState.fromJson(decoded);
    if (parsed.accounts.isEmpty) {
      throw const FormatException('В резервной копии не найдено ни одного счета');
    }
    return parsed;
  }
}
