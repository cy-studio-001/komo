import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/theme/app_theme.dart';

double contrast(Color a, Color b) {
  final double l1 = a.computeLuminance();
  final double l2 = b.computeLuminance();
  final double lighter = math.max(l1, l2);
  final double darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test('default theme keeps body text readable in light and dark', () {
    final List<String> failures = <String>[];
    for (final Brightness brightness in Brightness.values) {
      final ThemeData theme = buildKomoTheme(
        brightness: brightness,
        paper: PaperTones.rice,
      );
      final ColorScheme scheme = theme.colorScheme;
      final KomoExtras extras = theme.extension<KomoExtras>()!;
      final double body = contrast(scheme.onSurface, scheme.surface);
      final double muted = contrast(scheme.onSurfaceVariant, scheme.surface);
      final double primary = contrast(scheme.primary, scheme.surface);
      final String tag = brightness.name;
      if (body < 4.5) failures.add('$tag body=$body');
      if (muted < 4.5) failures.add('$tag muted=$muted');
      if (primary < 2.4) failures.add('$tag primary=$primary');
      final ButtonStyle? filled = theme.filledButtonTheme.style;
      final Color? fill = filled?.backgroundColor?.resolve(<WidgetState>{});
      final Color? ink = filled?.foregroundColor?.resolve(<WidgetState>{});
      if (fill != null && ink != null && contrast(fill, ink) < 4.5) {
        failures.add('$tag filled-button=${contrast(fill, ink)}');
      }
      if (extras.readerPaper != PaperTones.rice.background) {
        failures.add('$tag reader paper drifted from the selected tone');
      }
    }
    expect(failures, isEmpty, reason: failures.join(', '));
  });

  test('reading paper keeps its own ink contrast', () {
    for (final PaperTone tone in PaperTones.all) {
      final double value = contrast(tone.ink, tone.background);
      expect(value, greaterThan(4.5), reason: '${tone.id} contrast=$value');
    }
  });

  test('default panels are opaque and blur-free', () {
    for (final Brightness brightness in Brightness.values) {
      final ThemeData theme = buildKomoTheme(
        brightness: brightness,
        paper: PaperTones.rice,
      );
      final KomoExtras extras = theme.extension<KomoExtras>()!;
      expect(extras.panelFill.alpha, 255);
      expect(extras.chromeFill.alpha, 255);
      expect(extras.panelFill, extras.panelFillSolid);
    }
  });

  test('every spacing and radius token is a multiple of 4 or an allowed value',
      () {
    expect(Space.xs % 4, 0);
    expect(Space.s % 4, 0);
    expect(Space.m % 4, 0);
    expect(Space.l % 4, 0);
    expect(Space.xl % 4, 0);
    expect(Space.xxl % 4, 0);
    expect(Shapes.card % 2, 0);
    expect(Shapes.dialog % 4, 0);
    expect(Motion.page.inMilliseconds, lessThanOrEqualTo(300));
    expect(Motion.panel.inMilliseconds, lessThanOrEqualTo(300));
    expect(Motion.state.inMilliseconds, lessThanOrEqualTo(300));
  });
}
