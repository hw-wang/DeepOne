// 设置 › 主题：Deep⊙ne 是唯一主题，没有主题包、没有配色选择；只有明暗、
// 功能图标、桌面图标、启动画面和壁纸。

import 'package:dsh_app/app.dart';
import 'package:dsh_app/state/app_icon_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/tile_style_state.dart';
import 'package:dsh_app/ui/settings/appearance/appearance_page.dart';
import 'package:dsh_app/ui/settings/appearance/tile_style_picker.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

class _Launcher extends LauncherIconChannel {
  const _Launcher();

  @override
  Future<AppIconState?> state() async => const AppIconState(current: AppIcon.mist);
}

Future<ProviderContainer> _pumpApp(WidgetTester tester) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 1700 * 2);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
      launcherIconChannelProvider.overrideWithValue(const _Launcher()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const DshApp(home: AppearancePage()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Deep⊙ne is the only theme: no theme pack or palette selector', (tester) async {
    await _pumpApp(tester);
    expect(find.text('晨雾玻璃（默认）'), findsNothing);
    expect(find.text('晨雾玻璃'), findsNothing);
    expect(find.textContaining('主题包'), findsNothing);
    expect(find.text('配色'), findsNothing);
  });

  testWidgets('mode tiles set light / dark / system', (tester) async {
    final container = await _pumpApp(tester);
    await tester.tap(find.bySemanticsLabel('深色'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).themeMode, ThemeMode.dark);
    expect(Theme.of(tester.element(find.byType(AppearancePage))).brightness, Brightness.dark);
    await tester.tap(find.bySemanticsLabel('跟随系统'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).themeMode, ThemeMode.system);
  });

  testWidgets('every picker sits on one grid: 16 from the card, 12 apart, columns aligned', (tester) async {
    await _pumpApp(tester);
    Rect cardOf(Type picker) =>
        tester.getRect(find.ancestor(of: find.byType(picker), matching: find.byType(GlassSurface)).first);
    final modeCard = cardOf(ThemeModePicker);
    final modes = [
      for (final m in ['浅色', '深色', '跟随系统']) tester.getRect(find.byKey(ValueKey('theme-mode-$m'))),
    ];
    final styles = [for (final s in TileStyle.values) tester.getRect(find.byKey(ValueKey('tile-style-${s.name}')))];
    expect(modes.first.left - modeCard.left, moreOrLessEquals(PickerGrid.inset, epsilon: 0.6));
    expect(modeCard.right - modes.last.right, moreOrLessEquals(PickerGrid.inset, epsilon: 0.6));
    for (var i = 0; i < 3; i++) {
      expect(modes[i].left, moreOrLessEquals(styles[i].left, epsilon: 0.6), reason: 'column $i');
      expect(modes[i].width, moreOrLessEquals(styles[i].width, epsilon: 0.6), reason: 'column $i');
    }
  });

  testWidgets('narrow phone, large text: nothing overflows', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(360 * 2, 780 * 2);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          launcherIconChannelProvider.overrideWithValue(const _Launcher()),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.6,
            maxScaleFactor: 1.6,
            child: const AppearancePage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
