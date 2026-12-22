import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../services/biometric_auth_service.dart';
import 'glass_brand_widgets.dart';

/// Синематическая стартовая заставка CHAMP Finance из матового стекла (`C` -> `CHAMP FINANCE`)
/// со встроенным квадратным значком Face ID в нижней трети экрана и поддержкой PIN-входа.
///
/// - Все текстовые элементы обёрнуты в `Material(type: MaterialType.transparency)` и
///   `DefaultTextStyle` с `decoration: TextDecoration.none` (исключает жёлтое подчёркивание).
/// - Посимвольное (staggered) появление букв (`~1750 мс`):
///   `C -> H -> A -> M -> P` (верхняя строка), затем `F -> I -> N -> A -> N -> C -> E` (нижняя).
/// - После полного сбора логотип выдерживается `500 мс`, затем плавно растворяется в дашборд
///   (если биометрия выключена или Face ID / PIN успешно пройден).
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

  /// Автоматически запускать проверку Face ID сразу после старта заставки.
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
  late final AnimationController _pulseController;
  late final AnimationController _exitController;
  late final Animation<double> _exitOpacity;
  late final Animation<double> _exitScale;

  Timer? _holdTimer;
  Timer? _autoAuthTimer;

  bool _revealAndHoldDone = false;
  bool _authPassed = false;
  bool _isExiting = false;
  bool _showFallbackControls = false;
  bool _showPinPad = false;
  String _pinInput = '';

  @override
  void initState() {
    super.initState();

    // Если защита входа отключена, считаем авторизацию пройденной сразу.
    _authPassed = !widget.requireAuth;

    // 1. Посимвольная сборка стеклянного логотипа (~1650 мс)
    _revealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    );

    // 2. Мягкое пульсирующее свечение значка Face ID во время активной проверки/загрузки
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );

    // 3. Плавное растворение экрана в дашборд (360 мс)
    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );

    _exitOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _exitController, curve: Curves.easeOutCubic),
    );

    _exitScale = Tween<double>(begin: 1.0, end: 1.03).animate(
      CurvedAnimation(parent: _exitController, curve: Curves.easeOutCubic),
    );

    _revealController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        // Фиксация собранного логотипа на экране ~500 мс перед растворением
        _holdTimer?.cancel();
        _holdTimer = Timer(const Duration(milliseconds: 500), () {
          if (!mounted) return;
          _revealAndHoldDone = true;
          _maybeStartExit();
        });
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
      _pulseController.repeat(reverse: true);
      _revealController.forward();

      if (widget.requireAuth) {
        if (widget.autoPromptBiometrics) {
          // Небольшая задержка 250 мс, чтобы первый кадр с буквой C гарантированно отрисовался
          _autoAuthTimer = Timer(const Duration(milliseconds: 250), () {
            if (!mounted) return;
            _triggerBiometrics();
          });
        } else {
          _pulseController.stop();
          setState(() => _showFallbackControls = true);
        }
      }
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _autoAuthTimer?.cancel();
    _revealController.dispose();
    _pulseController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  Future<void> _triggerBiometrics() async {
    _autoAuthTimer?.cancel();
    if (_isExiting || _authPassed) return;
    if (ref.read(securityLockProvider).isAuthenticating) return;

    setState(() {
      _showFallbackControls = false;
      _showPinPad = false;
      _pinInput = '';
    });
    if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }

    var ok = false;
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
      HapticFeedback.mediumImpact();
      _authPassed = true;
      _maybeStartExit();
    } else {
      _pulseController.stop();
      setState(() {
        _showFallbackControls = true;
      });
    }
  }

  void _maybeStartExit() {
    if (_isExiting) return;
    if (!_authPassed || !_revealAndHoldDone) return;

    _isExiting = true;
    _holdTimer?.cancel();
    _autoAuthTimer?.cancel();
    _pulseController.stop();
    setState(() {
      _showFallbackControls = false;
      _showPinPad = false;
    });
    _exitController.forward();
  }

  void _appendDigit(String digit) {
    if (_isExiting || _pinInput.length >= 4) return;
    final next = '$_pinInput$digit';
    setState(() => _pinInput = next);

    if (next.length == 4) {
      final ok = ref.read(securityLockProvider.notifier).verifyPinOnly(next);
      if (ok) {
        HapticFeedback.mediumImpact();
        _authPassed = true;
        // Если сборка уже завершена, переходим сразу к плавному растворению
        if (_revealController.status == AnimationStatus.completed) {
          _revealAndHoldDone = true;
        }
        setState(() {
          _showPinPad = false;
          _showFallbackControls = false;
        });
        _maybeStartExit();
      } else {
        HapticFeedback.lightImpact();
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (mounted && !_isExiting) {
            setState(() => _pinInput = '');
          }
        });
      }
    }
  }

  void _backspace() {
    if (_isExiting || _pinInput.isEmpty) return;
    setState(() => _pinInput = _pinInput.substring(0, _pinInput.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(securityLockProvider);
    final isPulsing =
        !_isExiting && (!_showFallbackControls || lockState.isAuthenticating);

    return FadeTransition(
      opacity: _exitOpacity,
      child: ScaleTransition(
        scale: _exitScale,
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
                    // Центр экрана: посимвольный стеклянный логотип CHAMP / FINANCE
                    AnimatedAlign(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      alignment: _showPinPad
                          ? const Alignment(0.0, -0.68)
                          : const Alignment(0.0, -0.06),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: (widget.requireAuth && !_isExiting && !_authPassed)
                            ? _triggerBiometrics
                            : null,
                        child: GlassBrandWordmark(animation: _revealController),
                      ),
                    ),

                    // Нижняя треть экрана (над Home Indicator): стеклянный значок Face ID и PIN
                    if (!_isExiting)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeOutCubic,
                          child: _showPinPad
                              ? _buildPinPanel(lockState)
                              : _buildBottomFaceIdArea(
                                  lockState: lockState,
                                  isPulsing: isPulsing,
                                ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomFaceIdArea({
    required SecurityLockState lockState,
    required bool isPulsing,
  }) {
    final label = widget.requireAuth ? 'Face ID' : 'Вход';

    return Padding(
      key: const ValueKey<String>('face_id_area'),
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 34),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          GlassFaceIdBadge(
            pulseAnimation: _pulseController,
            label: label,
            isPulsing: isPulsing,
            onTap: widget.requireAuth ? _triggerBiometrics : null,
          ),
          if (widget.requireAuth &&
              _showFallbackControls &&
              !lockState.isAuthenticating) ...[
            if (lockState.errorMessage != null &&
                lockState.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                lockState.errorMessage!,
                textAlign: TextAlign.center,
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: _mutedGray,
                ).copyWith(decoration: TextDecoration.none),
              ),
            ],
            if (lockState.hasPin) ...[
              const SizedBox(height: 14),
              _GlassActionPill(
                label: 'Войти по PIN',
                onTap: () {
                  setState(() {
                    _showPinPad = true;
                    _pinInput = '';
                  });
                },
              ),
            ],
          ],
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
              child: _GlassActionPill(
                label: 'Face ID',
                onTap: _triggerBiometrics,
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

class _GlassActionPill extends StatelessWidget {
  const _GlassActionPill({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withOpacity(0.06),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.white.withOpacity(0.18)),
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
