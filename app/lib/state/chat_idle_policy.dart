import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Default idle time before the chat switches to a new conversation.
const int chatIdleNewChatDefaultMinutes = 45;

/// Selectable idle thresholds in minutes. 0 turns the feature off.
const List<int> chatIdleNewChatOptions = [0, 30, 45, 60];

/// SharedPreferences keys for the idle-reset state (wall-clock milliseconds).
abstract final class ChatIdleKeys {
  static const minutes = 'chat.idle_new_chat_minutes';
  static const lastUserInteractionAt = 'chat.last_user_interaction_at';
  static const lastTurnEndedAt = 'chat.last_turn_ended_at';
}

/// The stored threshold when valid, else the default (45 minutes).
int normalizeChatIdleMinutes(int? value) =>
    value != null && chatIdleNewChatOptions.contains(value) ? value : chatIdleNewChatDefaultMinutes;

/// The later of the last user interaction and the last turn end.
DateTime? lastChatActivity({DateTime? lastUserInteractionAt, DateTime? lastTurnEndedAt}) {
  if (lastUserInteractionAt == null) return lastTurnEndedAt;
  if (lastTurnEndedAt == null) return lastUserInteractionAt;
  return lastUserInteractionAt.isAfter(lastTurnEndedAt) ? lastUserInteractionAt : lastTurnEndedAt;
}

/// Whether an idle conversation should switch to a new chat now.
///
/// Never while the conversation is already new (`null`), a turn is running,
/// or an approval / question waits for the person.
bool shouldIdleReset({
  required Duration idleFor,
  required Duration threshold,
  required String? currentSessionId,
  required bool running,
  required bool hasPending,
}) =>
    threshold > Duration.zero &&
    currentSessionId != null &&
    !running &&
    !hasPending &&
    idleFor >= threshold;

/// Cold-start restore check. No recorded activity (older installs) never expires.
bool chatIdleRestoreExpired({
  required int nowMs,
  required int? lastUserInteractionMs,
  required int? lastTurnEndedMs,
  required int thresholdMinutes,
}) {
  if (thresholdMinutes <= 0) return false;
  final int? last;
  if (lastUserInteractionMs == null) {
    last = lastTurnEndedMs;
  } else if (lastTurnEndedMs == null) {
    last = lastUserInteractionMs;
  } else {
    last = lastUserInteractionMs > lastTurnEndedMs ? lastUserInteractionMs : lastTurnEndedMs;
  }
  if (last == null) return false;
  return nowMs - last >= thresholdMinutes * 60 * 1000;
}

/// A one-shot notice that the idle controller switched to a new chat.
class ChatIdleResetNotice {
  const ChatIdleResetNotice({required this.fromSessionId, required this.minutes});

  final String fromSessionId;
  final int minutes;
}

class ChatIdleResetNoticeController extends Notifier<ChatIdleResetNotice?> {
  @override
  ChatIdleResetNotice? build() => null;

  void set(ChatIdleResetNotice notice) => state = notice;

  ChatIdleResetNotice? take() {
    final notice = state;
    if (notice != null) state = null;
    return notice;
  }
}

final chatIdleResetNoticeProvider = NotifierProvider<ChatIdleResetNoticeController, ChatIdleResetNotice?>(
  ChatIdleResetNoticeController.new,
);
