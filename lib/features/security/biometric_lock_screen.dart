import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../services/biometric_auth_service.dart';

/// Минималистичный OLED-экран блокировки CHAMP Finance в стиле Monobank.
///
/// - С первого кадра на строгом OLED-чёрном фоне (`#000000`) по центру отображается
///   чистая белая заглавная буква `C` (всегда видима, никогда не скрывается спиннером).
/// - Через 250 мс после первого кадра безопасно (с таймаутом 4 сек. и `try/catch`)
///   запускается проверка Face ID / Touch ID / Passkey.
/// - Если iOS PWA блокирует автовызов WebAuthn без касания (`NotAllowedError`), срабатывает
///   таймаут или пользователь отменил Face ID — экран не зависает, а показывает внизу
///   компактные кнопки «Войти с Face ID» и «Войти по PIN-коду». Сама буква `C` также
///   кликабельна для повторного запуска Face ID / Passkey с user-gesture.
/// - При успешной проверке проигрывается 2-фазная кинетическая анимация (800 мс):
///   `C` -> `CHAMP` (w800) + `FINANCE` (w300) в одну строку -> плавное растворение с масштабом 1.04.
class BiometricLockScreen extends ConsumerStatefulWidget {
  const BiometricLockScreen({
    super.key,
    this.autoPromptBiometrics = true,
  });

  /// Автоматически запускать проверку Face ID / Touch ID / Passkey через 250 мс после первого кадра.
  final bool autoPromptBiometrics;

  @override
  ConsumerState<BiometricLockScreen> createState() =>
      _BiometricLockScreenState();
}

class _BiometricLockScreenState extends ConsumerState<BiometricLockScreen>
    with SingleTickerProviderStateMixin {
  static const Color _oledBlack = Color(0xFF000000);
  static const Color _pureWhite = Color(0xFFFFFFFF);
  static const Color _platinumWhite = Color(0xFFF4F4F5);
  static const Color _mutedGray = Color(0xFF9A9A9A);
  static const Color _surfaceDark = Color(0xFF0D0D0D);
  static const Color _borderDark = Color(0xFF262626);

  late final AnimationController _unlockController;
  late final Animation<double> _revealFactor;
  late final Animation<double> _revealOpacity;
  late final Animation<double> _dismissOpacity;
  late final Animation<double> _dismissScale;

  Timer? _autoPromptTimer;
  bool _isUnlocking = false;
  bool _showFallbackControls = false;
  bool _showPinPad = false;
  String _pinInput = '';

  @override
  void initState() {
    super.initState();

    // Общая длительность кинетической анимации: 800 мс
    _unlockController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    // Фаза 1 (0–480 мс = 0.0..0.60): горизонтальное раскрытие `HAMP FINANCE`
    _revealFactor = CurvedAnimation(
      parent: _unlockController,
      curve: const Interval(0.0, 0.60, curve: Curves.easeOutCubic),
    );

    _revealOpacity = CurvedAnimation(
      parent: _unlockController,
      curve: const Interval(0.06, 0.56, curve: Curves.easeOutCubic),
    );

    // Фаза 2 (480–800 мс): короткая фиксация, затем растворение + масштаб 1.0 -> 1.04
    _dismissOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _unlockController,
        curve: const Interval(0.67, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _dismissScale = Tween<double>(begin: 1.0, end: 1.04).animate(
      CurvedAnimation(
        parent: _unlockController,
        curve: const Interval(0.67, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _unlockController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        ref.read(securityLockProvider.notifier).completeUnlock();
      }
    });

    if (widget.autoPromptBiometrics) {
      // Сначала гарантированно отрисовываем первый кадр с буквой `C`,
      // затем через 250 мс безопасно запускаем проверку биометрии.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _autoPromptTimer = Timer(const Duration(milliseconds: 250), () {
          if (!mounted) return;
          _triggerBiometrics();
        });
      });
    } else {
      _showFallbackControls = true;
    }
  }

  @override
  void dispose() {
    _autoPromptTimer?.cancel();
    _unlockController.dispose();
    super.dispose();
  }

  Future<void> _triggerBiometrics() async {
    _autoPromptTimer?.cancel();
    if (_isUnlocking) return;
    if (ref.read(securityLockProvider).isAuthenticating) return;

    setState(() {
      _showFallbackControls = false;
      _showPinPad = false;
      _pinInput = '';
    });

    bool ok = false;
    try {
      ok = await ref
          .read(securityLockProvider.notifier)
          .verifyBiometricsOnly(timeout: const Duration(seconds: 4))
          .timeout(
            const Duration(seconds: 4),
            onTimeout: () => false,
          );
    } catch (_) {
      ok = false;
    }

    if (!mounted) return;

    if (ok) {
      _startKineticUnlock();
    } else {
      setState(() {
        _showFallbackControls = true;
      });
    }
  }

  void _startKineticUnlock() {
    _autoPromptTimer?.cancel();
    if (_isUnlocking) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isUnlocking = true;
      _showFallbackControls = false;
      _showPinPad = false;
      _pinInput = '';
    });
    _unlockController.forward(from: 0.0);
  }

  void _appendDigit(String digit) {
    if (_isUnlocking || _pinInput.length >= 4) return;
    final next = '$_pinInput$digit';
    setState(() => _pinInput = next);

    if (next.length == 4) {
      final ok = ref.read(securityLockProvider.notifier).verifyPinOnly(next);
      if (ok) {
        _startKineticUnlock();
      } else {
        HapticFeedback.lightImpact();
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (mounted && !_isUnlocking) {
            setState(() => _pinInput = '');
          }
        });
      }
    }
  }

  void _backspace() {
    if (_isUnlocking || _pinInput.isEmpty) return;
    setState(() => _pinInput = _pinInput.substring(0, _pinInput.length - 1));
  }

  TextStyle _brandBoldStyle() {
    return ChampTypography.brand(
      fontSize: 26,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.5,
      height: 1.0,
      color: _pureWhite,
    );
  }

  TextStyle _brandLightStyle() {
    return ChampTypography.brand(
      fontSize: 26,
      fontWeight: FontWeight.w300,
      letterSpacing: 1.5,
      height: 1.0,
      color: _platinumWhite,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(securityLockProvider);
    final showButtons =
        _showFallbackControls && !_isUnlocking && !lockState.isAuthenticating;

    return FadeTransition(
      opacity: _dismissOpacity,
      child: ScaleTransition(
        scale: _dismissScale,
        child: Scaffold(
          backgroundColor: _oledBlack,
          body: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // Центр экрана: чистая белая `C` всегда рендерится с 1-го кадра,
                // кликабельна для запуска Face ID / Passkey с user-gesture на iOS PWA,
                // и раскрывается в `CHAMP FINANCE` (w800 + w300) строго в одну строку.
                AnimatedAlign(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: _showPinPad
                      ? const Alignment(0.0, -0.72)
                      : Alignment.center,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _isUnlocking ? null : _triggerBiometrics,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 20,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              'C',
                              maxLines: 1,
                              softWrap: false,
                              style: _brandBoldStyle(),
                            ),
                            ClipRect(
                              child: SizeTransition(
                                axis: Axis.horizontal,
                                axisAlignment: -1.0,
                                sizeFactor: _revealFactor,
                                child: FadeTransition(
                                  opacity: _revealOpacity,
                                  child: Text.rich(
                                    TextSpan(
                                      children: <InlineSpan>[
                                        TextSpan(
                                          text: 'HAMP',
                                          style: _brandBoldStyle(),
                                        ),
                                        TextSpan(
                                          text: ' FINANCE',
                                          style: _brandLightStyle(),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Нижняя зона: появляется при отмене, таймауте или ожидании user-gesture в iOS PWA
                if (!_isUnlocking)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeOutCubic,
                      child: _showPinPad
                          ? _buildPinPanel(lockState)
                          : (showButtons
                              ? _buildFallbackButtons(lockState)
                              : const SizedBox.shrink(
                                  key: ValueKey<String>('empty_controls'),
                                )),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackButtons(SecurityLockState lockState) {
    return Padding(
      key: const ValueKey<String>('fallback_controls'),
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (lockState.errorMessage != null &&
                lockState.errorMessage!.isNotEmpty) ...[
              Text(
                lockState.errorMessage!,
                textAlign: TextAlign.center,
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: _mutedGray,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Row(
              children: <Widget>[
                Expanded(
                  child: _CompactLockButton(
                    label: 'Войти с Face ID',
                    inverted: true,
                    onPressed: _triggerBiometrics,
                  ),
                ),
                if (lockState.hasPin) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: _CompactLockButton(
                      label: 'Войти по PIN-коду',
                      inverted: false,
                      onPressed: () {
                        setState(() {
                          _showPinPad = true;
                          _pinInput = '';
                        });
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinPanel(SecurityLockState lockState) {
    return Padding(
      key: const ValueKey<String>('pin_panel'),
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'ВВЕДИТЕ 4-ЗНАЧНЫЙ PIN-КОД',
              textAlign: TextAlign.center,
              style: ChampTypography.mono(
                fontSize: 10.5,
                color: _mutedGray,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                for (var i = 0; i < 4; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pinInput.length
                          ? _pureWhite
                          : Colors.transparent,
                      border: Border.all(
                        color: i < _pinInput.length
                            ? _pureWhite
                            : _pureWhite.withOpacity(0.4),
                        width: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
            if (lockState.errorMessage != null &&
                lockState.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                lockState.errorMessage!,
                textAlign: TextAlign.center,
                style: ChampTypography.mono(fontSize: 10.5, color: _mutedGray),
              ),
            ],
            const SizedBox(height: 18),
            _buildKeypad(),
            const SizedBox(height: 14),
            _CompactLockButton(
              label: 'Войти с Face ID',
              inverted: false,
              onPressed: _triggerBiometrics,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKeypad() {
    const rows = <List<String>>[
      <String>['1', '2', '3'],
      <String>['4', '5', '6'],
      <String>['7', '8', '9'],
      <String>['', '0', '⌫'],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              for (var col = 0; col < 3; col++) ...[
                if (col > 0) const SizedBox(width: 14),
                _buildKeyButton(rows[r][col]),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildKeyButton(String label) {
    if (label.isEmpty) {
      return const SizedBox(width: 66, height: 50);
    }
    final isBackspace = label == '⌫';
    return SizedBox(
      width: 66,
      height: 50,
      child: Material(
        color: _surfaceDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: _borderDark),
        ),
        child: InkWell(
          onTap: isBackspace ? _backspace : () => _appendDigit(label),
          borderRadius: BorderRadius.circular(8),
          child: Center(
            child: isBackspace
                ? const Icon(
                    Icons.backspace_outlined,
                    size: 18,
                    color: _mutedGray,
                  )
                : Text(
                    label,
                    style: ChampTypography.mono(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _pureWhite,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _CompactLockButton extends StatelessWidget {
  const _CompactLockButton({
    required this.label,
    required this.inverted,
    required this.onPressed,
  });

  final String label;
  final bool inverted;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Material(
        color: inverted ? const Color(0xFFFFFFFF) : const Color(0xFF0A0A0A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color:
                inverted ? const Color(0xFFFFFFFF) : const Color(0xFF2B2B2B),
          ),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ChampTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: inverted
                      ? const Color(0xFF000000)
                      : const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
