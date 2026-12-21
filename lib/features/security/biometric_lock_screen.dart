import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../services/biometric_auth_service.dart';

/// Экран блокировки CHAMP Finance в строгом OLED-монохроме.
///
/// Отображается при запуске приложения и возврате из фона, если включена защита.
/// Поддерживает Face ID / Touch ID (`local_auth`), WebAuthn Passkey (Safari PWA)
/// и резервный 4-значный PIN-код с минималистичной цифровой клавиатурой.
class BiometricLockScreen extends ConsumerStatefulWidget {
  const BiometricLockScreen({
    super.key,
    this.autoPromptBiometrics = true,
  });

  /// Автоматически запрашивать Face ID / Touch ID при появлении экрана блокировки.
  final bool autoPromptBiometrics;

  @override
  ConsumerState<BiometricLockScreen> createState() =>
      _BiometricLockScreenState();
}

class _BiometricLockScreenState extends ConsumerState<BiometricLockScreen> {
  bool _showPinPad = false;
  String _pinInput = '';

  @override
  void initState() {
    super.initState();
    final lockState = ref.read(securityLockProvider);
    // На Web PWA без привязанного Passkey сразу открываем компактный ввод 4-значного PIN.
    if (kIsWeb && !lockState.hasPasskey && lockState.hasPin) {
      _showPinPad = true;
    } else if (widget.autoPromptBiometrics && !kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(securityLockProvider.notifier).unlockWithBiometrics();
      });
    }
  }

  void _appendDigit(String digit) {
    if (_pinInput.length >= 4) return;
    final next = '$_pinInput$digit';
    setState(() => _pinInput = next);

    if (next.length == 4) {
      final ok = ref.read(securityLockProvider.notifier).unlockWithPin(next);
      if (!ok && mounted) {
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (mounted) {
            setState(() => _pinInput = '');
          }
        });
      }
    }
  }

  void _backspace() {
    if (_pinInput.isEmpty) return;
    setState(() => _pinInput = _pinInput.substring(0, _pinInput.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final lockState = ref.watch(securityLockProvider);
    final notifier = ref.read(securityLockProvider.notifier);

    return Scaffold(
      backgroundColor: c.bgPrimary,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Монохромный логотип `C CHAMP`
                  Center(
                    child: Column(
                      children: <Widget>[
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: c.accentBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: c.borderStrong),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'C',
                            style: ChampTypography.mono(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: c.accentText,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'CHAMP',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: c.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Защищено Face ID / Touch ID',
                              style: ChampTypography.mono(
                                fontSize: 11,
                                color: c.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),

                  if (!_showPinPad) ...[
                    // Главная монохромная кнопка разблокировки
                    ChampPrimaryButton(
                      onPressed: lockState.isAuthenticating
                          ? null
                          : () => notifier.unlockWithBiometrics(),
                      minHeight: 48,
                      child: lockState.isAuthenticating
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.accentText,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                Icon(
                                  Icons.fingerprint_rounded,
                                  size: 18,
                                  color: c.accentText,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Разблокировать',
                                  style: ChampTypography.mono(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentText,
                                  ),
                                ),
                              ],
                            ),
                    ),
                    if (lockState.hasPin) ...[
                      const SizedBox(height: 10),
                      ChampOutlineButton(
                        onPressed: () {
                          setState(() {
                            _showPinPad = true;
                            _pinInput = '';
                          });
                        },
                        minHeight: 44,
                        child: Text(
                          'Войти по PIN-коду',
                          style: ChampTypography.mono(
                            fontSize: 12,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ] else ...[
                    // Резервный 4-значный PIN-код
                    Text(
                      'ВВЕДИТЕ 4-ЗНАЧНЫЙ PIN-КОД',
                      textAlign: TextAlign.center,
                      style: ChampTypography.mono(
                        fontSize: 10.5,
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        for (var i = 0; i < 4; i++)
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 10),
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i < _pinInput.length
                                  ? c.textPrimary
                                  : Colors.transparent,
                              border: Border.all(
                                color: i < _pinInput.length
                                    ? c.textPrimary
                                    : c.borderStrong.withOpacity(0.5),
                                width: 1.5,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    _buildKeypad(c),
                    const SizedBox(height: 12),
                    if (!kIsWeb || lockState.hasPasskey)
                      ChampOutlineButton(
                        onPressed: () {
                          setState(() {
                            _showPinPad = false;
                            _pinInput = '';
                          });
                        },
                        minHeight: 42,
                        child: Text(
                          'Использовать Face ID / Touch ID',
                          style: ChampTypography.mono(
                            fontSize: 11.5,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                  ],

                  if (lockState.errorMessage != null &&
                      lockState.errorMessage!.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: c.bgSecondary,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: c.border),
                      ),
                      child: Text(
                        lockState.errorMessage!,
                        textAlign: TextAlign.center,
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeypad(ChampColors c) {
    const rows = <List<String>>[
      <String>['1', '2', '3'],
      <String>['4', '5', '6'],
      <String>['7', '8', '9'],
      <String>['', '0', '⌫'],
    ];

    return Column(
      children: <Widget>[
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              for (var col = 0; col < 3; col++) ...[
                if (col > 0) const SizedBox(width: 14),
                _buildKeyButton(c, rows[r][col]),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildKeyButton(ChampColors c, String label) {
    if (label.isEmpty) {
      return const SizedBox(width: 68, height: 52);
    }
    final isBackspace = label == '⌫';
    return SizedBox(
      width: 68,
      height: 52,
      child: Material(
        color: c.bgSecondary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: c.border),
        ),
        child: InkWell(
          onTap: isBackspace ? _backspace : () => _appendDigit(label),
          borderRadius: BorderRadius.circular(8),
          child: Center(
            child: isBackspace
                ? Icon(
                    Icons.backspace_outlined,
                    size: 18,
                    color: c.textSecondary,
                  )
                : Text(
                    label,
                    style: ChampTypography.mono(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
