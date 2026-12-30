import 'package:flutter/material.dart';

class ChipColors {
  static const Color bg = Color(0xFF070A0F);
  static const Color surface = Color(0xFF0F151E);
  static const Color surfaceAlt = Color(0xFF151E2B);
  static const Color border = Color(0xFF223044);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textMuted = Color(0xFF8899AE);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color violet = Color(0xFFA78BFA);
  static const Color slate = Color(0xFF475569);
}

ThemeData buildChipTheme() {
  const ColorScheme scheme = ColorScheme.dark(
    primary: ChipColors.cyan,
    secondary: ChipColors.emerald,
    error: ChipColors.rose,
    surface: ChipColors.surface,
    onPrimary: Color(0xFF041318),
    onSecondary: Color(0xFF051A13),
    onError: Colors.white,
    onSurface: ChipColors.textPrimary,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: ChipColors.bg,
    dividerColor: ChipColors.border,
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: ChipColors.surface,
      indicatorColor: Color(0xFF132E3A),
      surfaceTintColor: Colors.transparent,
      height: 62,
    ),
  );
}
