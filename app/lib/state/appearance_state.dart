import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../themes/theme_pack.dart';
import '../ui/theme/accent.dart';

/// 外观设置。只有一个主题（Deep⊙ne），没有主题选择或切换；这里只保留
/// 「已加载」标记，供启动路径判断。
class AppearanceSettings {
  const AppearanceSettings({this.loaded = true});

  final bool loaded;
}

class AppearanceController extends Notifier<AppearanceSettings> {
  /// 当前配色的浅色主色(ARGB),给原生通知的强调色读
  /// (`DynamicColorPlugin.kt` 的 `ThemeAccent`)。
  static const notifyColorKey = 'appearance.notify_color';

  @override
  AppearanceSettings build() => const AppearanceSettings();
}

final appearanceProvider = NotifierProvider<AppearanceController, AppearanceSettings>(AppearanceController.new);

/// 唯一的主题：Deep⊙ne。它编译在应用里，不读磁盘、不读偏好设置，也不从
/// 主题包/创意工坊加载，所以重装、重置、清数据后都还是它。
final activeThemePackProvider = Provider<ThemePack>((ref) => ThemePack.deepOne);

/// Deep⊙ne 没有包内动态字体。
final activeThemeFontsProvider = Provider<Map<String, String>>((ref) => const {});

/// 唯一的配色：Deep⊙ne 的强调色。
final accentProvider = Provider<AppAccent>((ref) {
  final accent = AppAccent.fromThemePack(ThemePack.deepOne);
  unawaited(_publishNotifyColor(accent));
  return accent;
});

int? _published;

/// 原生通知读这个值给小图标着色;只在变了时写。
Future<void> _publishNotifyColor(AppAccent accent) async {
  final argb = accent.seed.toARGB32();
  if (_published == argb) return;
  _published = argb;
  try {
    await (await SharedPreferences.getInstance()).setInt(AppearanceController.notifyColorKey, argb);
  } catch (_) {
    // Tests: no backend.
  }
}
