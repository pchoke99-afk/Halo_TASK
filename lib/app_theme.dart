import 'package:flutter/material.dart';

/// Shared with web/styles.css, so Halo looks the same everywhere.
abstract final class HaloColors {
  static const background = Color(0xFF0A0B0F);
  static const panel = Color(0xFF13151B);
  static const raised = Color(0xFF1C1F27);
  static const line = Color(0x14FFFFFF);
  static const glass = Color(0xF214171F);
  static const glassActive = Color(0xF51C202A);
  static const glassLine = Color(0x14FFFFFF);
  static const lineStrong = Color(0x26FFFFFF);
  static const text = Color(0xFFF3F4F6);
  static const muted = Color(0xFF9AA1AE);
  static const accent = Color(0xFF7AA7FF);
  static const action = Color(0xFF2F6FED);
  static const ring = Color(0xFF4A86FF);
  static const neutral = Color(0x1AFFFFFF);
  static const late = Color(0xFFFF9D8F);
  static const flag = Color(0xFFF0B45C);
  static const good = Color(0xFF7FD0A4);
}

final _corner = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
const _button = Size(0, 38);

// Material spaces small text out by default; Inter is drawn to sit closer.
final _typography = Typography.material2021(
  englishLike: Typography.englishLike2021.apply(letterSpacingFactor: 0),
);
final _base = ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Inter',
).textTheme;
final _label = _base.labelLarge!.copyWith(
  fontSize: 14,
  fontWeight: FontWeight.w500,
  letterSpacing: -.1,
);

OutlineInputBorder _border(Color color, [double width = 1]) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: color, width: width),
    );

final appTheme = ThemeData(
  useMaterial3: true,
  fontFamily: 'Inter',
  typography: _typography,
  brightness: Brightness.dark,
  visualDensity: VisualDensity.compact,
  splashFactory: NoSplash.splashFactory,
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: HaloColors.accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: HaloColors.accent,
        onPrimary: HaloColors.background,
        surface: HaloColors.panel,
        onSurface: HaloColors.text,
        onSurfaceVariant: HaloColors.muted,
        surfaceContainerLowest: HaloColors.background,
        surfaceContainerLow: HaloColors.panel,
        surfaceContainer: HaloColors.panel,
        surfaceContainerHigh: HaloColors.raised,
        surfaceContainerHighest: const Color(0xFF232731),
        outline: HaloColors.lineStrong,
        outlineVariant: HaloColors.line,
        error: HaloColors.late,
      ),
  scaffoldBackgroundColor: HaloColors.background,
  appBarTheme: const AppBarTheme(
    backgroundColor: HaloColors.background,
    surfaceTintColor: Colors.transparent,
    centerTitle: false,
  ),
  dialogTheme: DialogThemeData(
    backgroundColor: HaloColors.panel,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: HaloColors.lineStrong),
    ),
    titleTextStyle: _base.titleMedium!.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: HaloColors.text,
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: HaloColors.action,
      foregroundColor: Colors.white,
      shape: _corner,
      minimumSize: _button,
      textStyle: _label,
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      foregroundColor: HaloColors.text,
      side: const BorderSide(color: HaloColors.lineStrong),
      shape: _corner,
      minimumSize: _button,
      textStyle: _label,
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      shape: _corner,
      minimumSize: _button,
      textStyle: _label,
    ),
  ),
  iconButtonTheme: IconButtonThemeData(
    style: IconButton.styleFrom(
      foregroundColor: HaloColors.muted,
      iconSize: 19,
      shape: _corner,
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: const Color(0x990A0B0F),
    isDense: true,
    hintStyle: const TextStyle(color: Color(0xFF7D808A)),
    border: _border(HaloColors.lineStrong),
    enabledBorder: _border(HaloColors.lineStrong),
    focusedBorder: _border(HaloColors.accent, 1.5),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  ),
  snackBarTheme: SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    backgroundColor: const Color(0xFF232731),
    contentTextStyle: _base.bodyMedium!.copyWith(color: HaloColors.text),
    actionTextColor: HaloColors.accent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: const BorderSide(color: HaloColors.lineStrong),
    ),
  ),
  tooltipTheme: const TooltipThemeData(
    waitDuration: Duration(milliseconds: 500),
  ),
  cardTheme: CardThemeData(elevation: 0, shape: _corner),
  dividerTheme: const DividerThemeData(color: HaloColors.line, space: 1),
);
