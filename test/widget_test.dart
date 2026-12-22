import 'dart:async';

import 'package:champ_finance/app.dart';
import 'package:champ_finance/core/theme/champ_theme.dart';
import 'package:champ_finance/features/security/biometric_lock_screen.dart';
import 'package:champ_finance/features/security/champ_launch_splash.dart';
import 'package:champ_finance/services/biometric_auth_service.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'CHAMP Finance проигрывает стартовую анимацию C -> CHAMP FINANCE, рендерит единую кнопку меню и переключает тему через меню',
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

    // 1-й кадр: активна стартовая заставка `ChampLaunchSplash` с чистой `C`.
    await tester.pump();
    expect(find.byType(ChampLaunchSplash), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ChampLaunchSplash),
        matching: find.text('C'),
      ),
      findsOneWidget,
    );

    // Середина Фазы 1 (450 мс): раскрывается `HAMP` (w800) + ` FINANCE` (w300).
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(ChampLaunchSplash), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ChampLaunchSplash),
        matching: find.text('HAMP FINANCE', findRichText: true),
      ),
      findsOneWidget,
    );

    // После завершения 900-мс анимации заставка исчезает -> открыт дашборд.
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
      'BiometricLockScreen: на старте только C без кнопок, автозапуск Face ID и кинетическая анимация C -> CHAMP FINANCE',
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
          playLaunchAnimation: false,
        ),
      ),
    );
    // 1-й кадр: буква `C` видна мгновенно ещё до 250-мс задержки автозапуска, кнопок нет.
    await tester.pump();
    expect(find.byType(BiometricLockScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BiometricLockScreen),
        matching: find.text('C'),
      ),
      findsOneWidget,
    );
    expect(find.text('Войти с Face ID'), findsNothing);
    expect(find.text('Войти по PIN-коду'), findsNothing);
    expect(fakeAuth.calls, 0);

    // Через 250 мс автоматически запускается проверка Face ID, `C` остаётся видимой, кнопок нет.
    await tester.pump(const Duration(milliseconds: 260));
    expect(fakeAuth.calls, 1);
    expect(
      find.descendant(
        of: find.byType(BiometricLockScreen),
        matching: find.text('C'),
      ),
      findsOneWidget,
    );
    expect(find.text('Войти с Face ID'), findsNothing);
    expect(find.text('Войти по PIN-коду'), findsNothing);

    // Face ID пройден -> начинается кинетическая анимация раскрытия `C` + `HAMP` (w800) + ` FINANCE` (w300).
    authCompleter.complete((ok: true, errorMessage: null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(BiometricLockScreen), findsOneWidget);
    final revealFinder = find.text('HAMP FINANCE', findRichText: true);
    expect(revealFinder, findsOneWidget);
    final richText = tester.widget<RichText>(revealFinder);
    final rootSpan = richText.text as TextSpan;
    final innerSpans = rootSpan.children!;
    final textSpans = <TextSpan>[];
    void collect(List<InlineSpan> list) {
      for (final item in list) {
        if (item is TextSpan) {
          if (item.text != null && item.text!.isNotEmpty) {
            textSpans.add(item);
          }
          if (item.children != null) {
            collect(item.children!);
          }
        }
      }
    }

    collect(innerSpans);
    expect(textSpans[0].text, 'HAMP');
    expect(textSpans[0].style?.fontWeight, FontWeight.w800);
    expect(textSpans[1].text, ' FINANCE');
    expect(textSpans[1].style?.fontWeight, FontWeight.w300);
    expect(find.text('Войти с Face ID'), findsNothing);

    // После завершения анимации (800 мс) экран блокировки бесшовно исчезает -> открыт дашборд.
    await tester.pumpAndSettle();
    expect(find.byType(BiometricLockScreen), findsNothing);
    expect(find.text('− Расход'), findsOneWidget);
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
  });

  testWidgets(
      'BiometricLockScreen: при отмене/ошибке биометрии показывает кнопки входа, клик по C повторяет Face ID, PIN разблокирует с анимацией',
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
    // Буква C видна сразу на 1-м кадре.
    final centerCFinder = find.descendant(
      of: find.byType(BiometricLockScreen),
      matching: find.text('C'),
    );
    expect(centerCFinder, findsOneWidget);

    // Ждём 250 мс автозапуска + завершение отклоненной проверки.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // После отмены/ошибки Face ID появляются 2 компактные кнопки внизу.
    expect(fakeAuth.calls, 1);
    expect(find.text('Войти с Face ID'), findsOneWidget);
    expect(find.text('Войти по PIN-коду'), findsOneWidget);

    // Нажатие на центральную букву `C` повторно запускает Face ID с user-gesture.
    await tester.tap(centerCFinder);
    await tester.pumpAndSettle();
    expect(fakeAuth.calls, 2);

    // Открываем монохромную PIN-клавиатуру и вводим 2580.
    await tester.tap(find.text('Войти по PIN-коду'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Во время кинетической анимации кнопки скрыты, раскрывается HAMP FINANCE.
    expect(find.text('HAMP FINANCE', findRichText: true), findsOneWidget);
    expect(find.text('Войти с Face ID'), findsNothing);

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
    String reason = 'Подтвердите вход в CHAMP Finance',
    Duration timeout = const Duration(seconds: 4),
  }) {
    calls++;
    return onAuthenticate();
  }
}
