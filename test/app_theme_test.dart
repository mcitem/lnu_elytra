import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/app_theme.dart';
import 'package:material_ui/material_ui.dart';

double _luminance(Color color) {
  double linear(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(color.r) +
      0.7152 * linear(color.g) +
      0.0722 * linear(color.b);
}

double _contrast(Color fg, Color bg) {
  final a = _luminance(fg);
  final b = _luminance(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    test('WCAG AA foregrounds and filled controls in $brightness', () {
      final theme = appTheme(brightness);
      final c = theme.colorScheme;
      void check(Color fg, Color bg) => expect(
        _contrast(fg, bg),
        greaterThanOrEqualTo(4.5),
        reason: '$fg on $bg',
      );
      for (final bg in [c.canvas, c.panel, c.inset]) {
        for (final fg in [
          c.onSurface,
          c.onSurfaceVariant,
          c.primary,
          c.error,
          c.success,
          c.warning,
        ]) {
          check(fg, bg);
          final invalid = Color.alphaBlend(c.error.withValues(alpha: 0.08), bg);
          for (final row in [bg, invalid]) {
            check(
              c.pillText(fg),
              Color.alphaBlend(fg.withValues(alpha: 0.14), row),
            );
          }
        }
      }
      check(c.onPrimary, c.primary);
      check(c.onError, c.error);
      check(c.onDestructive, c.destructive);
      check(c.onPrimaryContainer, c.primaryContainer);
      final tooltip = theme.tooltipTheme;
      check(
        tooltip.textStyle!.color!,
        (tooltip.decoration as BoxDecoration).color!,
      );
      expect(tooltip.waitDuration, const Duration(milliseconds: 450));
      expect(theme.appBarTheme.titleTextStyle?.fontSize, 15);
      check(theme.appBarTheme.titleTextStyle!.color!, c.surface);
      expect(theme.dialogTheme.titleTextStyle?.fontSize, 16);
      check(theme.dialogTheme.titleTextStyle!.color!, c.panel);
    });
  }
}
