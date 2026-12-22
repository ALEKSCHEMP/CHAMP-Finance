import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/champ_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/security/biometric_lock_screen.dart';
import 'features/security/champ_launch_splash.dart';
import 'services/biometric_auth_service.dart';
import 'services/champ_state_provider.dart';
import 'services/web_theme_bridge.dart';

/// Корневой виджет CHAMP Finance с:
/// - лаконичной стартовой заставкой `C` -> `CHAMP FINANCE` в стиле Monobank;
/// - трёхрежимным управлением темой (`ThemeMode.system`, `light`, `dark`) и синхронизацией
///   цвета системного статус-бара / зоны Home Indicator в iOS PWA;
/// - фоновой синхронизацией курсов валют и удалённого сервера DigitalOcean;
/// - защитой входа по Face ID / Touch ID / PIN при запуске и возврате из фона.
class ChampFinanceApp extends ConsumerStatefulWidget {
  const ChampFinanceApp({
    super.key,
    this.autoSyncRatesOnStart = true,
    this.autoSyncRemoteVaultOnStart = true,
    this.autoPromptBiometrics = true,
    this.playLaunchAnimation = true,
  });

  /// Автоматически запрашивать живые курсы НБУ/Monobank после первого кадра.
  final bool autoSyncRatesOnStart;

  /// Автоматически синхронизироваться в фоне с подключённым сервером DigitalOcean.
  final bool autoSyncRemoteVaultOnStart;

  /// Автоматически вызывать системный Face ID / Touch ID при появлении экрана блокировки.
  final bool autoPromptBiometrics;

  /// Проигрывать стартовую анимацию `C` -> `CHAMP FINANCE` при запуске.
  final bool playLaunchAnimation;

  @override
  ConsumerState<ChampFinanceApp> createState() => _ChampFinanceAppState();
}

class _ChampFinanceAppState extends ConsumerState<ChampFinanceApp>
    with WidgetsBindingObserver {
  DateTime? _backgroundedAt;
  late bool _showLaunchSplash;
  late bool _launchRequiresAuth;

  @override
  void initState() {
    super.initState();
    _showLaunchSplash = widget.playLaunchAnimation;
    _launchRequiresAuth = ref.read(securityLockProvider).isLocked;
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoSyncRatesOnStart) {
        ref.read(champStateProvider.notifier).refreshLiveRates(manual: false);
      }
      if (widget.autoSyncRemoteVaultOnStart &&
          ref.read(vaultSyncStateProvider).isConnected) {
        ref.read(champStateProvider.notifier).syncWithRemoteVault();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    final mode = ref.read(champStateProvider).themeMode;
    final isLocked = ref.read(securityLockProvider).isLocked;
    if (mode == ThemeMode.system) {
      final forceDarkChrome = _showLaunchSplash || isLocked;
      final platformBrightness =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      syncWebThemeColor(
        isDark: forceDarkChrome || platformBrightness == Brightness.dark,
      );
      if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lockState = ref.read(securityLockProvider);
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (!lockState.isAuthenticating) {
        _backgroundedAt = DateTime.now();
      }
    } else if (state == AppLifecycleState.resumed) {
      final leftAt = _backgroundedAt;
      _backgroundedAt = null;
      if (leftAt != null &&
          DateTime.now().difference(leftAt) >= const Duration(seconds: 1)) {
        ref.read(securityLockProvider.notifier).lockIfEnabled();
      }
      if (widget.autoSyncRemoteVaultOnStart &&
          ref.read(vaultSyncStateProvider).isConnected) {
        ref.read(champStateProvider.notifier).syncWithRemoteVault();
      }
    }
  }

  void _onLaunchSplashFinished() {
    if (!mounted) return;
    setState(() {
      _showLaunchSplash = false;
      _launchRequiresAuth = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final themeMode =
        ref.watch(champStateProvider.select((s) => s.themeMode));
    final isLocked = ref.watch(securityLockProvider.select((s) => s.isLocked));
    final forceDarkChrome = _showLaunchSplash || isLocked;

    return MaterialApp(
      title: 'CHAMP Finance',
      debugShowCheckedModeBanner: false,
      theme: ChampTheme.crispLight,
      darkTheme: ChampTheme.oledDark,
      themeMode: themeMode,
      themeAnimationDuration: const Duration(milliseconds: 200),
      themeAnimationCurve: Curves.easeOutCubic,
      builder: (context, child) {
        return _SystemThemeBridge(
          themeMode: themeMode,
          forceDarkChrome: forceDarkChrome,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DashboardScreen(),
          if (isLocked && !_showLaunchSplash)
            BiometricLockScreen(
              autoPromptBiometrics: widget.autoPromptBiometrics,
            ),
          if (_showLaunchSplash)
            ChampLaunchSplash(
              requireAuth: _launchRequiresAuth,
              autoPromptBiometrics: widget.autoPromptBiometrics,
              onCompleted: _onLaunchSplashFinished,
            ),
        ],
      ),
    );
  }
}

/// Синхронно обновляет фон `html`/`body` и `meta[name="theme-color"]` в Web/iOS PWA,
/// а также `SystemUiOverlayStyle` на нативных платформах:
/// - Во время стартовой анимации `C -> CHAMP FINANCE` и экрана Face ID (`forceDarkChrome: true`)
///   строго удерживает `#000000`, полностью исключая белую вспышку.
/// - После завершения анимации плавно переключает системный фон на `#FFFFFF` (светлая тема)
///   или оставляет `#000000` (тёмная тема), реагируя на смену темы iOS в реальном времени.
class _SystemThemeBridge extends StatefulWidget {
  const _SystemThemeBridge({
    required this.themeMode,
    required this.forceDarkChrome,
    required this.child,
  });

  final ThemeMode themeMode;
  final bool forceDarkChrome;
  final Widget child;

  @override
  State<_SystemThemeBridge> createState() => _SystemThemeBridgeState();
}

class _SystemThemeBridgeState extends State<_SystemThemeBridge> {
  Brightness? _lastSyncedBrightness;

  Brightness _resolveEffectiveBrightness(BuildContext context) {
    if (widget.forceDarkChrome) {
      return Brightness.dark;
    }
    switch (widget.themeMode) {
      case ThemeMode.light:
        return Brightness.light;
      case ThemeMode.dark:
        return Brightness.dark;
      case ThemeMode.system:
        return MediaQuery.platformBrightnessOf(context);
    }
  }

  void _syncForBrightness(Brightness brightness) {
    if (_lastSyncedBrightness == brightness) return;
    _lastSyncedBrightness = brightness;
    final isDark = brightness == Brightness.dark;
    syncWebThemeColor(isDark: isDark);
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor:
            isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncForBrightness(_resolveEffectiveBrightness(context));
  }

  @override
  void didUpdateWidget(covariant _SystemThemeBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeMode != widget.themeMode ||
        oldWidget.forceDarkChrome != widget.forceDarkChrome) {
      _syncForBrightness(_resolveEffectiveBrightness(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncForBrightness(_resolveEffectiveBrightness(context));
    return widget.child;
  }
}
