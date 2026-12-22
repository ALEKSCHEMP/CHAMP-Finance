import 'package:flutter/material.dart';

import 'champ_launch_splash.dart';

/// Экран биометрической блокировки CHAMP Finance (при возврате из фона
/// или принудительной блокировке).
///
/// Использует единый синематический экран матового стекла `ChampLaunchSplash`
/// с посимвольным появлением `CHAMP` / `FINANCE`, квадратным значком Face ID
/// в нижней трети, поддержкой 4-значного PIN и гарантированным отсутствием
/// жёлтых текстовых подчёркиваний.
class BiometricLockScreen extends StatelessWidget {
  const BiometricLockScreen({
    super.key,
    this.autoPromptBiometrics = true,
  });

  /// Автоматически запускать проверку Face ID / Touch ID / Passkey после первого кадра.
  final bool autoPromptBiometrics;

  @override
  Widget build(BuildContext context) {
    return ChampLaunchSplash(
      requireAuth: true,
      autoPromptBiometrics: autoPromptBiometrics,
      onCompleted: () {},
    );
  }
}
