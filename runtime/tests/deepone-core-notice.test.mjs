// Unit tests for runtime/plugins/deepone-core/notice.mjs (durable
// "core rules injected" row without an app-side gateway hook).
//   node --test runtime/tests/deepone-core-notice.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { NOTICE_TEXT, alreadyNoticed, apply, noticeMessage } from '../plugins/deepone-core/notice.mjs';

/** A fake DSH host: captured listeners plus one session log per agent. */
function host({ header = { origin: 'user' }, events = [] } = {}) {
  const listeners = new Map();
  const session = {
    header,
    snapshotEvents: () => events,
    append(type, data, options) {
      events.push({ type, data, options });
      return { seq: events.length };
    },
  };
  const ctx = {
    on(name, listener) { listeners.set(name, listener); },
    logger: { warn() {} },
  };
  return { listeners, session, events, ctx };
}

async function created(agent) {
  await agent.listeners.get('agent/created')({ agent: { session: agent.session } });
}

test('notice is one user/message with the deepone-core notice source', async () => {
  const agent = host();
  apply(agent.ctx);
  await created(agent);

  assert.equal(agent.events.length, 1);
  const [event] = agent.events;
  assert.equal(event.type, 'user/message');
  assert.deepEqual(event.options, { surfaceOp: 'append' });
  assert.equal(event.data.role, 'user');
  assert.equal(event.data.content[0].text, NOTICE_TEXT);
  assert.deepEqual(event.data.source, { kind: 'deepone-core', form: 'notice' });
});

test('a resumed or re-mounted session keeps exactly one notice', async () => {
  const agent = host();
  apply(agent.ctx);
  await created(agent);
  await created(agent);
  assert.equal(agent.events.length, 1);
  assert.equal(alreadyNoticed(agent.session), true);

  const resumed = host({ events: [agent.events[0]] });
  apply(resumed.ctx);
  await created(resumed);
  assert.equal(resumed.events.length, 1);
});

test('subagent sessions get no notice row', async () => {
  const agent = host({ header: { origin: 'subagent' } });
  apply(agent.ctx);
  await created(agent);
  assert.equal(agent.events.length, 0);

  const workflowChild = host({ header: { delegationDepth: 2 } });
  apply(workflowChild.ctx);
  await created(workflowChild);
  assert.equal(workflowChild.events.length, 0);
});

test('safe mode appends nothing', async () => {
  const previous = process.env.DSH_APP_SAFE_MODE;
  process.env.DSH_APP_SAFE_MODE = '1';
  try {
    const agent = host();
    apply(agent.ctx);
    await created(agent);
    assert.equal(agent.events.length, 0);
  } finally {
    if (previous === undefined) delete process.env.DSH_APP_SAFE_MODE;
    else process.env.DSH_APP_SAFE_MODE = previous;
  }
});

test('noticeMessage is frozen and carries a fresh id', () => {
  const a = noticeMessage();
  const b = noticeMessage();
  assert.notEqual(a.id, b.id);
  assert.equal(Object.isFrozen(a), true);
  assert.equal(a.source.form, 'notice');
});
