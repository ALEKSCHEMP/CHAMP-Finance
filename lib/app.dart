import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/champ_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/security/biometric_lock_screen.dart';
import 'services/biometric_auth_service.dart';
import 'services/champ_state_provider.dart';

/// Корневой виджет CHAMP Finance с мгновенным переключением тем (OLED Dark / Crisp Light),
/// фоновой синхронизацией курсов валют и удалённого сервера DigitalOcean,
/// а также защитой входа по Face ID / Touch ID / PIN при запуске и возврате из фона.
class ChampFinanceApp extends ConsumerStatefulWidget {
  const ChampFinanceApp({
    super.key,
    this.autoSyncRatesOnStart = true,
    this.autoSyncRemoteVaultOnStart = true,
    this.autoPromptBiometrics = true,
  });

  /// Автоматически запрашивать живые курсы НБУ/Monobank после первого кадра.
  final bool autoSyncRatesOnStart;

  /// Автоматически синхронизироваться в фоне с подключённым сервером DigitalOcean.
  final bool autoSyncRemoteVaultOnStart;

  /// Автоматически вызывать системный Face ID / Touch ID при появлении экрана блокировки.
  final bool autoPromptBiometrics;

  @override
  ConsumerState<ChampFinanceApp> createState() => _ChampFinanceAppState();
}

class _ChampFinanceAppState extends ConsumerState<ChampFinanceApp>
    with WidgetsBindingObserver {
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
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
          const DashboardScreen(),
          if (isLocked)
            BiometricLockScreen(
              autoPromptBiometrics: widget.autoPromptBiometrics,
            ),
        ],
      ),
    );
  }
}
