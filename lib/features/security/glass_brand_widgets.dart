import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';

/// Объёмный символ из матового стекла («стёклышко») с:
/// - полупрозрачным белым градиентом и specular-бликом по верхнему краю;
/// - мягким свечением-ореолом и деликатной объёмной тенью;
/// - плавным появлением по `progress` (`0.0 -> 1.0`): opacity, scale `0.9 -> 1.0`, blur `4 -> 0`;
/// - гарантированным `decoration: TextDecoration.none`.
class GlassLetterGlyph extends StatelessWidget {
  const GlassLetterGlyph({
    super.key,
    required this.letter,
    required this.progress,
    required this.fontSize,
    required this.fontWeight,
    this.horizontalPadding = 1.5,
  });

  final String letter;
  final double progress;
  final double fontSize;
  final FontWeight fontWeight;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final t = progress.clamp(0.0, 1.0);
    final scale = 0.90 + 0.10 * t;
    final blurSigma = (1.0 - t) * 4.0;

    final baseStyle = ChampTypography.brand(
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: 0,
      height: 1.0,
      color: const Color(0xFFFFFFFF),
    ).copyWith(
      decoration: TextDecoration.none,
      shadows: <Shadow>[
        // Деликатная объёмная тень для глубины
        const Shadow(
          color: Colors.black45,
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
        // Мягкий внутренний световой ореол матового стекла
        Shadow(
          color: Colors.white.withOpacity(0.24 * t),
          blurRadius: 14,
          offset: const Offset(0, 0),
        ),
        // Тонкий верхний specular-блик
        Shadow(
          color: Colors.white.withOpacity(0.45 * t),
          blurRadius: 2,
          offset: const Offset(0, -0.7),
        ),
      ],
    );

    Widget glyph = Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (Rect bounds) {
          return const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: <double>[0.0, 0.35, 0.68, 1.0],
            colors: <Color>[
              Color(0xFFFFFFFF),
              Color(0xE8EAEAF0),
              Color(0xA8C8C8D2),
              Color(0xF2FFFFFF),
            ],
          ).createShader(bounds);
        },
        child: Text(
          letter,
          maxLines: 1,
          softWrap: false,
          style: baseStyle,
        ),
      ),
    );

    // Лёгкое размытие в начале проявления, полностью исчезает к t = 1.0 для чёткости
    if (blurSigma > 0.08) {
      glyph = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
        ),
        child: glyph,
      );
    }

    return Opacity(
      opacity: t,
      child: Transform.scale(
        scale: scale,
        child: glyph,
      ),
    );
  }
}

/// Двухстрочный кинематографический логотип `CHAMP` / `FINANCE` из матового стекла
/// с посимвольным (staggered) появлением букв и глубоким рассеянным ореолом за текстом.
class GlassBrandWordmark extends StatelessWidget {
  const GlassBrandWordmark({
    super.key,
    required this.animation,
  });

  /// Нормализованный прогресс сборки (`0.0 .. 1.0`, обычно на `1750 мс`).
  final Animation<double> animation;

  static const List<String> _topLetters = <String>['C', 'H', 'A', 'M', 'P'];
  static const List<String> _bottomLetters = <String>[
    'F',
    'I',
    'N',
    'A',
    'N',
    'C',
    'E',
  ];

  double _staggeredProgress(double t, double start, double end) {
    if (t <= start) return 0.0;
    if (t >= end) return 1.0;
    final local = (t - start) / (end - start);
    return Curves.easeOutCubic.transform(local);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value;
        final haloOpacity = _staggeredProgress(t, 0.0, 0.45);

        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            // Глубокий рассеянный эмбиент-ореол за логотипом («глубина в экране»)
            IgnorePointer(
              child: Opacity(
                opacity: haloOpacity,
                child: Container(
                  width: 300,
                  height: 170,
                  decoration: BoxDecoration(
                    shape: BoxShape.rectangle,
                    borderRadius: BorderRadius.circular(120),
                    gradient: RadialGradient(
                      center: Alignment.center,
                      radius: 0.72,
                      colors: <Color>[
                        Colors.white.withOpacity(0.11),
                        Colors.white.withOpacity(0.035),
                        Colors.transparent,
                      ],
                      stops: const <double>[0.0, 0.48, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Двухстрочный логотип `CHAMP` / `FINANCE` строго по центру экрана
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    // Верхняя строка: C -> H -> A -> M -> P (~95–100 мс шаг)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (var i = 0; i < _topLetters.length; i++)
                          GlassLetterGlyph(
                            letter: _topLetters[i],
                            progress: _staggeredProgress(
                              t,
                              i * 0.06,
                              i * 0.06 + 0.22,
                            ),
                            fontSize: 40,
                            fontWeight: FontWeight.w800,
                            horizontalPadding: 2.2,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Нижняя строка: F -> I -> N -> A -> N -> C -> E (тонкий изящный трекинг)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (var i = 0; i < _bottomLetters.length; i++)
                          GlassLetterGlyph(
                            letter: _bottomLetters[i],
                            progress: _staggeredProgress(
                              t,
                              0.36 + i * 0.06,
                              0.36 + i * 0.06 + 0.22,
                            ),
                            fontSize: 15,
                            fontWeight: FontWeight.w300,
                            horizontalPadding: 5.2,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Квадратный стеклянный значок Face ID в стиле iOS / Monobank с мягким
/// пульсирующим свечением и контуром лица внутри.
class GlassFaceIdBadge extends StatelessWidget {
  const GlassFaceIdBadge({
    super.key,
    required this.pulseAnimation,
    required this.label,
    required this.isPulsing,
    this.onTap,
  });

  final Animation<double> pulseAnimation;
  final String label;
  final bool isPulsing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulseAnimation,
      builder: (context, _) {
        final pulse = isPulsing ? pulseAnimation.value : 0.25;
        final glowOpacity = 0.08 + 0.16 * pulse;
        final borderOpacity = 0.16 + 0.22 * pulse;
        final glyphOpacity = 0.72 + 0.24 * pulse;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[
                      Colors.white.withOpacity(0.11),
                      Colors.white.withOpacity(0.03),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withOpacity(borderOpacity),
                    width: 1.0,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.white.withOpacity(glowOpacity),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                    const BoxShadow(
                      color: Colors.black54,
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CustomPaint(
                    painter: _FaceIdGlyphPainter(
                      color: Colors.white.withOpacity(glyphOpacity),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ChampTypography.brand(
                fontSize: 12.5,
                fontWeight: FontWeight.w400,
                letterSpacing: 0.4,
                color: Colors.white.withOpacity(0.76),
              ).copyWith(decoration: TextDecoration.none),
            ),
          ],
        );
      },
    );
  }
}

/// Векторный контур Face ID (4 скруглённых уголка рамки + глаза, нос и улыбка).
class _FaceIdGlyphPainter extends CustomPainter {
  const _FaceIdGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final corner = w * 0.24;
    final r = w * 0.14;

    // 4 скруглённых уголка рамки Face ID
    // Верхний левый
    final tl = Path()
      ..moveTo(0, corner)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..lineTo(corner, 0);
    canvas.drawPath(tl, stroke);

    // Верхний правый
    final tr = Path()
      ..moveTo(w - corner, 0)
      ..lineTo(w - r, 0)
      ..quadraticBezierTo(w, 0, w, r)
      ..lineTo(w, corner);
    canvas.drawPath(tr, stroke);

    // Нижний левый
    final bl = Path()
      ..moveTo(0, h - corner)
      ..lineTo(0, h - r)
      ..quadraticBezierTo(0, h, r, h)
      ..lineTo(corner, h);
    canvas.drawPath(bl, stroke);

    // Нижний правый
    final br = Path()
      ..moveTo(w - corner, h)
      ..lineTo(w - r, h)
      ..quadraticBezierTo(w, h, w, h - r)
      ..lineTo(w, h - corner);
    canvas.drawPath(br, stroke);

    // Глаза
    canvas.drawLine(
      Offset(w * 0.34, h * 0.30),
      Offset(w * 0.34, h * 0.41),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.66, h * 0.30),
      Offset(w * 0.66, h * 0.41),
      stroke,
    );

    // Контур носа
    final nose = Path()
      ..moveTo(w * 0.50, h * 0.32)
      ..lineTo(w * 0.50, h * 0.54)
      ..lineTo(w * 0.44, h * 0.54);
    canvas.drawPath(nose, stroke);

    // Мягкая дуга улыбки
    final smile = Path()
      ..moveTo(w * 0.33, h * 0.66)
      ..quadraticBezierTo(w * 0.50, h * 0.78, w * 0.67, h * 0.66);
    canvas.drawPath(smile, stroke);
  }

  @override
  bool shouldRepaint(covariant _FaceIdGlyphPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
