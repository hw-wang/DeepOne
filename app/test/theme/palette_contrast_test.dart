// The app's one and only theme is Deep⊙ne: light and dark must keep readable
// contrast, and the legacy Mist Glass colours must not be the default.

import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the default theme is Deep⊙ne, not Mist Glass', () {
    final light = buildLightTheme();
    final dark = buildDarkTheme();
    expect(light.colorScheme.primary, const Color(0xFFA14732));
    expect(dark.colorScheme.primary, const Color(0xFFE19784));
    expect(light.colorScheme.surface, DshPalette.mist);
    expect(light.colorScheme.onSurface, DshPalette.ink);
    expect(dark.colorScheme.surface, DshPalette.night);
    final s = light.extension<DshSurfaces>()!;
    expect(s.backdropTop, const Color(0xFFFBF6EE));
    expect(s.backdropBottom, const Color(0xFFF2E8D8));
    expect(s.glowSecondary, Colors.transparent);
    expect(s.accent, AppAccent.deepOne);
    expect(light.extension<DshThemeStyle>()!.pack, ThemePack.deepOne);
    expect(dark.extension<DshThemeStyle>()!.pack, ThemePack.deepOne);
    expect(identical(NeutralTones.forAccent(AppAccent.deepOne), NeutralTones.defaults), isTrue);
    // No Mist Glass left in the default look.
    expect(light.colorScheme.primary, isNot(const Color(0xFF4B67B4)));
    expect(s.backdropTop, isNot(const Color(0xFFEBF1FE)));
    expect(light.extension<DshThemeStyle>()!.localized(light.extension<DshThemeStyle>()!.emptyState.subtitle), '想您所想，成您所成');
  });

  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    test('Deep⊙ne ${brightness.name}: accent, text and glass contrast', () {
      final theme = dark ? buildDarkTheme() : buildLightTheme();
      final scheme = theme.colorScheme;
      final s = theme.extension<DshSurfaces>()!;
      final c = theme.extension<DshColors>()!;
      final card = Color.alphaBlend(s.card.fill, s.backdropTop);
      final grounds = [s.backdropTop, s.backdropBottom, card, scheme.surface, scheme.surfaceContainerHighest];

      for (final g in grounds) {
        expect(contrastRatio(scheme.primary, g), greaterThanOrEqualTo(3), reason: 'primary on $g');
      }
      expect(contrastRatio(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(7));
      for (final g in [s.backdropTop, s.backdropBottom, card]) {
        expect(contrastRatio(scheme.onSurface, g), greaterThanOrEqualTo(10), reason: 'onSurface on $g');
        expect(contrastRatio(scheme.onSurfaceVariant, g), greaterThanOrEqualTo(6), reason: 'variant on $g');
        expect(contrastRatio(c.textTertiary, g), greaterThanOrEqualTo(3.9), reason: 'tertiary on $g');
      }
      expect(contrastRatio(s.onUserBubble, s.userBubble), greaterThanOrEqualTo(7));
      expect(contrastRatio(c.codeWellFg, c.codeWellBg), greaterThanOrEqualTo(10));
      expect(contrastRatio(c.lineNumberFg, c.codeWellBg), greaterThanOrEqualTo(3));
    });
  }

  test('Deep⊙ne accent matches its ThemePack definition', () {
    final derived = AppAccent.fromThemePack(ThemePack.deepOne);
    expect(derived.seed, AppAccent.deepOne.seed);
    expect(derived.seedDark, AppAccent.deepOne.seedDark);
    expect(derived.tintHue, AppAccent.deepOne.tintHue);
    expect(derived.tintChroma, AppAccent.deepOne.tintChroma);
  });

  test('guard only moves lightness, and only as far as needed', () {
    const ok = Oklch(0.5, 0.1, 250);
    final kept = AppAccent.guard(
      ok,
      brightness: Brightness.light,
      surface: DshPalette.mistHighest,
      onAccent: const Color(0xFFFFFFFF),
    );
    expect(kept, ok.toColor());
    const pale = Oklch(0.8, 0.1, 90);
    final fixed = AppAccent.guard(
      pale,
      brightness: Brightness.light,
      surface: DshPalette.mistHighest,
      onAccent: const Color(0xFFFFFFFF),
    );
    final ratio = contrastRatio(const Color(0xFFFFFFFF), fixed);
    expect(ratio, greaterThanOrEqualTo(4.5));
    expect(ratio, lessThan(4.8));
    expect(Oklch.fromColor(fixed).h, closeTo(90, 4));
  });
}
