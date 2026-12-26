import 'dart:async';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/money_formatter.dart';
import '../models/models.dart';
import 'gemini_ai_service.dart';
import 'image_normalizer_bridge.dart';
import 'rates_service.dart';
import 'remote_vault_service.dart';
import 'storage_service.dart';
import 'voice_recorder_bridge.dart';

/// Провайдер моста голосовой записи (Web MediaRecorder / SpeechRecognition).
final voiceRecorderBridgeProvider = Provider<VoiceRecorderBridge>((ref) {
  return const VoiceRecorderBridge();
});

/// Провайдер моста перекодирования изображений в JPEG через HTML5 Canvas (для iPhone Vision).
final imageNormalizerBridgeProvider = Provider<ImageNormalizerBridge>((ref) {
  return const ImageNormalizerBridge();
});

/// Провайдер локального хранилища; переопределяется в `main.dart` и тестах.
final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError(
    'storageServiceProvider должен быть переопределен экземпляром StorageService',
  );
});

/// Провайдер сервиса курсов валют с подключенным офлайн-кэшем StorageService.
final ratesServiceProvider = Provider<RatesService>((ref) {
  final storage = ref.read(storageServiceProvider);
  final service = RatesService(storageService: storage);
  ref.onDispose(service.dispose);
  return service;
});

/// Провайдер клиента синхронизации с собственным сервером DigitalOcean.
final remoteVaultServiceProvider = Provider<RemoteVaultService>((ref) {
  final service = RemoteVaultService();
  ref.onDispose(service.dispose);
  return service;
});

/// Состояние подключения и фоновой синхронизации с сервером DigitalOcean.
class VaultSyncState {
  const VaultSyncState({
    required this.config,
    this.isSyncing = false,
    this.statusMessage,
    this.hasError = false,
  });

  final RemoteVaultConfig config;
  final bool isSyncing;
  final String? statusMessage;
  final bool hasError;

  bool get isConnected => config.isConnected;

  VaultSyncState copyWith({
    RemoteVaultConfig? config,
    bool? isSyncing,
    String? statusMessage,
    bool clearStatusMessage = false,
    bool? hasError,
  }) {
    return VaultSyncState(
      config: config ?? this.config,
      isSyncing: isSyncing ?? this.isSyncing,
      statusMessage: clearStatusMessage
          ? null
          : (statusMessage ?? this.statusMessage),
      hasError: hasError ?? this.hasError,
    );
  }
}

class VaultSyncNotifier extends Notifier<VaultSyncState> {
  @override
  VaultSyncState build() {
    final config = ref.read(storageServiceProvider).loadRemoteVaultConfig();
    return VaultSyncState(config: config);
  }

  Future<void> setConfig(RemoteVaultConfig config) async {
    await ref.read(storageServiceProvider).saveRemoteVaultConfig(config);
    state = state.copyWith(config: config, hasError: false);
  }

  void setSyncing(bool value, {String? statusMessage}) {
    state = state.copyWith(
      isSyncing: value,
      statusMessage: statusMessage,
    );
  }

  void setResult({
    RemoteVaultConfig? config,
    required String message,
    required bool hasError,
  }) {
    if (config != null) {
      ref.read(storageServiceProvider).saveRemoteVaultConfig(config);
    }
    state = state.copyWith(
      config: config ?? state.config,
      isSyncing: false,
      statusMessage: message,
      hasError: hasError,
    );
  }

  Future<void> clearSession({bool keepServerUrl = true}) async {
    await ref
        .read(storageServiceProvider)
        .clearRemoteVaultSession(keepServerUrl: keepServerUrl);
    final updated = ref.read(storageServiceProvider).loadRemoteVaultConfig();
    state = VaultSyncState(
      config: updated,
      isSyncing: false,
      statusMessage: 'Сессия завершена (локальный режим)',
      hasError: false,
    );
  }
}

final vaultSyncStateProvider =
    NotifierProvider<VaultSyncNotifier, VaultSyncState>(VaultSyncNotifier.new);

/// Реактивное состояние пользовательского API-ключа Gemini.
class GeminiApiKeyNotifier extends Notifier<String> {
  @override
  String build() {
    return ref.read(storageServiceProvider).loadGeminiApiKey();
  }

  Future<void> setApiKey(String value) async {
    final trimmed = value.trim();
    await ref.read(storageServiceProvider).saveGeminiApiKey(trimmed);
    state = trimmed;
  }

  Future<void> clearApiKey() async {
    await ref.read(storageServiceProvider).saveGeminiApiKey('');
    state = '';
  }
}

final geminiApiKeyProvider =
    NotifierProvider<GeminiApiKeyNotifier, String>(GeminiApiKeyNotifier.new);

/// Провайдер сервиса Gemini AI (личный ключ -> встроенный серверный AI-прокси -> локальный fallback).
final geminiAiServiceProvider = Provider<GeminiAiService>((ref) {
  final storage = ref.read(storageServiceProvider);
  final service = GeminiAiService(
    storageService: storage,
    apiKeyProvider: () => ref.read(geminiApiKeyProvider),
    remoteVaultConfigProvider: () => ref.read(vaultSyncStateProvider).config,
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Элемент предложения отложить процент с нового дохода на конкретную цель.
class GoalAllocationItem {
  const GoalAllocationItem({
    required this.goalId,
    required this.goalTitle,
    required this.percent,
    required this.debitAmountFromSource,
    required this.creditAmountInGoalCurrency,
    required this.goalCurrency,
    required this.linkedAccountId,
  });

  final String goalId;
  final String goalTitle;
  final double percent;
  final double debitAmountFromSource;
  final double creditAmountInGoalCurrency;
  final ChampCurrency goalCurrency;
  final String linkedAccountId;
}

/// Интерактивное предложение отложить часть поступившего дохода по целям
/// (отображается в баннере и применяется только после явного подтверждения пользователя).
class PendingIncomeAllocation {
  const PendingIncomeAllocation({
    required this.sourceAccountId,
    required this.sourceAccountName,
    required this.incomeAmount,
    required this.incomeCurrency,
    required this.totalDebitInSourceCurrency,
    required this.totalSuggestedInUah,
    required this.items,
  });

  final String sourceAccountId;
  final String sourceAccountName;
  final double incomeAmount;
  final ChampCurrency incomeCurrency;
  final double totalDebitInSourceCurrency;
  final double totalSuggestedInUah;
  final List<GoalAllocationItem> items;
}

class PendingIncomeAllocationNotifier
    extends Notifier<PendingIncomeAllocation?> {
  @override
  PendingIncomeAllocation? build() => null;

  void setPrompt(PendingIncomeAllocation? prompt) {
    state = prompt;
  }

  void clear() {
    state = null;
  }
}

final pendingIncomeAllocationProvider = NotifierProvider<
    PendingIncomeAllocationNotifier,
    PendingIncomeAllocation?>(PendingIncomeAllocationNotifier.new);

/// Состояние синхронизации курсов для индикатора загрузки и защиты от спама кликами.
class RatesSyncState {
  const RatesSyncState({
    this.isRefreshing = false,
    this.lastManualTriggerAt,
  });

  final bool isRefreshing;
  final DateTime? lastManualTriggerAt;

  /// Минимальный интервал между ручными нажатиями кнопки обновления.
  static const Duration manualCooldown = Duration(seconds: 10);

  Duration remainingCooldown(DateTime now) {
    final last = lastManualTriggerAt;
    if (last == null) return Duration.zero;
    final elapsed = now.difference(last);
    if (elapsed >= manualCooldown) return Duration.zero;
    return manualCooldown - elapsed;
  }

  RatesSyncState copyWith({
    bool? isRefreshing,
    DateTime? lastManualTriggerAt,
  }) {
    return RatesSyncState(
      isRefreshing: isRefreshing ?? this.isRefreshing,
      lastManualTriggerAt: lastManualTriggerAt ?? this.lastManualTriggerAt,
    );
  }
}

class RatesSyncNotifier extends Notifier<RatesSyncState> {
  @override
  RatesSyncState build() => const RatesSyncState();

  void setRefreshing(bool value) {
    state = state.copyWith(isRefreshing: value);
  }

  void markManualTrigger(DateTime timestamp) {
    state = state.copyWith(lastManualTriggerAt: timestamp);
  }
}

final ratesSyncStateProvider =
    NotifierProvider<RatesSyncNotifier, RatesSyncState>(RatesSyncNotifier.new);

final champStateProvider =
    NotifierProvider<ChampStateNotifier, ChampAppState>(ChampStateNotifier.new);

class TransactionActionFeedback {
  const TransactionActionFeedback({
    required this.primaryMessage,
    this.hasPendingGoalSuggestion = false,
    this.transaction,
  });

  final String primaryMessage;
  final bool hasPendingGoalSuggestion;

  /// Созданная транзакция (используется для квитанции и быстрого переноса на другой кошелёк).
  final Transaction? transaction;
}

class RatesRefreshOutcome {
  const RatesRefreshOutcome({
    required this.updated,
    required this.usedOfflineCache,
    required this.blockedByCooldown,
    required this.message,
  });

  final bool updated;
  final bool usedOfflineCache;
  final bool blockedByCooldown;
  final String message;
}

class ChampStateNotifier extends Notifier<ChampAppState> {
  int _idSequence = 0;
  Timer? _remotePushDebounce;

  @override
  ChampAppState build() {
    ref.onDispose(() {
      _remotePushDebounce?.cancel();
      _remotePushDebounce = null;
    });
    final storage = ref.read(storageServiceProvider);
    return storage.loadState();
  }

  String _nextId(String prefix) {
    _idSequence++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idSequence';
  }

  void _commit(ChampAppState next, {bool syncRemote = true}) {
    state = next;
    final storage = ref.read(storageServiceProvider);
    final now = DateTime.now().toUtc();
    storage.saveState(next);
    storage.saveLocalUpdatedAt(now);

    if (syncRemote && ref.read(vaultSyncStateProvider).isConnected) {
      _scheduleBackgroundPush(next, now);
    }
  }

  void _scheduleBackgroundPush(ChampAppState snapshot, DateTime updatedAt) {
    _remotePushDebounce?.cancel();
    _remotePushDebounce = Timer(const Duration(milliseconds: 700), () {
      _pushSnapshotInBackground(snapshot, updatedAt);
    });
  }

  Future<void> _pushSnapshotInBackground(
    ChampAppState snapshot,
    DateTime updatedAt,
  ) async {
    final syncState = ref.read(vaultSyncStateProvider);
    if (!syncState.isConnected) return;

    final syncNotifier = ref.read(vaultSyncStateProvider.notifier);
    final vaultService = ref.read(remoteVaultServiceProvider);
    syncNotifier.setSyncing(true, statusMessage: 'Отправка на сервер...');

    final res = await vaultService.pushVault(
      syncState.config,
      snapshot,
      updatedAt: updatedAt,
    );

    if (res.unauthorized) {
      await syncNotifier.clearSession(keepServerUrl: true);
      syncNotifier.setResult(message: res.message, hasError: true);
      return;
    }

    if (res.ok) {
      syncNotifier.setResult(
        config: syncState.config.copyWith(
          lastSyncedAt: res.updatedAt ?? updatedAt,
        ),
        message: res.message,
        hasError: false,
      );
    } else {
      syncNotifier.setResult(message: res.message, hasError: true);
    }
  }

  /// Регистрирует нового пользователя на сервере DigitalOcean и отправляет текущие данные.
  Future<({bool ok, String message})> registerRemoteVault({
    required String serverUrl,
    required String username,
    required String password,
    String? inviteCode,
  }) async {
    final syncNotifier = ref.read(vaultSyncStateProvider.notifier);
    final vaultService = ref.read(remoteVaultServiceProvider);
    syncNotifier.setSyncing(true, statusMessage: 'Регистрация на сервере...');

    final auth = await vaultService.register(
      serverUrl: serverUrl,
      username: username,
      password: password,
      inviteCode: inviteCode,
    );
    if (!auth.ok || auth.config == null) {
      syncNotifier.setResult(message: auth.message, hasError: true);
      return (ok: false, message: auth.message);
    }

    await syncNotifier.setConfig(auth.config!);
    final now = DateTime.now().toUtc();
    final pushRes = await vaultService.pushVault(
      auth.config!,
      state,
      updatedAt: now,
    );
    if (pushRes.ok) {
      await ref.read(storageServiceProvider).saveLocalUpdatedAt(
            pushRes.updatedAt ?? now,
          );
      syncNotifier.setResult(
        config: auth.config!.copyWith(lastSyncedAt: pushRes.updatedAt ?? now),
        message: 'Аккаунт создан и синхронизирован с DigitalOcean',
        hasError: false,
      );
      return (
        ok: true,
        message: 'Аккаунт создан и синхронизирован с DigitalOcean',
      );
    }

    syncNotifier.setResult(
      config: auth.config!,
      message: pushRes.message,
      hasError: true,
    );
    return (ok: true, message: auth.message);
  }

  /// Выполняет вход на сервер DigitalOcean и сразу подтягивает данные пользователя (или пушит локальные, если сервер пуст).
  Future<({bool ok, String message})> loginRemoteVault({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final syncNotifier = ref.read(vaultSyncStateProvider.notifier);
    final vaultService = ref.read(remoteVaultServiceProvider);
    syncNotifier.setSyncing(true, statusMessage: 'Вход на сервер...');

    final auth = await vaultService.login(
      serverUrl: serverUrl,
      username: username,
      password: password,
    );
    if (!auth.ok || auth.config == null) {
      syncNotifier.setResult(message: auth.message, hasError: true);
      return (ok: false, message: auth.message);
    }

    await syncNotifier.setConfig(auth.config!);
    return syncWithRemoteVault(preferRemoteIfExists: true);
  }

  /// Двусторонняя синхронизация с сервером DigitalOcean при сохранении локального оффлайн-кэша:
  /// - если на сервере есть более свежий снимок (или `preferRemoteIfExists == true`) -> обновляет локальное состояние;
  /// - если на сервере пусто или локальная версия новее -> отправляет локальные данные на сервер.
  Future<({bool ok, String message})> syncWithRemoteVault({
    bool preferRemoteIfExists = false,
  }) async {
    final syncState = ref.read(vaultSyncStateProvider);
    if (!syncState.isConnected) {
      return (ok: false, message: 'Сервер DigitalOcean не подключен');
    }

    final syncNotifier = ref.read(vaultSyncStateProvider.notifier);
    final vaultService = ref.read(remoteVaultServiceProvider);
    final storage = ref.read(storageServiceProvider);

    syncNotifier.setSyncing(true, statusMessage: 'Синхронизация с сервером...');

    final pull = await vaultService.pullVault(syncState.config);
    if (pull.unauthorized) {
      await syncNotifier.clearSession(keepServerUrl: true);
      syncNotifier.setResult(message: pull.message, hasError: true);
      return (ok: false, message: pull.message);
    }

    if (!pull.ok) {
      syncNotifier.setResult(message: pull.message, hasError: true);
      return (ok: false, message: pull.message);
    }

    final localUpdatedAt = storage.loadLocalUpdatedAt();
    final remoteEnvelope = pull.envelope;
    final shouldApplyRemote = pull.exists &&
        remoteEnvelope != null &&
        (preferRemoteIfExists ||
            localUpdatedAt == null ||
            remoteEnvelope.updatedAt.isAfter(localUpdatedAt));

    if (shouldApplyRemote) {
      _remotePushDebounce?.cancel();
      final migratedRemote =
          StorageService.migrateAccounts(remoteEnvelope.data);
      state = migratedRemote;
      await storage.saveState(migratedRemote);
      await storage.saveLocalUpdatedAt(remoteEnvelope.updatedAt);

      syncNotifier.setResult(
        config: syncState.config.copyWith(
          lastSyncedAt: DateTime.now().toUtc(),
        ),
        message: 'Свежие данные загружены с DigitalOcean',
        hasError: false,
      );
      return (ok: true, message: 'Свежие данные загружены с DigitalOcean');
    }

    // Локальные данные новее (или на сервере ещё пусто) -> отправляем на сервер.
    final pushAt = localUpdatedAt ?? DateTime.now().toUtc();
    final push = await vaultService.pushVault(
      syncState.config,
      state,
      updatedAt: pushAt,
    );
    if (push.unauthorized) {
      await syncNotifier.clearSession(keepServerUrl: true);
      syncNotifier.setResult(message: push.message, hasError: true);
      return (ok: false, message: push.message);
    }
    if (push.ok) {
      final confirmedAt = push.updatedAt ?? pushAt;
      await storage.saveLocalUpdatedAt(confirmedAt);
      syncNotifier.setResult(
        config: syncState.config.copyWith(lastSyncedAt: confirmedAt),
        message: 'Синхронизировано с DigitalOcean',
        hasError: false,
      );
      return (ok: true, message: 'Синхронизировано с DigitalOcean');
    }

    syncNotifier.setResult(message: push.message, hasError: true);
    return (ok: false, message: push.message);
  }

  /// Отключает аккаунт DigitalOcean (удаляет JWT-токен, локальные данные остаются на устройстве).
  Future<void> disconnectRemoteVault() async {
    _remotePushDebounce?.cancel();
    await ref
        .read(vaultSyncStateProvider.notifier)
        .clearSession(keepServerUrl: true);
  }

  /// Устанавливает режим темы (`ThemeMode.light` / `ThemeMode.dark` / `ThemeMode.system`)
  /// и мгновенно сохраняет выбор в SharedPreferences.
  void setThemeMode(ThemeMode mode) {
    if (state.themeMode == mode) return;
    ref.read(storageServiceProvider).saveThemeMode(mode);
    _commit(state.copyWith(themeMode: mode));
  }

  void toggleTheme() {
    final next =
        state.themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    setThemeMode(next);
  }

  void setBaseCurrency(ChampCurrency currency) {
    _commit(state.copyWith(baseCurrency: currency));
  }

  void setAnalyticsTab(AnalyticsTab tab) {
    _commit(state.copyWith(analyticsTab: tab));
  }

  void updateRates(CurrencyRatesSnapshot rates) {
    final normalized = rates.copyWith(isOfflineCache: false);
    ref.read(storageServiceProvider).saveCachedRates(normalized);
    _commit(state.copyWith(rates: normalized));
  }

  void simulateMarketRates() {
    final service = ref.read(ratesServiceProvider);
    final updated = service.simulateMarketJitter(state.rates);
    ref.read(storageServiceProvider).saveCachedRates(updated);
    _commit(state.copyWith(rates: updated));
  }

  /// Выполняет обновление живых курсов (НБУ + Monobank + WhiteBIT) с защитой от спама кликами.
  Future<RatesRefreshOutcome> refreshLiveRates({bool manual = false}) async {
    final syncState = ref.read(ratesSyncStateProvider);
    final syncNotifier = ref.read(ratesSyncStateProvider.notifier);

    if (syncState.isRefreshing) {
      return const RatesRefreshOutcome(
        updated: false,
        usedOfflineCache: false,
        blockedByCooldown: true,
        message: 'Обновление курсов уже выполняется...',
      );
    }

    final now = DateTime.now();
    if (manual) {
      final remaining = syncState.remainingCooldown(now);
      if (remaining > Duration.zero) {
        final sec = remaining.inSeconds.clamp(1, 60);
        return RatesRefreshOutcome(
          updated: false,
          usedOfflineCache: state.rates.isOfflineCache,
          blockedByCooldown: true,
          message: 'Повторите обновление через $sec сек.',
        );
      }
      syncNotifier.markManualTrigger(now);
    }

    syncNotifier.setRefreshing(true);
    try {
      final service = ref.read(ratesServiceProvider);
      final result = await service.fetchLiveRates(fallback: state.rates);
      _commit(state.copyWith(rates: result.snapshot));
      return RatesRefreshOutcome(
        updated: result.didUpdateFromNetwork,
        usedOfflineCache: result.usedOfflineCache,
        blockedByCooldown: false,
        message: result.statusMessage,
      );
    } finally {
      syncNotifier.setRefreshing(false);
    }
  }

  /// Создает новый пользовательский кошелёк / карту / криптосчёт и фиксирует режим кастомного портфеля.
  Account? addAccount({
    required String name,
    required String bank,
    required AccountType type,
    required ChampCurrency currency,
    required double balance,
    double? creditLimit,
    double? goal,
    String? subtitle,
  }) {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return null;
    final trimmedBank = bank.trim().isEmpty ? 'Кошелёк' : bank.trim();
    final trimmedSub = subtitle?.trim();

    final created = Account(
      id: _nextId('acc'),
      name: trimmedName,
      bank: trimmedBank,
      type: type,
      currency: currency,
      balance: double.parse(balance.toStringAsFixed(2)),
      creditLimit: type == AccountType.credit
          ? double.parse((creditLimit ?? 0.0).clamp(0.0, 1e12).toStringAsFixed(2))
          : null,
      goal: type == AccountType.envelope
          ? double.parse((goal ?? 50000.0).clamp(0.0, 1e12).toStringAsFixed(2))
          : null,
      subtitle: (trimmedSub != null && trimmedSub.isNotEmpty)
          ? trimmedSub
          : switch (type) {
              AccountType.card => 'Дебетовая карта',
              AccountType.credit => 'Кредитная карта',
              AccountType.envelope => 'Накопительный конверт',
              AccountType.cash => 'Наличные',
              AccountType.crypto => 'Криптокошелёк',
            },
    );

    _commit(
      state.copyWith(
        accounts: <Account>[...state.accounts, created],
        isCleanSlateMode: true,
      ),
    );
    return created;
  }

  void updateAccount({
    required String accountId,
    required String name,
    required double balance,
    String? bank,
    AccountType? type,
    ChampCurrency? currency,
    double? creditLimit,
    double? goal,
    String? subtitle,
  }) {
    final updatedAccounts = state.accounts.map((acc) {
      if (acc.id != accountId) return acc;
      final nextType = type ?? acc.type;
      final trimmedSub = subtitle?.trim();
      return Account(
        id: acc.id,
        name: name.trim().isEmpty ? acc.name : name.trim(),
        bank: (bank != null && bank.trim().isNotEmpty) ? bank.trim() : acc.bank,
        type: nextType,
        currency: currency ?? acc.currency,
        balance: double.parse(balance.toStringAsFixed(2)),
        creditLimit: nextType == AccountType.credit
            ? (creditLimit ?? acc.creditLimit ?? 0.0)
            : null,
        goal: nextType == AccountType.envelope
            ? (goal ?? acc.goal ?? 50000.0)
            : null,
        subtitle: subtitle != null
            ? (trimmedSub != null && trimmedSub.isNotEmpty ? trimmedSub : null)
            : acc.subtitle,
      );
    }).toList();
    _commit(state.copyWith(accounts: updatedAccounts));
  }

  /// Удаляет кошелёк из портфеля пользователя и фиксирует режим кастомного списка счетов.
  bool deleteAccount(String accountId) {
    final exists = state.accounts.any((a) => a.id == accountId);
    if (!exists) return false;
    final nextAccounts =
        state.accounts.where((a) => a.id != accountId).toList();
    _commit(
      state.copyWith(
        accounts: nextAccounts,
        isCleanSlateMode: true,
      ),
    );
    return true;
  }

  /// В 1 тап загружает чистый базовый шаблон из 8 украинских карт/кошельков с нулевым балансом.
  void loadUaDefaultTemplate() {
    final template = StorageService.createUaTemplateAccounts();
    final existingIds = state.accounts.map((a) => a.id).toSet();
    final merged = <Account>[
      ...state.accounts,
      for (final acc in template)
        if (!existingIds.contains(acc.id)) acc,
    ];
    _commit(
      state.copyWith(
        accounts: merged,
        isCleanSlateMode: true,
      ),
    );
  }

  /// Устанавливает новый текущий баланс кошелька (например, по снимку `CHAMP Vision`)
  /// без изменения его названия, кредитного лимита или цели, с сохранением в хранилище и облако.
  Account? setAccountBalance({
    required String accountId,
    required double balance,
  }) {
    final normalized = double.parse(balance.toStringAsFixed(2));
    Account? updated;
    final updatedAccounts = state.accounts.map((acc) {
      if (acc.id != accountId) return acc;
      updated = acc.copyWith(balance: normalized);
      return updated!;
    }).toList();
    if (updated == null) return null;
    _commit(state.copyWith(accounts: updatedAccounts));
    return updated;
  }

  // ===========================================================================
  // Управление финансовыми целями (раздел «ЦЕЛИ»)
  // ===========================================================================

  /// Создает новую финансовую цель и сохраняет состояние.
  void addGoal({
    required String title,
    required double targetAmount,
    required ChampCurrency currency,
    required double incomePercent,
    required String linkedAccountId,
    double currentAmount = 0.0,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || targetAmount <= 0) return;

    final newGoal = SavingsGoal(
      id: _nextId('goal'),
      title: trimmed,
      targetAmount: double.parse(targetAmount.toStringAsFixed(2)),
      currentAmount:
          double.parse(currentAmount.clamp(0.0, 1e12).toStringAsFixed(2)),
      currency: currency,
      incomePercent: double.parse(incomePercent.clamp(0.0, 100.0).toStringAsFixed(1)),
      linkedAccountId: linkedAccountId,
    );

    _commit(state.copyWith(goals: <SavingsGoal>[...state.goals, newGoal]));
  }

  /// Обновляет параметры существующей цели.
  void updateGoal(SavingsGoal updated) {
    final normalized = updated.copyWith(
      title: updated.title.trim().isEmpty ? 'Цель' : updated.title.trim(),
      targetAmount:
          double.parse(updated.targetAmount.clamp(1.0, 1e12).toStringAsFixed(2)),
      currentAmount:
          double.parse(updated.currentAmount.clamp(0.0, 1e12).toStringAsFixed(2)),
      incomePercent: double.parse(
        updated.incomePercent.clamp(0.0, 100.0).toStringAsFixed(1),
      ),
    );

    final nextGoals = state.goals.map((g) {
      return g.id == normalized.id ? normalized : g;
    }).toList();

    _commit(state.copyWith(goals: nextGoals));
  }

  /// Удаляет финансовую цель по ID (счета при этом не затрагиваются).
  void deleteGoal(String goalId) {
    final nextGoals = state.goals.where((g) => g.id != goalId).toList();
    _commit(state.copyWith(goals: nextGoals));
  }

  /// Пополняет финансовую цель переводом средств с выбранного счёта.
  /// Если счёт списания отличается от счёта хранения цели — переводит средства между ними
  /// с учётом актуального кросс-курса и записывает операцию в историю.
  bool contributeToGoal({
    required String goalId,
    required String fromAccountId,
    required double amountFromAccount,
    String? note,
  }) {
    if (amountFromAccount <= 0) return false;

    final goalIndex = state.goals.indexWhere((g) => g.id == goalId);
    final fromIndex = state.accounts.indexWhere((a) => a.id == fromAccountId);
    if (goalIndex == -1 || fromIndex == -1) return false;

    final goal = state.goals[goalIndex];
    final fromAccount = state.accounts[fromIndex];
    final accounts = List<Account>.from(state.accounts);
    final goals = List<SavingsGoal>.from(state.goals);
    final transactions = List<Transaction>.from(state.transactions);

    final amountInGoalCurrency = double.parse(
      state.rates
          .convert(amountFromAccount, fromAccount.currency, goal.currency)
          .toStringAsFixed(2),
    );
    if (amountInGoalCurrency <= 0) return false;

    final linkedIndex =
        accounts.indexWhere((a) => a.id == goal.linkedAccountId);
    final txDate = MoneyFormatter.formatIsoDate(DateTime.now());
    final description = (note != null && note.trim().isNotEmpty)
        ? note.trim()
        : 'Пополнение цели «${goal.title}»';

    if (linkedIndex != -1 && fromAccount.id != accounts[linkedIndex].id) {
      final linkedAcc = accounts[linkedIndex];
      final amountInLinkedCurrency = double.parse(
        state.rates
            .convert(amountFromAccount, fromAccount.currency, linkedAcc.currency)
            .toStringAsFixed(2),
      );
      accounts[fromIndex] =
          fromAccount.copyWith(balance: fromAccount.balance - amountFromAccount);
      accounts[linkedIndex] =
          linkedAcc.copyWith(balance: linkedAcc.balance + amountInLinkedCurrency);

      transactions.insert(
        0,
        Transaction(
          id: _nextId('tx_goal'),
          date: txDate,
          type: TransactionType.transfer,
          accountId: fromAccount.id,
          toAccountId: linkedAcc.id,
          amount: double.parse(amountFromAccount.toStringAsFixed(2)),
          convertedAmount: amountInLinkedCurrency,
          currency: fromAccount.currency,
          toCurrency: linkedAcc.currency,
          category: 'Цели',
          description: description,
        ),
      );
    }

    goals[goalIndex] = goal.copyWith(
      currentAmount: double.parse(
        (goal.currentAmount + amountInGoalCurrency).toStringAsFixed(2),
      ),
    );

    _commit(
      state.copyWith(
        accounts: accounts,
        goals: goals,
        transactions: transactions,
      ),
    );
    return true;
  }

  /// Применяет интерактивное предложение отложить процент с последнего дохода по целям
  /// (вызывается исключительно по клику пользователя на кнопку подтверждения в баннере).
  int applyPendingIncomeAllocation() {
    final pending = ref.read(pendingIncomeAllocationProvider);
    if (pending == null || pending.items.isEmpty) return 0;

    var appliedCount = 0;
    for (final item in pending.items) {
      final ok = contributeToGoal(
        goalId: item.goalId,
        fromAccountId: pending.sourceAccountId,
        amountFromAccount: item.debitAmountFromSource,
        note: 'Отложение ${item.percent.toStringAsFixed(item.percent % 1 == 0 ? 0 : 1)}% с дохода → «${item.goalTitle}»',
      );
      if (ok) appliedCount++;
    }

    ref.read(pendingIncomeAllocationProvider.notifier).clear();
    return appliedCount;
  }

  /// Скрывает баннер предложения без каких-либо списаний.
  void dismissPendingIncomeAllocation() {
    ref.read(pendingIncomeAllocationProvider.notifier).clear();
  }

  // ===========================================================================
  // Управление пользовательскими разделами и подразделами расходов
  // ===========================================================================

  /// Создает новый пользовательский раздел расходов (и опциональный первый подраздел).
  bool addExpenseCategory(String category, {String? initialSubCategory}) {
    final trimmed = category.trim();
    if (trimmed.isEmpty) return false;

    final nextTree = _cloneCategoryTree(state.expenseCategories);
    final existingKey = _findCategoryKey(nextTree, trimmed);
    final targetKey = existingKey ?? trimmed;

    nextTree.putIfAbsent(targetKey, () => <String>[]);

    final sub = initialSubCategory?.trim();
    if (sub != null && sub.isNotEmpty) {
      final list = nextTree[targetKey]!;
      if (!list.any((s) => s.toLowerCase() == sub.toLowerCase())) {
        list.add(sub);
      }
    }

    _commit(state.copyWith(expenseCategories: nextTree));
    return true;
  }

  /// Добавляет подраздел в выбранный раздел (если раздела нет — создает его).
  bool addExpenseSubCategory(String category, String subCategory) {
    final trimmedCat = category.trim();
    final trimmedSub = subCategory.trim();
    if (trimmedCat.isEmpty || trimmedSub.isEmpty) return false;

    final nextTree = _cloneCategoryTree(state.expenseCategories);
    final key = _findCategoryKey(nextTree, trimmedCat) ?? trimmedCat;
    final list = nextTree.putIfAbsent(key, () => <String>[]);
    if (list.any((s) => s.toLowerCase() == trimmedSub.toLowerCase())) {
      return false;
    }
    list.add(trimmedSub);
    _commit(state.copyWith(expenseCategories: nextTree));
    return true;
  }

  /// Удаляет подраздел из указанного раздела.
  void deleteExpenseSubCategory(String category, String subCategory) {
    final nextTree = _cloneCategoryTree(state.expenseCategories);
    final key = _findCategoryKey(nextTree, category);
    if (key == null) return;
    nextTree[key] = nextTree[key]!
        .where((s) => s.toLowerCase() != subCategory.trim().toLowerCase())
        .toList();
    _commit(state.copyWith(expenseCategories: nextTree));
  }

  /// Удаляет пользовательский раздел расходов (кроме системного раздела «Другое»).
  void deleteExpenseCategory(String category) {
    final trimmed = category.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'другое') return;
    final nextTree = _cloneCategoryTree(state.expenseCategories);
    final key = _findCategoryKey(nextTree, trimmed);
    if (key == null) return;
    nextTree.remove(key);
    _commit(state.copyWith(expenseCategories: nextTree));
  }

  static Map<String, List<String>> _cloneCategoryTree(
    Map<String, List<String>> source,
  ) {
    return <String, List<String>>{
      for (final entry in source.entries)
        entry.key: List<String>.from(entry.value),
    };
  }

  static String? _findCategoryKey(
    Map<String, List<String>> tree,
    String category,
  ) {
    final lower = category.trim().toLowerCase();
    for (final key in tree.keys) {
      if (key.toLowerCase() == lower) return key;
    }
    return null;
  }

  /// Гарантирует, что раздел и подраздел расхода присутствуют в дереве пользователя
  /// (например, если ИИ предложил новый логичный подраздел при анализе чека).
  static ({
    Map<String, List<String>> tree,
    String category,
    String? subCategory,
  }) _ensureExpenseCategoryPair(
    Map<String, List<String>> currentTree,
    String rawCategory,
    String? rawSubCategory,
  ) {
    final catTrimmed = rawCategory.trim().isEmpty ? 'Другое' : rawCategory.trim();
    final subTrimmed = rawSubCategory?.trim();

    final nextTree = _cloneCategoryTree(currentTree);
    final existingKey = _findCategoryKey(nextTree, catTrimmed);
    final resolvedCategory = existingKey ?? catTrimmed;
    final subs = nextTree.putIfAbsent(resolvedCategory, () => <String>[]);

    String? resolvedSub;
    if (subTrimmed != null && subTrimmed.isNotEmpty) {
      for (final candidate in subs) {
        if (candidate.toLowerCase() == subTrimmed.toLowerCase()) {
          resolvedSub = candidate;
          break;
        }
      }
      if (resolvedSub == null) {
        resolvedSub = subTrimmed;
        subs.add(resolvedSub);
      }
    }

    return (
      tree: nextTree,
      category: resolvedCategory,
      subCategory: resolvedSub,
    );
  }

  // ===========================================================================
  // Операции: строгий учёт без скрытых автосписаний и округления трат
  // ===========================================================================

  /// Добавляет расход, доход или перевод.
  /// Расходы списываются строго со счёта траты без побочных переводов и округления.
  /// При доходе деньги НЕ списываются автоматически: если есть цели с `incomePercent > 0`,
  /// формируется интерактивное предложение в `pendingIncomeAllocationProvider`.
  TransactionActionFeedback? addTransaction({
    required TransactionType type,
    required String accountId,
    String? toAccountId,
    required double amount,
    required String category,
    String? subCategory,
    required String description,
    String? date,
  }) {
    if (amount <= 0) return null;

    final accounts = List<Account>.from(state.accounts);
    final transactions = List<Transaction>.from(state.transactions);
    var nextCategories = state.expenseCategories;

    final accIndex = accounts.indexWhere((a) => a.id == accountId);
    if (accIndex == -1) return null;
    final account = accounts[accIndex];

    final txDate = date ?? MoneyFormatter.formatIsoDate(DateTime.now());
    var hasSuggestion = false;
    late final Transaction createdTx;

    if (type == TransactionType.expense) {
      // Строгое списание только суммы расхода со счёта траты, без скрытых переводов.
      final ensured = _ensureExpenseCategoryPair(
        nextCategories,
        category,
        subCategory,
      );
      nextCategories = ensured.tree;
      accounts[accIndex] = account.copyWith(balance: account.balance - amount);
      createdTx = Transaction(
        id: _nextId('tx'),
        date: txDate,
        type: TransactionType.expense,
        accountId: account.id,
        amount: amount,
        currency: account.currency,
        category: ensured.category,
        subCategory: ensured.subCategory,
        description: description,
      );
      transactions.insert(0, createdTx);
    } else if (type == TransactionType.income) {
      // Строгое зачисление всей суммы дохода на счёт без скрытых автосписаний.
      accounts[accIndex] = account.copyWith(balance: account.balance + amount);
      createdTx = Transaction(
        id: _nextId('tx'),
        date: txDate,
        type: TransactionType.income,
        accountId: account.id,
        amount: amount,
        currency: account.currency,
        category: category,
        subCategory:
            (subCategory != null && subCategory.trim().isNotEmpty)
                ? subCategory.trim()
                : null,
        description: description,
      );
      transactions.insert(0, createdTx);

      // Формируем добровольное предложение отложить % по целям, если у них задан incomePercent > 0.
      final prompt = _buildIncomeAllocationPrompt(
        sourceAccount: account,
        incomeAmount: amount,
      );
      if (prompt != null) {
        ref.read(pendingIncomeAllocationProvider.notifier).setPrompt(prompt);
        hasSuggestion = true;
      }
    } else if (type == TransactionType.transfer) {
      if (toAccountId == null || toAccountId == account.id) return null;
      final toIndex = accounts.indexWhere((a) => a.id == toAccountId);
      if (toIndex == -1) return null;
      final toAccount = accounts[toIndex];

      final converted = double.parse(
        state.rates
            .convert(amount, account.currency, toAccount.currency)
            .toStringAsFixed(2),
      );
      accounts[accIndex] = account.copyWith(balance: account.balance - amount);
      accounts[toIndex] =
          toAccount.copyWith(balance: toAccount.balance + converted);

      createdTx = Transaction(
        id: _nextId('tx'),
        date: txDate,
        type: TransactionType.transfer,
        accountId: account.id,
        toAccountId: toAccount.id,
        amount: amount,
        convertedAmount: converted,
        currency: account.currency,
        toCurrency: toAccount.currency,
        category: category.isEmpty ? 'Перевод' : category,
        description: description.isEmpty
            ? '${account.name} → ${toAccount.name}'
            : description,
      );
      transactions.insert(0, createdTx);
    } else {
      return null;
    }

    _commit(
      state.copyWith(
        accounts: accounts,
        transactions: transactions,
        expenseCategories: nextCategories,
      ),
    );

    final prefix = switch (type) {
      TransactionType.income => '+',
      TransactionType.expense => '−',
      TransactionType.transfer => '⇄ ',
    };
    return TransactionActionFeedback(
      primaryMessage:
          '$prefix${MoneyFormatter.format(amount, account.currency)} (${account.name})',
      hasPendingGoalSuggestion: hasSuggestion,
      transaction: createdTx,
    );
  }

  /// Пакетно добавляет список распознанных операций (например, позиции чека или выписки)
  /// с автоматической конвертацией валюты под выбранный счёт и регистрацией новых подразделов.
  int addBatchTransactions(
    List<GeminiParsedTransaction> items, {
    String? overrideAccountId,
  }) {
    if (items.isEmpty) return 0;

    final accounts = List<Account>.from(state.accounts);
    final transactions = List<Transaction>.from(state.transactions);
    var nextCategories = _cloneCategoryTree(state.expenseCategories);
    var addedCount = 0;

    for (final item in items) {
      if (item.amount <= 0) continue;
      final targetAccountId = overrideAccountId ?? item.accountId;
      final accIndex = accounts.indexWhere((a) => a.id == targetAccountId);
      if (accIndex == -1) continue;
      final account = accounts[accIndex];

      final debitAmount = item.currency == account.currency
          ? double.parse(item.amount.toStringAsFixed(2))
          : double.parse(
              state.rates
                  .convert(item.amount, item.currency, account.currency)
                  .toStringAsFixed(2),
            );
      if (debitAmount <= 0) continue;

      final txDate = item.date ?? MoneyFormatter.formatIsoDate(DateTime.now());
      final ensured = _ensureExpenseCategoryPair(
        nextCategories,
        item.category,
        item.subCategory,
      );
      nextCategories = ensured.tree;

      accounts[accIndex] = account.copyWith(
        balance: account.balance - debitAmount,
      );
      transactions.insert(
        0,
        Transaction(
          id: _nextId('tx'),
          date: txDate,
          type: TransactionType.expense,
          accountId: account.id,
          amount: debitAmount,
          currency: account.currency,
          category: ensured.category,
          subCategory: ensured.subCategory,
          description: item.description.trim().isEmpty
              ? ensured.category
              : item.description.trim(),
        ),
      );
      addedCount++;
    }

    if (addedCount > 0) {
      _commit(
        state.copyWith(
          accounts: accounts,
          transactions: transactions,
          expenseCategories: nextCategories,
        ),
      );
    }
    return addedCount;
  }

  PendingIncomeAllocation? _buildIncomeAllocationPrompt({
    required Account sourceAccount,
    required double incomeAmount,
  }) {
    final eligibleGoals =
        state.goals.where((g) => g.incomePercent > 0).toList();
    if (eligibleGoals.isEmpty) return null;

    final items = <GoalAllocationItem>[];
    var totalDebitInSource = 0.0;
    var totalInUah = 0.0;

    for (final goal in eligibleGoals) {
      final debit = goal.calculateSuggestedAmount(incomeAmount);
      if (debit <= 0) continue;
      final creditInGoal = double.parse(
        state.rates
            .convert(debit, sourceAccount.currency, goal.currency)
            .toStringAsFixed(2),
      );
      final inUah = double.parse(
        state.rates
            .convert(debit, sourceAccount.currency, ChampCurrency.uah)
            .toStringAsFixed(2),
      );
      totalDebitInSource += debit;
      totalInUah += inUah;

      items.add(
        GoalAllocationItem(
          goalId: goal.id,
          goalTitle: goal.title,
          percent: goal.incomePercent,
          debitAmountFromSource: debit,
          creditAmountInGoalCurrency: creditInGoal,
          goalCurrency: goal.currency,
          linkedAccountId: goal.linkedAccountId,
        ),
      );
    }

    if (items.isEmpty) return null;

    return PendingIncomeAllocation(
      sourceAccountId: sourceAccount.id,
      sourceAccountName: sourceAccount.name,
      incomeAmount: incomeAmount,
      incomeCurrency: sourceAccount.currency,
      totalDebitInSourceCurrency:
          double.parse(totalDebitInSource.toStringAsFixed(2)),
      totalSuggestedInUah: double.parse(totalInUah.toStringAsFixed(2)),
      items: items,
    );
  }

  /// Удаляет транзакцию и точно откатывает баланс затронутых счетов.
  void deleteTransaction(String txId) {
    final idx = state.transactions.indexWhere((t) => t.id == txId);
    if (idx == -1) return;

    final tx = state.transactions[idx];
    final accounts = List<Account>.from(state.accounts);
    final transactions = List<Transaction>.from(state.transactions)
      ..removeAt(idx);

    final accIndex = accounts.indexWhere((a) => a.id == tx.accountId);
    if (accIndex != -1) {
      final acc = accounts[accIndex];
      if (tx.type == TransactionType.expense) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance + tx.amount);
      } else if (tx.type == TransactionType.income) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance - tx.amount);
      } else if (tx.type == TransactionType.transfer) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance + tx.amount);
        if (tx.toAccountId != null) {
          final toIdx = accounts.indexWhere((a) => a.id == tx.toAccountId);
          if (toIdx != -1) {
            final toAcc = accounts[toIdx];
            final rollbackAmount = tx.convertedAmount ?? tx.amount;
            accounts[toIdx] = toAcc.copyWith(
              balance: toAcc.balance - rollbackAmount,
            );
          }
        }
      }
    }

    _commit(state.copyWith(accounts: accounts, transactions: transactions));
  }

  /// Мгновенно переносит существующую транзакцию на другой кошелёк с точным
  /// откатом старого счёта и пересчётом баланса нового счёта (включая конвертацию валют).
  Transaction? reassignTransactionAccount({
    required String txId,
    required String newAccountId,
  }) {
    final txIdx = state.transactions.indexWhere((t) => t.id == txId);
    if (txIdx == -1) return null;

    final tx = state.transactions[txIdx];
    if (tx.accountId == newAccountId) return tx;
    if (tx.type == TransactionType.transfer && tx.toAccountId == newAccountId) {
      return null;
    }

    final accounts = List<Account>.from(state.accounts);
    final oldIdx = accounts.indexWhere((a) => a.id == tx.accountId);
    final newIdx = accounts.indexWhere((a) => a.id == newAccountId);
    if (newIdx == -1) return null;

    // 1. Откатываем влияние исходной операции со старого счёта (и целевого при переводе).
    if (oldIdx != -1) {
      final oldAcc = accounts[oldIdx];
      if (tx.type == TransactionType.expense) {
        accounts[oldIdx] = oldAcc.copyWith(balance: oldAcc.balance + tx.amount);
      } else if (tx.type == TransactionType.income) {
        accounts[oldIdx] = oldAcc.copyWith(balance: oldAcc.balance - tx.amount);
      } else if (tx.type == TransactionType.transfer) {
        accounts[oldIdx] = oldAcc.copyWith(balance: oldAcc.balance + tx.amount);
        if (tx.toAccountId != null) {
          final toIdx = accounts.indexWhere((a) => a.id == tx.toAccountId);
          if (toIdx != -1) {
            final toAcc = accounts[toIdx];
            final rollbackAmount = tx.convertedAmount ?? tx.amount;
            accounts[toIdx] = toAcc.copyWith(
              balance: toAcc.balance - rollbackAmount,
            );
          }
        }
      }
    }

    // 2. Пересчитываем сумму в валюте нового счёта и применяем к его балансу.
    final newAcc = accounts[newIdx];
    final nextAmount = tx.currency == newAcc.currency
        ? tx.amount
        : double.parse(
            state.rates
                .convert(tx.amount, tx.currency, newAcc.currency)
                .toStringAsFixed(2),
          );

    double? nextConverted = tx.convertedAmount;
    ChampCurrency? nextToCurrency = tx.toCurrency;

    if (tx.type == TransactionType.expense) {
      accounts[newIdx] = newAcc.copyWith(balance: newAcc.balance - nextAmount);
    } else if (tx.type == TransactionType.income) {
      accounts[newIdx] = newAcc.copyWith(balance: newAcc.balance + nextAmount);
    } else if (tx.type == TransactionType.transfer && tx.toAccountId != null) {
      final toIdx = accounts.indexWhere((a) => a.id == tx.toAccountId);
      if (toIdx == -1) return null;
      final toAcc = accounts[toIdx];
      final converted = double.parse(
        state.rates
            .convert(nextAmount, newAcc.currency, toAcc.currency)
            .toStringAsFixed(2),
      );
      accounts[newIdx] = newAcc.copyWith(balance: newAcc.balance - nextAmount);
      accounts[toIdx] = toAcc.copyWith(balance: toAcc.balance + converted);
      nextConverted = converted;
      nextToCurrency = toAcc.currency;
    }

    final updatedTx = Transaction(
      id: tx.id,
      date: tx.date,
      type: tx.type,
      accountId: newAcc.id,
      toAccountId: tx.toAccountId,
      amount: nextAmount,
      convertedAmount: nextConverted,
      currency: newAcc.currency,
      toCurrency: nextToCurrency,
      category: tx.category,
      subCategory: tx.subCategory,
      description: tx.description,
    );

    final transactions = List<Transaction>.from(state.transactions);
    transactions[txIdx] = updatedTx;

    _commit(state.copyWith(accounts: accounts, transactions: transactions));
    return updatedTx;
  }

  Future<void> resetToDefaults() async {
    ref.read(pendingIncomeAllocationProvider.notifier).clear();
    await ref.read(storageServiceProvider).clearState();
    _commit(StorageService.createDefaultState());
  }

  /// Переводит приложение в полностью пустой режим «с чистого листа»:
  /// очищает все кошельки (`accounts: []`), историю транзакций и цели,
  /// сохраняет чистое состояние в `StorageService` и отвязывает текущую облачную сессию,
  /// чтобы новый пользователь мог зарегистрировать свой аккаунт с нуля.
  Future<void> resetToCleanSlate() async {
    _remotePushDebounce?.cancel();
    ref.read(pendingIncomeAllocationProvider.notifier).clear();

    // Отвязываем текущую облачную сессию (сохраняя URL сервера для быстрой регистрации нового аккаунта).
    if (ref.read(vaultSyncStateProvider).isConnected) {
      await ref.read(vaultSyncStateProvider.notifier).clearSession(
            keepServerUrl: true,
          );
    }

    final cleanState = StorageService.createEmptyState().copyWith(
      themeMode: state.themeMode,
      rates: state.rates,
    );

    state = cleanState;
    final storage = ref.read(storageServiceProvider);
    final now = DateTime.now().toUtc();
    await storage.saveState(cleanState);
    await storage.saveLocalUpdatedAt(now);
  }

  String exportBackupJson() {
    return ref.read(storageServiceProvider).exportJson(state);
  }

  void importBackupJson(String rawJson) {
    ref.read(pendingIncomeAllocationProvider.notifier).clear();
    final imported = ref.read(storageServiceProvider).importJson(rawJson);
    _commit(imported);
  }

  /// Формирует динамический инсайт финансового AI-советника по текущему портфелю.
  String buildAiAdvisorInsight() {
    final creditCardsWithDebt = state.accounts
        .where((a) => a.isCredit && a.usedCredit > 0)
        .toList()
      ..sort((a, b) => b.usedCredit.compareTo(a.usedCredit));

    if (creditCardsWithDebt.isNotEmpty) {
      final topCard = creditCardsWithDebt.first;
      final totalUsedUah = creditCardsWithDebt.fold<double>(
        0.0,
        (sum, acc) =>
            sum +
            state.rates.convert(acc.usedCredit, acc.currency, ChampCurrency.uah),
      );
      if (creditCardsWithDebt.length == 1) {
        return 'Кредитный лимит «${topCard.name}» использован на '
            '${topCard.creditUtilizationPercent}% '
            '(${MoneyFormatter.format(topCard.usedCredit, topCard.currency)}). '
            'Рекомендуется погасить задолженность до 25 числа для сохранения льготного периода.';
      }
      return 'Суммарный кредитный долг по ${creditCardsWithDebt.length} картам составляет '
          '${MoneyFormatter.format(totalUsedUah, ChampCurrency.uah)} '
          '(наибольшая нагрузка — ${topCard.name}: ${topCard.creditUtilizationPercent}%). '
          'Контролируйте льготный период.';
    }

    final usdtAcc = state.accountById('whitebit_usdt');
    final eurAcc = state.accountById('cash_eur');
    final hardCurrencyUah = state.rates.convert(
          usdtAcc?.balance ?? 0,
          ChampCurrency.usdt,
          ChampCurrency.uah,
        ) +
        state.rates.convert(
          eurAcc?.balance ?? 0,
          ChampCurrency.eur,
          ChampCurrency.uah,
        );
    if (hardCurrencyUah > 50000) {
      return 'Валютная подушка (USDT + EUR) эквивалентна '
          '${MoneyFormatter.format(hardCurrencyUah, ChampCurrency.uah)}. '
          'Отличная защита капитала от инфляционных колебаний.';
    }

    if (state.goals.isNotEmpty) {
      final activeGoal = state.goals.first;
      if (activeGoal.remainingAmount > 0) {
        return 'До цели «${activeGoal.title}» осталось накопить '
            '${MoneyFormatter.format(activeGoal.remainingAmount, activeGoal.currency)} '
            '(прогресс ${activeGoal.progressPercent}%).';
      }
      return 'Цель «${activeGoal.title}» достигнута на 100%! '
          'Можно повысить ориентир или создать новую цель в разделе «Цели».';
    }

    return 'Финансовый баланс стабилен. Используйте умный ввод для быстрого учета ежедневных операций.';
  }
}
