import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../services/biometric_auth_service.dart';
import '../../services/web_theme_bridge.dart';
import 'glass_brand_widgets.dart';

/// Лаконичный стартовый экран и экран блокировки CHAMP Finance в стиле Monobank:
/// - На стартовом кадре — только глухой OLED-чёрный фон (`#000000`) и строго по центру
///   чистая плоская белая буква `C` (`32 px`, `w800`) без теней, градиентов, блеска и иконок.
/// - Все тексты обёрнуты в `Material(type: MaterialType.transparency)` и
///   `DefaultTextStyle(decoration: TextDecoration.none)`.
/// - Анимация (`1050 мс`, `Curves.easeOutCubic`):
///   - `0–200 мс`: по центру стоит только `C`.
///   - `200–800 мс`: `C` плавно сдвигается влево, справа выезжает `HAMP FINANCE` в одну строку.
///   - `800–1050 мс`: короткая спокойная пауза на отцентрованном `CHAMP FINANCE`,
///     затем плавный `FadeTransition` в основной экран.
/// - При `requireAuth: true` тап по `C` или авто-триггер вызывает системный Face ID / Passkey;
///   кнопка «Войти по PIN» появляется снизу только после отмены системного диалога.
class ChampLaunchSplash extends ConsumerStatefulWidget {
  const ChampLaunchSplash({
    super.key,
    required this.onCompleted,
    this.requireAuth = false,
    this.autoPromptBiometrics = true,
  });

  final VoidCallback onCompleted;

  /// Требуется ли подтверждение Face ID / Touch ID / PIN перед открытием дашборда.
  final bool requireAuth;

  /// Автоматически запускать проверку Face ID сразу после первого кадра.
  final bool autoPromptBiometrics;

  @override
  ConsumerState<ChampLaunchSplash> createState() => _ChampLaunchSplashState();
}

class _ChampLaunchSplashState extends ConsumerState<ChampLaunchSplash>
    with TickerProviderStateMixin {
  static const Color _oledBlack = Color(0xFF000000);
  static const Color _pureWhite = Color(0xFFFFFFFF);
  static const Color _mutedGray = Color(0xFF9A9A9A);
  static const Color _surfaceDark = Color(0xFF0D0D0D);
  static const Color _borderDark = Color(0xFF262626);

  late final AnimationController _revealController;
  late final AnimationController _exitController;
  late final Animation<double> _exitOpacity;

  Timer? _autoAuthTimer;

  bool _authPassed = false;
  bool _isRevealing = false;
  bool _isExiting = false;
  bool _showPinFallback = false;
  bool _showPinPad = false;
  String _pinInput = '';

  @override
  void initState() {
    super.initState();

    _authPassed = !widget.requireAuth;

    // 1. Лаконичная однострочная анимация C -> CHAMP FINANCE (1050 мс)
    _revealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    );

    // 2. Плавное растворение (FadeTransition) в основной экран (260 мс)
    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );

    _exitOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _exitController, curve: Curves.easeOutCubic),
    );

    _revealController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted && !_isExiting) {
        _isExiting = true;
        _exitController.forward();
      }
    });

    _exitController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        if (widget.requireAuth) {
          ref.read(securityLockProvider.notifier).completeUnlock();
        }
        widget.onCompleted();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      removeWebBootSplash();
      if (!widget.requireAuth) {
        _startRevealAndExit();
      } else {
        // Предзагружаем challenge с сервера, чтобы тап по C мгновенно открывал Safari Face ID.
        ref.read(securityLockProvider.notifier).prefetchPasskeyChallenge();

        if (widget.autoPromptBiometrics) {
          _autoAuthTimer = Timer(const Duration(milliseconds: 200), () {
            if (!mounted) return;
            _triggerBiometrics(userInitiated: false);
          });
        } else {
          setState(() => _showPinFallback = true);
        }
      }
    });
  }

  @override
  void dispose() {
    _autoAuthTimer?.cancel();
    _revealController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  void _startRevealAndExit() {
    if (_isRevealing || _isExiting) return;
    _isRevealing = true;
    _autoAuthTimer?.cancel();
    setState(() {
      _showPinFallback = false;
      _showPinPad = false;
    });
    _revealController.forward();
  }

  Future<void> _triggerBiometrics({required bool userInitiated}) async {
    _autoAuthTimer?.cancel();
    if (_isExiting || _isRevealing || _authPassed) return;
    if (ref.read(securityLockProvider).isAuthenticating) return;

    setState(() {
      _showPinFallback = false;
      _showPinPad = false;
      _pinInput = '';
    });

    final timeout = userInitiated
        ? const Duration(seconds: 25)
        : const Duration(seconds: 4);

    var ok = false;
    try {
      ok = await ref
          .read(securityLockProvider.notifier)
          .verifyBiometricsOnly(
            userInitiated: userInitiated,
            timeout: timeout,
          )
          .timeout(timeout, onTimeout: () => false);
    } catch (_) {
      ok = false;
    }

    if (!mounted) return;

    if (ok) {
      HapticFeedback.mediumImpact();
      _authPassed = true;
      _startRevealAndExit();
    } else {
      setState(() {
        _showPinFallback = true;
      });
    }
  }

  void _appendDigit(String digit) {
    if (_isExiting || _isRevealing || _pinInput.length >= 4) return;
    final next = '$_pinInput$digit';
    setState(() => _pinInput = next);

    if (next.length == 4) {
      final ok = ref.read(securityLockProvider.notifier).verifyPinOnly(next);
      if (ok) {
        HapticFeedback.mediumImpact();
        _authPassed = true;
        _startRevealAndExit();
      } else {
        HapticFeedback.lightImpact();
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (mounted && !_isExiting && !_isRevealing) {
            setState(() => _pinInput = '');
          }
        });
      }
    }
  }

  void _backspace() {
    if (_isExiting || _isRevealing || _pinInput.isEmpty) return;
    setState(() => _pinInput = _pinInput.substring(0, _pinInput.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(securityLockProvider);
    final canTapC =
        widget.requireAuth && !_isExiting && !_isRevealing && !_authPassed;

    return FadeTransition(
      opacity: _exitOpacity,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: const TextStyle(
            decoration: TextDecoration.none,
            color: _pureWhite,
          ),
          child: ColoredBox(
            color: _oledBlack,
            child: SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // Строго по центру: плоская белая `C`, плавно раскрывающаяся в `CHAMP FINANCE`
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    alignment: _showPinPad
                        ? const Alignment(0.0, -0.72)
                        : Alignment.center,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: canTapC
                          ? () => _triggerBiometrics(userInitiated: true)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: MonobankRevealWordmark(
                          animation: _revealController,
                        ),
                      ),
                    ),
                  ),

                  // Кнопка «Войти по PIN» появляется снизу ТОЛЬКО при отмене/ошибке Face ID
                  if (widget.requireAuth && !_isRevealing && !_isExiting)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeOutCubic,
                        child: _showPinPad
                            ? _buildPinPanel(lockState)
                            : (_showPinFallback && !lockState.isAuthenticating)
                                ? _buildMinimalPinButton(lockState)
                                : const SizedBox.shrink(
                                    key: ValueKey<String>('empty_bottom'),
                                  ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinimalPinButton(SecurityLockState lockState) {
    return Padding(
      key: const ValueKey<String>('minimal_pin_fallback'),
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 34),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (lockState.errorMessage != null &&
              lockState.errorMessage!.isNotEmpty) ...[
            Text(
              lockState.errorMessage!,
              textAlign: TextAlign.center,
              style: ChampTypography.mono(
                fontSize: 11,
                color: _mutedGray,
              ).copyWith(decoration: TextDecoration.none),
            ),
            const SizedBox(height: 14),
          ],
          if (lockState.hasPin)
            _MinimalActionPill(
              label: 'Войти по PIN',
              onTap: () {
                setState(() {
                  _showPinPad = true;
                  _pinInput = '';
                });
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPinPanel(SecurityLockState lockState) {
    return Padding(
      key: const ValueKey<String>('splash_pin_panel'),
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
              ).copyWith(decoration: TextDecoration.none),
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
                style: ChampTypography.mono(
                  fontSize: 10.5,
                  color: _mutedGray,
                ).copyWith(decoration: TextDecoration.none),
              ),
            ],
            const SizedBox(height: 18),
            _buildKeypad(),
            const SizedBox(height: 14),
            Center(
              child: _MinimalActionPill(
                label: 'Повторить Face ID',
                onTap: () => _triggerBiometrics(userInitiated: true),
              ),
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
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _borderDark),
        ),
        child: InkWell(
          onTap: isBackspace ? _backspace : () => _appendDigit(label),
          borderRadius: BorderRadius.circular(12),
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
                    ).copyWith(decoration: TextDecoration.none),
                  ),
          ),
        ),
      ),
    );
  }
}

class _MinimalActionPill extends StatelessWidget {
  const _MinimalActionPill({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF0D0D0D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF262626)),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Text(
            label,
            style: ChampTypography.brand(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.4,
              color: const Color(0xFFFFFFFF),
            ).copyWith(decoration: TextDecoration.none),
          ),
        ),
      ),
    );
  }
}
