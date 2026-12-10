import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { readLog, repairEvents, rewriteReferences, validateRepaired, writeLogBytes } from '../plugins/deepone-core/tools/repair-session-logs.mjs';

const user = (text, extra = {}) => ({
  type: 'user/message',
  data: {
    id: `m-${text}`,
    role: 'user',
    content: [{ type: 'text', text }],
    source: { kind: 'user' },
  },
  surfaceOp: 'append',
  ...extra,
});
const system = (turn = 1, step = 1) => ({
  type: 'system/message',
  data: {
    turn,
    step,
    message: { id: 'sys', role: 'system', content: [{ type: 'text', text: 'prompt' }], source: { kind: 'system-prompt' } },
  },
  surfaceOp: 'append',
});

/** The shape a notice plugin produced: user/message on the empty surface, system after. */
function broken() {
  return [
    { type: 'permission/preset', seq: 0, data: { preset: 'standard' } },
    { ...user('notice'), seq: 1 },
    { type: 'turn/start', seq: 2, data: { turn: 1 } },
    { type: 'step/start', seq: 3, data: { turn: 1, step: 1 } },
    { ...system(), seq: 4 },
    { ...user('hello'), seq: 5 },
    { type: 'step/end', seq: 6, data: { turn: 1, step: 1 } },
    { type: 'turn/end', seq: 7, data: { turn: 1, reason: { kind: 'completed' } } },
  ];
}

test('moves a pre-head surface event after the system message and renumbers', () => {
  const repaired = repairEvents(broken());
  assert.ok(repaired);
  assert.equal(repaired.moved, 1);
  assert.deepEqual(
    repaired.events.map((event) => event.type),
    ['permission/preset', 'turn/start', 'step/start', 'system/message', 'user/message', 'user/message', 'step/end', 'turn/end'],
    'notice now follows the system prompt',
  );
  assert.deepEqual(repaired.events.map((event) => event.seq), [0, 1, 2, 3, 4, 5, 6, 7]);
  assert.equal(repaired.events[4].data.content[0].text, 'notice');
  assert.equal(repaired.events[5].data.content[0].text, 'hello');
  validateRepaired(repaired.events);
  assert.ok(!('surfaceOp' in repaired.events[0]), 'non-surface events are untouched');
});

test('leaves a log whose first surface event is the system message alone', () => {
  const valid = broken();
  valid.splice(1, 1);
  valid.forEach((event, index) => (event.seq = index));
  assert.equal(repairEvents(valid), null);
});

test('a log without a system message is not rewritten', () => {
  const events = [
    { type: 'turn/start', seq: 0, data: { turn: 1 } },
    { ...user('hello'), seq: 1 },
  ];
  assert.equal(repairEvents(events), null);
});

test('seq references move with the event', () => {
  const events = broken();
  events.push({
    type: 'user/message',
    seq: 8,
    data: {
      id: 'm-replaced',
      role: 'user',
      content: [{ type: 'text', text: 'replacement' }],
      source: { kind: 'compact-checkpoint' },
    },
    surfaceOp: { startSeq: 1, endSeq: 1 },
    sourceEventSeqs: [1],
  });
  const repaired = repairEvents(events);
  assert.ok(repaired);
  const replacement = repaired.events.at(-1);
  assert.deepEqual(replacement.surfaceOp, { startSeq: 4, endSeq: 4 });
  assert.deepEqual(replacement.sourceEventSeqs, [4]);
});

test('rewriteReferences touches seq fields but not message text', () => {
  const event = {
    seq: 5,
    type: 'session/title',
    data: { title: 'startSeq 3, endSeq 4', messageSeqs: [3] },
    sourceEventSeqs: [3, 4],
  };
  rewriteReferences(event, new Map([[3, 1], [4, 2]]));
  assert.deepEqual(event.data.messageSeqs, [1]);
  assert.deepEqual(event.sourceEventSeqs, [1, 2]);
  assert.equal(event.data.title, 'startSeq 3, endSeq 4');
});

test('a repaired log survives a zstd round trip', () => {
  const header = { type: 'session', version: 4, id: 'session-test' };
  const repaired = repairEvents(broken());
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'repair-log-')), 'session.v4.jsonl.zstd');
  fs.writeFileSync(file, writeLogBytes(header, repaired.events));
  const read = readLog(file);
  assert.deepEqual(read.header, header);
  assert.deepEqual(read.events.map((event) => event.seq), [0, 1, 2, 3, 4, 5, 6, 7]);
  validateRepaired(read.events);
});
