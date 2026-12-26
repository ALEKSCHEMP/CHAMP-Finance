import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:champ_finance/app.dart';
import 'package:champ_finance/core/theme/champ_theme.dart';
import 'package:champ_finance/core/utils/money_formatter.dart';
import 'package:champ_finance/features/security/biometric_lock_screen.dart';
import 'package:champ_finance/features/security/champ_launch_splash.dart';
import 'package:champ_finance/features/security/glass_brand_widgets.dart';
import 'package:champ_finance/features/security/sync_security_modal.dart';
import 'package:champ_finance/features/smart_input/receipt_scanner_dialog.dart';
import 'package:champ_finance/models/models.dart';
import 'package:champ_finance/services/biometric_auth_service.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/gemini_ai_service.dart';
import 'package:champ_finance/services/image_normalizer_bridge.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:champ_finance/services/voice_recorder_bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Проверяет, что внутри заданного контейнера есть `Material`, отсутствуют
/// `ShaderMask`/`BackdropFilter` и ни один `Text`/`TextSpan` не имеет подчёркиваний.
void _expectFlatNoUnderlines(WidgetTester tester, Finder scope) {
  expect(
    find.descendant(of: scope, matching: find.byType(Material)),
    findsAtLeastNWidgets(1),
  );
  expect(
    find.descendant(of: scope, matching: find.byType(ShaderMask)),
    findsNothing,
  );
  expect(
    find.descendant(of: scope, matching: find.byType(BackdropFilter)),
    findsNothing,
  );
  final texts = tester.widgetList<Text>(
    find.descendant(of: scope, matching: find.byType(Text)),
  );
  expect(texts, isNotEmpty);

  void checkSpan(InlineSpan span) {
    if (span is TextSpan) {
      if (span.text != null && span.text!.isNotEmpty) {
        expect(
          span.style?.decoration,
          TextDecoration.none,
          reason: 'TextSpan "${span.text}" не должен иметь подчёркивания',
        );
        expect(span.style?.shadows, isNull);
      }
      if (span.children != null) {
        for (final child in span.children!) {
          checkSpan(child);
        }
      }
    }
  }

  for (final text in texts) {
    if (text.textSpan != null) {
      checkSpan(text.textSpan!);
    } else {
      expect(
        text.style?.decoration,
        TextDecoration.none,
        reason: 'Текст "${text.data}" не должен иметь подчёркивания',
      );
      expect(text.style?.shadows, isNull);
    }
  }
}

void main() {
  testWidgets(
      'CHAMP Finance показывает плоскую белую C по центру без блеска и иконки Face ID, раздвигает C -> CHAMP FINANCE в одну строку и рендерит единую кнопку меню',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());

    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
        ),
      ),
    );

    // 1-й кадр (0–200 мс): плоская белая C (32 px) строго по центру экрана, без теней/блеска и без иконки Face ID.
    await tester.pump();
    final splashFinder = find.byType(ChampLaunchSplash);
    expect(splashFinder, findsOneWidget);
    expect(find.byType(MonobankRevealWordmark), findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    expect(find.text('Вход'), findsNothing);
    expect(find.text('Войти по PIN'), findsNothing);
    _expectFlatNoUnderlines(tester, splashFinder);

    final rowFinder = find.byKey(const ValueKey<String>('monobank_wordmark_row'));
    final cFinder = find.byKey(const ValueKey<String>('monobank_anchor_c'));
    final tailFinder = find.byKey(const ValueKey<String>('monobank_tail_text'));

    final cWidgetStart = tester.widget<Text>(cFinder);
    expect(cWidgetStart.style?.fontSize, 32.0);
    expect(cWidgetStart.style?.fontWeight, FontWeight.w800);
    expect(cWidgetStart.style?.color, const Color(0xFFFFFFFF));

    final phase1CRect = tester.getRect(cFinder);
    // Буква C стоит строго по центру ширины 1280 (640 px).
    expect((phase1CRect.center.dx - 640.0).abs(), lessThan(1.5));

    // Фаза 2 (середина раскрытия, 500 мс): C сдвинулась влево, справа в одну строку выезжает HAMP FINANCE.
    await tester.pump(const Duration(milliseconds: 500));
    final phase2CRect = tester.getRect(cFinder);
    expect(phase2CRect.left, lessThan(phase1CRect.left));

    // Фаза 3 (900 мс): спокойная пауза на собранном отцентрованном логотипе CHAMP FINANCE в один ряд.
    await tester.pump(const Duration(milliseconds: 400));
    expect(splashFinder, findsOneWidget);
    final phase3RowRect = tester.getRect(rowFinder);
    final phase3CRect = tester.getRect(cFinder);
    final phase3TailRect = tester.getRect(tailFinder);
    expect((phase3RowRect.center.dx - 640.0).abs(), lessThan(1.5));
    expect(phase3CRect.left, lessThan(phase1CRect.left));
    expect(phase3TailRect.left, greaterThanOrEqualTo(phase3CRect.right - 1.0));
    expect((phase3TailRect.center.dy - phase3CRect.center.dy).abs(), lessThan(3.0));

    // После завершения паузы (1050 мс) и FadeTransition открыт дашборд.
    await tester.pumpAndSettle();
    expect(find.byType(ChampLaunchSplash), findsNothing);

    expect(find.text('CHAMP'), findsOneWidget);
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (8)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Универсальная'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк • Для выплат'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Конверт'), findsAtLeastNWidgets(1));
    expect(find.text('WhiteBIT USDT'), findsAtLeastNWidgets(1));
    expect(find.byKey(const ValueKey<String>('smart_input_mic_button')), findsOneWidget);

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

    // По умолчанию приложение запускается в режиме «Как в системе» (ThemeMode.system).
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    // Открываем нижнее меню по кнопке ☰ и проверяем все 6 пунктов и 3-сегментный выбор темы.
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pumpAndSettle();
    expect(find.text('МЕНЮ CHAMP'), findsOneWidget);
    expect(find.text('Облако и аккаунт'), findsOneWidget);
    expect(find.text('Синхронизировать данные'), findsOneWidget);
    expect(find.text('Gemini AI — настройки ключа'), findsOneWidget);
    expect(find.text('Тема оформления'), findsOneWidget);
    expect(find.text('Резервная копия / JSON'), findsOneWidget);
    expect(find.text('Обновить курсы и данные'), findsOneWidget);

    expect(find.byKey(const ValueKey<String>('theme_mode_segmented')),
        findsOneWidget);
    expect(find.text('Светлая'), findsOneWidget);
    expect(find.text('Тёмная'), findsOneWidget);
    expect(find.text('Система'), findsOneWidget);
    expect(find.byIcon(Icons.brightness_auto_outlined), findsOneWidget);

    // Переключение на «Светлая» (ThemeMode.light) и проверка сохранения.
    await tester.tap(find.text('Светлая'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
    expect(prefs.getString(StorageService.themeModeKey), 'light');

    // Переключение на «Тёмная» (ThemeMode.dark).
    await tester.tap(find.text('Тёмная'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
    expect(prefs.getString(StorageService.themeModeKey), 'dark');

    // Переключение обратно на «Система» (ThemeMode.system).
    await tester.tap(find.text('Система'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
    expect(find.byIcon(Icons.brightness_auto_outlined), findsOneWidget);
    expect(prefs.getString(StorageService.themeModeKey), 'system');
  });

  testWidgets(
      'CHAMP Finance рендерит мобильный лейаут (375x812) с кнопкой меню, компактной центрированной капсулой навигации и без переполнений',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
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

    // Нажатие на кнопку меню открывает нижний список пунктов и 3-сегментный выбор темы без переполнений.
    await tester.tap(menuBtnFinder);
    await tester.pumpAndSettle();
    expect(find.text('Облако и аккаунт'), findsOneWidget);
    expect(find.text('Светлая'), findsOneWidget);
    expect(find.text('Тёмная'), findsOneWidget);
    expect(find.text('Система'), findsOneWidget);
    expect(find.text('Резервная копия / JSON'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Скролл-лента дашборда доходит до самого нижнего края 812 px без обрезки SafeArea.
    final scrollRect375 = tester.getRect(
      find.byKey(const ValueKey<String>('dashboard_scroll_view')),
    );
    expect(scrollRect375.bottom, closeTo(812.0, 0.5));

    // Компактная мини-капсула навигации (height: 52, отступы >= 32 px, строго по центру, bottom: 12).
    final capsuleFinder = find.byKey(const ValueKey<String>('champ_nav_capsule'));
    expect(capsuleFinder, findsOneWidget);
    final capsuleRect = tester.getRect(capsuleFinder);
    expect(capsuleRect.height, closeTo(52.0, 0.5));
    expect(capsuleRect.left, greaterThanOrEqualTo(31.5));
    expect(375.0 - capsuleRect.right, greaterThanOrEqualTo(31.5));
    expect((capsuleRect.center.dx - 187.5).abs(), lessThan(1.5));
    expect(812.0 - capsuleRect.bottom, closeTo(12.0, 0.5));

    // Нижняя мини-капсула содержит 4 компактные вкладки.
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

    // Переключаемся на вкладку «Кошельки»: видим 8 счетов, обе кредитные карты и дебетовую «ПриватБанк • Для выплат».
    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (8)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsOneWidget);
    expect(find.text('ПриватБанк Универсальная'), findsOneWidget);
    expect(find.text('ПриватБанк • Для выплат'), findsOneWidget);
    expect(find.text('КРЕДИТКА'), findsNWidgets(2));

    // Нажимаем на Monobank Black -> открывается детальная выписка, из неё через «Настройки счёта» — модалка кредитной карты.
    await tester.tap(find.text('Monobank Black'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('account_statement_sheet')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('statement_settings_button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('НАСТРОЙКА КРЕДИТНОЙ КАРТЫ'), findsOneWidget);
    expect(find.textContaining('Кредитный лимит'), findsOneWidget);
    expect(find.textContaining('Доступный остаток на карте'), findsOneWidget);
    final cancelCreditBtn = find.text('Отмена');
    await tester.ensureVisible(cancelCreditBtn);
    await tester.tap(cancelCreditBtn);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('statement_close_button')),
    );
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

  testWidgets(
      'CHAMP Finance на 430x932 (iPhone Pro Max) рендерит центрированную мини-капсулу навигации и полноэкранный Scaffold без переполнений',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());

    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.extendBody, isTrue);
    expect(scaffold.extendBodyBehindAppBar, isFalse);

    // Скролл-лента дашборда доходит до самого нижнего физического края дисплея (932 px) без обрезки SafeArea.
    final scrollRect = tester.getRect(
      find.byKey(const ValueKey<String>('dashboard_scroll_view')),
    );
    expect(scrollRect.bottom, closeTo(932.0, 0.5));

    // Компактная центрированная мини-капсула навигации: высота 52, поля >= 32 px, ровно по центру 430 px (215 px).
    final capsuleFinder = find.byKey(const ValueKey<String>('champ_nav_capsule'));
    expect(capsuleFinder, findsOneWidget);
    final capsuleRect = tester.getRect(capsuleFinder);
    expect(capsuleRect.height, closeTo(52.0, 0.5));
    expect(capsuleRect.left, greaterThanOrEqualTo(32.0));
    expect(430.0 - capsuleRect.right, greaterThanOrEqualTo(32.0));
    expect((capsuleRect.center.dx - 215.0).abs(), lessThan(1.5));
    // Капсула сидит максимально низко над Home Indicator (bottom = 16 при viewPadding.bottom > 0).
    expect(932.0 - capsuleRect.bottom, closeTo(16.0, 0.5));

    // Проверяем кликабельность всех 4 вкладок внутри Stack поверх Scaffold без переполнений.
    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (8)'), findsOneWidget);

    await tester.tap(find.text('Цели'));
    await tester.pumpAndSettle();
    expect(find.text('ЦЕЛИ (1)'), findsOneWidget);

    await tester.tap(find.text('Аналитика'));
    await tester.pumpAndSettle();
    expect(find.text('АНАЛИТИКА И СТРУКТУРА КАПИТАЛА'), findsOneWidget);

    await tester.tap(find.text('Обзор'));
    await tester.pumpAndSettle();
    expect(find.text('− Расход'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Светлая'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    await tester.tap(find.text('Тёмная'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets(
      'ThemeMode.system: мигрирует со старого isDarkMode/dark JSON и мгновенно реагирует на смену системной яркости iOS',
      (WidgetTester tester) async {
    // Эмулируем старые данные пользователя до миграции (isDarkMode: true и старый JSON с "theme": "dark").
    SharedPreferences.setMockInitialValues(<String, Object>{
      'isDarkMode': true,
      StorageService.storageKey:
          '{"theme":"dark","baseCurrency":"UAH","analyticsTab":"categories","accounts":[{"id":"mono_black","name":"Monobank Black","bank":"monobank","type":"credit","currency":"UAH","balance":1000,"creditLimit":1000}],"transactions":[]}',
    });
    final prefs = await SharedPreferences.getInstance();

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Старая настройка мигрирована в ThemeMode.system, старый ключ удалён.
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
    expect(prefs.containsKey('isDarkMode'), isFalse);
    expect(prefs.getString(StorageService.themeModeKey), 'system');

    // 2. При светлой системной теме Scaffold получает белый фон #FFFFFF.
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      const Color(0xFFFFFFFF),
    );

    // 3. Мгновенная смена системной темы iOS на тёмную -> фон становится #000000 без перезапуска.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      const Color(0xFF000000),
    );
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
    _expectFlatNoUnderlines(tester, splashFinder);

    final rowFinder = find.byKey(const ValueKey<String>('monobank_wordmark_row'));
    final cFinder = find.byKey(const ValueKey<String>('monobank_anchor_c'));
    final initialCRect = tester.getRect(cFinder);
    expect((initialCRect.center.dx - 187.5).abs(), lessThan(1.5));

    // Через 220 мс автоматически запускается системный Face ID, кнопок всё ещё нет.
    await tester.pump(const Duration(milliseconds: 220));
    expect(fakeAuth.calls, 1);
    expect(find.text('Войти по PIN'), findsNothing);

    // Face ID пройден -> проигрывается раздвижение C -> CHAMP FINANCE в одну строку и переход в дашборд.
    authCompleter.complete((ok: true, errorMessage: null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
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
    _expectFlatNoUnderlines(tester, lockFinder);

    // Ждём 200-мс автозапуск и отмену системного Face ID.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    // После отмены Face ID снизу минималистично появляется «Войти по PIN», иконки Face ID нет.
    expect(fakeAuth.calls, 1);
    expect(find.text('Войти по PIN'), findsOneWidget);
    expect(find.text('Face ID'), findsNothing);
    _expectFlatNoUnderlines(tester, lockFinder);

    // Тап по центральной букве `C` повторно запускает Face ID с user-gesture.
    await tester.tap(find.byType(MonobankRevealWordmark));
    await tester.pumpAndSettle();
    expect(fakeAuth.calls, 2);

    // Открываем монохромную PIN-клавиатуру, проверяем отсутствие подчёркиваний и вводим 2580.
    await tester.tap(find.text('Войти по PIN'));
    await tester.pumpAndSettle();
    _expectFlatNoUnderlines(tester, lockFinder);

    await tester.tap(find.text('2'));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('0'));
    await tester.pumpAndSettle();

    expect(find.byType(BiometricLockScreen), findsNothing);
    expect(find.text('− Расход'), findsOneWidget);
  });

  testWidgets(
      'SmartInputCard: голосовой AI-ввод (пульсация, таймер, MediaRecorder -> Gemini, SpeechRecognition fallback и отказ микрофона)',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());
    await storage.saveGeminiApiKey('AIza-widget-voice-key');

    final mockClient = MockClient((http.Request request) async {
      final reqBody = request.body;
      final isAudioRequest = reqBody.contains('inlineData');
      final payload = isAudioRequest
          ? jsonEncode(<String, dynamic>{
              'transcript': 'Обед 320 грн с карты для выплат приват',
              'transactions': <Map<String, dynamic>>[
                <String, dynamic>{
                  'amount': 320,
                  'currency': 'UAH',
                  'type': 'expense',
                  'category': 'Кафе и рестораны',
                  'accountName': 'ПриватБанк • Для выплат',
                  'description': 'Обед',
                },
              ],
            })
          : jsonEncode(<String, dynamic>{
              'transactions': <Map<String, dynamic>>[
                <String, dynamic>{
                  'amount': 185,
                  'currency': 'UAH',
                  'type': 'expense',
                  'category': 'Транспорт и такси',
                  'accountName': 'ПриватБанк • Для выплат',
                  'description': 'Такси',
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
    });
    final geminiService = GeminiAiService(
      httpClient: mockClient,
      storageService: storage,
    );
    addTearDown(geminiService.dispose);

    final fakeVoice = _FakeVoiceRecorderBridge(
      nextStart: const VoiceStartResult(
        ok: true,
        mode: VoiceCaptureMode.mediaRecorder,
        mimeType: 'audio/mp4',
      ),
      nextStop: VoiceStopResult(
        ok: true,
        audioBytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        mimeType: 'audio/mp4',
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
          storageServiceProvider.overrideWithValue(storage),
          geminiAiServiceProvider.overrideWithValue(geminiService),
          voiceRecorderBridgeProvider.overrideWithValue(fakeVoice),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. На мобильном экране видна монохромная кнопка микрофона.
    final micFinder = find.byKey(const ValueKey<String>('smart_input_mic_button'));
    expect(micFinder, findsOneWidget);
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);

    // 2. Тап по микрофону запускает запись с таймером и кнопками Отмена / Готово без overflow на 375px.
    await tester.ensureVisible(micFinder);
    await tester.tap(micFinder);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('smart_input_recording_bar')),
      findsOneWidget,
    );
    expect(find.text('0:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('0:02'), findsOneWidget);

    // 3. Тап по «Готово» отправляет аудио в Gemini 2.5 Flash, подставляет транскрипт и добавляет расход на privat_payout.
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('smart_input_recording_bar')),
      findsNothing,
    );
    expect(
      find.text('Обед 320 грн с карты для выплат приват'),
      findsOneWidget,
    );
    final afterAudioTx = storage.loadState().transactions.first;
    expect(afterAudioTx.accountId, 'privat_payout');
    expect(afterAudioTx.amount, 320.0);

    // 4. При отказе доступа к микрофону в iOS Safari показывается аккуратное уведомление без падения.
    fakeVoice.nextStart = const VoiceStartResult(
      ok: false,
      errorCode: 'NotAllowedError',
      errorMessage: 'Доступ к микрофону запрещён в Safari.',
    );
    await tester.tap(micFinder);
    await tester.pumpAndSettle();
    expect(find.text('Доступ к микрофону запрещён в Safari.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('smart_input_recording_bar')),
      findsNothing,
    );

    // 5. Резервный режим SpeechRecognition: подставляет текст, запускает AI-парсер и сохраняет операцию на privat_payout.
    fakeVoice.nextStart = const VoiceStartResult(
      ok: true,
      mode: VoiceCaptureMode.speechRecognition,
    );
    fakeVoice.nextStop = const VoiceStopResult(
      ok: true,
      transcript: 'Такси 185 грн приват выплат',
    );
    await tester.tap(micFinder);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('smart_input_recording_bar')),
      findsOneWidget,
    );
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    final afterSpeechTx = storage.loadState().transactions.first;
    expect(afterSpeechTx.accountId, 'privat_payout');
    expect(afterSpeechTx.amount, 185.0);
  });

  testWidgets(
      'ReceiptScannerDialog: блок «ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ» обновляет баланс Monobank Black до 26 927.05 ₴ в 1 клик и поддерживает комбинированный скрин операции + остатка без overflow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final initialTxCount = storage.loadState().transactions.length;
    ReceiptScanResult? balanceOnlyResult;
    ReceiptScanResult? combinedResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: MaterialApp(
          theme: ChampTheme.oledDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: <Widget>[
                  ElevatedButton(
                    key: const ValueKey<String>('open_balance_only'),
                    onPressed: () async {
                      balanceOnlyResult = await ReceiptScannerDialog.show(
                        context,
                        onOpenAiSettings: () {},
                        initialPreviewResult: const AiParseResult(
                          transactions: <GeminiParsedTransaction>[],
                          usedGemini: true,
                          documentKind: ReceiptDocumentKind.balanceScreen,
                          balanceSnapshot: DetectedBalanceSnapshot(
                            detectedBalance: 26927.05,
                            balanceCurrency: ChampCurrency.uah,
                            balanceAccountId: 'mono_black',
                          ),
                        ),
                      );
                    },
                    child: const Text('Баланс'),
                  ),
                  ElevatedButton(
                    key: const ValueKey<String>('open_combined'),
                    onPressed: () async {
                      combinedResult = await ReceiptScannerDialog.show(
                        context,
                        onOpenAiSettings: () {},
                        initialPreviewResult: const AiParseResult(
                          transactions: <GeminiParsedTransaction>[
                            GeminiParsedTransaction(
                              type: TransactionType.expense,
                              amount: 450.0,
                              currency: ChampCurrency.uah,
                              accountId: 'mono_black',
                              category: 'Продукты',
                              subCategory: 'Овощи и фрукты',
                              description: 'Оплата Apple Pay • Сільпо',
                              date: '2026-12-23',
                            ),
                          ],
                          usedGemini: true,
                          documentKind: ReceiptDocumentKind.bankStatement,
                          balanceSnapshot: DetectedBalanceSnapshot(
                            detectedBalance: 26927.05,
                            balanceCurrency: ChampCurrency.uah,
                            balanceAccountId: 'mono_black',
                          ),
                        ),
                      );
                    },
                    child: const Text('Комбо'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Чистый скрин баланса Monobank («Залишок 26 927.05 ₴») -> обновление баланса в 1 клик без ложных расходов.
    await tester.tap(find.byKey(const ValueKey<String>('open_balance_only')));
    await tester.pumpAndSettle();

    expect(find.text('ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('vision_balance_account_dropdown')),
      findsOneWidget,
    );
    final detectedBalanceText = tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('vision_detected_balance_amount')),
            )
            .data ??
        '';
    expect(
      detectedBalanceText.replaceAll('\u00A0', ' '),
      contains('26 927'),
    );
    expect(find.text('Обновить баланс счёта'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('vision_apply_balance_button')),
    );
    await tester.pumpAndSettle();

    expect(balanceOnlyResult, isNotNull);
    expect(balanceOnlyResult!.transactions, isEmpty);
    expect(balanceOnlyResult!.appliedBalanceSnapshot, isNotNull);
    expect(balanceOnlyResult!.appliedBalanceSnapshot!.detectedBalance, 26927.05);
    expect(
      balanceOnlyResult!.appliedBalanceSnapshot!.balanceAccountId,
      'mono_black',
    );
    expect(storage.loadState().accountById('mono_black')!.balance, 26927.05);
    expect(storage.loadState().transactions.length, initialTxCount);

    // 2. Комбинированный скрин (оплата Apple Pay 450 ₴ + «Залишок 26 927.05 ₴») -> видны оба действия.
    await tester.tap(find.byKey(const ValueKey<String>('open_combined')));
    await tester.pumpAndSettle();

    expect(find.text('ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ'), findsOneWidget);
    expect(find.text('Обновить баланс счёта'), findsOneWidget);
    expect(find.text('Обновить баланс + добавить (1)'), findsOneWidget);
    expect(find.text('Только операции (1)'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('vision_apply_both_button')),
    );
    await tester.pumpAndSettle();

    expect(combinedResult, isNotNull);
    expect(combinedResult!.transactions.length, 1);
    expect(combinedResult!.transactions.first.amount, 450.0);
    expect(combinedResult!.appliedBalanceSnapshot, isNotNull);
    expect(combinedResult!.appliedBalanceSnapshot!.detectedBalance, 26927.05);
  });

  testWidgets(
      'ReceiptScannerDialog: перекодирует iPhone HEIC через ImageNormalizerBridge в image/jpeg и выводит точный error.message при HTTP 400',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveGeminiApiKey('AIza-test-http400');

    String? sentMimeType;
    var prewarmCalled = false;
    final mockClient = MockClient((http.Request request) async {
      if (request.method == 'GET' && request.url.path == '/v1beta/models') {
        prewarmCalled = true;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'models/gemini-3.8-flash',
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

      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final parts = ((body['contents'] as List<dynamic>).first
          as Map<String, dynamic>)['parts'] as List<dynamic>;
      final inlineData =
          (parts[1] as Map<String, dynamic>)['inlineData'] as Map<String, dynamic>;
      sentMimeType = inlineData['mimeType'] as String?;
      expect(
        (body['generationConfig'] as Map<String, dynamic>)
            .containsKey('responseSchema'),
        isFalse,
      );

      return http.Response.bytes(
        utf8.encode(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{
              'code': 400,
              'message': 'API key not valid',
            },
          }),
        ),
        400,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final geminiService = GeminiAiService(
      httpClient: mockClient,
      storageService: storage,
    );
    addTearDown(geminiService.dispose);

    final fakeNormalizer = _FakeImageNormalizerBridge();

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          geminiAiServiceProvider.overrideWithValue(geminiService),
          imageNormalizerBridgeProvider.overrideWithValue(fakeNormalizer),
        ],
        child: MaterialApp(
          theme: ChampTheme.oledDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                key: const ValueKey<String>('open_upload_400'),
                onPressed: () {
                  ReceiptScannerDialog.show(
                    context,
                    onOpenAiSettings: () {},
                    imagePickerOverride: () async => (
                      bytes: Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
                      name: 'IMG_1290x2796.HEIC',
                      mimeType: 'image/heic',
                    ),
                  );
                },
                child: const Text('Скан'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('open_upload_400')));
    await tester.pumpAndSettle();

    // При открытии диалога сразу отработал тихий prewarmConnection.
    expect(prewarmCalled, isTrue);

    await tester.tap(find.text('Загрузить чеки / скрины выписок'));
    await tester.pumpAndSettle();

    expect(fakeNormalizer.calls, 1);
    expect(fakeNormalizer.lastMaxSide, 1600);
    expect(sentMimeType, 'image/jpeg');
    expect(
      find.text('Gemini Vision (HTTP 400): API key not valid'),
      findsOneWidget,
    );
  });

  testWidgets(
      'ReceiptScannerDialog: чанки по 4 фото (1200px/0.82), кнопка «Повторить нераспознанные (1)» доклеивает результаты с дедупликацией и обновлением баланса без overflow на 375x812',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());
    await storage.saveGeminiApiKey('AIza-test-batch-vision');

    var prewarmCalls = 0;
    var visionPostCalls = 0;
    final inlineCountsPerPost = <int>[];

    final mockClient = MockClient((http.Request request) async {
      if (request.method == 'GET' && request.url.path == '/v1beta/models') {
        prewarmCalls++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'models/gemini-3.8-flash',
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

      visionPostCalls++;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final parts = ((body['contents'] as List<dynamic>).first
          as Map<String, dynamic>)['parts'] as List<dynamic>;
      final inlineCount = parts
          .whereType<Map<String, dynamic>>()
          .where((p) => p.containsKey('inlineData'))
          .length;
      inlineCountsPerPost.add(inlineCount);

      // Запрос 1: чанк из 4 фото (Monobank) -> успех (3 операции + остаток mono_black 26927.05)
      // Запрос 2: чанк из 1 оставшегося фото (5-е фото Приват24) -> HTTP 400 (уходит в предупреждения + кнопка Повторить)
      // Запрос 3: повтор по кнопке «Повторить нераспознанные (1)» -> успех (дубль Сільпо отсекается + новая операция АТБ + остаток privat_payout 14850.00)
      if (visionPostCalls == 2) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{
                'code': 400,
                'message': 'Temporary vision parse glitch',
              },
            }),
          ),
          400,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }

      late final Map<String, dynamic> payload;
      if (visionPostCalls == 1) {
        payload = <String, dynamic>{
          'documentType': 'bank_statement',
          'balanceSnapshots': <Map<String, dynamic>>[
            <String, dynamic>{
              'detectedBalance': 26927.05,
              'balanceCurrency': 'UAH',
              'balanceAccountId': 'mono_black',
            },
          ],
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'expense',
              'amount': 420.0,
              'currency': 'UAH',
              'accountId': 'mono_black',
              'category': 'Продукты',
              'subCategory': 'Мясо и птица',
              'description': 'Сільпо',
              'date': '2026-12-25',
            },
            <String, dynamic>{
              'type': 'expense',
              'amount': 95.0,
              'currency': 'UAH',
              'accountId': 'mono_black',
              'category': 'Кафе и рестораны',
              'subCategory': 'Кофейня',
              'description': 'Aroma Kava',
              'date': '2026-12-25',
            },
            <String, dynamic>{
              'type': 'expense',
              'amount': 215.0,
              'currency': 'UAH',
              'accountId': 'mono_black',
              'category': 'Транспорт и такси',
              'subCategory': 'Такси',
              'description': 'Uklon',
              'date': '2026-12-25',
            },
          ],
        };
      } else {
        payload = <String, dynamic>{
          'documentType': 'bank_statement',
          'balanceSnapshot': <String, dynamic>{
            'detectedBalance': 14850.00,
            'balanceCurrency': 'UAH',
            'balanceAccountId': 'privat_payout',
          },
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'expense',
              'amount': 420.0,
              'currency': 'UAH',
              'accountId': 'mono_black',
              'category': 'Продукты',
              'subCategory': 'Мясо и птица',
              'description': 'сільпо!',
              'date': '2026-12-25',
            },
            <String, dynamic>{
              'type': 'expense',
              'amount': 310.0,
              'currency': 'UAH',
              'accountId': 'privat_payout',
              'category': 'Продукты',
              'subCategory': 'Молочные продукты',
              'description': 'АТБ',
              'date': '2026-12-25',
            },
          ],
        };
      }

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

    final geminiService = GeminiAiService(
      httpClient: mockClient,
      storageService: storage,
      retryDelays: const <Duration>[
        Duration(milliseconds: 1),
        Duration(milliseconds: 1),
      ],
    );
    addTearDown(geminiService.dispose);

    final fakeNormalizer = _FakeImageNormalizerBridge();
    var pickerCalls = 0;
    ReceiptScanResult? batchResult;

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          geminiAiServiceProvider.overrideWithValue(geminiService),
          imageNormalizerBridgeProvider.overrideWithValue(fakeNormalizer),
        ],
        child: MaterialApp(
          theme: ChampTheme.oledDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                key: const ValueKey<String>('open_batch_vision'),
                onPressed: () async {
                  batchResult = await ReceiptScannerDialog.show(
                    context,
                    onOpenAiSettings: () {},
                    interChunkDelay: Duration.zero,
                    multiImagePickerOverride: () async {
                      pickerCalls++;
                      return <VisionPickedFileData>[
                        (
                          bytes: Uint8List.fromList(<int>[1, 2, 3]),
                          name: 'mono_1.png',
                          mimeType: 'image/png',
                        ),
                        (
                          bytes: Uint8List.fromList(<int>[4, 5, 6]),
                          name: 'mono_2.png',
                          mimeType: 'image/png',
                        ),
                        (
                          bytes: Uint8List.fromList(<int>[7, 8, 9]),
                          name: 'mono_3.png',
                          mimeType: 'image/png',
                        ),
                        (
                          bytes: Uint8List.fromList(<int>[10, 11, 12]),
                          name: 'mono_4.png',
                          mimeType: 'image/png',
                        ),
                        (
                          bytes: Uint8List.fromList(<int>[13, 14, 15]),
                          name: 'privat_5.heic',
                          mimeType: 'image/heic',
                        ),
                      ];
                    },
                  );
                },
                child: const Text('Пакет'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('open_batch_vision')));
    await tester.pumpAndSettle();
    expect(prewarmCalls, 1);

    // 1. Запускаем пакетную загрузку 5 скриншотов -> 2 чанка (4 фото + 1 фото), нормализация 1200 px / q=0.82.
    await tester.tap(find.text('Загрузить чеки / скрины выписок'));
    await tester.pumpAndSettle();

    expect(pickerCalls, 1);
    expect(fakeNormalizer.calls, 5);
    expect(fakeNormalizer.lastMaxSide, 1200);
    expect(fakeNormalizer.lastQuality, 0.82);
    expect(visionPostCalls, 2);
    expect(inlineCountsPerPost, <int>[4, 1]);

    expect(find.byKey(const ValueKey<String>('vision_thumbnails_strip')),
        findsOneWidget);
    expect(find.text('Выбрано файлов: 5'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('vision_batch_warnings_box')),
        findsOneWidget);
    expect(find.textContaining('privat_5.heic'), findsOneWidget);

    // Внутри блока предупреждений есть кнопка «Повторить нераспознанные (1)».
    final retryBtn =
        find.byKey(const ValueKey<String>('vision_retry_failed_button'));
    expect(retryBtn, findsOneWidget);
    expect(find.text('Повторить нераспознанные (1)'), findsOneWidget);

    // 2. Нажимаем «Повторить нераспознанные (1)» — галерея и нормализация повторно НЕ вызываются!
    await tester.ensureVisible(retryBtn);
    await tester.tap(retryBtn);
    await tester.pumpAndSettle();

    expect(pickerCalls, 1);
    expect(fakeNormalizer.calls, 5);
    expect(visionPostCalls, 3);
    expect(inlineCountsPerPost, <int>[4, 1, 1]);

    // После успешного повтора предупреждения исчезли, дубль Сільпо схлопнулся,
    // а второй сгруппированный баланс (privat_payout) и 4-я операция доклеились!
    expect(find.byKey(const ValueKey<String>('vision_batch_warnings_box')),
        findsNothing);
    expect(find.text('Убрано дублей: 1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('vision_balance_snapshot_card')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('vision_balance_snapshot_card_privat_payout'),
      ),
      findsOneWidget,
    );

    // 3. Применяем все 2 баланса + 4 уникальные операции в 1 клик.
    final combinedApplyBtn = find.text('Обновить балансы (2) + добавить (4)');
    expect(combinedApplyBtn, findsOneWidget);
    await tester.ensureVisible(combinedApplyBtn);
    await tester.tap(combinedApplyBtn);
    await tester.pumpAndSettle();

    expect(batchResult, isNotNull);
    expect(batchResult!.transactions.length, 4);
    expect(batchResult!.effectiveBalanceSnapshots.length, 2);
    final byAcc = <String, double>{
      for (final s in batchResult!.effectiveBalanceSnapshots)
        s.balanceAccountId: s.detectedBalance,
    };
    expect(byAcc['mono_black'], 26927.05);
    expect(byAcc['privat_payout'], 14850.00);
    expect(batchResult!.selectedAccountId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'AccountStatementSheet: тап по карте открывает детальную выписку с фильтрами и операциями только этого кошелька, удалением с откатом баланса и без overflow на 375x812',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    final baseState = StorageService.createDefaultState();
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final seededState = baseState.copyWith(
      transactions: <Transaction>[
        Transaction(
          id: 'tx_mono_exp',
          date: today,
          type: TransactionType.expense,
          accountId: 'mono_black',
          amount: 250.0,
          currency: ChampCurrency.uah,
          category: 'Кафе и рестораны',
          subCategory: 'Кофейня',
          description: 'Фильтр кофе Monobank',
        ),
        Transaction(
          id: 'tx_mono_inc',
          date: today,
          type: TransactionType.income,
          accountId: 'mono_black',
          amount: 1500.0,
          currency: ChampCurrency.uah,
          category: 'Кэшбэк и проценты',
          description: 'Кэшбэк Monobank',
        ),
        Transaction(
          id: 'tx_mono_tr',
          date: today,
          type: TransactionType.transfer,
          accountId: 'mono_black',
          toAccountId: 'privat_envelope',
          amount: 500.0,
          convertedAmount: 500.0,
          currency: ChampCurrency.uah,
          toCurrency: ChampCurrency.uah,
          category: 'Перевод',
          description: 'Накопления в конверт',
        ),
        Transaction(
          id: 'tx_other_cash',
          date: today,
          type: TransactionType.expense,
          accountId: 'cash_uah',
          amount: 999.0,
          currency: ChampCurrency.uah,
          category: 'Продукты',
          description: 'Покупка за наличные (чужой счёт)',
        ),
      ],
    );
    await storage.saveState(seededState);
    final initialMonoBalance = seededState.accountById('mono_black')!.balance;

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Переходим на вкладку «Кошельки» и нажимаем на карточку Monobank Black.
    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();

    final monoCard = find.byKey(const ValueKey<String>('account_card_mono_black'));
    expect(monoCard, findsOneWidget);
    await tester.ensureVisible(monoCard);
    await tester.tap(monoCard);
    await tester.pumpAndSettle();

    // Открылась детальная выписка по Monobank Black.
    expect(
      find.byKey(const ValueKey<String>('account_statement_sheet')),
      findsOneWidget,
    );
    expect(find.text('Всего расходов'), findsOneWidget);
    expect(find.text('Всего доходов'), findsOneWidget);
    expect(find.text('Настройки счёта'), findsOneWidget);
    expect(find.text('+ Операция'), findsOneWidget);

    // Видны операции только Monobank Black (3 шт), чужая операция cash_uah НЕ отображается.
    expect(find.text('Фильтр кофе Monobank'), findsOneWidget);
    expect(find.text('Кафе и рестораны → Кофейня'), findsOneWidget);
    expect(find.text('Кэшбэк Monobank'), findsOneWidget);
    expect(find.text('Накопления в конверт'), findsOneWidget);
    expect(find.text('Покупка за наличные (чужой счёт)'), findsNothing);

    // Проверяем фильтр «Расходы» и «Переводы».
    await tester.tap(find.byKey(const ValueKey<String>('statement_filter_expense')));
    await tester.pumpAndSettle();
    expect(find.text('Фильтр кофе Monobank'), findsOneWidget);
    expect(find.text('Кэшбэк Monobank'), findsNothing);
    expect(find.text('Накопления в конверт'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('statement_filter_transfer')));
    await tester.pumpAndSettle();
    expect(find.text('Накопления в конверт'), findsOneWidget);
    expect(find.text('Monobank Black → ПриватБанк Конверт'), findsOneWidget);

    // Возвращаемся к «Все» и удаляем расход 250 ₴ — баланс Monobank Black откатывается на +250 ₴.
    await tester.tap(find.byKey(const ValueKey<String>('statement_filter_all')));
    await tester.pumpAndSettle();
    final deleteBtn =
        find.byKey(const ValueKey<String>('statement_delete_tx_tx_mono_exp'));
    await tester.ensureVisible(deleteBtn);
    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();

    expect(find.text('Фильтр кофе Monobank'), findsNothing);
    expect(
      storage.loadState().accountById('mono_black')!.balance,
      closeTo(initialMonoBalance + 250.0, 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'SmartInputCard: быстрый потоковый голосовой ввод показывает live-текст, квитанцию «Списано с: ...» и переносит операцию на другой кошелёк в 1 тап на 375x812',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveState(StorageService.createDefaultState());

    final fakeVoice = _FakeVoiceRecorderBridge(
      nextStart: const VoiceStartResult(
        ok: true,
        mode: VoiceCaptureMode.speechRecognition,
      ),
      nextStop: const VoiceStopResult(
        ok: true,
        transcript: 'Запиши расход на 190 грн за фильтр кофе',
      ),
      liveTranscript: 'Запиши расход на 190 грн за фильтр кофе',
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
          storageServiceProvider.overrideWithValue(storage),
          voiceRecorderBridgeProvider.overrideWithValue(fakeVoice),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final beforeMono = storage.loadState().accountById('mono_black')!.balance;
    final beforePrivat =
        storage.loadState().accountById('privat_payout')!.balance;

    // 1. Запускаем потоковый голосовой ввод -> preferSpeechOnly == true и виден live-текст.
    final micBtn = find.byKey(const ValueKey<String>('smart_input_mic_button'));
    await tester.ensureVisible(micBtn);
    await tester.tap(micBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(fakeVoice.lastPreferSpeechOnly, isTrue);
    expect(
      find.byKey(const ValueKey<String>('smart_input_live_transcript')),
      findsOneWidget,
    );
    expect(
      find.text('«Запиши расход на 190 грн за фильтр кофе»'),
      findsOneWidget,
    );

    // 2. Нажимаем «Готово» -> операция записана, показан блок-квитанция «Списано с: Monobank Black»
    //    с пометкой «(по умолчанию — счёт не был указан)».
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('smart_input_receipt_card')),
      findsOneWidget,
    );
    expect(
      find.text('Списано с: Monobank Black'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('smart_input_receipt_default_hint')),
      findsOneWidget,
    );
    expect(
      storage.loadState().accountById('mono_black')!.balance,
      closeTo(beforeMono - 190.0, 0.01),
    );

    // 3. Переключаем списание на «ПриватБанк • Для выплат» в 1 тап прямо из квитанции!
    final switchChip = find.byKey(
      const ValueKey<String>('receipt_switch_account_privat_payout'),
    );
    expect(switchChip, findsOneWidget);
    await tester.ensureVisible(switchChip);
    await tester.tap(switchChip);
    await tester.pumpAndSettle();

    // Балансы обоих счетов пересчитаны, квитанция обновила кошелёк и убрала пометку «по умолчанию».
    expect(
      find.text('Списано с: ПриватБанк • Для выплат'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('smart_input_receipt_default_hint')),
      findsNothing,
    );
    expect(
      storage.loadState().accountById('mono_black')!.balance,
      closeTo(beforeMono, 0.01),
    );
    expect(
      storage.loadState().accountById('privat_payout')!.balance,
      closeTo(beforePrivat - 190.0, 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Чистый лист: при первом запуске на 375x812 нет кошельков, виден баннер AI и стартовый блок с загрузкой UA-шаблона без overflow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // На вкладке «Обзор» показан баннер, что кошельков пока нет.
    expect(
      find.byKey(const ValueKey<String>('smart_input_no_accounts_banner')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('smart_input_quick_add_account_button')),
      findsOneWidget,
    );

    // Переходим на вкладку «Кошельки» — видим пустое состояние без чужих карт.
    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('accounts_empty_state')),
      findsOneWidget,
    );
    expect(find.text('КОШЕЛЬКИ НЕ ДОБАВЛЕНЫ'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('accounts_add_first_button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('accounts_load_ua_template_button')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // Нажатие «Загрузить стандартный шаблон (UA)» добавляет 8 кошельков в 1 тап.
    await tester.tap(
      find.byKey(const ValueKey<String>('accounts_load_ua_template_button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (8)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsOneWidget);
    expect(storage.loadState().accounts.length, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Чистый лист: создание кастомного кошелька Revolut EUR через форму на 375x812 без overflow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: const ChampFinanceApp(
          autoSyncRatesOnStart: false,
          autoSyncRemoteVaultOnStart: false,
          playLaunchAnimation: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Кошельки'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('accounts_add_first_button')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('account_name_field')),
      'Revolut EUR',
    );
    final revolutChip = find.text('Revolut');
    await tester.ensureVisible(revolutChip);
    await tester.tap(revolutChip);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('account_balance_field')),
      '1250',
    );
    final saveBtn = find.byKey(const ValueKey<String>('account_save_button'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(find.text('СЧЕТА И КОШЕЛЬКИ (1)'), findsOneWidget);
    expect(find.text('Revolut EUR'), findsOneWidget);
    final savedState = storage.loadState();
    expect(savedState.accounts.length, 1);
    expect(savedState.accounts.first.name, 'Revolut EUR');
    expect(savedState.accounts.first.bank, 'Revolut');
    expect(savedState.accounts.first.currency, ChampCurrency.eur);
    expect(savedState.accounts.first.balance, closeTo(1250.0, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'SyncSecurityModal: экран регистрации на 375x812 показывает опциональное поле инвайт-кода без overflow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: MaterialApp(
          theme: ChampTheme.oledDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                key: const ValueKey<String>('open_sync_modal_btn'),
                onPressed: () {
                  showSyncAndSecurityModal(
                    context,
                    onNotify: (_) {},
                  );
                },
                child: const Text('Облако'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('open_sync_modal_btn')));
    await tester.pumpAndSettle();

    // В режиме «Вход» поля инвайт-кода нет.
    expect(
      find.byKey(const ValueKey<String>('register_invite_code_field')),
      findsNothing,
    );

    // Переключаемся в режим «Регистрация» -> появляется поле инвайт-кода без overflow.
    await tester.tap(find.text('Регистрация'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('register_invite_code_field')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

class _FakeImageNormalizerBridge extends ImageNormalizerBridge {
  int calls = 0;
  int? lastMaxSide;
  double? lastQuality;

  @override
  Future<NormalizedImage> normalizeToJpeg(
    Uint8List bytes,
    String mimeType, {
    int maxSide = 1600,
    double quality = 0.88,
  }) async {
    calls++;
    lastMaxSide = maxSide;
    lastQuality = quality;
    return NormalizedImage(
      bytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 9, 9]),
      mimeType: 'image/jpeg',
      converted: true,
    );
  }
}

class _FakeVoiceRecorderBridge extends VoiceRecorderBridge {
  _FakeVoiceRecorderBridge({
    required this.nextStart,
    required this.nextStop,
    this.liveTranscript = '',
  });

  VoiceStartResult nextStart;
  VoiceStopResult nextStop;
  String liveTranscript;
  bool? lastPreferSpeechOnly;
  int cancelCalls = 0;

  @override
  Future<VoiceStartResult> startRecording({
    bool preferSpeechOnly = true,
  }) async {
    lastPreferSpeechOnly = preferSpeechOnly;
    return nextStart;
  }

  @override
  String getLiveTranscript() => liveTranscript;

  @override
  Future<VoiceStopResult> stopRecording() async {
    return nextStop;
  }

  @override
  void cancelRecording() {
    cancelCalls++;
  }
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
