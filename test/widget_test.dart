import 'dart:async';

import 'package:champ_finance/app.dart';
import 'package:champ_finance/core/theme/champ_theme.dart';
import 'package:champ_finance/features/security/biometric_lock_screen.dart';
import 'package:champ_finance/features/security/champ_launch_splash.dart';
import 'package:champ_finance/features/security/glass_brand_widgets.dart';
import 'package:champ_finance/services/biometric_auth_service.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Проверяет, что внутри заданного контейнера есть `Material` и ни один `Text`
/// не имеет текстовых подчёркиваний (исключает жёлтое двойное подчёркивание Flutter).
void _expectNoTextUnderlines(WidgetTester tester, Finder scope) {
  expect(
    find.descendant(of: scope, matching: find.byType(Material)),
    findsAtLeastNWidgets(1),
  );
  final texts = tester.widgetList<Text>(
    find.descendant(of: scope, matching: find.byType(Text)),
  );
  expect(texts, isNotEmpty);
  for (final text in texts) {
    expect(
      text.style?.decoration,
      TextDecoration.none,
      reason: 'Текст "${text.data}" не должен иметь подчёркивания',
    );
  }
}

void main() {
  testWidgets(
      'CHAMP Finance показывает чистую букву C по центру без иконки Face ID, раздвигает C -> CHAMP FINANCE в одну строку без подчёркиваний и рендерит единую кнопку меню',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
        ),
      ),
    );

    // 1-й кадр (Фаза 1, 0–250 мс): чистая буква C строго по центру экрана, никакой нижней иконки Face ID.
    await tester.pump();
    final splashFinder = find.byType(ChampLaunchSplash);
    expect(splashFinder, findsOneWidget);
    expect(find.byType(MonobankRevealWordmark), findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    expect(find.text('Вход'), findsNothing);
    expect(find.text('Войти по PIN'), findsNothing);
    _expectNoTextUnderlines(tester, splashFinder);

    final rowFinder = find.byKey(const ValueKey<String>('monobank_wordmark_row'));
    final phase1Glyphs = tester
        .widgetList<GlassLetterGlyph>(
          find.descendant(
            of: splashFinder,
            matching: find.byType(GlassLetterGlyph),
          ),
        )
        .toList();
    expect(phase1Glyphs.length, 12);
    expect(phase1Glyphs.map((g) => g.letter).join(), 'CHAMPFINANCE');
    expect(phase1Glyphs.first.opacity, 1.0); // C видна с первого кадра
    for (var i = 1; i < phase1Glyphs.length; i++) {
      expect(phase1Glyphs[i].opacity, 0.0); // Хвост полностью скрыт на Фазе 1
    }

    final cFinder = find
        .descendant(of: rowFinder, matching: find.byType(GlassLetterGlyph))
        .first;
    final hFinder = find
        .descendant(of: rowFinder, matching: find.byType(GlassLetterGlyph))
        .at(1);
    final phase1CRect = tester.getRect(cFinder);
    // Буква C стоит строго по центру ширины 1280 (640 px).
    expect((phase1CRect.center.dx - 640.0).abs(), lessThan(1.5));

    // Фаза 2 (середина раздвижения, 550 мс): C сдвигается влево, справа поочерёдно выезжают буквы.
    await tester.pump(const Duration(milliseconds: 550));
    final phase2CRect = tester.getRect(cFinder);
    expect(phase2CRect.left, lessThan(phase1CRect.left));
    final phase2Glyphs = tester
        .widgetList<GlassLetterGlyph>(
          find.descendant(
            of: splashFinder,
            matching: find.byType(GlassLetterGlyph),
          ),
        )
        .toList();
    expect(phase2Glyphs[1].opacity, greaterThan(0.3)); // H уже проявилась
    expect(phase2Glyphs.last.opacity, lessThan(phase2Glyphs[1].opacity)); // E идёт позже (staggered)

    // Фаза 3 (1050 мс): цельная строка CHAMP FINANCE зафиксирована строго по центру экрана без наложений.
    await tester.pump(const Duration(milliseconds: 500));
    expect(splashFinder, findsOneWidget);
    final phase3Glyphs = tester
        .widgetList<GlassLetterGlyph>(
          find.descendant(
            of: splashFinder,
            matching: find.byType(GlassLetterGlyph),
          ),
        )
        .toList();
    for (final glyph in phase3Glyphs) {
      expect(glyph.opacity, 1.0);
    }
    final phase3RowRect = tester.getRect(rowFinder);
    final phase3CRect = tester.getRect(cFinder);
    final phase3HRect = tester.getRect(hFinder);
    expect((phase3RowRect.center.dx - 640.0).abs(), lessThan(1.5));
    expect(phase3CRect.left, lessThan(phase1CRect.left));
    expect(phase3HRect.left, greaterThanOrEqualTo(phase3CRect.right - 1.0));

    // После завершения Фазы 3 и FadeTransition открыт дашборд.
    await tester.pumpAndSettle();
    expect(find.byType(ChampLaunchSplash), findsNothing);

    expect(find.text('CHAMP'), findsOneWidget);
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (7)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Универсальная'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Конверт'), findsAtLeastNWidgets(1));
    expect(find.text('WhiteBIT USDT'), findsAtLeastNWidgets(1));

    // В шапке отображается только одна кнопка меню (без 6 отдельных иконок).
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
    expect(find.byIcon(Icons.data_object_rounded), findsNothing);
    expect(find.byIcon(Icons.light_mode_outlined), findsNothing);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsNothing);

    // Индикатор источника курсов и раздел «ЦЕЛИ» видны на десктопе.
    expect(find.textContaining('Курсы:'), findsOneWidget);
    expect(find.text('Кошельки'), findsNothing);
    expect(find.text('ЦЕЛИ (1)'), findsOneWidget);
    expect(find.text('+ Новая цель'), findsOneWidget);

    // Открываем нижнее меню по кнопке ☰ и проверяем все 6 пунктов.
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pumpAndSettle();
    expect(find.text('МЕНЮ CHAMP'), findsOneWidget);
    expect(find.text('Облако и аккаунт'), findsOneWidget);
    expect(find.text('Синхронизировать данные'), findsOneWidget);
    expect(find.text('Gemini AI — настройки ключа'), findsOneWidget);
    expect(find.text('Тема оформления'), findsOneWidget);
    expect(find.text('Резервная копия / JSON'), findsOneWidget);
    expect(find.text('Обновить курсы и данные'), findsOneWidget);

    // Проверка переключения OLED Dark -> Crisp Light через пункт меню.
    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
    await tester.tap(find.text('Тема оформления'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
  });

  testWidgets(
      'CHAMP Finance рендерит мобильный лейаут (375x812) с кнопкой меню, 4 вкладками и без переполнений',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Вкладка 1: Обзор
    expect(find.text('CHAMP'), findsOneWidget);
    expect(find.text('− Расход'), findsOneWidget);
    expect(find.text('+ Доход'), findsOneWidget);
    expect(find.text('⇄ Перевод'), findsOneWidget);
    expect(find.textContaining('Курсы:'), findsOneWidget);
    expect(find.text('Начать с чистого листа'), findsOneWidget);

    // Кнопка меню 40×40 полностью помещается внутри ширины 375px без обрезания справа.
    final menuBtnFinder = find.byIcon(Icons.menu_rounded);
    expect(menuBtnFinder, findsOneWidget);
    final menuBtnRect = tester.getRect(menuBtnFinder);
    expect(menuBtnRect.right, lessThanOrEqualTo(375.0));
    expect(menuBtnRect.left, greaterThanOrEqualTo(0.0));

    // Нажатие на кнопку меню открывает нижний список пунктов на узком экране без переполнений.
    await tester.tap(menuBtnFinder);
    await tester.pumpAndSettle();
    expect(find.text('Облако и аккаунт'), findsOneWidget);
    expect(find.text('Резервная копия / JSON'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Нижняя панель навигации содержит 4 компактные вкладки.
    expect(find.text('Обзор'), findsOneWidget);
    expect(find.text('Кошельки'), findsOneWidget);
    expect(find.text('Цели'), findsOneWidget);
    expect(find.text('Аналитика'), findsOneWidget);

    // Открываем модалку «Добавить расход» -> видим кнопку загрузки чека / выписки и поле подраздела.
    await tester.tap(find.text('− Расход'));
    await tester.pumpAndSettle();
    expect(find.text('Загрузить чек / скрин выписки'), findsOneWidget);
    expect(find.text('Настроить'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    // Переключаемся на вкладку «Кошельки»: видим 7 счетов и обе кредитные карты.
    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (7)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsOneWidget);
    expect(find.text('ПриватБанк Универсальная'), findsOneWidget);
    expect(find.text('КРЕДИТКА'), findsNWidgets(2));

    // Нажимаем на Monobank Black -> открывается модалка с полями кредитной карты.
    await tester.tap(find.text('Monobank Black'));
    await tester.pumpAndSettle();
    expect(find.text('НАСТРОЙКА КРЕДИТНОЙ КАРТЫ'), findsOneWidget);
    expect(find.textContaining('Кредитный лимит'), findsOneWidget);
    expect(find.textContaining('Доступный остаток на карте'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    // Переходим на вкладку «Цели»: видим раздел ЦЕЛИ, базовую цель и кнопку «+ Новая цель».
    await tester.tap(find.text('Цели'));
    await tester.pumpAndSettle();
    expect(find.text('ЦЕЛИ (1)'), findsOneWidget);
    expect(find.text('Резервный фонд'), findsOneWidget);
    expect(find.text('+ Новая цель'), findsOneWidget);
    expect(find.text('+ Пополнить'), findsOneWidget);

    // Переходим на вкладку «Аналитика» и раскрываем категорию «Продукты» -> видим подраздел.
    await tester.tap(find.text('Аналитика'));
    await tester.pumpAndSettle();
    expect(find.text('АНАЛИТИКА И СТРУКТУРА КАПИТАЛА'), findsOneWidget);
    expect(find.text('ИСТОРИЯ ТРАНЗАКЦИЙ'), findsOneWidget);
    await tester.tap(find.text('Продукты').first);
    await tester.pumpAndSettle();
    expect(find.text('Мясо и птица'), findsAtLeastNWidgets(1));
  });

  test('SwitchThemeData строго монохромен в OLED Dark и Crisp Light', () {
    final darkSwitch = ChampTheme.oledDark.switchTheme;
    expect(
      darkSwitch.trackColor!.resolve(<WidgetState>{WidgetState.selected}),
      const Color(0xFFFFFFFF),
    );
    expect(
      darkSwitch.thumbColor!.resolve(<WidgetState>{WidgetState.selected}),
      const Color(0xFF000000),
    );
    expect(
      darkSwitch.trackColor!.resolve(<WidgetState>{}),
      const Color(0xFF222222),
    );
    expect(
      darkSwitch.thumbColor!.resolve(<WidgetState>{}),
      const Color(0xFF888888),
    );

    final lightSwitch = ChampTheme.crispLight.switchTheme;
    expect(
      lightSwitch.trackColor!.resolve(<WidgetState>{WidgetState.selected}),
      const Color(0xFF000000),
    );
    expect(
      lightSwitch.thumbColor!.resolve(<WidgetState>{WidgetState.selected}),
      const Color(0xFFFFFFFF),
    );
    expect(
      lightSwitch.trackColor!.resolve(<WidgetState>{}),
      const Color(0xFFE5E5E5),
    );
    expect(
      lightSwitch.thumbColor!.resolve(<WidgetState>{}),
      const Color(0xFF666666),
    );
  });

  testWidgets(
      'ChampLaunchSplash + Face ID: по центру только чистая буква C без иконки Face ID, после Face ID раздвигает C -> CHAMP FINANCE и открывает дашборд',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      StorageService.securityLockEnabledKey: true,
      StorageService.securityPinHashKey: BiometricAuthService.hashPin('2580'),
    });
    final prefs = await SharedPreferences.getInstance();
    final authCompleter = Completer<({bool ok, String? errorMessage})>();
    final fakeAuth = _FakeBiometricAuthService(
      onAuthenticate: () => authCompleter.future,
    );

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          biometricAuthServiceProvider.overrideWithValue(fakeAuth),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          autoPromptBiometrics: true,
          playLaunchAnimation: true,
        ),
      ),
    );

    // 1-й кадр: строго по центру только буква C, никакой нижней иконки Face ID и кнопок.
    await tester.pump();
    final splashFinder = find.byType(ChampLaunchSplash);
    expect(splashFinder, findsOneWidget);
    expect(find.byType(MonobankRevealWordmark), findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    expect(find.text('Вход'), findsNothing);
    expect(find.text('Войти по PIN'), findsNothing);
    expect(fakeAuth.calls, 0);
    _expectNoTextUnderlines(tester, splashFinder);

    final rowFinder = find.byKey(const ValueKey<String>('monobank_wordmark_row'));
    final cFinder = find
        .descendant(of: rowFinder, matching: find.byType(GlassLetterGlyph))
        .first;
    final initialCRect = tester.getRect(cFinder);
    expect((initialCRect.center.dx - 187.5).abs(), lessThan(1.5));

    // Через 260 мс автоматически запускается системный Face ID, кнопок всё ещё нет.
    await tester.pump(const Duration(milliseconds: 260));
    expect(fakeAuth.calls, 1);
    expect(find.text('Войти по PIN'), findsNothing);

    // Face ID пройден -> проигрывается раздвижение C -> CHAMP FINANCE в одну строку и переход в дашборд.
    authCompleter.complete((ok: true, errorMessage: null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1050));
    expect(splashFinder, findsOneWidget);
    final expandedRowRect = tester.getRect(rowFinder);
    expect((expandedRowRect.center.dx - 187.5).abs(), lessThan(1.5));

    await tester.pumpAndSettle();

    expect(find.byType(ChampLaunchSplash), findsNothing);
    expect(find.byType(BiometricLockScreen), findsNothing);
    expect(find.text('− Расход'), findsOneWidget);
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
  });

  testWidgets(
      'BiometricLockScreen: по центру только буква C без иконки Face ID, при отмене появляется «Войти по PIN», тап по C повторяет Face ID, PIN разблокирует с анимацией',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      StorageService.securityLockEnabledKey: true,
      StorageService.securityPinHashKey: BiometricAuthService.hashPin('2580'),
    });
    final prefs = await SharedPreferences.getInstance();
    final fakeAuth = _FakeBiometricAuthService(
      onAuthenticate: () async => (
        ok: false,
        errorMessage: 'Проверка отменена пользователем',
      ),
    );

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          biometricAuthServiceProvider.overrideWithValue(fakeAuth),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          autoPromptBiometrics: true,
          playLaunchAnimation: false,
        ),
      ),
    );

    await tester.pump();
    final lockFinder = find.byType(BiometricLockScreen);
    expect(lockFinder, findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    expect(find.text('Войти по PIN'), findsNothing);
    _expectNoTextUnderlines(tester, lockFinder);

    // Ждём 250-мс автозапуск и отмену системного Face ID.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // После отмены Face ID снизу минималистично появляется «Войти по PIN», иконки Face ID нет.
    expect(fakeAuth.calls, 1);
    expect(find.text('Войти по PIN'), findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    _expectNoTextUnderlines(tester, lockFinder);

    // Тап по центральной букве `C` повторно запускает Face ID с user-gesture.
    await tester.tap(find.byType(MonobankRevealWordmark));
    await tester.pumpAndSettle();
    expect(fakeAuth.calls, 2);

    // Открываем монохромную PIN-клавиатуру, проверяем отсутствие подчёркиваний и вводим 2580.
    await tester.tap(find.text('Войти по PIN'));
    await tester.pumpAndSettle();
    _expectNoTextUnderlines(tester, lockFinder);

    await tester.tap(find.text('2'));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('0'));
    await tester.pumpAndSettle();

    expect(find.byType(BiometricLockScreen), findsNothing);
    expect(find.text('− Расход'), findsOneWidget);
  });
}

class _FakeBiometricAuthService extends BiometricAuthService {
  _FakeBiometricAuthService({required this.onAuthenticate});

  final Future<({bool ok, String? errorMessage})> Function() onAuthenticate;
  int calls = 0;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<({bool ok, String? errorMessage})> authenticate({
    String? passkeyCredentialId,
    String? challengeBase64Url,
    String reason = 'Подтвердите вход в CHAMP Finance',
    Duration timeout = const Duration(seconds: 4),
  }) {
    calls++;
    return onAuthenticate();
  }
}
