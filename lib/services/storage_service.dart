import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/money_formatter.dart';
import '../models/models.dart';
import 'rates_service.dart';
import 'remote_vault_service.dart';

/// Локальное хранилище CHAMP Finance на базе SharedPreferences с JSON Export/Import
/// и выделенным офлайн-кэшем курсов валют и отметки троттлинга Monobank API.
class StorageService {
  StorageService(this._prefs);

  static const String storageKey = 'champ_finance_ua_v1';
  static const String themeModeKey = 'champ_finance_theme_mode_v1';
  static const String ratesCacheKey = 'champ_finance_rates_cache_v1';
  static const String monobankLastFetchKey =
      'champ_finance_monobank_last_fetch_v1';
  static const String geminiApiKeyStorageKey =
      'champ_finance_gemini_api_key_v1';
  static const String geminiModelStorageKey =
      'champ_finance_gemini_model_v1';
  static const String remoteVaultConfigKey =
      'champ_finance_remote_vault_config_v1';
  static const String localUpdatedAtKey =
      'champ_finance_local_updated_at_v1';
  static const String securityLockEnabledKey =
      'champ_finance_security_lock_enabled_v1';
  static const String securityPinHashKey =
      'champ_finance_security_pin_hash_v1';
  static const String securityPasskeyIdKey =
      'champ_finance_security_passkey_id_v1';

  final SharedPreferences _prefs;

  /// Создает полностью чистый профиль для первого запуска нового пользователя
  /// и кнопки «Начать с чистого листа» (0 счетов, 0 транзакций, 0 целей, базовое дерево категорий, UAH).
  static ChampAppState createEmptyState() {
    return ChampAppState(
      themeMode: ThemeMode.system,
      baseCurrency: ChampCurrency.uah,
      analyticsTab: AnalyticsTab.categories,
      rates: RatesService.defaultRates,
      goals: const <SavingsGoal>[],
      accounts: const <Account>[],
      transactions: const <Transaction>[],
      expenseCategories: defaultExpenseCategoryTree(),
      isCleanSlateMode: true,
    );
  }

  /// Возвращает чистый шаблон из 8 стандартных украинских карт/кошельков с нулевым балансом
  /// (для опциональной кнопки «Загрузить стандартный шаблон (UA)»).
  static List<Account> createUaTemplateAccounts() {
    return const <Account>[
      Account(
        id: 'mono_black',
        name: 'Monobank Black',
        bank: 'monobank',
        type: AccountType.credit,
        currency: ChampCurrency.uah,
        creditLimit: 0.0,
        balance: 0.0,
        subtitle: 'Кредитная карта',
      ),
      Account(
        id: 'mono_white',
        name: 'Monobank White',
        bank: 'monobank',
        type: AccountType.card,
        currency: ChampCurrency.uah,
        balance: 0.0,
        subtitle: 'Дебетовая карта',
      ),
      Account(
        id: 'privat_credit',
        name: 'ПриватБанк Универсальная',
        bank: 'PrivatBank',
        type: AccountType.credit,
        currency: ChampCurrency.uah,
        creditLimit: 0.0,
        balance: 0.0,
        subtitle: 'Кредитная карта',
      ),
      Account(
        id: 'privat_payout',
        name: 'ПриватБанк • Для выплат',
        bank: 'PrivatBank',
        type: AccountType.card,
        currency: ChampCurrency.uah,
        balance: 0.0,
        subtitle: 'Дебетовая карта',
      ),
      Account(
        id: 'privat_envelope',
        name: 'ПриватБанк Конверт',
        bank: 'PrivatBank',
        type: AccountType.envelope,
        currency: ChampCurrency.uah,
        balance: 0.0,
        goal: 50000.0,
      ),
      Account(
        id: 'cash_uah',
        name: 'Наличные UAH',
        bank: 'Наличные',
        type: AccountType.cash,
        currency: ChampCurrency.uah,
        balance: 0.0,
      ),
      Account(
        id: 'cash_eur',
        name: 'Наличные EUR',
        bank: 'Наличные',
        type: AccountType.cash,
        currency: ChampCurrency.eur,
        balance: 0.0,
      ),
      Account(
        id: 'whitebit_usdt',
        name: 'WhiteBIT USDT',
        bank: 'WhiteBIT',
        type: AccountType.crypto,
        currency: ChampCurrency.usdt,
        balance: 0.0,
      ),
    ];
  }

  /// Создает демонстрационный шаблон CHAMP Finance с 8 предзаполненными счетами UA-портфеля
  /// (для обратной совместимости тестов и демо-режима).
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
      themeMode: ThemeMode.system,
      baseCurrency: ChampCurrency.uah,
      analyticsTab: AnalyticsTab.categories,
      rates: RatesService.defaultRates,
      goals: const <SavingsGoal>[
        SavingsGoal(
          id: 'goal_reserve',
          title: 'Резервный фонд',
          targetAmount: 50000.00,
          currentAmount: 26400.00,
          currency: ChampCurrency.uah,
          incomePercent: 10.0,
          linkedAccountId: 'privat_envelope',
        ),
      ],
      accounts: const <Account>[
        Account(
          id: 'mono_black',
          name: 'Monobank Black',
          bank: 'monobank',
          type: AccountType.credit,
          currency: ChampCurrency.uah,
          creditLimit: 70000.00,
          balance: 118650.00, // Доступно 118 650 ₴ (48 650 ₴ личных + 70 000 ₴ лимит, долг 0 ₴)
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
          subtitle: 'Кредитная карта',
        ),
        Account(
          id: 'privat_payout',
          name: 'ПриватБанк • Для выплат',
          bank: 'PrivatBank',
          type: AccountType.card,
          currency: ChampCurrency.uah,
          balance: 0.00,
          subtitle: 'Дебетовая карта',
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
          subCategory: 'Мясо и птица',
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
          subCategory: 'Кофейня',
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
          subCategory: 'Электроника и гаджеты',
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
          subCategory: 'Такси',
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
      expenseCategories: defaultExpenseCategoryTree(),
      isCleanSlateMode: false,
    );
  }

  /// Шаблон дебетовой карты «ПриватБанк • Для выплат» для мягкой миграции старых UA-снимков.
  static const Account privatPayoutDefaultAccount = Account(
    id: 'privat_payout',
    name: 'ПриватБанк • Для выплат',
    bank: 'PrivatBank',
    type: AccountType.card,
    currency: ChampCurrency.uah,
    balance: 0.00,
    subtitle: 'Дебетовая карта',
  );

  /// Мягкая миграция счетов для старых локальных/импортируемых UA-снимков.
  ///
  /// Если активен режим чистого листа (`isCleanSlateMode == true`) или у пользователя
  /// пустой/кастомный список счетов (без `privat_credit` и `mono_black`),
  /// миграция НЕ подмешивает сторонние карты.
  static ChampAppState migrateAccounts(ChampAppState state) {
    if (state.isCleanSlateMode || state.accounts.isEmpty) {
      return state;
    }

    var changed = false;
    final migratedAccounts = state.accounts.map((acc) {
      final isCoreCreditCard =
          acc.id == 'mono_black' || acc.id == 'privat_credit';
      if (isCoreCreditCard && acc.type != AccountType.credit) {
        changed = true;
        return acc.copyWith(
          type: AccountType.credit,
          creditLimit: acc.creditLimit ?? 0.0,
          subtitle: acc.subtitle ?? 'Кредитная карта',
        );
      }
      return acc;
    }).toList();

    final hasLegacyUaPortfolio = migratedAccounts.any(
      (a) => a.id == 'privat_credit' || a.id == 'mono_black',
    );
    final hasPrivatPayout = migratedAccounts.any(
      (a) =>
          a.id == 'privat_payout' ||
          a.name.toLowerCase().contains('для выплат') ||
          a.name.toLowerCase().contains('для виплат'),
    );
    if (hasLegacyUaPortfolio && !hasPrivatPayout) {
      changed = true;
      final privatCreditIdx =
          migratedAccounts.indexWhere((a) => a.id == 'privat_credit');
      if (privatCreditIdx != -1) {
        migratedAccounts.insert(
          privatCreditIdx + 1,
          privatPayoutDefaultAccount,
        );
      } else {
        migratedAccounts.add(privatPayoutDefaultAccount);
      }
    }

    return changed ? state.copyWith(accounts: migratedAccounts) : state;
  }

  /// Загружает сохранённый пользователем режим темы (`system` / `light` / `dark`),
  /// либо возвращает `null`, если режим ещё не задавался вручную в новом 3-режимном формате.
  ThemeMode? loadSavedThemeMode() {
    final raw = _prefs.getString(themeModeKey);
    if (raw == null || raw.trim().isEmpty) return null;
    return ChampAppState.parseThemeMode(raw);
  }

  /// Сохраняет выбранный режим темы (`system` / `light` / `dark`) в SharedPreferences.
  Future<bool> saveThemeMode(ThemeMode mode) {
    return _prefs.setString(themeModeKey, mode.name);
  }

  /// Загружает состояние приложения, подставляя последний успешный кэш курсов,
  /// чтобы расчет Net Worth работал мгновенно даже без интернета.
  ///
  /// Для нового пользователя (при первом запуске без сохранённых данных)
  /// возвращает полностью чистый профиль `createEmptyState()`.
  ChampAppState loadState() {
    final cachedRates = loadCachedRates();
    var savedThemeMode = loadSavedThemeMode();

    // Одноразовая миграция со старого булева флага / старого JSON на ThemeMode.system.
    if (savedThemeMode == null) {
      if (_prefs.containsKey('isDarkMode')) {
        _prefs.remove('isDarkMode');
      }
      savedThemeMode = ThemeMode.system;
      saveThemeMode(ThemeMode.system);
    }

    final raw = _prefs.getString(storageKey);

    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final loaded = migrateAccounts(ChampAppState.fromJson(decoded))
              .copyWith(themeMode: savedThemeMode);
          if (cachedRates != null &&
              _isNewerOrMissing(cachedRates, loaded.rates)) {
            return loaded.copyWith(
              rates: cachedRates.copyWith(isOfflineCache: true),
            );
          }
          return loaded;
        }
      } catch (_) {
        // При повреждении сохраненного JSON безопасно откатываемся на чистый профиль.
      }
    }

    final empty = createEmptyState().copyWith(themeMode: savedThemeMode);
    if (cachedRates != null) {
      return empty.copyWith(
        rates: cachedRates.copyWith(isOfflineCache: true),
      );
    }
    return empty;
  }

  bool _isNewerOrMissing(
    CurrencyRatesSnapshot cached,
    CurrencyRatesSnapshot current,
  ) {
    final cachedTime = cached.updatedAt;
    final currentTime = current.updatedAt;
    if (cachedTime == null) return false;
    if (currentTime == null) return true;
    return cachedTime.isAfter(currentTime);
  }

  Future<bool> saveState(ChampAppState state) {
    saveThemeMode(state.themeMode);
    final raw = jsonEncode(state.toJson());
    return _prefs.setString(storageKey, raw);
  }

  /// Загружает последний успешно сохраненный снимок курсов валют из офлайн-кэша.
  CurrencyRatesSnapshot? loadCachedRates() {
    final raw = _prefs.getString(ratesCacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return CurrencyRatesSnapshot.fromJson(decoded);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Сохраняет последний успешный снимок курсов валют в SharedPreferences.
  Future<bool> saveCachedRates(CurrencyRatesSnapshot rates) {
    final raw = jsonEncode(rates.toJson());
    return _prefs.setString(ratesCacheKey, raw);
  }

  /// Возвращает время последнего обращения к Monobank API для контроля 5-минутного троттлинга.
  DateTime? loadLastMonobankFetchAt() {
    final raw = _prefs.getString(monobankLastFetchKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  /// Фиксирует время обращения к Monobank API в SharedPreferences.
  Future<bool> saveLastMonobankFetchAt(DateTime timestamp) {
    return _prefs.setString(
      monobankLastFetchKey,
      timestamp.toUtc().toIso8601String(),
    );
  }

  /// Возвращает сохраненный пользовательский API-ключ Gemini или пустую строку.
  String loadGeminiApiKey() {
    return (_prefs.getString(geminiApiKeyStorageKey) ?? '').trim();
  }

  /// Сохраняет пользовательский API-ключ Gemini (при пустой строке удаляет ключ).
  Future<bool> saveGeminiApiKey(String apiKey) {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      return _prefs.remove(geminiApiKeyStorageKey);
    }
    return _prefs.setString(geminiApiKeyStorageKey, trimmed);
  }

  /// Проверяет, задан ли пользовательский API-ключ Gemini.
  bool hasGeminiApiKey() => loadGeminiApiKey().isNotEmpty;

  /// Возвращает сохранённую модель Gemini, автоматически мигрируя `-tts`, `-audio`
  /// и устаревшие/закрытые имена (`gemini-2.5-pro`, `gemini-2.5-flash`, `gemini-1.5-*`,
  /// `gemini-1.0-*`, `gemini-pro`) на актуальную `gemini-3.8-flash`.
  String loadGeminiModel() {
    const defaultModel = 'gemini-3.8-flash';
    final raw = (_prefs.getString(geminiModelStorageKey) ??
            _prefs.getString('gemini_model') ??
            '')
        .replaceFirst(RegExp(r'^models/'), '')
        .trim();
    if (raw.isEmpty) return defaultModel;
    final lower = raw.toLowerCase();
    const disallowed = <String>[
      'tts',
      'audio',
      'native-audio',
      'embedding',
      'imagen',
      'veo',
      'bisociative',
      'aqa',
    ];
    final isDisallowed = disallowed.any(lower.contains) ||
        lower == 'gemini-2.5-pro' ||
        lower == 'gemini-2.5-flash' ||
        lower == 'gemini-pro' ||
        lower == 'gemini-pro-vision' ||
        lower.startsWith('gemini-1.0') ||
        lower.startsWith('gemini-1.5');
    if (isDisallowed) {
      _prefs.setString(geminiModelStorageKey, defaultModel);
      _prefs.remove('gemini_model');
      return defaultModel;
    }
    return raw;
  }

  /// Сохраняет проверенную мультимодальную модель Gemini в SharedPreferences.
  Future<bool> saveGeminiModel(String model) {
    final clean = model.replaceFirst(RegExp(r'^models/'), '').trim();
    if (clean.isEmpty) {
      return _prefs.remove(geminiModelStorageKey);
    }
    return _prefs.setString(geminiModelStorageKey, clean);
  }

  // ===========================================================================
  // Удалённый сервер синхронизации DigitalOcean (RemoteVaultConfig)
  // ===========================================================================

  /// Загружает конфигурацию подключения к серверу DigitalOcean и JWT-сессию.
  RemoteVaultConfig loadRemoteVaultConfig() {
    final raw = _prefs.getString(remoteVaultConfigKey);
    if (raw == null || raw.isEmpty) return const RemoteVaultConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return RemoteVaultConfig.fromJson(decoded);
      }
    } catch (_) {
      return const RemoteVaultConfig();
    }
    return const RemoteVaultConfig();
  }

  /// Сохраняет конфигурацию сервера DigitalOcean и JWT-токен.
  Future<bool> saveRemoteVaultConfig(RemoteVaultConfig config) {
    return _prefs.setString(remoteVaultConfigKey, jsonEncode(config.toJson()));
  }

  /// Очищает JWT-токен (выход из аккаунта), сохраняя URL сервера для удобства повторного входа.
  Future<bool> clearRemoteVaultSession({bool keepServerUrl = true}) {
    if (!keepServerUrl) {
      return _prefs.remove(remoteVaultConfigKey);
    }
    final current = loadRemoteVaultConfig();
    return saveRemoteVaultConfig(
      RemoteVaultConfig(serverUrl: current.serverUrl),
    );
  }

  /// Возвращает время последнего локального изменения снимка (UTC).
  DateTime? loadLocalUpdatedAt() {
    final raw = _prefs.getString(localUpdatedAtKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  /// Фиксирует время локального изменения снимка (UTC).
  Future<bool> saveLocalUpdatedAt(DateTime timestamp) {
    return _prefs.setString(
      localUpdatedAtKey,
      timestamp.toUtc().toIso8601String(),
    );
  }

  // ===========================================================================
  // Защита входа (Face ID / Touch ID / WebAuthn Passkey / резервный PIN)
  // ===========================================================================

  bool loadSecurityLockEnabled() =>
      _prefs.getBool(securityLockEnabledKey) ?? false;

  Future<bool> saveSecurityLockEnabled(bool enabled) =>
      _prefs.setBool(securityLockEnabledKey, enabled);

  String loadSecurityPinHash() =>
      (_prefs.getString(securityPinHashKey) ?? '').trim();

  Future<bool> saveSecurityPinHash(String hash) {
    final trimmed = hash.trim();
    if (trimmed.isEmpty) {
      return _prefs.remove(securityPinHashKey);
    }
    return _prefs.setString(securityPinHashKey, trimmed);
  }

  String loadPasskeyCredentialId() =>
      (_prefs.getString(securityPasskeyIdKey) ?? '').trim();

  Future<bool> savePasskeyCredentialId(String credentialId) {
    final trimmed = credentialId.trim();
    if (trimmed.isEmpty) {
      return _prefs.remove(securityPasskeyIdKey);
    }
    return _prefs.setString(securityPasskeyIdKey, trimmed);
  }

  Future<bool> clearState() async {
    await _prefs.remove(ratesCacheKey);
    await _prefs.remove(monobankLastFetchKey);
    await _prefs.remove(localUpdatedAtKey);
    return _prefs.remove(storageKey);
  }

  /// Экспортирует текущее состояние в форматированный JSON для резервной копии.
  String exportJson(ChampAppState state) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(state.toJson());
  }

  /// Проверяет и загружает состояние из JSON-резервной копии.
  ChampAppState importJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Ожидается JSON-объект состояния CHAMP Finance',
      );
    }
    final parsed = migrateAccounts(ChampAppState.fromJson(decoded));
    if (parsed.accounts.isEmpty) {
      throw const FormatException(
        'В резервной копии не найдено ни одного счета',
      );
    }
    return parsed;
  }
}
