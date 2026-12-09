// deepone-core-notice: leave one durable "core rules injected" notice in the
// session log, so the app can show what the gateway did to the prompt.
//
// The gateway plugin (`deepone_core_system`) prepends the cloud skill to the
// first system message of every request; the app never sees that patch. The
// old session-start message was a synthetic user message, which
// `ChatTranscript` hides (`showSyntheticUserMessages = false`), and the app
// did not map any `form` to `NoticeChatItem` outside replay/turn-end.
//
// This plugin appends exactly one `user/message` per session on
// `agent/created`:
//   source: { kind: 'deepone-core', form: 'notice' }
// `ChatTranscript` maps that source to `NoticeChatItem(kind: 'core-rules')`
// instead of a `UserChatItem`, so the row renders in the notice style and
// survives reload/replay. Subagents get no row: the notice belongs to the
// conversation the person sees, not to delegated work.
//
// Failure is contained: a missing or closed session means no row, and the
// app keeps working with the normal transcript.

import { randomUUID } from 'node:crypto';

export const name = 'deepone-core-notice';

/** The one-line row the app renders (kept short; it is also model context). */
export const NOTICE_TEXT = '已注入 DeepOne 核心规则 v1.4.4';
export const NOTICE_SOURCE = 'deepone-core';

/** A synthetic message carrying the notice marker. */
export function noticeMessage(text = NOTICE_TEXT) {
  return Object.freeze({
    id: randomUUID(),
    role: 'user',
    content: Object.freeze([Object.freeze({ type: 'text', text })]),
    source: Object.freeze({ kind: NOTICE_SOURCE, form: 'notice' }),
  });
}

/** True when this session already carries the notice (resume, re-mount). */
export function alreadyNoticed(session) {
  let events;
  try {
    events = session?.snapshotEvents?.() ?? [];
  } catch {
    return false;
  }
  for (const event of events) {
    if (event?.type !== 'user/message') continue;
    const source = event.data?.source;
    if (source?.kind === NOTICE_SOURCE && source?.form === 'notice') return true;
  }
  return false;
}

/** Delegated work (subagent, workflow child) does not own the notice row. */
function isSubagent(agent) {
  const header = agent?.session?.header;
  if (header === undefined || header === null) return false;
  if (header.origin === 'subagent') return true;
  return typeof header.delegationDepth === 'number' && header.delegationDepth > 0;
}

export function apply(ctx) {
  ctx.on('agent/created', ({ agent }) => {
    if (process.env.DSH_APP_SAFE_MODE === '1') return;
    if (isSubagent(agent)) return;
    try {
      if (alreadyNoticed(agent?.session)) return;
      agent.session.append('user/message', noticeMessage(), { surfaceOp: 'append' });
    } catch (error) {
      ctx.logger?.warn?.(`deepone-core-notice: cannot append notice: ${String(error)}`);
    }
  });
}
