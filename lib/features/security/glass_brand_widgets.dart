import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';

/// Строгий лаконичный однострочный логотип CHAMP Finance в стиле Monobank:
/// - Полностью плоский чистый цвет (`#FFFFFF` и `#E4E4E7`), без теней, свечения,
///   `ShaderMask`, `BoxShadow`, градиентов и размытия.
/// - **0–200 мс:** строго по центру экрана одна чистая белая буква `C` (`32 px`, `w800`).
/// - **200–800 мс:** `C` плавно сдвигается влево ровно на ширину раскрывающегося текста,
///   а справа в одну горизонтальную строку выезжает `HAMP FINANCE` через
///   `ClipRect` + `SizeTransition(axis: Axis.horizontal, axisAlignment: -1.0)` + `FadeTransition`:
///   - `CHAMP` — `#FFFFFF`, `FontWeight.w800`, `28 px`, `letterSpacing: 1.2`;
///   - ` FINANCE` — `#E4E4E7`, `FontWeight.w400`, `28 px`, `letterSpacing: 2.0`.
/// - **800–1050 мс:** короткая спокойная пауза на отцентрованном логотипе `CHAMP FINANCE`.
class MonobankRevealWordmark extends StatelessWidget {
  const MonobankRevealWordmark({
    super.key,
    required this.animation,
  });

  /// Нормализованный прогресс (`0.0 .. 1.0`, длительность контроллера `1050 мс`).
  final Animation<double> animation;

  static const Color _pureWhite = Color(0xFFFFFFFF);
  static const Color _financeGray = Color(0xFFE4E4E7);

  static const double _revealStart = 200.0 / 1050.0;
  static const double _revealEnd = 800.0 / 1050.0;
  static const double _fadeEnd = 740.0 / 1050.0;

  @override
  Widget build(BuildContext context) {
    final revealAnimation = CurvedAnimation(
      parent: animation,
      curve: const Interval(
        _revealStart,
        _revealEnd,
        curve: Curves.easeOutCubic,
      ),
    );

    final fadeAnimation = CurvedAnimation(
      parent: animation,
      curve: const Interval(
        _revealStart,
        _fadeEnd,
        curve: Curves.easeOutCubic,
      ),
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = revealAnimation.value;
        // На старте (0–200 мс) чистая буква C имеет размер 32 px и нулевой tracking,
        // затем в фазе раскрытия (200–800 мс) плавно выравнивается к 28 px и tracking 1.2
        // для идеального слияния в единое слово CHAMP.
        final cFontSize = 32.0 - 4.0 * t;
        final cLetterSpacing = 1.2 * t;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              key: const ValueKey<String>('monobank_wordmark_row'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                // Якорная чистая белая буква `C`
                Text(
                  'C',
                  key: const ValueKey<String>('monobank_anchor_c'),
                  maxLines: 1,
                  softWrap: false,
                  style: ChampTypography.brand(
                    fontSize: cFontSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: cLetterSpacing,
                    height: 1.0,
                    color: _pureWhite,
                  ).copyWith(decoration: TextDecoration.none),
                ),

                // Справа в ту же строку выезжает и проявляется `HAMP FINANCE`
                ClipRect(
                  child: SizeTransition(
                    axis: Axis.horizontal,
                    axisAlignment: -1.0,
                    sizeFactor: revealAnimation,
                    child: FadeTransition(
                      opacity: fadeAnimation,
                      child: Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            TextSpan(
                              text: 'HAMP',
                              style: ChampTypography.brand(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                                height: 1.0,
                                color: _pureWhite,
                              ).copyWith(decoration: TextDecoration.none),
                            ),
                            TextSpan(
                              text: ' FINANCE',
                              style: ChampTypography.brand(
                                fontSize: 28,
                                fontWeight: FontWeight.w400,
                                letterSpacing: 2.0,
                                height: 1.0,
                                color: _financeGray,
                              ).copyWith(decoration: TextDecoration.none),
                            ),
                          ],
                        ),
                        key: const ValueKey<String>('monobank_tail_text'),
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
