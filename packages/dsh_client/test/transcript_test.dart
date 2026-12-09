import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

List<DshEvent> follow(String fixture) => loadJsonl(fixture).map((v) => parseFollowFrame('s', v)).toList();

void main() {
  test('screen messages keep stable UI ids and their spoken time after a queued append', () {
    final transcript = ChatTranscript();
    final spoken = DateTime.utc(2026, 12, 1, 12).millisecondsSinceEpoch;
    final committed = spoken + const Duration(minutes: 2).inMilliseconds;
    SessionLogEvent line(int seq, String id) => SessionLogEvent.fromJson({
      'seq': seq,
      'time': committed,
      'type': 'assistant/message',
      'data': {
        'turn': 0,
        'step': seq,
        'saidAtUtc': spoken,
        'message': {
          'id': id,
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': '陪你看这一页。'},
          ],
          'source': {'kind': 'model', 'provider': 'screen-provider', 'model': 'screen-model'},
        },
      },
    });
    final screen = line(1, 'screen:session:line-id');
    transcript.apply(screen);
    transcript.apply(screen);
    transcript.apply(line(2, 'ordinary-id'));
    final items = transcript.items.cast<AssistantChatItem>();
    expect(items, hasLength(2));
    expect(items.first.id, 'a1');
    expect(items.first.key, 'm0.1');
    expect(items.first.screenLine, isTrue);
    expect(items.first.time?.millisecondsSinceEpoch, spoken);
    expect(items.last.screenLine, isFalse);
    expect(items.last.time?.millisecondsSinceEpoch, committed);
  });

  test('reply OK: user bubble then assistant answer, synthetic context hidden', () {
    final transcript = ChatTranscript();
    follow('follow_reply_ok.jsonl').forEach(transcript.apply);
    final items = transcript.items;
    expect(items, hasLength(2));
    final user = items[0] as UserChatItem;
    expect(user.text, 'Reply with exactly the word OK and nothing else.');
    expect(user.requestId, startsWith('req-'));
    final assistant = items[1] as AssistantChatItem;
    expect(assistant.text, 'OK');
    expect(assistant.streaming, isFalse);
    expect(assistant.usage!.outputTokens, 2);
    expect(transcript.running, isFalse);
    expect(transcript.title, 'Probe session');
    expect(transcript.cursor, 18);

    final verbose = ChatTranscript(showSyntheticUserMessages: true);
    follow('follow_reply_ok.jsonl').forEach(verbose.apply);
    expect(verbose.items.whereType<UserChatItem>(), hasLength(3));
  });

  test('deepone-core notice source renders as a notice, not a user bubble', () {
    final transcript = ChatTranscript();
    transcript.apply(SessionLogEvent.fromJson({
      'seq': 1,
      'time': DateTime.utc(2026, 12, 9, 13, 30).millisecondsSinceEpoch,
      'type': 'user/message',
      'data': {
        'id': 'notice-1',
        'role': 'user',
        'content': [
          {'type': 'text', 'text': '已注入 DeepOne 核心规则'},
        ],
        'source': {'kind': 'deepone-core', 'form': 'notice'},
      },
    }));
    final notice = transcript.items.single as NoticeChatItem;
    expect(notice.kind, 'core-rules');
    expect(notice.text, '已注入 DeepOne 核心规则');
    expect(transcript.items.whereType<UserChatItem>(), isEmpty);
  });

  test('live draft streams, then the durable message replaces it', () {
    final transcript = ChatTranscript();
    final events = follow('follow_reply_ok.jsonl');
    final durableIndex = events.indexWhere((e) => e is AssistantMessageEvent);
    events.take(durableIndex).forEach(transcript.apply);
    expect(transcript.running, isTrue);
    final draft = transcript.items.last as AssistantChatItem;
    expect(draft.id, startsWith('d'));
    expect(draft.text, 'OK');
    expect(draft.key, 'm1.1');
    events.skip(durableIndex).forEach(transcript.apply);
    expect(transcript.items.whereType<AssistantChatItem>().single.id, 'a16');
    expect(transcript.items.whereType<AssistantChatItem>().single.key, draft.key);
  });

  test('only the latest draft for a step owns its shared row key', () {
    final t = ChatTranscript();
    for (final id in ['first', 'second']) {
      t.apply(AssistantStreamStarted(id, 1, turn: 1, step: 1, startedAfterSeq: 0));
      t.apply(AssistantChunkEvent(id, 1, index: 0, time: DateTime(2026), chunk: TextDeltaChunk(0, id)));
    }
    expect(t.items.map((item) => item.key), ['dfirst', 'm1.1']);
    final durable = follow('follow_reply_ok.jsonl').whereType<AssistantMessageEvent>().single;
    t.apply(durable);
    // A later attempt for the same committed step must not collide with it.
    t.apply(const AssistantStreamStarted('later', 2, turn: 1, step: 1, startedAfterSeq: 16));
    t.apply(AssistantChunkEvent('later', 2, index: 0, time: DateTime(2026), chunk: const TextDeltaChunk(0, 'later')));
    expect(t.items.map((item) => item.key), ['m1.1', 'dlater']);
  });

  test('approval turn: resync keeps one transcript, tool card goes through approval', () {
    final transcript = ChatTranscript();
    final events = follow('follow_approval_with_resync.jsonl');
    final resyncIndex = events.lastIndexWhere((e) => e is SessionSnapshotEvent);
    events.take(resyncIndex).forEach(transcript.apply);
    expect(transcript.title, 'This is a test of');

    // The resync snapshot is a fresh generation: merge, rebuild the draft.
    final resync = events[resyncIndex] as SessionSnapshotEvent;
    transcript.apply(
      SessionSnapshotEvent(
        sessionId: resync.sessionId,
        header: resync.header,
        cursor: resync.cursor,
        events: resync.events,
        hasMore: resync.hasMore,
        projections: resync.projections,
        assistantRevision: resync.assistantRevision,
        activeAttempt: resync.activeAttempt,
        isResync: true,
      ),
    );
    expect(transcript.title, 'Testing approval UI with bash echo');
    final draft = transcript.items.last as AssistantChatItem;
    expect(draft.streaming, isTrue);
    expect(draft.reasoning, startsWith('The user'));

    // Apply up to the tool call, then the Host approval request.
    final callIndex = events.indexWhere((e) => e is ToolCallEvent);
    events.skip(resyncIndex + 1).take(callIndex - resyncIndex).forEach(transcript.apply);
    final call = events[callIndex] as ToolCallEvent;
    final request = ApprovalRequest(
      eventId: 'evt-1',
      sessionId: 's',
      toolName: 'bash',
      callId: call.callId,
      reason: 'escalate sandbox to danger-full-access: protocol capture test',
    );
    transcript.apply(ApprovalRequestedEvent(request));
    var tool = transcript.items.whereType<ToolChatItem>().single;
    expect(tool.status, ToolStatus.awaitingApproval);
    expect(tool.pendingApproval, same(request));
    expect(transcript.pendingApprovals.keys, ['evt-1']);

    transcript.apply(const HostRequestCancelledEvent('evt-1'));
    events.skip(callIndex + 1).forEach(transcript.apply);
    tool = transcript.items.whereType<ToolChatItem>().single;
    expect(tool.status, ToolStatus.succeeded);
    expect(tool.approvalOutcome, ApprovalOutcome.allowedOnce);
    expect(tool.resultText, 'hi\n');
    expect(tool.pendingApproval, isNull);
    final kinds = transcript.items.map((i) => i.runtimeType).toList();
    expect(kinds, [UserChatItem, AssistantChatItem, ToolChatItem, AssistantChatItem]);
    expect((transcript.items.last as AssistantChatItem).text, 'hi');
    expect(transcript.running, isFalse);
  });

  test('cancelled turn shows the interrupted prefix and a stop notice', () {
    final transcript = ChatTranscript();
    follow('follow_cancel.jsonl').forEach(transcript.apply);
    final assistant = transcript.items.whereType<AssistantChatItem>().single;
    expect(assistant.interrupted, isTrue);
    expect(assistant.text, startsWith('one two three'));
    final notice = transcript.items.last as NoticeChatItem;
    expect(notice.kind, 'aborted');
    expect(transcript.title, 'Count from 1 to 80 in words');
  });

  test('older history merges idempotently', () {
    final transcript = ChatTranscript();
    final events = follow('follow_reply_ok.jsonl');
    final snapshot = events.first as SessionSnapshotEvent;
    transcript.apply(snapshot.withEvents(snapshot.events.skip(3).toList()));
    expect(transcript.oldestSeq, 3);
    transcript.prependHistory(HistoryPage(snapshot.events.take(3).toList(), false));
    transcript.prependHistory(HistoryPage(snapshot.events.take(3).toList(), false));
    expect(transcript.oldestSeq, 0);
    expect(transcript.events.length, 5);
    expect(transcript.hasMoreHistory, isFalse);
  });

  group('inbox', () {
    Map<String, Object?> msg(String id, String text, String rpcId) => {
      'id': id,
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text},
      ],
      'source': {'kind': 'user', 'rpcId': rpcId},
    };

    SessionLogEvent splice(int seq, String target, int start, int removed, List<Map<String, Object?>> inserted) =>
        SessionLogEvent.fromJson({
          'seq': seq,
          'time': 1792700000000 + seq,
          'type': 'agent/inbox/spliced',
          'data': {'target': target, 'start': start, 'removedCount': removed, 'inserted': inserted},
        });

    ChatTranscript seeded(Map<String, Object?> inbox) {
      final base = follow('follow_reply_ok.jsonl').first as SessionSnapshotEvent;
      return ChatTranscript()..apply(
        SessionSnapshotEvent(
          sessionId: base.sessionId,
          header: base.header,
          cursor: 10,
          events: const [],
          hasMore: false,
          projections: SessionProjections(10, {'inbox': inbox}),
          assistantRevision: base.assistantRevision,
        ),
      );
    }

    test('seeded from the snapshot projection, steering first', () {
      final t = seeded({
        'next-turn': [msg('q1', '之后再做', 'r1')],
        'next-step': [msg('s1', '用 pnpm', 'r2')],
      });
      expect(
        [for (final q in t.inbox) (q.id, q.steering, q.requestId, q.text)],
        [('s1', true, 'r2', '用 pnpm'), ('q1', false, 'r1', '之后再做')],
      );
    });

    test('live splices queue, steer and claim; replayed ones are ignored', () {
      final t = seeded({'next-turn': <Object?>[], 'next-step': <Object?>[]});
      final queue = splice(11, 'next-turn', 0, 0, [msg('q1', 'a', 'r1')]);
      t.apply(queue);
      t.apply(splice(12, 'next-turn', 1, 0, [msg('q2', 'b', 'r2')]));
      expect(t.inbox.map((q) => q.id), ['q1', 'q2']);

      // updateQueue steer: removed from next-turn, appended to next-step.
      t.apply(splice(13, 'next-turn', 0, 1, []));
      t.apply(splice(14, 'next-step', 0, 0, [msg('q1', 'a', 'r1')]));
      expect([for (final q in t.inbox) (q.id, q.steering)], [('q1', true), ('q2', false)]);

      // A replay of an already-applied splice changes nothing.
      t.apply(queue);
      expect(t.inbox.map((q) => q.id), ['q1', 'q2']);

      // The turn claims the steering message.
      t.apply(splice(15, 'next-step', 0, 1, []));
      expect(t.inbox.map((q) => q.id), ['q2']);
    });
  });

  group('memory plugin background turns', () {
    SessionLogEvent event(int seq, String type, Map<String, Object?> data) =>
        SessionLogEvent.fromJson({'seq': seq, 'time': 1760000000000 + seq, 'type': type, 'data': data});

    Map<String, Object?> user(String text, String kind) => {
      'id': 'u$text',
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text},
      ],
      'source': {'kind': kind},
    };

    Map<String, Object?> reply(int turn, int step, String text, {String callId = ''}) => {
      'turn': turn,
      'step': step,
      'message': {
        'id': 'm$turn.$step',
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': text},
          if (callId.isNotEmpty) {'type': 'tool-call', 'id': callId, 'name': 'memory_remember', 'arguments': '{}'},
        ],
        'source': {'kind': 'model', 'provider': 'deepseek', 'model': 'deepseek-flash'},
      },
    };

    List<SessionLogEvent> session() => [
      event(1, 'turn/start', {'turn': 1}),
      // The first-turn snapshot shares the plugin source but belongs to the
      // person's turn: it must not hide anything.
      event(2, 'user/message', user('===== 长期记忆 =====\n...', 'plugin:meow-memory')),
      event(3, 'user/message', user('总结今天的行情', 'user')),
      event(4, 'assistant/message', reply(1, 1, '今天的行情是……')),
      event(5, 'turn/end', {
        'turn': 1,
        'reason': {'kind': 'completed'},
      }),
      event(6, 'turn/start', {'turn': 2}),
      event(7, 'user/message', user('[meow-memory-reflect] 记忆反思任务', 'plugin:meow-memory')),
      event(8, 'assistant/message', reply(2, 1, '', callId: 'call_1')),
      event(9, 'tool/call', {'turn': 2, 'step': 1, 'callId': 'call_1', 'name': 'memory_remember', 'arguments': '{}'}),
      event(10, 'tool/result', {
        'turn': 2,
        'step': 1,
        'message': {
          'id': 'r1',
          'role': 'tool',
          'toolCallId': 'call_1',
          'content': [
            {'type': 'text', 'text': 'ok'},
          ],
          'source': {'kind': 'tool'},
        },
      }),
      event(11, 'assistant/message', reply(2, 2, '已写入 3 条记忆：\n\n- **lesson**：……')),
      event(12, 'turn/end', {
        'turn': 2,
        'reason': {'kind': 'completed'},
      }),
      event(13, 'turn/start', {'turn': 3}),
      event(14, 'user/message', user('继续说', 'user')),
      event(15, 'assistant/message', reply(3, 1, '好。')),
      event(16, 'turn/end', {
        'turn': 3,
        'reason': {'kind': 'completed'},
      }),
    ];

    test('reflection turn is neither text nor tool rows in the conversation', () {
      final t = ChatTranscript();
      session().forEach(t.apply);
      final items = t.items;
      expect(items.whereType<AssistantChatItem>().map((i) => i.text), ['今天的行情是……', '好。']);
      expect(items.whereType<ToolChatItem>(), isEmpty);
      expect(items.whereType<UserChatItem>().map((i) => i.text), ['总结今天的行情', '继续说']);
    });

    test('a running reflection turn is not reported as the chat running', () {
      final t = ChatTranscript();
      final events = session();
      final beforeTurnEnd = events.take(11); // through the reflection reply
      beforeTurnEnd.forEach(t.apply);
      expect(t.running, isTrue);
      expect(t.backgroundRunning, isTrue);
      events.skip(11).forEach(t.apply);
      expect(t.running, isFalse);
      expect(t.backgroundRunning, isFalse);
    });

    test('a live draft of the reflection turn stays off screen', () {
      final t = ChatTranscript();
      session().take(7).forEach(t.apply);
      final before = t.items.length;
      t.apply(AssistantStreamStarted('a1', 1, turn: 2, step: 1, startedAfterSeq: 7));
      expect(t.backgroundRunning, isTrue);
      expect(t.items, hasLength(before));
      expect(t.items.where((i) => i.key.startsWith('m2.')), isEmpty);
      expect(t.backgroundRunning, isTrue);
    });
  });
}
