import 'package:flutter/material.dart';

/// Монохромные цветовые токены CHAMP Finance (Zero-Color Policy).
/// Иерархия строится исключительно на чистом черном, белом, оттенках серого,
/// границах 1px и прозрачности без цветных акцентов.
@immutable
class ChampColors extends ThemeExtension<ChampColors> {
  const ChampColors({
    required this.bgPrimary,
    required this.bgSecondary,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.borderStrong,
    required this.accentBg,
    required this.accentText,
  });

  final Color bgPrimary;
  final Color bgSecondary;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color borderStrong;
  final Color accentBg;
  final Color accentText;

  static const ChampColors oledDark = ChampColors(
    bgPrimary: Color(0xFF000000),
    bgSecondary: Color(0xFF080808),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFA3A3A3),
    border: Color(0xFF262626),
    borderStrong: Color(0xFFFFFFFF),
    accentBg: Color(0xFFFFFFFF),
    accentText: Color(0xFF000000),
  );

  static const ChampColors crispLight = ChampColors(
    bgPrimary: Color(0xFFFFFFFF),
    bgSecondary: Color(0xFFFAFAFA),
    textPrimary: Color(0xFF000000),
    textSecondary: Color(0xFF525252),
    border: Color(0xFFE5E5E5),
    borderStrong: Color(0xFF000000),
    accentBg: Color(0xFF000000),
    accentText: Color(0xFFFFFFFF),
  );

  @override
  ChampColors copyWith({
    Color? bgPrimary,
    Color? bgSecondary,
    Color? textPrimary,
    Color? textSecondary,
    Color? border,
    Color? borderStrong,
    Color? accentBg,
    Color? accentText,
  }) {
    return ChampColors(
      bgPrimary: bgPrimary ?? this.bgPrimary,
      bgSecondary: bgSecondary ?? this.bgSecondary,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      accentBg: accentBg ?? this.accentBg,
      accentText: accentText ?? this.accentText,
    );
  }

  @override
  ChampColors lerp(ThemeExtension<ChampColors>? other, double t) {
    if (other is! ChampColors) return this;
    return ChampColors(
      bgPrimary: Color.lerp(bgPrimary, other.bgPrimary, t) ?? bgPrimary,
      bgSecondary: Color.lerp(bgSecondary, other.bgSecondary, t) ?? bgSecondary,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      border: Color.lerp(border, other.border, t) ?? border,
      borderStrong:
          Color.lerp(borderStrong, other.borderStrong, t) ?? borderStrong,
      accentBg: Color.lerp(accentBg, other.accentBg, t) ?? accentBg,
      accentText: Color.lerp(accentText, other.accentText, t) ?? accentText,
    );
  }
}

extension ChampColorsContext on BuildContext {
  ChampColors get champColors =>
      Theme.of(this).extension<ChampColors>() ?? ChampColors.oledDark;
}

class ChampTypography {
  const ChampTypography._();

  static const List<String> sansFallback = <String>[
    'Inter',
    'SF Pro Display',
    'Roboto',
    'Helvetica Neue',
    'sans-serif',
  ];

  static const List<String> monoFallback = <String>[
    'JetBrains Mono',
    'SF Mono',
    'Menlo',
    'Roboto Mono',
    'monospace',
  ];

  /// Единая геометрическая типографика бренда (`CHAMP`, `CHAMP FINANCE`)
  /// без засечек для иконки, шапки дашборда и кинетической анимации разблокировки.
  static TextStyle brand({
    double fontSize = 26,
    FontWeight fontWeight = FontWeight.w800,
    Color? color,
    double letterSpacing = 1.5,
    double? height,
  }) {
    return TextStyle(
      fontFamilyFallback: sansFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  static TextStyle mono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }
}

class ChampTheme {
  const ChampTheme._();

  static ThemeData get oledDark => _buildTheme(
        brightness: Brightness.dark,
        colors: ChampColors.oledDark,
        switchTheme: _oledDarkSwitchTheme,
      );

  static ThemeData get crispLight => _buildTheme(
        brightness: Brightness.light,
        colors: ChampColors.crispLight,
        switchTheme: _crispLightSwitchTheme,
      );

  /// Строго монохромный Switch для OLED Dark:
  /// активный трек #FFFFFF / бегунок #000000, неактивный трек #222222 / бегунок #888888.
  static final SwitchThemeData _oledDarkSwitchTheme = SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFF000000);
      }
      return const Color(0xFF888888);
    }),
    trackColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFFFFFFFF);
      }
      return const Color(0xFF222222);
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFFFFFFFF);
      }
      return const Color(0xFF333333);
    }),
  );

  /// Строго монохромный Switch для Crisp Light:
  /// активный трек #000000 / бегунок #FFFFFF, неактивный трек #E5E5E5 / бегунок #666666.
  static final SwitchThemeData _crispLightSwitchTheme = SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFFFFFFFF);
      }
      return const Color(0xFF666666);
    }),
    trackColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFF000000);
      }
      return const Color(0xFFE5E5E5);
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.selected)) {
        return const Color(0xFF000000);
      }
      return const Color(0xFFD4D4D4);
    }),
  );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ChampColors colors,
    required SwitchThemeData switchTheme,
  }) {
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: colors.accentBg,
      onPrimary: colors.accentText,
      secondary: colors.textSecondary,
      onSecondary: colors.bgPrimary,
      error: colors.textPrimary,
      onError: colors.bgPrimary,
      surface: colors.bgPrimary,
      onSurface: colors.textPrimary,
      outline: colors.border,
      outlineVariant: colors.border,
      surfaceContainerLowest: colors.bgPrimary,
      surfaceContainerLow: colors.bgSecondary,
      surfaceContainer: colors.bgSecondary,
      surfaceContainerHigh: colors.bgSecondary,
      surfaceContainerHighest: colors.border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.bgPrimary,
      canvasColor: colors.bgPrimary,
      cardColor: colors.bgPrimary,
      dividerColor: colors.border,
      splashFactory: NoSplash.splashFactory,
      highlightColor: colors.textPrimary.withOpacity(0.06),
      hoverColor: colors.textPrimary.withOpacity(0.04),
      extensions: <ThemeExtension<dynamic>>[colors],
      textTheme: TextTheme(
        displaySmall: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.8,
        ),
        headlineMedium: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        titleMedium: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(
          color: colors.textPrimary,
          fontSize: 14,
        ),
        bodySmall: TextStyle(
          color: colors.textSecondary,
          fontSize: 12,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.bgPrimary,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.bgPrimary,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          side: BorderSide(color: colors.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.bgSecondary,
        hintStyle: TextStyle(color: colors.textSecondary, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.borderStrong),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.borderStrong, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.borderStrong, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.accentBg,
        contentTextStyle: ChampTypography.mono(
          fontSize: 12,
          color: colors.accentText,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.borderStrong),
        ),
      ),
      switchTheme: switchTheme,
    );
  }
}
