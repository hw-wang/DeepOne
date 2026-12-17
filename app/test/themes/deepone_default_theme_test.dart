// Deep⊙ne is the app's built-in default theme: the new-chat copy and the
// composer hint come from it without any preference, and none of the old
// Mist Glass prompts can appear.

import 'package:dsh_app/state/appearance_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('Deep⊙ne is always active, even with stale theme-pack preferences', () async {
    SharedPreferences.setMockInitialValues({
      'appearance.theme_pack': 'user-someone-else',
      'appearance.accent_source': 'custom',
      'appearance.preset': 'dusk',
      'appearance.custom_color': 0xFF5F7A55,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(activeThemePackProvider), ThemePack.deepOne);
    expect(container.read(accentProvider), AppAccent.deepOne);
    expect(container.read(activeThemeFontsProvider), isEmpty);
  });

  testWidgets('new chat shows Deep⊙ne greeting, subtitle and composer hint', (tester) async {
    usePhoneView(tester);
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            children: [
              Expanded(
                child: ChatEmptyState(
                  connected: true,
                  onSuggestion: (_) {},
                  suggestions: const [],
                ),
              ),
              Composer(
                controller: input,
                connected: true,
                running: false,
                onSend: () {},
                onStop: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester, 8);

    expect(find.text('画龙点睛，Vibe Thinking'), findsOneWidget);
    expect(find.text('想您所想，成您所成'), findsOneWidget);
    expect(find.text('推荐您使用默认输入法的语音输入，畅所欲言…'), findsOneWidget);

    // No Mist Glass / old default copy.
    expect(find.text('中午好'), findsNothing);
    expect(find.text('早上好'), findsNothing);
    expect(find.text('下午好'), findsNothing);
    expect(find.text('晚上好'), findsNothing);
    expect(find.text('夜深了'), findsNothing);
    expect(find.text('今天想做点什么？'), findsNothing);
    expect(find.text('给 DeepOne 发消息…'), findsNothing);
  });

  testWidgets('English composer hint stays within the 30-rune theme limit', (tester) async {
    final hint = ThemePack.deepOne.components.composerHint!;
    expect(hint.en, isNotNull);
    expect(hint.en!.runes.length, lessThanOrEqualTo(30));
    final parsed = ThemePack.parse(ThemePack.deepOne.toJson());
    expect(parsed.components.composerHint, hint);
  });
}
