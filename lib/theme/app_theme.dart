import 'package:flutter/material.dart';

class BrutalPalette {
  const BrutalPalette({
    required this.name,
    required this.background,
    required this.surface,
    required this.text,
    required this.yellow,
    required this.pink,
    required this.cyan,
    required this.green,
    required this.purple,
    required this.orange,
  });

  final String name;
  final Color background;
  final Color surface;
  final Color text;
  final Color yellow;
  final Color pink;
  final Color cyan;
  final Color green;
  final Color purple;
  final Color orange;
}

class AppTheme {
  static const black = Color(0xFF101010);
  static const darkBackground = Color(0xFF18181B);

  static const palettes = [
    BrutalPalette(
      name: 'Poster Pop',
      background: Color(0xFFFFF06A),
      surface: Color(0xFFFFFAE7),
      text: Color(0xFF101010),
      yellow: Color(0xFFFFE14D),
      pink: Color(0xFFFF4FA3),
      cyan: Color(0xFF4FE4FF),
      green: Color(0xFF5CFF86),
      purple: Color(0xFF9A6DFF),
      orange: Color(0xFFFFA443),
    ),
    BrutalPalette(
      name: 'Tape Deck',
      background: Color(0xFFB9F4FF),
      surface: Color(0xFFFFFFFF),
      text: Color(0xFF101010),
      yellow: Color(0xFFFFEB3B),
      pink: Color(0xFFFF5C8A),
      cyan: Color(0xFF00C2FF),
      green: Color(0xFF67F06E),
      purple: Color(0xFFB777FF),
      orange: Color(0xFFFF8A3D),
    ),
    BrutalPalette(
      name: 'Night Gig',
      background: Color(0xFF18181B),
      surface: Color(0xFFF4F1E8),
      text: Color(0xFFFDFDFD),
      yellow: Color(0xFFFFD94A),
      pink: Color(0xFFFF4F8B),
      cyan: Color(0xFF2FE6FF),
      green: Color(0xFF62FF8E),
      purple: Color(0xFFA882FF),
      orange: Color(0xFFFF9F43),
    ),
  ];

  static const hardShadow = [
    BoxShadow(
      color: Colors.black,
      offset: Offset(6, 6),
      blurRadius: 0,
      spreadRadius: 0,
    ),
  ];

  static ThemeData build({
    required bool isDark,
    required BrutalPalette palette,
  }) {
    // Accent palettes can be intentionally bright. Dark mode therefore uses a
    // genuinely dark canvas instead of pairing white default text with (for
    // example) Poster Pop's yellow background. Light mode retains each
    // palette's canvas and derives its foreground, which also keeps Night Gig
    // readable when it is selected independently of the brightness setting.
    final scaffoldBackground = isDark ? darkBackground : palette.background;
    final scaffoldForeground = _contrastForeground(scaffoldBackground);
    // 0.179 is the luminance crossover where black and white have equal
    // WCAG contrast. Choose the side with the stronger contrast.
    final surfaceForeground = _contrastForeground(palette.surface);
    final colorScheme = ColorScheme.fromSeed(
      seedColor: palette.pink,
      brightness: isDark ? Brightness.dark : Brightness.light,
      primary: palette.pink,
      secondary: palette.cyan,
      tertiary: palette.green,
      surface: palette.surface,
      onSurface: surfaceForeground,
    );

    final baseText = TextTheme(
      displayLarge: _textStyle(42, FontWeight.w900),
      headlineLarge: _textStyle(34, FontWeight.w900),
      headlineMedium: _textStyle(28, FontWeight.w900),
      titleLarge: _textStyle(22, FontWeight.w900),
      titleMedium: _textStyle(18, FontWeight.w900),
      bodyLarge: _textStyle(16, FontWeight.w800),
      bodyMedium: _textStyle(14, FontWeight.w700),
      labelLarge: _textStyle(14, FontWeight.w900),
    ).apply(bodyColor: scaffoldForeground, displayColor: scaffoldForeground);

    return ThemeData(
      useMaterial3: true,
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackground,
      fontFamily: 'Roboto',
      textTheme: baseText,
      splashFactory: NoSplash.splashFactory,
      sliderTheme: SliderThemeData(
        activeTrackColor: black,
        inactiveTrackColor: black.withValues(alpha: 0.25),
        thumbColor: palette.pink,
        overlayColor: Colors.transparent,
        trackHeight: 8,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.yellow,
        contentTextStyle: const TextStyle(
          color: black,
          fontWeight: FontWeight.w900,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: black, width: 3),
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
  }

  static TextStyle _textStyle(double size, FontWeight weight) {
    return TextStyle(
      fontSize: size,
      fontWeight: weight,
      letterSpacing: 0,
      height: 1.08,
    );
  }

  static Color _contrastForeground(Color background) {
    return background.computeLuminance() > 0.179 ? black : Colors.white;
  }
}
