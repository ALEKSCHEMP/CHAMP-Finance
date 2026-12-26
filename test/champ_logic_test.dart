import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:champ_finance/features/savings_analytics/analytics_panel.dart';
import 'package:champ_finance/features/smart_input/smart_input_parser.dart';
import 'package:champ_finance/models/models.dart';
import 'package:champ_finance/services/biometric_auth_service.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/gemini_ai_service.dart';
import 'package:champ_finance/services/image_normalizer_bridge.dart';
import 'package:champ_finance/services/rates_service.dart';
import 'package:champ_finance/services/remote_vault_service.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('StorageService и 8 предзаполненных UA-счетов', () {
    test('загружает 8 счетов (включая ПриватБанк • Для выплат) и точно рассчитывает Net Worth с учетом кредитного лимита',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      // Чистый первый запуск нового пользователя всегда пустой.
      final fresh = storage.loadState();
      expect(fresh.accounts, isEmpty);
      expect(fresh.isCleanSlateMode, isTrue);

      // Стандартный UA-шаблон сохраняет 8 счетов и точный Net Worth.
      final state = StorageService.createDefaultState();

      expect(state.accounts.length, 8);
      expect(
        state.accounts.map((a) => a.id).toList(),
        <String>[
          'mono_black',
          'mono_white',
          'privat_credit',
          'privat_payout',
          'privat_envelope',
          'cash_uah',
          'cash_eur',
          'whitebit_usdt',
        ],
      );

      final privatPayout = state.accountById('privat_payout')!;
      expect(privatPayout.name, 'ПриватБанк • Для выплат');
      expect(privatPayout.isCredit, isFalse);
      expect(privatPayout.currency, ChampCurrency.uah);
      expect(privatPayout.balance, 0.0);

      final privat = state.accountById('privat_credit')!;
      expect(privat.usedCredit, 8500.0);
      expect(privat.ownFunds, 0.0);
      expect(privat.creditUtilizationPercent, 17);

      final envelope = state.accountById('privat_envelope')!;
      expect(envelope.goalProgressPercent, 53);

      // Кредитный долг ПриватБанка составляет 8 500 ₴.
      expect(state.totalDebtInBase, closeTo(8500.0, 0.01));
      expect(
        state.netWorthInBase,
        closeTo(state.totalAssetsInBase - 8500.0, 0.01),
      );
    });

    test('экспортирует и импортирует JSON-состояние без потери данных',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final original = StorageService.createDefaultState();

      final jsonStr = storage.exportJson(original);
      final restored = storage.importJson(jsonStr);

      expect(restored.accounts.length, original.accounts.length);
      expect(restored.transactions.length, original.transactions.length);
      expect(restored.rates.usd, original.rates.usd);
      expect(restored.goals.length, original.goals.length);
      expect(restored.goals.first.title, original.goals.first.title);
      expect(
        restored.goals.first.incomePercent,
        original.goals.first.incomePercent,
      );
    });
  });

  group('CHAMP AI SmartInputParser', () {
    test('распознает расход по Monobank Black', () {
      final parsed = SmartInputParser.parse('Кофе 125 грн с моно черной');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.expense);
      expect(parsed.amount, 125.0);
      expect(parsed.accountId, 'mono_black');
      expect(parsed.category, 'Кафе и рестораны');
    });

    test('распознает продукты по Monobank White', () {
      final parsed =
          SmartInputParser.parse('Продукты Сильпо 845 грн моно белая');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.expense);
      expect(parsed.amount, 845.0);
      expect(parsed.accountId, 'mono_white');
      expect(parsed.category, 'Продукты');
    });

    test('распознает криптодоход на WhiteBIT USDT', () {
      final parsed = SmartInputParser.parse('Зарплата 1200 USDT на WhiteBIT');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.income);
      expect(parsed.amount, 1200.0);
      expect(parsed.accountId, 'whitebit_usdt');
      expect(parsed.detectedCurrency, ChampCurrency.usdt);
    });

    test('распознает «приват» и синонимы карты для выплат на дебетовую privat_payout, а кредитку — на privat_credit', () {
      for (final phrase in <String>[
        'Такси 210 грн приват',
        'Такси 210 грн приват выплат',
        'Такси 210 грн карта для выплат',
        'Такси 210 грн дебетовая приват',
        'Зарплата 25000 грн зарплатная приват',
      ]) {
        final parsed = SmartInputParser.parse(phrase);
        expect(parsed, isNotNull, reason: phrase);
        expect(parsed!.accountId, 'privat_payout', reason: phrase);
      }

      for (final phrase in <String>[
        'Такси 210 грн приват кредитка',
        'Продукты 500 грн универсальная',
        'Кофе 95 грн с кредитной приват',
      ]) {
        final parsed = SmartInputParser.parse(phrase);
        expect(parsed, isNotNull, reason: phrase);
        expect(parsed!.accountId, 'privat_credit', reason: phrase);
      }
    });

    test('распознает перевод в ПриватБанк Конверт', () {
      final parsed = SmartInputParser.parse('Перевод 1000 грн в конверт');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.transfer);
      expect(parsed.accountId, 'mono_black');
      expect(parsed.toAccountId, 'privat_envelope');
      expect(parsed.amount, 1000.0);
    });

    test('возвращает null, если в строке нет числовой суммы', () {
      expect(SmartInputParser.parse('Кофе с моно черной'), isNull);
    });
  });

  group('RatesService: парсинг НБУ/Monobank/WhiteBIT, троттлинг и офлайн-кэш',
      () {
    test('корректно парсит JSON-ответы НБУ, Monobank и WhiteBIT', () {
      final nbuJson = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{'r030': 840, 'cc': 'USD', 'rate': 41.7321},
        <String, dynamic>{'r030': 978, 'cc': 'EUR', 'rate': 45.1289},
        <String, dynamic>{'r030': 985, 'cc': 'PLN', 'rate': 10.45},
      ]);
      final nbu = RatesService.parseNbuResponse(nbuJson);
      expect(nbu.usd, 41.73);
      expect(nbu.eur, 45.13);

      final monoJson = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'currencyCodeA': 840,
          'currencyCodeB': 980,
          'rateBuy': 41.60,
          'rateSell': 42.05,
        },
        <String, dynamic>{
          'currencyCodeA': 978,
          'currencyCodeB': 980,
          'rateBuy': 44.95,
          'rateSell': 45.65,
        },
        // Кросс-пара EUR/USD не должна перезаписывать пары к UAH (980).
        <String, dynamic>{
          'currencyCodeA': 978,
          'currencyCodeB': 840,
          'rateBuy': 1.07,
          'rateSell': 1.09,
        },
      ]);
      final mono = RatesService.parseMonobankResponse(monoJson);
      expect(mono.usdBuy, 41.60);
      expect(mono.usdSell, 42.05);
      expect(mono.eurBuy, 44.95);
      expect(mono.eurSell, 45.65);

      final whiteBitJson = jsonEncode(<String, dynamic>{
        'USDT_UAH': <String, dynamic>{'last_price': '42.184'},
      });
      final usdt = RatesService.parseWhiteBitUsdtResponse(whiteBitJson);
      expect(usdt, 42.18);
    });

    test(
        'загружает живые курсы, сохраняет их в кэш StorageService и соблюдает 5-минутный троттлинг Monobank',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      var currentTime = DateTime.utc(2026, 12, 19, 19, 40);
      var monoHits = 0;

      final mockClient = MockClient((http.Request request) async {
        final host = request.url.host;
        if (host == 'bank.gov.ua') {
          return http.Response(
            jsonEncode(<Map<String, dynamic>>[
              <String, dynamic>{'cc': 'USD', 'rate': 41.70},
              <String, dynamic>{'cc': 'EUR', 'rate': 45.10},
            ]),
            200,
          );
        }
        if (host == 'api.monobank.ua') {
          monoHits++;
          return http.Response(
            jsonEncode(<Map<String, dynamic>>[
              <String, dynamic>{
                'currencyCodeA': 840,
                'currencyCodeB': 980,
                'rateBuy': 41.65,
                'rateSell': 42.10,
              },
              <String, dynamic>{
                'currencyCodeA': 978,
                'currencyCodeB': 980,
                'rateBuy': 45.00,
                'rateSell': 45.75,
              },
            ]),
            200,
          );
        }
        if (host == 'whitebit.com') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'USDT_UAH': <String, dynamic>{'last_price': '42.25'},
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final service = RatesService(
        httpClient: mockClient,
        storageService: storage,
        nowProvider: () => currentTime,
      );
      addTearDown(service.dispose);

      // 1-й запрос: все 3 источника отвечают, кэш сохраняется.
      final first = await service.fetchLiveRates();
      expect(first.didUpdateFromNetwork, isTrue);
      expect(first.usedOfflineCache, isFalse);
      expect(first.monobankThrottled, isFalse);
      expect(monoHits, 1);
      expect(first.snapshot.usd, 42.10);
      expect(first.snapshot.eur, 45.75);
      expect(first.snapshot.usdt, 42.25);
      expect(first.snapshot.usdBuy, 41.65);
      expect(first.snapshot.nbuUsd, 41.70);
      expect(first.snapshot.source, 'Monobank / НБУ');

      // Проверяем, что кэш сохранен в SharedPreferences и подхватывается при старте.
      final cached = storage.loadCachedRates();
      expect(cached, isNotNull);
      expect(cached!.usd, 42.10);
      final restoredState = storage.loadState();
      expect(restoredState.rates.usd, 42.10);
      expect(restoredState.rates.isOfflineCache, isTrue);

      // 2-й запрос через 2 минуты: Monobank должен быть заблокирован троттлингом.
      currentTime = currentTime.add(const Duration(minutes: 2));
      expect(service.canQueryMonobank(), isFalse);
      final second = await service.fetchLiveRates();
      expect(monoHits, 1);
      expect(second.monobankThrottled, isTrue);
      expect(second.snapshot.usd, 42.10);

      // 3-й запрос через 6 минут от первого: Monobank снова доступен.
      currentTime = currentTime.add(const Duration(minutes: 4));
      expect(service.canQueryMonobank(), isTrue);
      final third = await service.fetchLiveRates();
      expect(monoHits, 2);
      expect(third.monobankThrottled, isFalse);
    });

    test('откатывается на офлайн-кэш при обрыве сети или HTTP 429', () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      final savedSnapshot = CurrencyRatesSnapshot(
        usd: 42.30,
        eur: 45.90,
        usdt: 42.40,
        usdBuy: 41.80,
        usdSell: 42.30,
        nbuUsd: 41.95,
        source: 'Monobank / НБУ',
        isOfflineCache: false,
        updatedAt: DateTime.utc(2026, 12, 19, 18, 15),
      );
      await storage.saveCachedRates(savedSnapshot);

      // Сценарий 1: полный обрыв сети (SocketException) на всех хостах.
      final offlineClient = MockClient((_) async {
        throw const SocketException('Нет доступа к сети');
      });
      final offlineService = RatesService(
        httpClient: offlineClient,
        storageService: storage,
        nowProvider: () => DateTime.utc(2026, 12, 19, 20, 00),
      );
      addTearDown(offlineService.dispose);

      final offlineResult = await offlineService.fetchLiveRates();
      expect(offlineResult.didUpdateFromNetwork, isFalse);
      expect(offlineResult.usedOfflineCache, isTrue);
      expect(offlineResult.snapshot.isOfflineCache, isTrue);
      expect(offlineResult.snapshot.usd, 42.30);
      expect(offlineResult.snapshot.eur, 45.90);
      expect(offlineResult.snapshot.usdt, 42.40);

      // Сценарий 2: Monobank вернул 429, НБУ и WhiteBIT тоже недоступны -> кэш сохраняется.
      final rateLimitClient = MockClient((http.Request request) async {
        if (request.url.host == 'api.monobank.ua') {
          return http.Response('{"errorDescription":"Too many requests"}', 429);
        }
        return http.Response('Service Unavailable', 503);
      });
      final limitService = RatesService(
        httpClient: rateLimitClient,
        storageService: storage,
        nowProvider: () => DateTime.utc(2026, 12, 19, 20, 10),
      );
      addTearDown(limitService.dispose);

      final limitResult = await limitService.fetchLiveRates();
      expect(limitResult.usedOfflineCache, isTrue);
      expect(limitResult.monobankRateLimited, isTrue);
      expect(limitResult.snapshot.usd, 42.30);
      expect(limitResult.snapshot.isOfflineCache, isTrue);
    });
  });

  group('ChampStateNotifier: цели, отсутствие скрытых списаний и откат', () {
    test('списывает расход строго со счёта траты без скрытого округления и переводов',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveState(StorageService.createDefaultState());
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final beforeState = container.read(champStateProvider);
      final beforeMono = beforeState.accountById('mono_black')!.balance;
      final beforeEnv = beforeState.accountById('privat_envelope')!.balance;
      final beforeTxCount = beforeState.transactions.length;

      final feedback = container.read(champStateProvider.notifier).addTransaction(
            type: TransactionType.expense,
            accountId: 'mono_black',
            amount: 125.0,
            category: 'Кафе и рестораны',
            description: 'Кофе',
          );

      expect(feedback, isNotNull);
      expect(feedback!.hasPendingGoalSuggestion, isFalse);

      final afterState = container.read(champStateProvider);
      // Строгое списание ровно 125 ₴: никакого округления и никаких переводов в Конверт.
      expect(
        afterState.accountById('mono_black')!.balance,
        closeTo(beforeMono - 125.0, 0.01),
      );
      expect(
        afterState.accountById('privat_envelope')!.balance,
        closeTo(beforeEnv, 0.01),
      );
      expect(afterState.transactions.length, beforeTxCount + 1);
      expect(container.read(pendingIncomeAllocationProvider), isNull);
    });

    test(
        'доход не списывается автоматически, а формирует предложение отложить по целям с подтверждением в 1 клик',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveState(StorageService.createDefaultState());
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(champStateProvider.notifier);
      final beforeWhite =
          container.read(champStateProvider).accountById('mono_white')!.balance;
      final beforeEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;
      final beforeGoal =
          container.read(champStateProvider).goalById('goal_reserve')!.currentAmount;

      // 1. Добавляем доход 1000 ₴: деньги полностью зачисляются без скрытого списания.
      final feedback = notifier.addTransaction(
        type: TransactionType.income,
        accountId: 'mono_white',
        amount: 1000.0,
        category: 'Зарплата / Фриланс',
        description: 'Фриланс',
      );
      expect(feedback?.hasPendingGoalSuggestion, isTrue);

      var state = container.read(champStateProvider);
      expect(
        state.accountById('mono_white')!.balance,
        closeTo(beforeWhite + 1000.0, 0.01),
      );
      expect(
        state.accountById('privat_envelope')!.balance,
        closeTo(beforeEnv, 0.01),
      );

      // Проверяем сформированное предложение (10% от 1000 ₴ = 100 ₴).
      final pending = container.read(pendingIncomeAllocationProvider);
      expect(pending, isNotNull);
      expect(pending!.totalSuggestedInUah, closeTo(100.0, 0.01));
      expect(pending.items.length, 1);
      expect(pending.items.first.goalId, 'goal_reserve');

      // 2. Подтверждаем предложение в один клик.
      final applied = notifier.applyPendingIncomeAllocation();
      expect(applied, 1);
      expect(container.read(pendingIncomeAllocationProvider), isNull);

      state = container.read(champStateProvider);
      expect(
        state.accountById('mono_white')!.balance,
        closeTo(beforeWhite + 900.0, 0.01),
      );
      expect(
        state.accountById('privat_envelope')!.balance,
        closeTo(beforeEnv + 100.0, 0.01),
      );
      expect(
        state.goalById('goal_reserve')!.currentAmount,
        closeTo(beforeGoal + 100.0, 0.01),
      );

      // 3. Откат последних двух транзакций (перевод на цель + доход) восстанавливает балансы счетов.
      final txList = state.transactions;
      notifier.deleteTransaction(txList[0].id);
      notifier.deleteTransaction(txList[1].id);
      state = container.read(champStateProvider);
      expect(
        state.accountById('mono_white')!.balance,
        closeTo(beforeWhite, 0.01),
      );
      expect(
        state.accountById('privat_envelope')!.balance,
        closeTo(beforeEnv, 0.01),
      );
    });

    test('поддерживает создание, редактирование, ручное пополнение и удаление целей',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveState(StorageService.createDefaultState());
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(champStateProvider.notifier);

      // Создаем цель в EUR с 0% (ручное накопление).
      notifier.addGoal(
        title: 'Отпуск в Европе',
        targetAmount: 2000.0,
        currency: ChampCurrency.eur,
        incomePercent: 0.0,
        linkedAccountId: 'cash_eur',
      );

      var state = container.read(champStateProvider);
      expect(state.goals.length, 2);
      final created = state.goals.last;
      expect(created.title, 'Отпуск в Европе');
      expect(created.currency, ChampCurrency.eur);
      expect(created.incomePercent, 0.0);

      // Редактируем цель: задаем 5% от дохода и цель 2500 EUR.
      notifier.updateGoal(
        created.copyWith(targetAmount: 2500.0, incomePercent: 5.0),
      );
      state = container.read(champStateProvider);
      final edited = state.goalById(created.id)!;
      expect(edited.targetAmount, 2500.0);
      expect(edited.incomePercent, 5.0);

      // Пополняем цель с Monobank White на 4480 UAH (курс EUR = 44.80 -> +100 EUR).
      final beforeWhite = state.accountById('mono_white')!.balance;
      final beforeEur = state.accountById('cash_eur')!.balance;
      final ok = notifier.contributeToGoal(
        goalId: edited.id,
        fromAccountId: 'mono_white',
        amountFromAccount: 4480.0,
      );
      expect(ok, isTrue);

      state = container.read(champStateProvider);
      expect(
        state.accountById('mono_white')!.balance,
        closeTo(beforeWhite - 4480.0, 0.01),
      );
      expect(
        state.accountById('cash_eur')!.balance,
        closeTo(beforeEur + 100.0, 0.01),
      );
      expect(state.goalById(edited.id)!.currentAmount, closeTo(100.0, 0.01));

      // Удаляем созданную цель.
      notifier.deleteGoal(edited.id);
      expect(container.read(champStateProvider).goals.length, 1);
    });

    test('защищает ручное обновление курсов от спама кликами (cooldown)',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final mockClient = MockClient((http.Request req) async {
        if (req.url.host == 'bank.gov.ua') {
          return http.Response(
            jsonEncode(<Map<String, dynamic>>[
              <String, dynamic>{'cc': 'USD', 'rate': 41.80},
              <String, dynamic>{'cc': 'EUR', 'rate': 45.20},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          ratesServiceProvider.overrideWithValue(
            RatesService(httpClient: mockClient, storageService: storage),
          ),
        ],
      );
      addTearDown(container.dispose);

      final first = await container
          .read(champStateProvider.notifier)
          .refreshLiveRates(manual: true);
      expect(first.blockedByCooldown, isFalse);
      expect(first.updated, isTrue);

      // Повторное немедленное нажатие должно быть заблокировано защитой от спама.
      final second = await container
          .read(champStateProvider.notifier)
          .refreshLiveRates(manual: true);
      expect(second.blockedByCooldown, isTrue);
    });

    test(
        'resetToCleanSlate очищает профиль до пустого листа, отвязывает облачную сессию и не подмешивает чужие карты после перезапуска',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveState(StorageService.createDefaultState());
      await storage.saveRemoteVaultConfig(
        const RemoteVaultConfig(
          serverUrl: 'https://api.example.com',
          username: 'owner',
          userId: 'user-1',
          jwtToken: 'jwt-secret-token',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      // Изначально загружен старый профиль с 8 счетами и активным облаком.
      final before = container.read(champStateProvider);
      expect(before.accounts.length, 8);
      expect(before.transactions, isNotEmpty);
      expect(container.read(vaultSyncStateProvider).isConnected, isTrue);

      // Выполняем очистку к чистому листу.
      await container.read(champStateProvider.notifier).resetToCleanSlate();

      final clean = container.read(champStateProvider);
      expect(clean.isCleanSlateMode, isTrue);
      expect(clean.accounts, isEmpty);
      expect(clean.transactions, isEmpty);
      expect(clean.goals, isEmpty);
      expect(clean.netWorthInBase, 0.0);
      expect(clean.totalAssetsInBase, 0.0);
      expect(clean.totalDebtInBase, 0.0);
      // Облачная сессия отвязана, но URL сервера сохранён.
      expect(container.read(vaultSyncStateProvider).isConnected, isFalse);
      expect(
        container.read(vaultSyncStateProvider).config.serverUrl,
        'https://api.example.com',
      );

      // Имитируем перезапуск приложения: после рестарта не должно появиться privat_payout или чужих счетов.
      final restartedContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
      );
      addTearDown(restartedContainer.dispose);

      final reloaded = restartedContainer.read(champStateProvider);
      expect(reloaded.isCleanSlateMode, isTrue);
      expect(reloaded.accounts, isEmpty);
      expect(reloaded.transactions, isEmpty);
      expect(reloaded.goals, isEmpty);
      expect(reloaded.netWorthInBase, 0.0);
    });

    test('точно конвертирует валюты через RatesService', () {
      final service = RatesService();
      addTearDown(service.dispose);

      final usdToUah = service.convert(
        amount: 100,
        from: ChampCurrency.usd,
        to: ChampCurrency.uah,
      );
      expect(usdToUah, closeTo(4150.0, 0.01));
    });
  });

  group('GeminiAiService: мульти-транзакции, Vision OCR и бесшовный fallback',
      () {
    test('разбирает мульти-транзакцию из Structured JSON ответа Gemini',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-key-123');
      final accounts = StorageService.createDefaultState().accounts;

      String? sentQueryKey;
      final mockClient = MockClient((http.Request request) async {
        sentQueryKey = request.url.queryParameters['key'];
        expect(
          request.url.toString(),
          contains('models/gemini-3.8-flash:generateContent'),
        );

        final structuredPayload = jsonEncode(<String, dynamic>{
          'transactions': <Map<String, dynamic>>[
            <String, dynamic>{
              'amount': 125.5,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Кафе и рестораны',
              'accountId': 'mono_black',
              'accountName': 'Monobank Black',
              'description': 'Кофе в кофейне',
              'date': '2026-12-19',
            },
            <String, dynamic>{
              'amount': 210,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Транспорт и такси',
              'accountName': 'ПриватБанк Универсальная',
              'description': 'Такси Uklon',
            },
            <String, dynamic>{
              'amount': 450,
              'currency': 'USDT',
              'type': 'income',
              'category': 'Зарплата / Фриланс',
              'accountName': 'WhiteBIT USDT',
              'description': 'Оплата этапа разработки',
            },
          ],
        });

        final geminiEnvelope = jsonEncode(<String, dynamic>{
          'candidates': <Map<String, dynamic>>[
            <String, dynamic>{
              'content': <String, dynamic>{
                'parts': <Map<String, dynamic>>[
                  <String, dynamic>{'text': structuredPayload},
                ],
              },
            },
          ],
        });
        return http.Response.bytes(
          utf8.encode(geminiEnvelope),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final result = await service.parseNaturalLanguageTransactions(
        'Кофе 125.5 грн с моно черной, такси 210 грн приват кредитка и пришло 450 USDT на WhiteBIT',
        accounts,
      );

      expect(sentQueryKey, 'AIza-test-key-123');
      expect(result.usedGemini, isTrue);
      expect(result.transactions.length, 3);

      expect(result.transactions[0].amount, 125.5);
      expect(result.transactions[0].accountId, 'mono_black');
      expect(result.transactions[0].category, 'Кафе и рестораны');
      expect(result.transactions[0].date, '2026-12-19');

      expect(result.transactions[1].amount, 210.0);
      expect(result.transactions[1].accountId, 'privat_credit');
      expect(result.transactions[1].category, 'Транспорт и такси');

      expect(result.transactions[2].type, TransactionType.income);
      expect(result.transactions[2].currency, ChampCurrency.usdt);
      expect(result.transactions[2].accountId, 'whitebit_usdt');
    });

    test('распознает фискальный чек по изображению через Gemini Vision',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-vision-key');
      final accounts = StorageService.createDefaultState().accounts;

      Map<String, dynamic>? capturedBody;
      final mockClient = MockClient((http.Request request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        final receiptJson = jsonEncode(<String, dynamic>{
          'amount': 389.40,
          'currency': 'UAH',
          'merchant': 'Сільпо',
          'description': 'Продукты и кофе',
          'category': 'Продукты',
          'date': '2026-12-19',
          'accountId': 'mono_black',
        });
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': receiptJson},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final fakeImage = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
      final result = await service.parseReceiptImage(
        fakeImage,
        'image/jpeg',
        accounts,
      );

      expect(result.usedGemini, isTrue);
      expect(result.transactions.length, 1);
      expect(result.transactions.first.amount, 389.40);
      expect(result.transactions.first.category, 'Продукты');
      expect(result.transactions.first.description, contains('Сільпо'));
      expect(result.transactions.first.date, '2026-12-19');

      // Проверяем, что байты изображения переданы в каноническом inlineData (camelCase) в формате base64.
      final parts = ((capturedBody!['contents'] as List<dynamic>).first
          as Map<String, dynamic>)['parts'] as List<dynamic>;
      final inlineData =
          (parts[1] as Map<String, dynamic>)['inlineData'] as Map<String, dynamic>;
      expect(inlineData['mimeType'], 'image/jpeg');
      expect(inlineData['data'], base64Encode(fakeImage));
    });

    test(
        'бесшовно переключается на локальный SmartInputParser при пустом ключе и при ошибке сети',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final accounts = StorageService.createDefaultState().accounts;

      var networkCalls = 0;
      final failingClient = MockClient((_) async {
        networkCalls++;
        throw const SocketException('Нет интернета');
      });

      final service = GeminiAiService(
        httpClient: failingClient,
        storageService: storage,
        retryDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(service.dispose);

      // 1. Ключ пуст -> HTTP-запрос вообще не уходит, срабатывает локальный парсер.
      expect(storage.hasGeminiApiKey(), isFalse);
      final noKeyResult = await service.parseNaturalLanguageTransactions(
        'Кофе 125 грн с моно черной; Такси 210 грн приват',
        accounts,
      );
      expect(networkCalls, 0);
      expect(noKeyResult.usedGemini, isFalse);
      expect(noKeyResult.transactions.length, 2);
      expect(noKeyResult.transactions[0].amount, 125.0);
      expect(noKeyResult.transactions[0].accountId, 'mono_black');
      expect(noKeyResult.transactions[1].amount, 210.0);
      expect(noKeyResult.transactions[1].accountId, 'privat_payout');

      // 2. Ключ задан, но сеть недоступна -> 1 попытка + 2 авто-ретрая и бесшовный fallback без исключений.
      await storage.saveGeminiApiKey('AIza-offline-key');
      expect(storage.hasGeminiApiKey(), isTrue);
      final offlineResult = await service.parseNaturalLanguageTransactions(
        'Продукты Сильпо 845 грн моно белая',
        accounts,
      );
      expect(networkCalls, 3);
      expect(offlineResult.usedGemini, isFalse);
      expect(offlineResult.transactions.length, 1);
      expect(offlineResult.transactions.first.amount, 845.0);
      expect(offlineResult.transactions.first.accountId, 'mono_white');
      expect(offlineResult.transactions.first.category, 'Продукты');

      // 3. Проверка подключения возвращает понятную ошибку сети без падения.
      final check = await service.testConnection('AIza-offline-key');
      expect(check.ok, isFalse);
      expect(check.message, contains('Не удалось подключиться'));
    });
  });

  group('Кредитные карты (Monobank Black и ПриватБанк Универсальная)', () {
    test('обе карты имеют тип кредитной карты по умолчанию и при миграции',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final defaults = StorageService.createDefaultState();

      final monoBlack = defaults.accountById('mono_black')!;
      final privat = defaults.accountById('privat_credit')!;
      expect(monoBlack.isCredit, isTrue);
      expect(privat.isCredit, isTrue);
      expect(monoBlack.creditLimit, 70000.0);
      expect(monoBlack.ownFunds, 48650.0);
      expect(monoBlack.creditUsed, 0.0);

      // Имитируем старое сохраненное состояние, где mono_black был обычной картой (type: 'card').
      final legacyJson = defaults.toJson();
      final legacyAccounts = (legacyJson['accounts'] as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      legacyAccounts[0]['type'] = 'card';
      legacyAccounts[0]['balance'] = 12345.0;
      legacyAccounts[0].remove('creditLimit');
      legacyJson['accounts'] = legacyAccounts;
      await prefs.setString(StorageService.storageKey, jsonEncode(legacyJson));

      final migrated = storage.loadState();
      final migratedMono = migrated.accountById('mono_black')!;
      expect(migratedMono.isCredit, isTrue);
      expect(migratedMono.creditLimit, 0.0);
      expect(migratedMono.balance, 12345.0);
      expect(migratedMono.ownFunds, 12345.0);
      expect(migratedMono.creditUsed, 0.0);
    });

    test(
        'точно рассчитывает долг, личные средства, повышение лимита с 70 000 до 150 000 и влияние на Net Worth',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
      );
      addTearDown(container.dispose);

      // Загружаем стандартный нулевой UA-шаблон (все балансы и лимиты 0).
      final notifier = container.read(champStateProvider.notifier);
      notifier.loadUaDefaultTemplate();
      expect(container.read(champStateProvider).netWorthInBase, 0.0);

      // 1. Первичный ввод Monobank Black: лимит 70 000, доступно 58 500 -> долг 11 500, личных 0.
      notifier.updateAccount(
        accountId: 'mono_black',
        name: 'Monobank Black',
        creditLimit: 70000.0,
        balance: 58500.0,
      );

      var state = container.read(champStateProvider);
      var mono = state.accountById('mono_black')!;
      expect(mono.creditUsed, 11500.0);
      expect(mono.ownFunds, 0.0);
      expect(mono.creditUtilizationPercent, 16);
      expect(state.totalDebtInBase, 11500.0);
      expect(state.totalAssetsInBase, 0.0);
      expect(state.netWorthInBase, -11500.0);

      // 2. Повышение лимита банком с 70 000 до 150 000 при том же долге 11 500
      // (в банке теперь доступно 138 500 ₴).
      notifier.updateAccount(
        accountId: 'mono_black',
        name: 'Monobank Black',
        creditLimit: 150000.0,
        balance: 138500.0,
      );

      state = container.read(champStateProvider);
      mono = state.accountById('mono_black')!;
      expect(mono.creditLimit, 150000.0);
      expect(mono.creditUsed, 11500.0);
      expect(mono.ownFunds, 0.0);
      expect(mono.creditUtilizationPercent, 8);
      expect(state.totalDebtInBase, 11500.0);
      expect(state.netWorthInBase, -11500.0);

      // 3. Доступный остаток выше лимита на ПриватБанке: лимит 70 000, доступно 75 000 -> +5 000 личных, долг 0.
      notifier.updateAccount(
        accountId: 'privat_credit',
        name: 'ПриватБанк Универсальная',
        creditLimit: 70000.0,
        balance: 75000.0,
      );

      state = container.read(champStateProvider);
      final privat = state.accountById('privat_credit')!;
      expect(privat.creditUsed, 0.0);
      expect(privat.ownFunds, 5000.0);
      expect(privat.creditUtilizationPercent, 0);
      expect(state.totalAssetsInBase, 5000.0);
      expect(state.totalDebtInBase, 11500.0);
      expect(state.netWorthInBase, -6500.0);

      // 4. Новый расход 500 ₴ с Monobank Black списывается строго на 500 ₴ без побочных правил.
      notifier.addTransaction(
        type: TransactionType.expense,
        accountId: 'mono_black',
        amount: 500.0,
        category: 'Продукты',
        description: 'Покупка в супермаркете',
      );

      state = container.read(champStateProvider);
      mono = state.accountById('mono_black')!;
      expect(mono.balance, 138000.0);
      expect(mono.creditUsed, 12000.0);
      expect(state.totalDebtInBase, 12000.0);
      expect(state.netWorthInBase, -7000.0);
    });
  });

  group('Двухуровневые категории, чеки/выписки Gemini Vision и аналитика подразделов',
      () {
    test(
        'распознает товарный чек с разбивкой по подразделам и передает дерево категорий пользователя в промпт',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-vision-receipt');
      final defaults = StorageService.createDefaultState();

      final customTree = <String, List<String>>{
        'Продукты': <String>['Мясо и птица', 'Кофе и напитки', 'Сыры'],
        'Питомцы': <String>['Корм'],
      };

      String? capturedPromptText;
      final mockClient = MockClient((http.Request request) async {
        final decodedReq = jsonDecode(request.body) as Map<String, dynamic>;
        final parts = ((decodedReq['contents'] as List<dynamic>).first
            as Map<String, dynamic>)['parts'] as List<dynamic>;
        capturedPromptText = (parts.first as Map<String, dynamic>)['text'] as String;

        final responsePayload = jsonEncode(<String, dynamic>{
          'documentType': 'receipt',
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'title': 'Сільпо: куриное филе, говядина',
              'amount': 1450.0,
              'currency': 'UAH',
              'category': 'Продукты',
              'subCategory': 'Мясо и птица',
              'date': '2026-12-21',
              'accountId': 'mono_black',
            },
            <String, dynamic>{
              'title': 'Сільпо: кофе арабика',
              'amount': 420.0,
              'currency': 'UAH',
              'category': 'Продукты',
              'subCategory': 'Кофе и напитки',
              'date': '2026-12-21',
              'accountId': 'mono_black',
            },
            <String, dynamic>{
              'title': 'Сільпо: специи для стейка',
              'amount': 130.0,
              'currency': 'UAH',
              'category': 'Продукты',
              'subCategory': 'Специи и соусы',
              'date': '2026-12-21',
              'accountId': 'mono_black',
            },
          ],
        });

        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': responsePayload},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final fakeReceipt = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 7, 8]);
      final result = await service.parseReceiptImage(
        fakeReceipt,
        'image/png',
        defaults.accounts,
        categoryTree: customTree,
      );

      expect(capturedPromptText, contains('Питомцы: Корм'));
      expect(capturedPromptText, contains('Мясо и птица'));
      expect(result.usedGemini, isTrue);
      expect(result.documentKind, ReceiptDocumentKind.receipt);
      expect(result.transactions.length, 3);
      expect(result.transactions[0].category, 'Продукты');
      expect(result.transactions[0].subCategory, 'Мясо и птица');
      expect(result.transactions[0].amount, 1450.0);
      expect(result.transactions[1].subCategory, 'Кофе и напитки');
      expect(result.transactions[2].subCategory, 'Специи и соусы');
    });

    test(
        'распознает скриншот банковской выписки и корневой JSON-массив с подразделами',
        () {
      final accounts = StorageService.createDefaultState().accounts;

      // Формат 1: documentType = bank_statement
      final statementJson = jsonEncode(<String, dynamic>{
        'documentType': 'bank_statement',
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'title': 'WOG АЗС',
            'amount': 1800.0,
            'currency': 'UAH',
            'category': 'Транспорт и такси',
            'subCategory': 'Топливо',
            'date': '2026-12-20',
          },
          <String, dynamic>{
            'title': 'Uklon',
            'amount': 245.5,
            'currency': 'UAH',
            'category': 'Транспорт и такси',
            'subCategory': 'Такси',
            'date': '2026-12-19',
          },
        ],
      });

      final parsedStatement = GeminiAiService.parseReceiptDocumentResponseJson(
        statementJson,
        accounts,
      );
      expect(parsedStatement.documentKind, ReceiptDocumentKind.bankStatement);
      expect(parsedStatement.transactions.length, 2);
      expect(parsedStatement.transactions[0].description, 'WOG АЗС');
      expect(parsedStatement.transactions[0].subCategory, 'Топливо');
      expect(parsedStatement.transactions[0].date, '2026-12-20');
      expect(parsedStatement.transactions[1].subCategory, 'Такси');

      // Формат 2: прямой JSON-массив [{title, amount, currency, category, subCategory, date}]
      final rawArrayJson = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'title': 'Аптека Подорожник',
          'amount': 390.0,
          'currency': 'UAH',
          'category': 'Здоровье и спорт',
          'subCategory': 'Аптека',
          'date': '2026-12-21',
        },
      ]);
      final parsedArray = GeminiAiService.parseReceiptResponseJson(
        rawArrayJson,
        accounts,
      );
      expect(parsedArray.length, 1);
      expect(parsedArray.first.category, 'Здоровье и спорт');
      expect(parsedArray.first.subCategory, 'Аптека');
    });

    test(
        'сохраняет пользовательские разделы/подразделы, пакетно импортирует чек и агрегирует аналитику по подразделам',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(champStateProvider.notifier);
      await notifier.resetToCleanSlate();
      notifier.loadUaDefaultTemplate();
      notifier.updateAccount(
        accountId: 'mono_black',
        name: 'Monobank Black',
        creditLimit: 70000.0,
        balance: 80000.0,
      );

      // 1. Пользователь создает свой раздел и подраздел -> сохраняется в StorageService.
      expect(
        notifier.addExpenseCategory('Питомцы', initialSubCategory: 'Корм'),
        isTrue,
      );
      expect(notifier.addExpenseSubCategory('Питомцы', 'Ветеринар'), isTrue);

      final reloaded = storage.loadState();
      expect(reloaded.expenseCategoryNames, contains('Питомцы'));
      expect(
        reloaded.subCategoriesFor('Питомцы'),
        containsAll(<String>['Корм', 'Ветеринар']),
      );

      // 2. Пакетное добавление распознанных позиций чека (включая новый подраздел от ИИ).
      final addedCount = notifier.addBatchTransactions(
        const <GeminiParsedTransaction>[
          GeminiParsedTransaction(
            type: TransactionType.expense,
            amount: 1450.0,
            currency: ChampCurrency.uah,
            accountId: 'mono_black',
            category: 'Продукты',
            subCategory: 'Мясо и птица',
            description: 'Сільпо: мясо',
            date: '2026-12-21',
          ),
          GeminiParsedTransaction(
            type: TransactionType.expense,
            amount: 420.0,
            currency: ChampCurrency.uah,
            accountId: 'mono_black',
            category: 'Продукты',
            subCategory: 'Кофе и напитки',
            description: 'Сільпо: кофе',
            date: '2026-12-21',
          ),
          GeminiParsedTransaction(
            type: TransactionType.expense,
            amount: 130.0,
            currency: ChampCurrency.uah,
            accountId: 'mono_black',
            category: 'Продукты',
            subCategory: 'Специи и соусы',
            description: 'Сільпо: специи',
            date: '2026-12-21',
          ),
          GeminiParsedTransaction(
            type: TransactionType.expense,
            amount: 500.0,
            currency: ChampCurrency.uah,
            accountId: 'mono_black',
            category: 'Транспорт и такси',
            subCategory: 'Такси',
            description: 'Uklon',
            date: '2026-12-21',
          ),
        ],
        overrideAccountId: 'mono_black',
      );
      expect(addedCount, 4);

      final state = container.read(champStateProvider);
      // Новый подраздел «Специи и соусы», предложенный ИИ, автоматически добавлен в дерево.
      expect(state.subCategoriesFor('Продукты'), contains('Специи и соусы'));
      // Баланс Monobank Black уменьшился ровно на 1450 + 420 + 130 + 500 = 2500 ₴.
      expect(state.accountById('mono_black')!.balance, 77500.0);

      // 3. Проверка агрегации аналитики по разделам и подразделам.
      final breakdown = ExpenseAnalyticsAggregator.buildBreakdown(state);
      expect(breakdown.length, 2);

      // Первый раздел по сумме — Продукты: 2000 ₴ из 2500 ₴ (80%)
      final groceries = breakdown[0];
      expect(groceries.category, 'Продукты');
      expect(groceries.amountInBase, closeTo(2000.0, 0.01));
      expect(groceries.percentOfTotal, 80);
      expect(groceries.subCategories.length, 3);

      // Внутри Продуктов: Мясо 1450 (73%), Кофе 420 (21%), Специи 130 (7%)
      expect(groceries.subCategories[0].name, 'Мясо и птица');
      expect(groceries.subCategories[0].amountInBase, closeTo(1450.0, 0.01));
      expect(groceries.subCategories[0].percentOfCategory, 73);
      expect(groceries.subCategories[1].name, 'Кофе и напитки');
      expect(groceries.subCategories[1].amountInBase, closeTo(420.0, 0.01));
      expect(groceries.subCategories[1].percentOfCategory, 21);
      expect(groceries.subCategories[2].name, 'Специи и соусы');
      expect(groceries.subCategories[2].amountInBase, closeTo(130.0, 0.01));
      expect(groceries.subCategories[2].percentOfCategory, 7);

      // Второй раздел — Транспорт и такси: 500 ₴ (20%)
      final transport = breakdown[1];
      expect(transport.category, 'Транспорт и такси');
      expect(transport.amountInBase, closeTo(500.0, 0.01));
      expect(transport.percentOfTotal, 20);
      expect(transport.subCategories.single.name, 'Такси');
      expect(transport.subCategories.single.percentOfCategory, 100);
    });
  });

  group('DigitalOcean RemoteVaultService, сериализация снимка и Face ID / PIN',
      () {
    test(
        'корректно сериализует VaultSnapshotEnvelope (счета, subCategory, цели, категории) и нормализует URL',
        () {
      expect(
        RemoteVaultService.normalizeServerUrl('api.champ-finance.ua/'),
        'https://api.champ-finance.ua',
      );
      expect(
        RemoteVaultService.normalizeServerUrl('localhost:8000///'),
        'http://localhost:8000',
      );

      final baseState = StorageService.createDefaultState();
      final customTree = <String, List<String>>{
        ...baseState.expenseCategories,
        'Питомцы': <String>['Корм', 'Ветеринар'],
      };
      final enriched = baseState.copyWith(
        expenseCategories: customTree,
        transactions: <Transaction>[
          ...baseState.transactions,
          const Transaction(
            id: 'tx_sync_sub',
            date: '2026-12-21',
            type: TransactionType.expense,
            accountId: 'mono_black',
            amount: 540.0,
            currency: ChampCurrency.uah,
            category: 'Питомцы',
            subCategory: 'Корм',
            description: 'Зоомагазин',
          ),
        ],
      );

      final updatedAt = DateTime.utc(2026, 12, 21, 14, 30, 0);
      final envelope = VaultSnapshotEnvelope(
        updatedAt: updatedAt,
        version: 1,
        data: enriched,
      );

      final restored = VaultSnapshotEnvelope.fromJson(
        jsonDecode(jsonEncode(envelope.toJson())) as Map<String, dynamic>,
      );

      expect(restored.updatedAt, updatedAt);
      expect(restored.data.accounts.length, 8);
      expect(restored.data.goals.length, baseState.goals.length);
      expect(restored.data.subCategoriesFor('Питомцы'), contains('Корм'));
      final syncedTx = restored.data.transactions
          .firstWhere((t) => t.id == 'tx_sync_sub');
      expect(syncedTx.category, 'Питомцы');
      expect(syncedTx.subCategory, 'Корм');
      expect(syncedTx.amount, 540.0);
    });

    test(
        'регистрирует аккаунт, синхронизирует снимок с DigitalOcean, подтягивает свежую версию и работает оффлайн',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      Map<String, dynamic>? storedRemoteVault;
      String? lastAuthHeader;
      var simulateOffline = false;

      final mockClient = MockClient((http.Request request) async {
        if (simulateOffline) {
          throw const SocketException('Сервер недоступен');
        }
        lastAuthHeader = request.headers['Authorization'];

        if (request.url.path == '/auth/register' && request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'access_token': 'jwt-token-do-123',
                'token_type': 'bearer',
                'user_id': '11111111-2222-3333-4444-555555555555',
                'username': body['username'],
                'expires_at': '2027-01-20T00:00:00Z',
              }),
            ),
            201,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        if (request.url.path == '/api/v1/vault' && request.method == 'POST') {
          expect(lastAuthHeader, 'Bearer jwt-token-do-123');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          storedRemoteVault = <String, dynamic>{
            'exists': true,
            'user_id': '11111111-2222-3333-4444-555555555555',
            'updatedAt': body['updatedAt'],
            'version': body['version'] ?? 1,
            'data': body['data'],
          };
          return http.Response.bytes(
            utf8.encode(jsonEncode(storedRemoteVault)),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        if (request.url.path == '/api/v1/vault' && request.method == 'GET') {
          expect(lastAuthHeader, 'Bearer jwt-token-do-123');
          if (storedRemoteVault == null) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode(<String, dynamic>{
                  'exists': false,
                  'user_id': '11111111-2222-3333-4444-555555555555',
                }),
              ),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode(storedRemoteVault)),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        return http.Response('Not found', 404);
      });

      final vaultService = RemoteVaultService(httpClient: mockClient);
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          remoteVaultServiceProvider.overrideWithValue(vaultService),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(champStateProvider.notifier);

      // 1. Регистрация -> сохраняет JWT и сразу отправляет локальный снимок на DigitalOcean.
      final regRes = await notifier.registerRemoteVault(
        serverUrl: 'api.champ-do.ua',
        username: 'aleks',
        password: 'supersecret123',
      );
      expect(regRes.ok, isTrue);
      expect(storedRemoteVault, isNotNull);
      expect(container.read(vaultSyncStateProvider).isConnected, isTrue);
      expect(
        storage.loadRemoteVaultConfig().serverUrl,
        'https://api.champ-do.ua',
      );

      // 2. Имитируем более свежие данные на сервере (с другого устройства: новый расход с subCategory).
      final remoteState = container.read(champStateProvider).copyWith(
            transactions: <Transaction>[
              const Transaction(
                id: 'tx_from_mac',
                date: '2026-12-21',
                type: TransactionType.expense,
                accountId: 'mono_black',
                amount: 999.0,
                currency: ChampCurrency.uah,
                category: 'Продукты',
                subCategory: 'Кофе и напитки',
                description: 'Синхронизировано с macOS',
              ),
            ],
          );
      storedRemoteVault!['updatedAt'] =
          DateTime.now().toUtc().add(const Duration(minutes: 5)).toIso8601String();
      storedRemoteVault!['data'] = remoteState.toJson();

      final pullSync = await notifier.syncWithRemoteVault();
      expect(pullSync.ok, isTrue);
      expect(
        container.read(champStateProvider).transactions.first.id,
        'tx_from_mac',
      );
      expect(
        container.read(champStateProvider).transactions.first.subCategory,
        'Кофе и напитки',
      );

      // 3. Оффлайн-режим: при обрыве сети приложение не падает и сохраняет локальный кэш.
      simulateOffline = true;
      final offlineSync = await notifier.syncWithRemoteVault();
      expect(offlineSync.ok, isFalse);
      expect(offlineSync.message, contains('Оффлайн'));
      expect(storage.loadState().transactions.first.id, 'tx_from_mac');

      // 4. Выход очищает JWT, оставляя URL и локальные данные.
      await notifier.disconnectRemoteVault();
      expect(container.read(vaultSyncStateProvider).isConnected, isFalse);
      expect(
        storage.loadRemoteVaultConfig().serverUrl,
        'https://api.champ-do.ua',
      );
    });

    test('хеширует 4-значный PIN, включает защиту и разблокирует SecurityLockNotifier',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      expect(BiometricAuthService.isValidPinFormat('2580'), isTrue);
      expect(BiometricAuthService.isValidPinFormat('12a4'), isFalse);
      expect(BiometricAuthService.hashPin('2580'),
          BiometricAuthService.hashPin('2580'));
      expect(BiometricAuthService.hashPin('2580'),
          isNot(BiometricAuthService.hashPin('0000')));

      final lockNotifier = container.read(securityLockProvider.notifier);
      final enableRes = await lockNotifier.setLockEnabled(true, pin: '2580');
      expect(enableRes.ok, isTrue);
      expect(container.read(securityLockProvider).isEnabled, isTrue);
      expect(container.read(securityLockProvider).hasPin, isTrue);

      // Блокируем приложение (как при возврате из фона).
      lockNotifier.lockIfEnabled();
      expect(container.read(securityLockProvider).isLocked, isTrue);

      // Неверный PIN не разблокирует.
      expect(lockNotifier.unlockWithPin('1111'), isFalse);
      expect(container.read(securityLockProvider).isLocked, isTrue);

      // Верный PIN разблокирует.
      expect(lockNotifier.unlockWithPin('2580'), isTrue);
      expect(container.read(securityLockProvider).isLocked, isFalse);
    });
  });

  group(
      'Gemini Vision 404 авто-фолбэк, AI голосовой ввод и мягкая миграция ПриватБанк • Для выплат',
      () {
    test(
        'Vision автоматически переходит на доступную модель через GET /v1beta/models при HTTP 404 и распознаёт выписку',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-fallback-404');
      final accounts = StorageService.createDefaultState().accounts;

      final requestedUrls = <String>[];
      final mockClient = MockClient((http.Request request) async {
        requestedUrls.add('${request.method} ${request.url.path}');
        expect(request.url.queryParameters['key'], 'AIza-fallback-404');

        // 1. Первичный вызов gemini-3.8-flash имитирует 404 Not Found.
        if (request.method == 'POST' &&
            request.url.path.contains('models/gemini-3.8-flash:generateContent')) {
          return http.Response('{"error":{"code":404,"message":"not found"}}', 404);
        }

        // 2. Авто-обнаружение доступных моделей через GET /v1beta/models.
        if (request.method == 'GET' && request.url.path == '/v1beta/models') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'models': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'models/embedding-001',
                    'supportedGenerationMethods': <String>['embedContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-2.0-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.5-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        // 3. Повторный запрос должен пойти на gemini-3.5-flash (выше приоритет, чем gemini-2.0-flash).
        if (request.method == 'POST' &&
            request.url.path.contains('models/gemini-3.5-flash:generateContent')) {
          final statementJson = jsonEncode(<String, dynamic>{
            'documentKind': 'bank_statement',
            'transactions': <Map<String, dynamic>>[
              <String, dynamic>{
                'amount': 485.0,
                'currency': 'UAH',
                'type': 'expense',
                'category': 'Продукты',
                'subCategory': 'Овощи и фрукты',
                'accountName': 'ПриватБанк • Для выплат',
                'merchant': 'Сільпо',
                'description': 'Сільпо (выписка Приват24)',
                'date': '2026-12-23',
              },
              <String, dynamic>{
                'amount': 120.0,
                'currency': 'USDT',
                'type': 'income',
                'category': 'Зарплата / Фриланс',
                'accountId': 'whitebit_usdt',
                'merchant': 'WhiteBIT',
                'description': 'Пополнение USDT',
                'date': '2026-12-23',
              },
            ],
          });

          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{'text': statementJson},
                      ],
                    },
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        return http.Response('Unexpected request: ${request.url}', 500);
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final fakePng = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final result = await service.parseReceiptImage(
        fakePng,
        'image/png',
        accounts,
      );

      expect(result.usedGemini, isTrue);
      expect(result.usedModel, 'gemini-3.5-flash');
      expect(service.activeModel, 'gemini-3.5-flash');
      expect(result.documentKind, ReceiptDocumentKind.bankStatement);
      expect(result.transactions.length, 2);
      expect(result.transactions[0].accountId, 'privat_payout');
      expect(result.transactions[0].amount, 485.0);
      expect(result.transactions[0].subCategory, 'Овощи и фрукты');
      expect(result.transactions[1].accountId, 'whitebit_usdt');
      expect(result.transactions[1].currency, ChampCurrency.usdt);
      expect(
        requestedUrls,
        <String>[
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'GET /v1beta/models',
          'POST /v1beta/models/gemini-3.5-flash:generateContent',
        ],
      );
    });

    test(
        'parseVoiceAudio отправляет аудио в inlineData, возвращает transcript и корректно различает приват выплат vs кредитку',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-voice-key');
      final accounts = StorageService.createDefaultState().accounts;

      Map<String, dynamic>? capturedBody;
      final mockClient = MockClient((http.Request request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        final voiceJson = jsonEncode(<String, dynamic>{
          'transcript':
              'Заправил авто 1450 грн с карты для выплат приват и кофе 110 грн с приват кредитки',
          'transactions': <Map<String, dynamic>>[
            <String, dynamic>{
              'amount': 1450,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Транспорт и такси',
              'subCategory': 'Топливо',
              'accountName': 'карта для выплат приват',
              'description': 'Заправка авто',
            },
            <String, dynamic>{
              'amount': 110,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Кафе и рестораны',
              'accountName': 'приват кредитка',
              'description': 'Кофе',
            },
          ],
        });

        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': voiceJson},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final fakeAudio = Uint8List.fromList(<int>[0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70]);
      final result = await service.parseVoiceAudio(
        fakeAudio,
        'audio/mp4',
        accounts,
      );

      expect(result.usedGemini, isTrue);
      expect(result.transcript, contains('карты для выплат приват'));
      expect(result.transactions.length, 2);
      expect(result.transactions[0].accountId, 'privat_payout');
      expect(result.transactions[0].amount, 1450.0);
      expect(result.transactions[0].subCategory, 'Топливо');
      expect(result.transactions[1].accountId, 'privat_credit');
      expect(result.transactions[1].amount, 110.0);

      final parts = ((capturedBody!['contents'] as List<dynamic>).first
          as Map<String, dynamic>)['parts'] as List<dynamic>;
      final inlineData =
          (parts[1] as Map<String, dynamic>)['inlineData'] as Map<String, dynamic>;
      expect(inlineData['mimeType'], 'audio/mp4');
      expect(inlineData['data'], base64Encode(fakeAudio));
    });

    test(
        'мягкая миграция добавляет «ПриватБанк • Для выплат» (0.0 UAH) в старый снимок из 7 счетов без перезаписи существующих балансов',
        () async {
      // Формируем старый снимок из 7 счетов (до добавления privat_payout) с кастомными балансами.
      final legacyState = StorageService.createDefaultState();
      final legacySevenAccounts = legacyState.accounts
          .where((a) => a.id != 'privat_payout')
          .map((a) => a.id == 'mono_white' ? a.copyWith(balance: 98765.43) : a)
          .toList();
      expect(legacySevenAccounts.length, 7);

      final legacyJson = jsonEncode(
        legacyState.copyWith(accounts: legacySevenAccounts).toJson(),
      );

      SharedPreferences.setMockInitialValues(<String, Object>{
        StorageService.storageKey: legacyJson,
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      // 1. Загрузка из локального хранилища мягко добавляет 8-ю карту.
      final loaded = storage.loadState();
      expect(loaded.accounts.length, 8);
      final payoutIdx =
          loaded.accounts.indexWhere((a) => a.id == 'privat_payout');
      final creditIdx =
          loaded.accounts.indexWhere((a) => a.id == 'privat_credit');
      expect(payoutIdx, creditIdx + 1);
      expect(loaded.accounts[payoutIdx].name, 'ПриватБанк • Для выплат');
      expect(loaded.accounts[payoutIdx].balance, 0.0);
      expect(loaded.accounts[payoutIdx].isCredit, isFalse);
      // Баланс существующих счетов не затронут.
      expect(loaded.accountById('mono_white')!.balance, 98765.43);

      // 2. Импорт старого JSON также мягко добавляет 8-ю карту.
      final imported = storage.importJson(legacyJson);
      expect(imported.accounts.length, 8);
      expect(imported.accountById('privat_payout')!.balance, 0.0);
      expect(imported.accountById('mono_white')!.balance, 98765.43);
    });

    test(
        'CHAMP Vision распознаёт balanceSnapshot (Monobank Залишок 26 927.05 ₴), не списывает его как расход и обновляет баланс кошелька',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-balance-key');
      final accounts = StorageService.createDefaultState().accounts;

      // Проверяем, что системный промпт включает balanceSnapshot и запрет «Залишок»,
      // а generationConfig содержит только temperature + responseMimeType БЕЗ responseSchema.
      final fakePng = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final reqBody = GeminiAiService.buildReceiptRequestBody(
        fakePng,
        'image/jpeg',
        accounts,
      );
      final promptText = (((reqBody['contents'] as List<dynamic>).first
              as Map<String, dynamic>)['parts'] as List<dynamic>)
          .first['text'] as String;
      expect(promptText, contains('balanceSnapshot'));
      expect(promptText, contains('Залишок'));
      final genConfig = reqBody['generationConfig'] as Map<String, dynamic>;
      expect(genConfig['responseMimeType'], 'application/json');
      expect(genConfig['temperature'], 0.1);
      expect(genConfig.containsKey('responseSchema'), isFalse);

      var callIndex = 0;
      final mockClient = MockClient((http.Request request) async {
        callIndex++;
        late final String payload;
        if (callIndex == 1) {
          // Сценарий 1: экран баланса Monobank с «Залишок 26 927.05 ₴» + тест программной страховки
          // (даже если модель ошибочно положила строку «Залишок» в items, она должна быть отброшена).
          payload = jsonEncode(<String, dynamic>{
            'documentType': 'balance_screen',
            'balanceSnapshot': <String, dynamic>{
              'detectedBalance': 26927.05,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'mono_black',
            },
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'title': 'Залишок після операції',
                'amount': 26927.05,
                'currency': 'UAH',
                'category': 'Прочее',
                'subCategory': 'Баланс',
                'date': '2026-12-23',
              },
            ],
          });
        } else {
          // Сценарий 2: экран деталей одной операции Monobank (оплата Apple Pay 450 ₴ + блок «Залишок 26 927.05 ₴»).
          payload = jsonEncode(<String, dynamic>{
            'documentType': 'bank_statement',
            'balanceSnapshot': <String, dynamic>{
              'detectedBalance': 26927.05,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'mono_black',
            },
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'title': 'Оплата Apple Pay • Сільпо',
                'amount': 450.0,
                'currency': 'UAH',
                'category': 'Продукты',
                'subCategory': 'Овощи и фрукты',
                'accountId': 'mono_black',
                'date': '2026-12-23',
              },
            ],
          });
        }

        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': payload},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      // 1. Чистый скрин баланса: 0 ложных расходов + корректный balanceSnapshot.
      final balanceOnly = await service.analyzeReceiptOrStatement(
        fakePng,
        'image/png',
        accounts,
      );
      expect(balanceOnly.usedGemini, isTrue);
      expect(balanceOnly.documentKind, ReceiptDocumentKind.balanceScreen);
      expect(balanceOnly.transactions, isEmpty);
      expect(balanceOnly.hasBalanceSnapshot, isTrue);
      expect(balanceOnly.balanceSnapshot!.detectedBalance, 26927.05);
      expect(balanceOnly.balanceSnapshot!.balanceCurrency, ChampCurrency.uah);
      expect(balanceOnly.balanceSnapshot!.balanceAccountId, 'mono_black');

      // 2. Экран деталей операции: отдельно расход 450 ₴ и отдельно balanceSnapshot 26 927.05 ₴.
      final opWithBalance = await service.analyzeReceiptOrStatement(
        fakePng,
        'image/png',
        accounts,
      );
      expect(opWithBalance.usedGemini, isTrue);
      expect(opWithBalance.documentKind, ReceiptDocumentKind.bankStatement);
      expect(opWithBalance.transactions.length, 1);
      expect(opWithBalance.transactions.first.amount, 450.0);
      expect(opWithBalance.transactions.first.description, contains('Apple Pay'));
      expect(opWithBalance.balanceSnapshot!.detectedBalance, 26927.05);
      expect(opWithBalance.balanceSnapshot!.balanceAccountId, 'mono_black');

      // 3. Обновление баланса кошелька в 1 клик через ChampStateNotifier сохраняется в StorageService
      //    и не затрагивает кредитный лимит карты.
      await storage.saveState(StorageService.createDefaultState());
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final beforeLimit =
          container.read(champStateProvider).accountById('mono_black')!.creditLimit;
      final beforeTxCount = container.read(champStateProvider).transactions.length;

      final updatedAcc = container
          .read(champStateProvider.notifier)
          .setAccountBalance(accountId: 'mono_black', balance: 26927.05);
      expect(updatedAcc, isNotNull);
      expect(updatedAcc!.balance, 26927.05);
      expect(updatedAcc.creditLimit, beforeLimit);
      expect(container.read(champStateProvider).transactions.length, beforeTxCount);
      expect(
        storage.loadState().accountById('mono_black')!.balance,
        26927.05,
      );
    });

    test(
        'Gemini Vision при HTTP 400 извлекает точный error.message из JSON Google API, не отправляет responseSchema и нормализует MIME-типы',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-bad-key');
      final accounts = StorageService.createDefaultState().accounts;

      var requestCount = 0;
      Map<String, dynamic>? capturedRequest;
      final mockClient = MockClient((http.Request request) async {
        requestCount++;
        capturedRequest = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{
                'code': 400,
                'message': 'API key not valid. Please pass a valid API key.',
                'status': 'INVALID_ARGUMENT',
              },
            }),
          ),
          400,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      final jpegBytes = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
      final result = await service.analyzeReceiptOrStatement(
        jpegBytes,
        'image/jpeg',
        accounts,
      );

      expect(result.usedGemini, isFalse);
      expect(result.hasAnyResult, isFalse);
      expect(
        result.fallbackReason,
        'Gemini Vision (HTTP 400): API key not valid. Please pass a valid API key.',
      );
      // При ошибке API-ключа не тратит лишний запрос на /v1beta/models.
      expect(requestCount, 1);

      final genConfig =
          capturedRequest!['generationConfig'] as Map<String, dynamic>;
      expect(genConfig['responseMimeType'], 'application/json');
      expect(genConfig['temperature'], 0.1);
      expect(genConfig.containsKey('responseSchema'), isFalse);

      // Проверка ImageNormalizerBridge (magic bytes JPEG/PNG и защита от image/heic / octet-stream).
      const bridge = ImageNormalizerBridge();
      final normJpeg = await bridge.normalizeToJpeg(
        jpegBytes,
        'application/octet-stream',
      );
      expect(normJpeg.mimeType, 'image/jpeg');

      final pngBytes = Uint8List.fromList(
        <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );
      final normPng = await bridge.normalizeToJpeg(pngBytes, 'image/heic');
      expect(normPng.mimeType, 'image/png');
    });

    test(
        'использует gemini-3.8-flash по умолчанию, исключает спецмодели (-tts/-audio/-embedding/-imagen/-veo/-aqa), мигрирует 2.5-pro/2.5-flash и подхватывает модель из текста HTTP 404',
        () async {
      expect(GeminiAiService.modelName, 'gemini-3.8-flash');

      // 1. В списке /v1beta/models TTS идёт первым перед обычной gemini-3.8-flash и gemini-2.5-flash.
      final modelsResponseJson = jsonEncode(<String, dynamic>{
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'models/gemini-3.8-flash-preview-tts',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash-preview-tts',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash-native-audio-dialog',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash-audio',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/text-embedding-004',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/imagen-3.0-generate-002',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/veo-2.0-generate-001',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-bisociative-exp',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/aqa',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-3.8-flash-lite',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-3.8-flash',
            'supportedGenerationMethods': <String>['generateContent'],
          },
        ],
      });

      // Игнорирует -tts и все спецмодели, отдаёт приоритет точному совпадению gemini-3.8-flash.
      expect(
        GeminiAiService.selectBestAvailableModel(modelsResponseJson),
        'gemini-3.8-flash',
      );

      // При списке ["models/gemini-2.5-flash-preview-tts", "models/gemini-2.5-flash"] игнорирует -tts и выбирает gemini-2.5-flash.
      final minimalJson = jsonEncode(<String, dynamic>{
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash-preview-tts',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-2.5-flash',
            'supportedGenerationMethods': <String>['generateContent'],
          },
        ],
      });
      expect(
        GeminiAiService.selectBestAvailableModel(minimalJson),
        'gemini-2.5-flash',
      );

      // Динамический фолбэк для будущих моделей линейки gemini-3.*: выбирает -flash вместо -pro и игнорирует -tts.
      final futureJson = jsonEncode(<String, dynamic>{
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'models/gemini-3.9-flash-tts',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-3.9-pro',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/gemini-3.9-flash',
            'supportedGenerationMethods': <String>['generateContent'],
          },
        ],
      });
      expect(
        GeminiAiService.selectBestAvailableModel(futureJson),
        'gemini-3.9-flash',
      );

      // 2. Авто-миграция устаревших/закрытых и TTS-моделей на gemini-3.8-flash в StorageService и GeminiAiService.
      for (final legacy in <String>[
        'models/gemini-2.5-pro',
        'gemini-2.5-pro',
        'gemini-2.5-flash',
        'gemini-1.5-flash',
        'gemini-pro',
        'models/gemini-2.5-flash-preview-tts',
      ]) {
        expect(
          GeminiAiService.sanitizeModelName(legacy),
          'gemini-3.8-flash',
          reason: 'Модель $legacy должна мигрировать на gemini-3.8-flash',
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          StorageService.geminiModelStorageKey: legacy,
          StorageService.geminiApiKeyStorageKey: 'AIza-clean-vision-key',
        });
        final p = await SharedPreferences.getInstance();
        final st = StorageService(p);
        expect(st.loadGeminiModel(), 'gemini-3.8-flash', reason: legacy);
        expect(
          p.getString(StorageService.geminiModelStorageKey),
          'gemini-3.8-flash',
        );
      }

      // 3. Парсинг рекомендации `use models/<name>` из ответа HTTP 404 и мгновенный повторный запрос
      //    БЕЗ лишнего вызова GET /v1beta/models.
      SharedPreferences.setMockInitialValues(<String, Object>{
        StorageService.geminiApiKeyStorageKey: 'AIza-404-hint-key',
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      final requestsLog = <String>[];
      final mockClient = MockClient((http.Request request) async {
        requestsLog.add('${request.method} ${request.url.path}');
        if (request.url.path.contains('models/gemini-3.7-pro:generateContent')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'error': <String, dynamic>{
                  'code': 404,
                  'message':
                      'This model models/gemini-3.7-pro is no longer available to new users. Please update your code to use models/gemini-3.8-flash for the latest features and improvements.',
                },
              }),
            ),
            404,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        if (request.url.path.contains('models/gemini-3.8-flash:generateContent')) {
          final okBody = jsonEncode(<String, dynamic>{
            'documentType': 'balance_screen',
            'balanceSnapshot': <String, dynamic>{
              'detectedBalance': 26927.05,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'mono_black',
            },
            'items': <dynamic>[],
          });
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{'text': okBody},
                      ],
                    },
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }

        return http.Response('Unexpected ${request.url}', 500);
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
        initialModel: 'gemini-3.7-pro',
      );
      addTearDown(service.dispose);

      final res = await service.analyzeReceiptOrStatement(
        Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2]),
        'image/jpeg',
        StorageService.createDefaultState().accounts,
      );
      expect(res.usedGemini, isTrue);
      expect(res.usedModel, 'gemini-3.8-flash');
      expect(service.activeModel, 'gemini-3.8-flash');
      expect(res.balanceSnapshot!.detectedBalance, 26927.05);
      // Повтор прошёл напрямую по подсказке `use models/gemini-3.8-flash`, без лишнего GET /v1beta/models.
      expect(
        requestsLog,
        <String>[
          'POST /v1beta/models/gemini-3.7-pro:generateContent',
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
        ],
      );

      // Проверяем также извлечение из реального сообщения об ошибке `models/gemini-2.5-pro` -> `gemini-3.8-flash`.
      final real404 = http.Response(
        '{"error":{"code":404,"message":"This model models/gemini-2.5-pro is no longer available to new users. Please update your code to use models/gemini-3.8-flash for the latest features and improvements."}}',
        404,
      );
      expect(
        GeminiAiService.extractSuggestedModelFromError(
          real404,
          excludeModel: 'gemini-2.5-pro',
        ),
        'gemini-3.8-flash',
      );
    });

    test(
        'при HTTP 503/429 выполняет до 2 ретраев (1200 мс / 2400 мс) и временно переключается на резервную модель без перезаписи дефолтной (Vision, голос, текст)',
        () async {
      // Проверяем стандартные паузы backoff.
      expect(
        GeminiAiService.defaultRetryDelays,
        const <Duration>[
          Duration(milliseconds: 1200),
          Duration(milliseconds: 2400),
        ],
      );

      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-503-retry-key');
      final accounts = StorageService.createDefaultState().accounts;
      final fakeJpeg = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);

      // Сценарий 1: временный HTTP 503 проходит со 2-го ретрая (3-й запрос) без вызова /v1beta/models.
      var retryAttempt = 0;
      final retryLog = <String>[];
      final retryClient = MockClient((http.Request request) async {
        retryLog.add('${request.method} ${request.url.path}');
        retryAttempt++;
        if (retryAttempt <= 2) {
          return http.Response(
            '{"error":{"code":503,"message":"This model is currently experiencing high demand. Spikes in demand are usually temporary."}}',
            503,
          );
        }
        final okBody = jsonEncode(<String, dynamic>{
          'documentType': 'balance_screen',
          'balanceSnapshot': <String, dynamic>{
            'detectedBalance': 26927.05,
            'balanceCurrency': 'UAH',
            'balanceAccountId': 'mono_black',
          },
          'items': <dynamic>[],
        });
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': okBody},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final retryService = GeminiAiService(
        httpClient: retryClient,
        storageService: storage,
        retryDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(retryService.dispose);

      final retryRes = await retryService.analyzeReceiptOrStatement(
        fakeJpeg,
        'image/jpeg',
        accounts,
      );
      expect(retryRes.usedGemini, isTrue);
      expect(retryRes.usedModel, 'gemini-3.8-flash');
      expect(retryRes.balanceSnapshot!.detectedBalance, 26927.05);
      expect(
        retryLog,
        <String>[
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
        ],
      );

      // Сценарий 2: основная модель стабильно отвечает 503/429 (все 3 попытки) ->
      // сервис запрашивает /v1beta/models, фильтрует -tts/-audio, временно переключается на gemini-3.5-flash
      // (если gemini-3.8-pro тоже перегружена) и НЕ перезаписывает дефолтную модель пользователя.
      final fallbackLog = <String>[];
      final fallbackClient = MockClient((http.Request request) async {
        fallbackLog.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' &&
            request.url.path.contains('models/gemini-3.8-flash:generateContent')) {
          return http.Response(
            '{"error":{"code":503,"message":"This model is currently experiencing high demand."}}',
            503,
          );
        }
        if (request.method == 'GET' && request.url.path == '/v1beta/models') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'models': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-flash-preview-tts',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-flash-native-audio',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-pro',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.5-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        if (request.method == 'POST' &&
            request.url.path.contains('models/gemini-3.8-pro:generateContent')) {
          return http.Response(
            '{"error":{"code":429,"message":"Resource exhausted"}}',
            429,
          );
        }
        if (request.method == 'POST' &&
            request.url.path.contains('models/gemini-3.5-flash:generateContent')) {
          final isAudio = request.body.contains('audio/mp4');
          final isImage = request.body.contains('image/jpeg');
          final payload = isImage
              ? jsonEncode(<String, dynamic>{
                  'documentType': 'balance_screen',
                  'balanceSnapshot': <String, dynamic>{
                    'detectedBalance': 15400.0,
                    'balanceCurrency': 'UAH',
                    'balanceAccountId': 'privat_payout',
                  },
                  'items': <dynamic>[],
                })
              : isAudio
                  ? jsonEncode(<String, dynamic>{
                      'transcript': 'Кофе 120 грн моно черная',
                      'transactions': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'amount': 120,
                          'currency': 'UAH',
                          'type': 'expense',
                          'category': 'Кафе и рестораны',
                          'accountId': 'mono_black',
                          'description': 'Кофе',
                        },
                      ],
                    })
                  : jsonEncode(<String, dynamic>{
                      'transactions': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'amount': 350,
                          'currency': 'UAH',
                          'type': 'expense',
                          'category': 'Продукты',
                          'accountId': 'privat_payout',
                          'description': 'Продукты',
                        },
                      ],
                    });
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{'text': payload},
                      ],
                    },
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        return http.Response('Unexpected ${request.url}', 500);
      });

      final fallbackService = GeminiAiService(
        httpClient: fallbackClient,
        storageService: storage,
        retryDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(fallbackService.dispose);

      // 2a. Vision (чеки и скрины)
      final visionRes = await fallbackService.analyzeReceiptOrStatement(
        fakeJpeg,
        'image/jpeg',
        accounts,
      );
      expect(visionRes.usedGemini, isTrue);
      expect(visionRes.usedModel, 'gemini-3.5-flash');
      expect(visionRes.balanceSnapshot!.detectedBalance, 15400.0);
      // Основная модель пользователя НЕ перезаписана навсегда!
      expect(fallbackService.activeModel, 'gemini-3.8-flash');
      expect(storage.loadGeminiModel(), 'gemini-3.8-flash');
      expect(
        fallbackLog,
        <String>[
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'POST /v1beta/models/gemini-3.8-flash:generateContent',
          'GET /v1beta/models',
          'POST /v1beta/models/gemini-3.8-pro:generateContent',
          'POST /v1beta/models/gemini-3.5-flash:generateContent',
        ],
      );

      // 2b. Голосовой AI-ввод (parseVoiceAudio)
      final voiceRes = await fallbackService.parseVoiceAudio(
        Uint8List.fromList(<int>[1, 2, 3, 4]),
        'audio/mp4',
        accounts,
      );
      expect(voiceRes.usedGemini, isTrue);
      expect(voiceRes.usedModel, 'gemini-3.5-flash');
      expect(voiceRes.transactions.first.amount, 120.0);
      expect(fallbackService.activeModel, 'gemini-3.8-flash');

      // 2c. Текстовый умный ввод (parseNaturalInput)
      final textRes = await fallbackService.parseNaturalInput(
        'Продукты 350 грн приват выплат',
        accounts,
      );
      expect(textRes.usedGemini, isTrue);
      expect(textRes.usedModel, 'gemini-3.5-flash');
      expect(textRes.transactions.first.amount, 350.0);
      expect(fallbackService.activeModel, 'gemini-3.8-flash');
    });

    test(
        'mergeBatchResults объединяет 3+ скриншота, мягко дедуплицирует перекрытия между файлами, сохраняет дубли внутри одного чека, группирует балансы по счёту и не прерывает пачку при ошибке одного файла',
        () {
      const txSilpo = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 420.50,
        currency: ChampCurrency.uah,
        accountId: 'mono_black',
        category: 'Продукты',
        subCategory: 'Мясо и птица',
        description: 'Сільпо — Київ',
        date: '2026-12-25',
      );
      // Тот же платёж на перекрывающемся 2-м скриншоте с другим регистром и знаками препинания.
      const txSilpoOverlap = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 420.50,
        currency: ChampCurrency.uah,
        accountId: 'mono_black',
        category: 'Продукты',
        subCategory: 'Мясо и птица',
        description: 'сільпо київ!',
        date: '2026-12-25',
      );
      // Два одинаковых кофе ВНУТРИ одного и того же чека не должны схлопываться.
      const txCoffeeA = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 95.00,
        currency: ChampCurrency.uah,
        accountId: 'mono_black',
        category: 'Кафе и рестораны',
        subCategory: 'Кофе и напитки',
        description: 'Aroma Kava',
        date: '2026-12-25',
      );
      const txCoffeeB = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 95.00,
        currency: ChampCurrency.uah,
        accountId: 'mono_black',
        category: 'Кафе и рестораны',
        subCategory: 'Кофе и напитки',
        description: 'Aroma Kava',
        date: '2026-12-25',
      );
      const txUklon = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 215.00,
        currency: ChampCurrency.uah,
        accountId: 'mono_black',
        category: 'Транспорт и такси',
        subCategory: 'Такси',
        description: 'Uklon',
        date: '2026-12-25',
      );
      const txPrivatAtb = GeminiParsedTransaction(
        type: TransactionType.expense,
        amount: 310.00,
        currency: ChampCurrency.uah,
        accountId: 'privat_payout',
        category: 'Продукты',
        subCategory: 'Молочные продукты',
        description: 'АТБ Маркет',
        date: '2026-12-25',
      );

      expect(
        GeminiAiService.buildTransactionDedupKey(txSilpo),
        GeminiAiService.buildTransactionDedupKey(txSilpoOverlap),
      );

      final outcomes = <VisionBatchFileOutcome>[
        const VisionBatchFileOutcome(
          fileName: 'mono_1.jpg',
          result: AiParseResult(
            transactions: <GeminiParsedTransaction>[
              txSilpo,
              txCoffeeA,
              txCoffeeB,
            ],
            usedGemini: true,
            documentKind: ReceiptDocumentKind.bankStatement,
            balanceSnapshot: DetectedBalanceSnapshot(
              detectedBalance: 27347.55,
              balanceCurrency: ChampCurrency.uah,
              balanceAccountId: 'mono_black',
            ),
          ),
        ),
        const VisionBatchFileOutcome(
          fileName: 'mono_2.jpg',
          result: AiParseResult(
            transactions: <GeminiParsedTransaction>[
              txSilpoOverlap, // Перекрытие с mono_1.jpg -> должен быть отфильтрован
              txUklon,
            ],
            usedGemini: true,
            documentKind: ReceiptDocumentKind.bankStatement,
            // Более свежий остаток по той же карте mono_black -> перезаписывает предыдущий
            balanceSnapshot: DetectedBalanceSnapshot(
              detectedBalance: 26927.05,
              balanceCurrency: ChampCurrency.uah,
              balanceAccountId: 'mono_black',
            ),
          ),
        ),
        const VisionBatchFileOutcome(
          fileName: 'corrupted_photo.heic',
          result: AiParseResult(
            transactions: <GeminiParsedTransaction>[],
            usedGemini: false,
            fallbackReason: 'Gemini Vision (HTTP 400): Unable to decode image',
          ),
        ),
        const VisionBatchFileOutcome(
          fileName: 'privat_3.jpg',
          result: AiParseResult(
            transactions: <GeminiParsedTransaction>[txPrivatAtb],
            usedGemini: true,
            documentKind: ReceiptDocumentKind.bankStatement,
            balanceSnapshot: DetectedBalanceSnapshot(
              detectedBalance: 14850.00,
              balanceCurrency: ChampCurrency.uah,
              balanceAccountId: 'privat_payout',
            ),
          ),
        ),
      ];

      final merged = GeminiAiService.mergeBatchResults(outcomes);

      // 3 + 2 + 0 + 1 = 6 всего, минус 1 кросс-файловый дубль Сільпо = 5 (оба кофе внутри mono_1 сохранены).
      expect(merged.transactions.length, 5);
      expect(merged.duplicatesRemoved, 1);
      expect(merged.hasAnyResult, isTrue);
      expect(merged.usedGemini, isTrue);

      // Снимки баланса сгруппированы по balanceAccountId с сохранением последнего значения для mono_black.
      expect(merged.balanceSnapshotsByAccount.length, 2);
      expect(
        merged.balanceSnapshotsByAccount['mono_black']!.detectedBalance,
        26927.05,
      );
      expect(
        merged.balanceSnapshotsByAccount['privat_payout']!.detectedBalance,
        14850.00,
      );

      // Сбойный файл зафиксирован в warnings, но не прервал обработку успешных скриншотов.
      expect(merged.warnings.length, 1);
      expect(merged.warnings.first, contains('corrupted_photo.heic'));
      expect(merged.warnings.first, contains('Unable to decode image'));

      // Проверяем докидывание ещё одного фото к уже собранной пачке (+ Добавить ещё фото):
      // дубль txUklon отсекается, а новый платёж и новый баланс privat_payout обновляются.
      final appended = GeminiAiService.mergeBatchResults(
        const <VisionBatchFileOutcome>[
          VisionBatchFileOutcome(
            fileName: 'privat_4.jpg',
            result: AiParseResult(
              transactions: <GeminiParsedTransaction>[
                txUklon,
                GeminiParsedTransaction(
                  type: TransactionType.expense,
                  amount: 180.0,
                  currency: ChampCurrency.uah,
                  accountId: 'privat_payout',
                  category: 'Аптека и здоровье',
                  subCategory: 'Аптека',
                  description: 'Аптека 911',
                  date: '2026-12-25',
                ),
              ],
              usedGemini: true,
              documentKind: ReceiptDocumentKind.bankStatement,
              balanceSnapshot: DetectedBalanceSnapshot(
                detectedBalance: 14670.00,
                balanceCurrency: ChampCurrency.uah,
                balanceAccountId: 'privat_payout',
              ),
            ),
          ),
        ],
        existingTransactions: merged.transactions,
        existingBalances: merged.balanceSnapshotsByAccount,
      );

      expect(appended.transactions.length, 6);
      expect(appended.duplicatesRemoved, 1);
      expect(
        appended.balanceSnapshotsByAccount['mono_black']!.detectedBalance,
        26927.05,
      );
      expect(
        appended.balanceSnapshotsByAccount['privat_payout']!.detectedBalance,
        14670.00,
      );
    });

    test(
        'prewarmConnection тихо подавляет ошибки сети, кэширует доступные мультимодальные модели и соблюдает троттлинг 45 сек',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-prewarm');

      // 1. При сетевом сбое prewarmConnection не бросает исключение наружу.
      final offlineClient = MockClient((http.Request request) async {
        throw http.ClientException('Failed to fetch');
      });
      final offlineService = GeminiAiService(
        httpClient: offlineClient,
        storageService: storage,
      );
      addTearDown(offlineService.dispose);

      await offlineService.prewarmConnection();
      expect(offlineService.cachedAvailableModels, isEmpty);

      // 2. При HTTP 200 кэширует отранжированный список без -tts/-audio и троттлится 45 с.
      var getModelsCalls = 0;
      final onlineClient = MockClient((http.Request request) async {
        if (request.method == 'GET' && request.url.path == '/v1beta/models') {
          getModelsCalls++;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'models': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-flash-preview-tts',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.5-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-2.5-native-audio',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        return http.Response('Unexpected', 404);
      });
      final onlineService = GeminiAiService(
        httpClient: onlineClient,
        storageService: storage,
      );
      addTearDown(onlineService.dispose);

      await onlineService.prewarmConnection();
      // Повторный вызов в пределах 45 сек должен быть проигнорирован троттлингом.
      await onlineService.prewarmConnection();

      expect(getModelsCalls, 1);
      expect(
        onlineService.cachedAvailableModels,
        <String>['gemini-3.8-flash', 'gemini-3.5-flash'],
      );
    });

    test(
        'analyzeReceiptImagesChunk упаковывает до 4 изображений в один запрос (parts с нумерацией файлов и 4 inlineData) и разбирает balanceSnapshots',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-chunk-4');
      final accounts = StorageService.createDefaultState().accounts;

      var postCalls = 0;
      List<dynamic>? capturedParts;

      final mockClient = MockClient((http.Request request) async {
        postCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final contents = body['contents'] as List<dynamic>;
        capturedParts =
            (contents.first as Map<String, dynamic>)['parts'] as List<dynamic>;

        final payload = <String, dynamic>{
          'documentType': 'bank_statement',
          'balanceSnapshots': <Map<String, dynamic>>[
            <String, dynamic>{
              'detectedBalance': 26927.05,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'mono_black',
            },
            <String, dynamic>{
              'detectedBalance': 14850.00,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'privat_payout',
            },
          ],
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'title': 'Сільпо',
              'amount': 420.50,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Продукты',
              'subCategory': 'Мясо и птица',
              'date': '2026-12-25',
              'accountId': 'mono_black',
            },
            <String, dynamic>{
              'title': 'АТБ',
              'amount': 310.00,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Продукты',
              'subCategory': 'Молочные продукты',
              'date': '2026-12-25',
              'accountId': 'privat_payout',
            },
          ],
        };

        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': jsonEncode(payload)},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(service.dispose);

      // Передаём 5 файлов: метод должен безопасно взять первые 4 в один HTTP-запрос.
      final images = <VisionChunkImage>[
        (
          fileName: 'IMG_6686.png',
          bytes: Uint8List.fromList(<int>[1, 2, 3]),
          mimeType: 'image/jpeg',
        ),
        (
          fileName: 'IMG_6687.png',
          bytes: Uint8List.fromList(<int>[4, 5, 6]),
          mimeType: 'image/jpeg',
        ),
        (
          fileName: 'IMG_6688.png',
          bytes: Uint8List.fromList(<int>[7, 8, 9]),
          mimeType: 'image/jpeg',
        ),
        (
          fileName: 'IMG_6689.png',
          bytes: Uint8List.fromList(<int>[10, 11, 12]),
          mimeType: 'image/jpeg',
        ),
        (
          fileName: 'IMG_6690.png',
          bytes: Uint8List.fromList(<int>[13, 14, 15]),
          mimeType: 'image/jpeg',
        ),
      ];

      final res = await service.analyzeReceiptImagesChunk(images, accounts);

      expect(postCalls, 1);
      expect(res.usedGemini, isTrue);
      expect(res.transactions.length, 2);
      expect(res.effectiveBalanceSnapshots.length, 2);
      expect(capturedParts, isNotNull);

      final inlineDataParts = capturedParts!
          .whereType<Map<String, dynamic>>()
          .where((p) => p.containsKey('inlineData'))
          .toList();
      final textParts = capturedParts!
          .whereType<Map<String, dynamic>>()
          .where((p) => p.containsKey('text'))
          .map((p) => p['text'] as String)
          .toList();

      expect(inlineDataParts.length, 4);
      expect(textParts, contains('[Файл #1: IMG_6686.png]'));
      expect(textParts, contains('[Файл #2: IMG_6687.png]'));
      expect(textParts, contains('[Файл #3: IMG_6688.png]'));
      expect(textParts, contains('[Файл #4: IMG_6689.png]'));
      expect(textParts, isNot(contains('[Файл #5: IMG_6690.png]')));
    });

    test(
        'авто-ретрай в _postWithModelFallback восстанавливает запрос после ClientException (Failed to fetch) и TimeoutException, а также переключается на модель из прогретого кэша при HTTP 503',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-net-retry');
      final accounts = StorageService.createDefaultState().accounts;

      // Проверяем дефолтные паузы backoff: 1200 мс и 2400 мс.
      expect(
        GeminiAiService.defaultRetryDelays,
        const <Duration>[
          Duration(milliseconds: 1200),
          Duration(milliseconds: 2400),
        ],
      );

      // 1. Первая попытка — ClientException('Failed to fetch'), вторая — TimeoutException, третья — HTTP 200.
      var attempt = 0;
      final netClient = MockClient((http.Request request) async {
        attempt++;
        if (attempt == 1) {
          throw http.ClientException('Failed to fetch');
        }
        if (attempt == 2) {
          throw TimeoutException('Connection timed out');
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'text': jsonEncode(<String, dynamic>{
                          'documentType': 'bank_statement',
                          'items': <Map<String, dynamic>>[
                            <String, dynamic>{
                              'title': 'WOG АЗС',
                              'amount': 1250.0,
                              'currency': 'UAH',
                              'category': 'Транспорт и такси',
                              'subCategory': 'Топливо',
                              'date': '2026-12-25',
                              'accountId': 'mono_black',
                            },
                          ],
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      final netService = GeminiAiService(
        httpClient: netClient,
        storageService: storage,
        retryDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(netService.dispose);

      final recovered = await netService.analyzeReceiptImagesChunk(
        <VisionChunkImage>[
          (
            fileName: 'wog_1.jpg',
            bytes: Uint8List.fromList(<int>[1, 2, 3]),
            mimeType: 'image/jpeg',
          ),
        ],
        accounts,
      );

      expect(attempt, 3);
      expect(recovered.usedGemini, isTrue);
      expect(recovered.transactions.single.amount, 1250.0);

      // 2. После prewarmConnection при HTTP 503 на основной модели переключение на резервную
      //    использует прогретый кэш моделей БЕЗ повторного GET /v1beta/models.
      var listModelsCalls = 0;
      final cached503Client = MockClient((http.Request request) async {
        if (request.method == 'GET' && request.url.path == '/v1beta/models') {
          listModelsCalls++;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'models': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'models/gemini-3.8-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                  <String, dynamic>{
                    'name': 'models/gemini-3.5-flash',
                    'supportedGenerationMethods': <String>['generateContent'],
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        if (request.url.path.contains('gemini-3.8-flash')) {
          return http.Response('{"error":{"code":503,"message":"High demand"}}', 503);
        }
        if (request.url.path.contains('gemini-3.5-flash')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'text': jsonEncode(<String, dynamic>{
                            'documentType': 'balance_screen',
                            'balanceSnapshot': <String, dynamic>{
                              'detectedBalance': 9900.0,
                              'balanceCurrency': 'UAH',
                              'balanceAccountId': 'mono_black',
                            },
                            'items': <dynamic>[],
                          }),
                        },
                      ],
                    },
                  },
                ],
              }),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        return http.Response('Unexpected', 404);
      });

      final cachedService = GeminiAiService(
        httpClient: cached503Client,
        storageService: storage,
        retryDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(cachedService.dispose);

      await cachedService.prewarmConnection();
      expect(listModelsCalls, 1);

      final res503 = await cachedService.analyzeReceiptOrStatement(
        Uint8List.fromList(<int>[1, 2, 3]),
        'image/jpeg',
        accounts,
      );
      expect(res503.usedGemini, isTrue);
      expect(res503.usedModel, 'gemini-3.5-flash');
      expect(res503.balanceSnapshot!.detectedBalance, 9900.0);
      // Повторный GET /v1beta/models не потребовался — сработал прогретый кэш!
      expect(listModelsCalls, 1);
    });

    test(
        'SmartInputParser и GeminiAiService корректно определяют isAccountExplicitlySpecified, а reassignTransactionAccount точно пересчитывает балансы обоих кошельков',
        () async {
      // 1. Локальный парсер без упоминания карты -> isAccountExplicitlySpecified = false.
      final implicit = SmartInputParser.parse(
        'запиши расход на 190 грн за фильтр кофе',
      );
      expect(implicit, isNotNull);
      expect(implicit!.amount, 190.0);
      expect(implicit.accountId, 'mono_black');
      expect(implicit.isAccountExplicitlySpecified, isFalse);
      expect(implicit.category, 'Кафе и рестораны');

      // 2. Локальный парсер с явным упоминанием карты -> isAccountExplicitlySpecified = true.
      final explicit = SmartInputParser.parse(
        'фильтр кофе 190 грн с карты для выплат приват',
      );
      expect(explicit, isNotNull);
      expect(explicit!.accountId, 'privat_payout');
      expect(explicit.isAccountExplicitlySpecified, isTrue);

      // 3. GeminiAiService.parseNaturalInput сохраняет признак (как из JSON, так и по эвристике).
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveGeminiApiKey('AIza-test-explicit-flag');
      final accounts = StorageService.createDefaultState().accounts;

      final mockClient = MockClient((http.Request request) async {
        final payload = <String, dynamic>{
          'transactions': <Map<String, dynamic>>[
            <String, dynamic>{
              'amount': 190,
              'currency': 'UAH',
              'type': 'expense',
              'category': 'Кафе и рестораны',
              'subCategory': 'Кофейня',
              'accountId': 'mono_black',
              'accountName': 'Monobank Black',
              'description': 'Фильтр кофе',
              'isAccountExplicitlySpecified': false,
            },
          ],
        };
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': jsonEncode(payload)},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });
      final gemini = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
      );
      addTearDown(gemini.dispose);

      final aiRes = await gemini.parseNaturalInput(
        'запиши расход на 190 грн за фильтр кофе',
        accounts,
      );
      expect(aiRes.usedGemini, isTrue);
      expect(aiRes.transactions.single.isAccountExplicitlySpecified, isFalse);

      // 4. ChampStateNotifier.reassignTransactionAccount переносит расход с mono_black на privat_payout
      //    с точным откатом старого счёта и списанием с нового.
      await storage.saveState(StorageService.createDefaultState());
      final container = ProviderContainer(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(champStateProvider.notifier);
      final beforeMono =
          container.read(champStateProvider).accountById('mono_black')!.balance;
      final beforePrivat = container
          .read(champStateProvider)
          .accountById('privat_payout')!
          .balance;

      final feedback = notifier.addTransaction(
        type: TransactionType.expense,
        accountId: 'mono_black',
        amount: 190.0,
        category: 'Кафе и рестораны',
        subCategory: 'Кофейня',
        description: 'Фильтр кофе',
      );
      expect(feedback, isNotNull);
      expect(feedback!.transaction, isNotNull);
      final txId = feedback.transaction!.id;

      expect(
        container.read(champStateProvider).accountById('mono_black')!.balance,
        closeTo(beforeMono - 190.0, 0.01),
      );

      final reassigned = notifier.reassignTransactionAccount(
        txId: txId,
        newAccountId: 'privat_payout',
      );
      expect(reassigned, isNotNull);
      expect(reassigned!.accountId, 'privat_payout');
      expect(reassigned.amount, 190.0);

      // Monobank Black вернулся к исходному балансу, а ПриватБанк • Для выплат уменьшился на 190 ₴.
      final afterState = container.read(champStateProvider);
      expect(
        afterState.accountById('mono_black')!.balance,
        closeTo(beforeMono, 0.01),
      );
      expect(
        afterState.accountById('privat_payout')!.balance,
        closeTo(beforePrivat - 190.0, 0.01),
      );
      expect(
        afterState.transactions.firstWhere((t) => t.id == txId).accountId,
        'privat_payout',
      );
    });
  });

  group('Режим «Чистый лист», кастомные кошельки и серверный AI-прокси', () {
    test(
        'создание, редактирование и удаление кастомных кошельков (Revolut EUR, Binance USDT) без подмешивания чужих карт',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final container = ProviderContainer(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      // Новый пользователь стартует полностью с пустого листа.
      expect(container.read(champStateProvider).accounts, isEmpty);
      expect(container.read(champStateProvider).transactions, isEmpty);
      expect(container.read(champStateProvider).goals, isEmpty);

      final notifier = container.read(champStateProvider.notifier);
      final revolut = notifier.addAccount(
        name: 'Revolut EUR',
        bank: 'Revolut',
        type: AccountType.card,
        currency: ChampCurrency.eur,
        balance: 500.0,
        subtitle: 'Европа',
      )!;
      final binance = notifier.addAccount(
        name: 'Binance USDT',
        bank: 'Binance',
        type: AccountType.crypto,
        currency: ChampCurrency.usdt,
        balance: 1200.0,
      )!;

      expect(container.read(champStateProvider).accounts.length, 2);

      // Перезагрузка из SharedPreferences не должна подмешивать privat_payout или Monobank.
      final reloaded = storage.loadState();
      expect(reloaded.accounts.length, 2);
      expect(reloaded.accounts.any((a) => a.id == 'privat_payout'), isFalse);
      expect(reloaded.accountById(revolut.id)!.name, 'Revolut EUR');
      expect(reloaded.accountById(binance.id)!.bank, 'Binance');

      // Динамический парсер сопоставляет фразы именно с кастомными кошельками пользователя.
      final accounts = container.read(champStateProvider).accounts;
      final expRevolut = SmartInputParser.parse(
        'Кофе 15 евро с Revolut',
        accounts: accounts,
      );
      expect(expRevolut, isNotNull);
      expect(expRevolut!.accountId, revolut.id);
      expect(expRevolut.isAccountExplicitlySpecified, isTrue);

      final incBinance = SmartInputParser.parse(
        'Пополнил Binance на 200 USDT',
        accounts: accounts,
      );
      expect(incBinance, isNotNull);
      expect(incBinance!.type, TransactionType.income);
      expect(incBinance.accountId, binance.id);
      expect(incBinance.amount, 200.0);
      expect(incBinance.isAccountExplicitlySpecified, isTrue);

      // Редактирование и удаление кастомного кошелька.
      notifier.updateAccount(
        accountId: revolut.id,
        name: 'Revolut Travel EUR',
        bank: 'Revolut',
        balance: 750.0,
      );
      expect(
        container.read(champStateProvider).accountById(revolut.id)!.name,
        'Revolut Travel EUR',
      );
      expect(notifier.deleteAccount(binance.id), isTrue);
      expect(container.read(champStateProvider).accounts.length, 1);
    });

    test(
        'GeminiAiService маршрутизирует запросы через серверный AI-прокси (/api/v1/ai/generate, /api/v1/ai/models) с Bearer JWT, а локальный ключ имеет приоритет',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      const cloudConfig = RemoteVaultConfig(
        serverUrl: 'https://vault.example.com/',
        username: 'friend_user',
        userId: '11111111-1111-1111-1111-111111111111',
        jwtToken: 'jwt-friend-token',
      );

      const accounts = <Account>[
        Account(
          id: 'acc_revolut',
          name: 'Revolut EUR',
          bank: 'Revolut',
          type: AccountType.card,
          currency: ChampCurrency.eur,
          balance: 300.0,
        ),
      ];

      final recordedRequests = <http.Request>[];
      final mockClient = MockClient((http.Request request) async {
        recordedRequests.add(request);
        if (request.url.path.endsWith('/api/v1/ai/models')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'models/gemini-3.8-flash',
                  'supportedGenerationMethods': <String>['generateContent'],
                },
              ],
            }),
            200,
          );
        }
        final geminiText = jsonEncode(<String, dynamic>{
          'transactions': <Map<String, dynamic>>[
            <String, dynamic>{
              'amount': 25,
              'currency': 'EUR',
              'type': 'expense',
              'category': 'Кафе и рестораны',
              'accountId': 'acc_revolut',
              'description': 'Обед в кафе',
              'isAccountExplicitlySpecified': true,
            },
          ],
        });
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{'text': geminiText},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      var localKey = '';
      RemoteVaultConfig activeVault = cloudConfig;

      final service = GeminiAiService(
        httpClient: mockClient,
        storageService: storage,
        apiKeyProvider: () => localKey,
        remoteVaultConfigProvider: () => activeVault,
      );
      addTearDown(service.dispose);

      // 1. Локальный ключ пуст + облако подключено -> prewarmConnection и parseNaturalInput идут на серверный прокси с Bearer JWT.
      expect(service.hasApiKey, isFalse);
      expect(service.hasServerAiProxy, isTrue);
      expect(service.hasAiAccess, isTrue);

      await service.prewarmConnection();
      expect(recordedRequests.length, 1);
      expect(
        recordedRequests.first.url.toString(),
        'https://vault.example.com/api/v1/ai/models',
      );
      expect(
        recordedRequests.first.headers['Authorization'],
        'Bearer jwt-friend-token',
      );

      final proxyRes = await service.parseNaturalInput(
        'Обед 25 евро с Revolut',
        accounts,
      );
      expect(proxyRes.usedGemini, isTrue);
      expect(proxyRes.transactions.single.accountId, 'acc_revolut');
      final proxyReq = recordedRequests.last;
      expect(
        proxyReq.url.toString(),
        'https://vault.example.com/api/v1/ai/generate',
      );
      expect(proxyReq.headers['Authorization'], 'Bearer jwt-friend-token');
      final proxyBody = jsonDecode(proxyReq.body) as Map<String, dynamic>;
      expect(proxyBody['model'], 'gemini-3.8-flash');
      expect(proxyBody['payload'], isA<Map<String, dynamic>>());

      // testConnection с пустым ключом проверяет серверный AI-прокси.
      final proxyCheck = await service.testConnection('');
      expect(proxyCheck.ok, isTrue);
      expect(proxyCheck.message, contains('серверный AI-прокси'));

      // 2. Если пользователь указал личный ключ -> приоритет за прямым Google Gemini API.
      localKey = 'AIza-personal-override-key';
      final directRes = await service.parseNaturalInput(
        'Обед 25 евро с Revolut',
        accounts,
      );
      expect(directRes.usedGemini, isTrue);
      expect(
        recordedRequests.last.url.host,
        'generativelanguage.googleapis.com',
      );
      expect(
        recordedRequests.last.url.queryParameters['key'],
        'AIza-personal-override-key',
      );

      // 3. Ни ключа, ни облачной сессии -> понятное сообщение без сетевых вызовов.
      localKey = '';
      activeVault = const RemoteVaultConfig();
      final countBefore = recordedRequests.length;
      final noAccessVision = await service.parseReceiptImage(
        Uint8List.fromList(<int>[1, 2, 3]),
        'image/jpeg',
        accounts,
      );
      expect(recordedRequests.length, countBefore);
      expect(noAccessVision.usedGemini, isFalse);
      expect(noAccessVision.fallbackReason, GeminiAiService.noAiAccessMessage);

      final noAccessCheck = await service.testConnection('');
      expect(noAccessCheck.ok, isFalse);
      expect(noAccessCheck.message, GeminiAiService.noAiAccessMessage);
    });

    test('RemoteVaultService.register отправляет опциональный invite_code на сервер',
        () async {
      Map<String, dynamic>? sentBody;

      final mockClient = MockClient((http.Request request) async {
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-new-user',
            'user_id': '22222222-2222-2222-2222-222222222222',
            'username': 'friend',
          }),
          201,
        );
      });

      final vaultService = RemoteVaultService(httpClient: mockClient);
      addTearDown(vaultService.dispose);

      final res = await vaultService.register(
        serverUrl: 'https://vault.example.com',
        username: 'friend',
        password: 'password123',
        inviteCode: 'FAMILY-2026',
      );

      expect(res.ok, isTrue);
      expect(sentBody, isNotNull);
      expect(sentBody!['invite_code'], 'FAMILY-2026');
    });
  });
}



