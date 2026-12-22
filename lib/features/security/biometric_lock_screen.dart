import 'package:flutter/material.dart';

import 'champ_launch_splash.dart';

/// Экран биометрической блокировки CHAMP Finance (при возврате из фона
/// или принудительной блокировке).
///
/// Отображает чистый OLED-чёрный фон и строго по центру одну букву `C`
/// (без нижней иконки Face ID). Тап по `C` или авто-триггер вызывает
/// системный Face ID / WebAuthn Passkey; при успехе проигрывается плавное
/// раздвижение `C` -> `CHAMP FINANCE` в одну строку и переход в дашборд.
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
