import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

class HushTheme {
  const HushTheme(this.id, this.name, this.seed, this.brightness, {this.amoled = false});
  final String id, name;
  final Color seed;
  final Brightness brightness;
  final bool amoled;

  ThemeData build() {
    var cs = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    if (amoled) {
      cs = cs.copyWith(
        surface: Colors.black,
        surfaceContainerLowest: Colors.black,
        surfaceContainerLow: const Color(0xFF080808),
        surfaceContainer: const Color(0xFF0E0E0E),
        surfaceContainerHigh: const Color(0xFF151515),
        surfaceContainerHighest: const Color(0xFF1C1C1C),
      );
    }
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: cs.surface,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(backgroundColor: cs.surface, scrolledUnderElevation: 0),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerHigh,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      bottomSheetTheme: const BottomSheetThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: ZoomPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      }),
    );
  }
}

const themes = <HushTheme>[
  HushTheme('sun', 'Sun', Color(0xFFFFB02E), Brightness.dark),
  HushTheme('midnight', 'Midnight', Color(0xFFFFB02E), Brightness.dark, amoled: true),
  HushTheme('daylight', 'Daylight', Color(0xFFFFB02E), Brightness.light),
  HushTheme('ocean', 'Ocean', Color(0xFF0EA5C6), Brightness.dark),
  HushTheme('forest', 'Forest', Color(0xFF3FA564), Brightness.dark),
  HushTheme('rose', 'Rose', Color(0xFFE5486E), Brightness.dark),
  HushTheme('violet', 'Violet', Color(0xFF8B5CF6), Brightness.dark),
  HushTheme('mono', 'Graphite', Color(0xFF9AA0A6), Brightness.dark, amoled: true),
];

HushTheme themeById(String? id) => themes.firstWhere((t) => t.id == id, orElse: () => themes.first);

/// Stable avatar / nick colour from a name.
Color nickColor(String s, ColorScheme cs) {
  const hues = [150.0, 300.0, 45.0, 210.0, 355.0, 25.0, 180.0, 270.0];
  var h = 7;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, hues[h % hues.length], 0.65, cs.brightness == Brightness.dark ? 0.72 : 0.38).toColor();
}
