import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/champ_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/security/biometric_lock_screen.dart';
import 'features/security/champ_launch_splash.dart';
import 'services/biometric_auth_service.dart';
import 'services/champ_state_provider.dart';

/// Корневой виджет CHAMP Finance с:
/// - кинетической заставкой `C` -> `CHAMP FINANCE` при каждом запуске приложения;
/// - мгновенным переключением тем (OLED Dark / Crisp Light);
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

  /// Проигрывать кинетическую заставку `C` -> `CHAMP FINANCE` при запуске приложения.
  final bool playLaunchAnimation;

  @override
  ConsumerState<ChampFinanceApp> createState() => _ChampFinanceAppState();
}

class _ChampFinanceAppState extends ConsumerState<ChampFinanceApp>
    with WidgetsBindingObserver {
  DateTime? _backgroundedAt;
  late bool _showLaunchSplash;

  @override
  void initState() {
    super.initState();
    _showLaunchSplash = widget.playLaunchAnimation;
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
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ref.watch(champStateProvider.select((s) => s.isDark));
    final isLocked = ref.watch(securityLockProvider.select((s) => s.isLocked));

    return MaterialApp(
      title: 'CHAMP Finance',
      debugShowCheckedModeBanner: false,
      theme: ChampTheme.crispLight,
      darkTheme: ChampTheme.oledDark,
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: const Duration(milliseconds: 200),
      themeAnimationCurve: Curves.easeOutCubic,
      home: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Главный экран рендерится под заставкой, чтобы растворение в Фазе 2 было бесшовным.
          // Если включена защита (isLocked), во время сплеша скрываем дашборд чёрным фоном
          // до передачи управления экрану Face ID / PIN.
          if (!isLocked || !_showLaunchSplash) const DashboardScreen(),
          if (isLocked && _showLaunchSplash)
            const ColoredBox(color: Color(0xFF000000)),
          if (isLocked && !_showLaunchSplash)
            BiometricLockScreen(
              autoPromptBiometrics: widget.autoPromptBiometrics,
            ),
          if (_showLaunchSplash)
            ChampLaunchSplash(
              onCompleted: _onLaunchSplashFinished,
            ),
        ],
      ),
    );
  }
}
