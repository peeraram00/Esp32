import 'package:flutter/material.dart';

class BenchColors {
  static const Color bg = Color(0xFF090D12);
  static const Color surface = Color(0xFF111720);
  static const Color surfaceAlt = Color(0xFF161E29);
  static const Color border = Color(0xFF232E3E);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textMuted = Color(0xFF8B9AB0);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color violet = Color(0xFFA78BFA);
  static const Color slate = Color(0xFF475569);
}

ThemeData buildBenchTheme() {
  const colorScheme = ColorScheme.dark(
    primary: BenchColors.cyan,
    secondary: BenchColors.emerald,
    error: BenchColors.rose,
    surface: BenchColors.surface,
    onPrimary: Color(0xFF041318),
    onSecondary: Color(0xFF051A13),
    onError: Colors.white,
    onSurface: BenchColors.textPrimary,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: BenchColors.bg,
    dividerColor: BenchColors.border,
    appBarTheme: const AppBarTheme(
      backgroundColor: BenchColors.surface,
      foregroundColor: BenchColors.textPrimary,
      elevation: 0,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: BenchColors.cyan,
      inactiveTrackColor: BenchColors.border,
      thumbColor: BenchColors.cyan,
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: BenchColors.surface,
      indicatorColor: Color(0xFF132E3A),
      surfaceTintColor: Colors.transparent,
      height: 64,
    ),
  );
}
