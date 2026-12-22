import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';

/// Отдельный символ логотипа `CHAMP FINANCE` в сдержанной стеклянной эстетике:
/// - сбалансированный размер (`36 px` для `CHAMP`, `36 px` облегчённый для `FINANCE`);
/// - чистый белый/платиновый градиент (`#FFFFFF -> #D4D4D8`) с деликатным верхним бликом;
/// - без мутного ореола, без размытия и строго `decoration: TextDecoration.none`.
class GlassLetterGlyph extends StatelessWidget {
  const GlassLetterGlyph({
    super.key,
    required this.letter,
    required this.opacity,
    required this.fontSize,
    required this.fontWeight,
    required this.isSecondaryWord,
    this.letterSpacing = 0.0,
  });

  final String letter;
  final double opacity;
  final double fontSize;
  final FontWeight fontWeight;
  final bool isSecondaryWord;
  final double letterSpacing;

  @override
  Widget build(BuildContext context) {
    final clampedOpacity = opacity.clamp(0.0, 1.0);
    final gradientColors = isSecondaryWord
        ? const <Color>[
            Color(0xFFF4F4F5),
            Color(0xFFE4E4E7),
            Color(0xFFD4D4D8),
          ]
        : const <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFF4F4F5),
            Color(0xFFD4D4D8),
          ];

    final style = ChampTypography.brand(
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: 1.0,
      color: isSecondaryWord
          ? const Color(0xFFE4E4E7)
          : const Color(0xFFFFFFFF),
    ).copyWith(
      decoration: TextDecoration.none,
      shadows: <Shadow>[
        // Лёгкий внутренний верхний блик стекла без мутного ореола
        Shadow(
          color: Colors.white.withOpacity(isSecondaryWord ? 0.18 : 0.30),
          blurRadius: 1.5,
          offset: const Offset(0, -0.6),
        ),
        // Деликатная глубина на OLED-фоне
        const Shadow(
          color: Colors.black54,
          blurRadius: 6,
          offset: Offset(0, 2),
        ),
      ],
    );

    return Opacity(
      opacity: clampedOpacity,
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (Rect bounds) {
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: gradientColors,
          ).createShader(bounds);
        },
        child: Text(
          letter,
          maxLines: 1,
          softWrap: false,
          style: style,
        ),
      ),
    );
  }
}

/// Однострочный логотип в механике Monobank (`C` -> `CHAMP FINANCE`):
/// - **Фаза 1 (0–250 мс):** строго по центру экрана стоит только чистая буква `C`
///   (`widthFactor == 0.0`, никаких призраков и наложений слева).
/// - **Фаза 2 (250–950 мс):** `widthFactor` раскрывается `0.0 -> 1.0` (`Curves.easeOutCubic`),
///   плавно сдвигая `C` влево ровно на половину ширины `HAMP FINANCE`, а справа поочерёдно
///   выезжают `H -> A -> M -> P` (`w800`, `#FFFFFF`) и ` FINANCE` (`w300`, `#E4E4E7`).
/// - **Фаза 3 (950–1200 мс):** фиксация идеально отцентрованной строки `CHAMP FINANCE`.
class MonobankRevealWordmark extends StatelessWidget {
  const MonobankRevealWordmark({
    super.key,
    required this.animation,
  });

  /// Нормализованный прогресс (`0.0 .. 1.0`, длительность контроллера `1200 мс`).
  final Animation<double> animation;

  static const double _fontSize = 36.0;
  static const double _phase2Start = 250.0 / 1200.0; // 0.2083
  static const double _phase2End = 950.0 / 1200.0; // 0.7917

  static const List<String> _champTail = <String>['H', 'A', 'M', 'P'];
  static const List<String> _financeLetters = <String>[
    'F',
    'I',
    'N',
    'A',
    'N',
    'C',
    'E',
  ];

  double _phase2Progress(double t) {
    if (t <= _phase2Start) return 0.0;
    if (t >= _phase2End) return 1.0;
    final raw = (t - _phase2Start) / (_phase2End - _phase2Start);
    return Curves.easeOutCubic.transform(raw);
  }

  /// Поочерёдное проявление (staggered opacity) каждой буквы строго внутри Фазы 2.
  double _letterOpacity(double expand, int index, int totalCount) {
    if (expand <= 0.0) return 0.0;
    if (expand >= 1.0) return 1.0;
    // Каждая буква начинает проявляться, когда ClipRect доходит до её позиции
    final start = (index / totalCount) * 0.72;
    final end = (start + 0.28).clamp(0.0, 1.0);
    if (expand <= start) return 0.0;
    if (expand >= end) return 1.0;
    return Curves.easeOutCubic.transform((expand - start) / (end - start));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final expand = _phase2Progress(animation.value);
        final totalTailLetters = _champTail.length + _financeLetters.length;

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
                // Якорная буква `C`: на Фазе 1 стоит строго по центру,
                // затем плавно сдвигается влево ровно на ширину раскрытия.
                const GlassLetterGlyph(
                  letter: 'C',
                  opacity: 1.0,
                  fontSize: _fontSize,
                  fontWeight: FontWeight.w800,
                  isSecondaryWord: false,
                  letterSpacing: 0.5,
                ),

                // Раскрывающийся хвост `HAMP FINANCE` строго справа от `C`
                ClipRect(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: expand,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: <Widget>[
                        // `H` -> `A` -> `M` -> `P` (FontWeight.w800, #FFFFFF)
                        for (var i = 0; i < _champTail.length; i++)
                          GlassLetterGlyph(
                            letter: _champTail[i],
                            opacity: _letterOpacity(expand, i, totalTailLetters),
                            fontSize: _fontSize,
                            fontWeight: FontWeight.w800,
                            isSecondaryWord: false,
                            letterSpacing: 0.5,
                          ),

                        // Пробел между CHAMP и FINANCE
                        const SizedBox(width: 12),

                        // `F` -> `I` -> `N` -> `A` -> `N` -> `C` -> `E` (FontWeight.w300, #E4E4E7)
                        for (var j = 0; j < _financeLetters.length; j++)
                          GlassLetterGlyph(
                            letter: _financeLetters[j],
                            opacity: _letterOpacity(
                              expand,
                              _champTail.length + j,
                              totalTailLetters,
                            ),
                            fontSize: _fontSize,
                            fontWeight: FontWeight.w300,
                            isSecondaryWord: true,
                            letterSpacing: j == _financeLetters.length - 1
                                ? 0.0
                                : 2.6,
                          ),
                      ],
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
