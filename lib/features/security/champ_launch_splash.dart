import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';

/// Кинетическая стартовая заставка CHAMP Finance (`C` -> `CHAMP FINANCE`),
/// проигрываемая при каждом запуске приложения на глухом OLED-чёрном фоне (`#000000`).
///
/// Таймлайн (`900 мс`, `Curves.easeOutCubic`):
/// - `0–150 мс`: чистая белая заглавная буква `C` строго по центру экрана.
/// - `150–600 мс`: буква `C` плавно сдвигается влево, справа с горизонтальным раскрытием
///   выезжает `HAMP` (`w800`) + ` FINANCE` (`w300`, увеличенный `letterSpacing`),
///   собирая логотип `CHAMP FINANCE` строго в одну строку.
/// - `600–900 мс`: короткая фиксация полного логотипа, затем плавное растворение
///   (`Opacity 1.0 -> 0.0`) с лёгким приближением (`Scale 1.0 -> 1.03`).
/// - Переход на основной экран (`onCompleted`) вызывается строго после завершения анимации.
class ChampLaunchSplash extends StatefulWidget {
  const ChampLaunchSplash({
    super.key,
    required this.onCompleted,
  });

  final VoidCallback onCompleted;

  @override
  State<ChampLaunchSplash> createState() => _ChampLaunchSplashState();
}

class _ChampLaunchSplashState extends State<ChampLaunchSplash>
    with SingleTickerProviderStateMixin {
  static const Color _oledBlack = Color(0xFF000000);
  static const Color _pureWhite = Color(0xFFFFFFFF);
  static const Color _platinumWhite = Color(0xFFF4F4F5);

  late final AnimationController _controller;
  late final Animation<double> _revealFactor;
  late final Animation<double> _revealOpacity;
  late final Animation<double> _dismissOpacity;
  late final Animation<double> _dismissScale;
  bool _completedNotified = false;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    // Фаза 1 (150–600 мс из 900 мс = 0.167..0.667): горизонтальное раскрытие `HAMP FINANCE`
    _revealFactor = CurvedAnimation(
      parent: _controller,
      curve: const Interval(150 / 900, 600 / 900, curve: Curves.easeOutCubic),
    );

    _revealOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(180 / 900, 560 / 900, curve: Curves.easeOutCubic),
    );

    // Фаза 2 (600–900 мс): фиксация 600–690 мс, затем растворение + масштаб 1.0 -> 1.03
    _dismissOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(690 / 900, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _dismissScale = Tween<double>(begin: 1.0, end: 1.03).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(690 / 900, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_completedNotified && mounted) {
        _completedNotified = true;
        widget.onCompleted();
      }
    });

    // Запускаем анимацию сразу после первого кадра, чтобы стартовая `C` гарантированно отрисовалась.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _controller.forward();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  TextStyle _champBoldStyle() {
    return ChampTypography.brand(
      fontSize: 28,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.5,
      height: 1.0,
      color: _pureWhite,
    );
  }

  TextStyle _financeLightStyle() {
    return ChampTypography.brand(
      fontSize: 28,
      fontWeight: FontWeight.w300,
      letterSpacing: 3.2,
      height: 1.0,
      color: _platinumWhite,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _dismissOpacity,
      child: ScaleTransition(
        scale: _dismissScale,
        child: ColoredBox(
          color: _oledBlack,
          child: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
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
                        style: _champBoldStyle(),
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
                                    style: _champBoldStyle(),
                                  ),
                                  TextSpan(
                                    text: ' FINANCE',
                                    style: _financeLightStyle(),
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
        ),
      ),
    );
  }
}
