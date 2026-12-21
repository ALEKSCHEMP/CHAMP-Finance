import 'package:champ_finance/app.dart';
import 'package:champ_finance/core/theme/champ_theme.dart';
import 'package:champ_finance/services/biometric_auth_service.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'CHAMP Finance рендерит дашборд, 7 счетов, индикатор курсов и переключает тему',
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
        child: const ChampFinanceApp(autoSyncRatesOnStart: false),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CHAMP'), findsOneWidget);
    expect(find.text('СЧЕТА И КОШЕЛЬКИ (7)'), findsOneWidget);
    expect(find.text('Monobank Black'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Универсальная'), findsAtLeastNWidgets(1));
    expect(find.text('ПриватБанк Конверт'), findsAtLeastNWidgets(1));
    expect(find.text('WhiteBIT USDT'), findsAtLeastNWidgets(1));

    // Индикатор источника курсов, кнопка ручного обновления и настройки Gemini AI в UI.
    expect(find.textContaining('Курсы:'), findsOneWidget);
    expect(find.byIcon(Icons.sync_rounded), findsAtLeastNWidgets(1));
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(find.text('LOCAL'), findsOneWidget);

    // На десктопе (>= 768) нижняя панель навигации не отображается, а раздел «ЦЕЛИ» виден сразу.
    expect(find.text('Кошельки'), findsNothing);
    expect(find.text('ЦЕЛИ (1)'), findsOneWidget);
    expect(find.text('+ Новая цель'), findsOneWidget);

    // Проверка переключения OLED Dark -> Crisp Light без перезапуска.
    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.light_mode_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
  });

  testWidgets(
      'CHAMP Finance рендерит мобильный лейаут (375x812) с 4 вкладками нижней навигации и без переполнений',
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
        child: const ChampFinanceApp(autoSyncRatesOnStart: false),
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

    // Иконка `{}` полностью помещается внутри ширины 375px без обрезания справа.
    final dataBtnFinder = find.byIcon(Icons.data_object_rounded);
    expect(dataBtnFinder, findsOneWidget);
    final dataBtnRect = tester.getRect(dataBtnFinder);
    expect(dataBtnRect.right, lessThanOrEqualTo(375.0));
    expect(dataBtnRect.left, greaterThanOrEqualTo(0.0));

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
      'BiometricLockScreen отображается при включенной защите и разблокируется по 4-значному PIN',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      StorageService.securityLockEnabledKey: true,
      StorageService.securityPinHashKey: BiometricAuthService.hashPin('2580'),
    });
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
          autoPromptBiometrics: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Экран блокировки виден поверх приложения.
    expect(find.text('Защищено Face ID / Touch ID'), findsOneWidget);
    expect(find.text('Разблокировать'), findsOneWidget);
    expect(find.text('Войти по PIN-коду'), findsOneWidget);

    // Переключаемся на резервный 4-значный PIN и вводим 2580.
    await tester.tap(find.text('Войти по PIN-коду'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('0'));
    await tester.pumpAndSettle();

    // После верного PIN экран блокировки исчезает, открывается дашборд.
    expect(find.text('Защищено Face ID / Touch ID'), findsNothing);
    expect(find.text('− Расход'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
  });
}
