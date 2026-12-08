// Integration check for the deferred-tool load path against the real DSH
// packages: the exact developer message `load_tools` appends (built with the
// plugin's helpers) must be accepted by the real Session log and survive
// `projectToolUpdates` — the function the DeepSeek adapter calls.
//   DSH_PREFIX=/path/to/dsh node --test runtime/tests/tool-defer-projection.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { randomUUID } from 'node:crypto';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { lastRequestPosition, toolAdditionMessage } from '../plugins/deepone-core/tool-defer.mjs';

const require = createRequire(resolve(process.env.DSH_PREFIX, 'package.json'));
const { Session } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-session')));
const { projectToolUpdates } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-llm')));

const definitions = () => [
  { name: 'bash', description: 'Run a command', parameters: { type: 'object' } },
  { name: 'mcp__phone__screen', description: 'Read the screen', parameters: { type: 'object' }, deferLoading: true },
];

/** The session just before `load_tools` runs: one turn, one step, one header. */
function liveSession(headerTools) {
  const session = Session.create('tool-defer-projection');
  session.append('turn/start', { turn: 1 });
  session.append('step/start', { turn: 1, step: 1 });
  session.append('request/header', {
    reason: 'initial',
    header: { config: { provider: 'p', model: 'm' }, tools: headerTools },
  });
  return session;
}

/** Exactly what runtime/plugins/deepone-core/tool-defer.mjs appends. */
function appendLoad(session, toolNames) {
  const { turn, step, headerSeq } = lastRequestPosition(session.snapshotEvents());
  const message = toolAdditionMessage(toolNames, randomUUID());
  session.append('developer/message', { turn, step, headerSeq, message }, { surfaceOp: 'append' });
  return message;
}

test('the load_tools message is accepted and loads a deferred baseline tool', () => {
  const tools = definitions();
  const session = liveSession(tools);
  const message = appendLoad(session, ['mcp__phone__screen']);

  const history = session.toolHistory();
  assert.equal(history.updates.length, 1);
  assert.deepEqual(history.updates[0].additions.map((entry) => entry.name), ['mcp__phone__screen']);

  const projected = projectToolUpdates([message], tools, 'addition-only', history);
  assert.deepEqual(projected.tools.map((tool) => tool.name), ['bash', 'mcp__phone__screen']);
  assert.equal(projected.tools.find((tool) => tool.name === 'mcp__phone__screen').deferLoading, true);
  assert.deepEqual(projected.messages[0].content, [{ type: 'tool-addition', toolName: 'mcp__phone__screen' }]);
});

test('an addition for an already-active tool is filtered out (deferLoading is the trigger)', () => {
  const tools = definitions().map(({ deferLoading, ...tool }) => tool);
  const session = liveSession(tools);
  const message = appendLoad(session, ['mcp__phone__screen']);
  const projected = projectToolUpdates([message], tools, 'addition-only', session.toolHistory());
  assert.deepEqual(projected.messages, []);
});

test('a route without tool-update support receives expanded tools and no developer message', () => {
  const tools = definitions();
  const session = liveSession(tools);
  const message = appendLoad(session, ['mcp__phone__screen']);
  const projected = projectToolUpdates([message], tools, undefined, undefined);
  assert.deepEqual(projected.messages, [], 'a route without updates drops developer messages');
  assert.equal(projected.tools.some((tool) => 'deferLoading' in tool), false, 'an unsupported route receives every schema expanded');
});
