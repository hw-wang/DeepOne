// 「问 AI」: a question about the app, put in a new conversation's composer
// (not sent) so the agent answers it from the bundled user guide
// (docs/guide, shipped as plain pages in assets/guide/). The UI side — closing
// the pages and handing the request to the chat — is ui/common/ask_ai.dart; the
// design is docs/design/risk-notices-and-ask-ai.md §4.
//
// The guide reaches the agent as an attachment: the matching page from the
// app's assets rides along with the question. A host that takes no files gets
// the question alone, and a line above the composer saying the answer may be
// off.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'attachments.dart';
import 'compose_inbox.dart';
import 'ui_mode_state.dart';

/// What a 「问 AI」 entry asks. Each has one question and the guide page that
/// answers it; entries exist only where the guide covers the topic.
enum AskAiTopic {
  /// 设置 › 关于 › 使用帮助.
  overview,

  /// 手机操控's page and the disclosure before it is turned on.
  phoneControl,

  /// 确认方式 › 始终免确认.
  phoneAlways,

  /// 应用名单: letting DSH into a banking app, or skipping its step checks.
  appRules,

  /// 自动执行命令 and the 完全权限 preset.
  fullAccess,

  /// 访问手机文件.
  phoneFiles,

  /// The approval card's 本对话都允许.
  allowForChat,

  /// 插件's page.
  plugins,

  /// 远程主机's page.
  remote;

  String get question => switch (this) {
    overview => appL10n.askAiQuestionOverview,
    phoneControl => appL10n.askAiQuestionPhoneControl,
    phoneAlways => appL10n.askAiQuestionPhoneAlways,
    appRules => appL10n.askAiQuestionAppRules,
    fullAccess => appL10n.askAiQuestionFullAccess,
    phoneFiles => appL10n.askAiQuestionPhoneFiles,
    allowForChat => appL10n.askAiQuestionAllowForChat,
    plugins => appL10n.askAiQuestionPlugins,
    remote => appL10n.askAiQuestionRemote,
  };

  /// The page of `docs/guide/<lang>/` that answers [question].
  String get guidePage => switch (this) {
    overview || fullAccess || phoneFiles => '10-settings',
    phoneControl || phoneAlways || appRules => '04-phone-control',
    allowForChat => '01-chat',
    plugins => '08-plugins',
    remote => '03-engine-hosts',
  };
}

/// How the guide gets to the host's agent.
enum GuideRoute {
  /// The host takes files: the page rides along as an attachment.
  attachment,

  /// It doesn't: the question alone.
  none,
}

/// [GuideRoute] for the active host: this phone's engine always takes the
/// page; elsewhere it depends on whether the host takes files.
GuideRoute guideRouteFor({required bool local, required bool filesAllowed}) =>
    local || filesAllowed ? GuideRoute.attachment : GuideRoute.none;

/// Reads a bundled asset as text (tests swap in a map).
typedef GuidePageReader = Future<String> Function(String asset);

final guidePageReaderProvider = Provider<GuidePageReader>((ref) => rootBundle.loadString);

/// The asset of a guide [page] (`04-phone-control`): flat in assets/guide/,
/// prefixed with the language (tool/guide_sync.py), and with `harmony-` on
/// HarmonyOS where its page says something different.
String guidePageAsset(String page, {required bool english, bool harmony = false}) =>
    'assets/guide/${harmony ? 'harmony-' : ''}${english ? 'en' : 'zh'}-$page.md';

/// The attachment's name: `guide-phone-control.md`.
String guideAttachmentName(String page) => 'guide-${page.replaceFirst(RegExp(r'^\d+-'), '')}.md';

/// The guide page a question of the person's own (typed into settings
/// search) rides with: the settings page.
const freeQuestionGuidePage = '10-settings';

/// The composer fill for [topic] over [route]. A guide page that can't be read
/// falls back to the question alone, with the note.
Future<ComposeRequest> askAiRequest(
  AskAiTopic topic, {
  required GuideRoute route,
  required GuidePageReader read,
  bool? english,
  bool harmony = false,
}) => askAiQuestionRequest(topic.question, topic.guidePage, route: route, read: read, english: english, harmony: harmony);

/// [askAiRequest] for any [question], with [guidePage] the page that rides
/// along where the host takes files.
Future<ComposeRequest> askAiQuestionRequest(
  String question,
  String guidePage, {
  required GuideRoute route,
  required GuidePageReader read,
  bool? english,
  bool harmony = false,
}) async {
  final fallback = ComposeRequest(text: appL10n.askAiAboutApp(question), note: appL10n.askAiNoGuide);
  switch (route) {
    case GuideRoute.none:
      return fallback;
    case GuideRoute.attachment:
      String page;
      try {
        page = await read(guidePageAsset(guidePage, english: english ?? AppLocale.isEnglish, harmony: harmony));
      } catch (_) {
        // HarmonyOS says nothing different about this page: use the shared one.
        if (!harmony) return fallback;
        try {
          page = await read(guidePageAsset(guidePage, english: english ?? AppLocale.isEnglish));
        } catch (_) {
          return fallback;
        }
      }
      final file = DraftAttachment.sniff(guideAttachmentName(guidePage), Uint8List.fromList(utf8.encode(page)));
      return ComposeRequest(text: appL10n.askAiWithGuide(question), attachments: [file]);
  }
}

/// Whether 「问 AI」 entries show: not in 网页模式, where the home is the web
/// page and the native composer isn't there to take the question.
final askAiAvailableProvider = Provider<bool>((ref) => !ref.watch(uiModeProvider.select((s) => s.web)));
