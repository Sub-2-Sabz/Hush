import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

/// How surfaces are drawn: solid, frosted glass (soft, matte) or liquid glass (clear, glossy edges).
enum GlassKind { none, frosted, liquid }

class HushTheme {
  const HushTheme(this.id, this.name, this.seed, this.brightness, {this.amoled = false, this.glass = GlassKind.none, this.group = 'Classic'});
  final String id, name, group;
  final Color seed;
  final Brightness brightness;
  final bool amoled;
  final GlassKind glass;

  bool get dark => brightness == Brightness.dark;

  /// Colour that glass surfaces are tinted with.
  Color get tint => dark ? const Color(0xFF0B1220) : const Color(0xFFFFFFFF);

  ThemeData build() {
    var cs = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    if (glass != GlassKind.none) {
      final k = glass == GlassKind.liquid ? 0.0 : .1; // frosted is a little more opaque
      cs = cs.copyWith(
        surface: tint.withOpacity(.20 + k),
        surfaceContainerLowest: tint.withOpacity(.16 + k),
        surfaceContainerLow: tint.withOpacity(.26 + k),
        surfaceContainer: tint.withOpacity(.34 + k),
        surfaceContainerHigh: tint.withOpacity(.44 + k),
        surfaceContainerHighest: tint.withOpacity(.54 + k),
      );
      final edge = Colors.white.withOpacity(dark ? .16 : .65);
      final solid = tint.withOpacity(dark ? .90 : .93);
      return ThemeData(
        useMaterial3: true,
        colorScheme: cs,
        scaffoldBackgroundColor: Colors.transparent,
        canvasColor: Colors.transparent,
        appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, scrolledUnderElevation: 0, elevation: 0),
        cardTheme: CardThemeData(color: cs.surfaceContainer, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: edge))),
        dialogTheme: DialogThemeData(backgroundColor: solid, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: BorderSide(color: edge))),
        bottomSheetTheme: BottomSheetThemeData(backgroundColor: solid, modalBackgroundColor: solid, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
        popupMenuTheme: PopupMenuThemeData(color: solid, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: edge))),
        navigationBarTheme: const NavigationBarThemeData(backgroundColor: Colors.transparent, elevation: 0),
        navigationRailTheme: const NavigationRailThemeData(backgroundColor: Colors.transparent),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: cs.surfaceContainerHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
        filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)))),
        snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: solid, contentTextStyle: TextStyle(color: cs.onSurface), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        }),
      );
    }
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
  HushTheme('frost_dark', 'Frosted · Dark', Color(0xFF8FB4E8), Brightness.dark, glass: GlassKind.frosted, group: 'Frosted glass'),
  HushTheme('frost_light', 'Frosted · Light', Color(0xFF4A78B8), Brightness.light, glass: GlassKind.frosted, group: 'Frosted glass'),
  HushTheme('liquid_dark', 'Liquid · Dark', Color(0xFF5EC8F2), Brightness.dark, glass: GlassKind.liquid, group: 'Liquid glass'),
  HushTheme('liquid_light', 'Liquid · Light', Color(0xFF2F7FF0), Brightness.light, glass: GlassKind.liquid, group: 'Liquid glass'),
];

/// Group names in display order.
const themeGroups = ['Classic', 'Frosted glass', 'Liquid glass'];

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
