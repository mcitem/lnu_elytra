import 'dart:io';

import 'package:material_ui/material_ui.dart';

abstract final class AppMetrics {
  static const double responsiveBreakpoint = 800.0;
  static const double controlHeightDesktop = 38.0;
  static const double controlHeightMobile = 42.0;
  static const double touchTargetMobile = 44.0;
  static const double chipHeight = 28.0;
  static const BorderRadius controlRadius = BorderRadius.all(
    Radius.circular(6),
  );

  static bool useCompactDensity(BuildContext context) {
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    return isDesktop &&
        MediaQuery.sizeOf(context).width >= responsiveBreakpoint;
  }
}

ThemeData appTheme(Brightness brightness) {
  const controlRadius = AppMetrics.controlRadius;
  final dark = brightness == Brightness.dark;
  final tooltipBg = dark ? const Color(0xFF282E36) : const Color(0xFF1F2937);
  final tooltipFg = dark ? const Color(0xFFF0F4F8) : Colors.white;
  const scale = TextTheme(
    titleMedium: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    titleSmall: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    bodyMedium: TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.4,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.4,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.2,
    ),
    labelSmall: TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
      height: 1.2,
    ),
  );
  const controlShape = RoundedRectangleBorder(borderRadius: controlRadius);
  const dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0076C1),
    brightness: brightness,
    primary: dark ? const Color(0xFF7CC4FF) : const Color(0xFF0061A4),
    onPrimary: dark ? const Color(0xFF002A4A) : Colors.white,
    error: dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828),
    onError: dark ? const Color(0xFF4A0707) : Colors.white,
    onSurfaceVariant: dark ? const Color(0xFFB8C2CC) : const Color(0xFF475467),
  );
  final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    textTheme: scale,
    scaffoldBackgroundColor: colors.canvas,
    dividerColor: colors.outlineVariant,
    visualDensity: isDesktop ? VisualDensity.compact : VisualDensity.standard,
    fontFamily: Platform.isWindows ? '微软雅黑' : null,
    fontFamilyFallback: const [
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Sans CJK SC',
      'Noto Sans SC',
      'Source Han Sans SC',
    ],
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: controlShape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: controlShape),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: controlShape),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(controlShape),
        side: WidgetStatePropertyAll(BorderSide(color: colors.outlineVariant)),
        minimumSize: const WidgetStatePropertyAll(
          Size(52, AppMetrics.controlHeightDesktop),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: dialogShape,
      surfaceTintColor: Colors.transparent,
      backgroundColor: colors.panel,
      titleTextStyle: scale.titleMedium?.copyWith(
        fontSize: 16,
        color: colors.onSurface,
      ),
    ),
    appBarTheme: AppBarTheme(
      titleTextStyle: scale.titleMedium?.copyWith(color: colors.onSurface),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      surfaceTintColor: Colors.transparent,
      color: colors.panel,
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: scale.labelSmall?.copyWith(color: tooltipFg),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      waitDuration: const Duration(milliseconds: 450),
      showDuration: const Duration(milliseconds: 1500),
      decoration: BoxDecoration(
        color: tooltipBg,
        borderRadius: const BorderRadius.all(Radius.circular(5)),
        border: dark ? Border.all(color: colors.outlineVariant) : null,
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      hintStyle: scale.bodyMedium!.copyWith(color: colors.onSurfaceVariant),
      border: const OutlineInputBorder(borderRadius: controlRadius),
      enabledBorder: OutlineInputBorder(
        borderRadius: controlRadius,
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: controlRadius,
        borderSide: BorderSide(color: colors.primary, width: 1.5),
      ),
      filled: true,
      fillColor: colors.panel,
    ),
  );
}

/// Semantic surface hierarchy for desktop canvas, elevated panels, and inset blocks.
extension AppSurfaces on ColorScheme {
  /// Subtle tinted window canvas behind elevated panels.
  Color get canvas => brightness == Brightness.dark
      ? surfaceContainerLowest
      : surfaceContainerLow;

  /// Primary elevated card / toolbar / dialog surface.
  Color get panel => brightness == Brightness.dark
      ? surfaceContainerLow
      : surfaceContainerLowest;

  /// Inset container nested inside a [panel] (e.g. stage cards, status banners).
  Color get inset =>
      brightness == Brightness.dark ? surfaceContainer : surfaceContainerLow;
}

/// Extra foreground roles used on surface backgrounds throughout the app.
extension StatusColors on ColorScheme {
  // Tinted badges on light surfaces need a darker label than plain text.
  Color pillText(Color tone) => brightness == Brightness.dark
      ? tone
      : Color.alphaBlend(const Color(0x33000000), tone);

  Color get destructive => brightness == Brightness.dark
      ? const Color(0xFFD32F2F)
      : const Color(0xFFC62828);
  Color get onDestructive => Colors.white;

  Color get success => brightness == Brightness.dark
      ? const Color(0xFF77DCA3)
      : const Color(0xFF146C43);

  Color get warning => brightness == Brightness.dark
      ? const Color(0xFFFFBC70)
      : const Color(0xFF8A4B00);
}
