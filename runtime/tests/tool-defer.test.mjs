// Unit tests for runtime/plugins/deepone-core/tool-defer.mjs (defer_loading for
// low-frequency tools without a vendor patch).
//   node --test runtime/tests/tool-defer.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  apply,
  catalogText,
  compilePatterns,
  firstClause,
  globToRegExp,
  lastRequestPosition,
  matchesAny,
  toolAdditionMessage,
} from '../plugins/deepone-core/tool-defer.mjs';

const tool = (name, description = name) => ({
  name,
  description,
  parameters: { type: 'object', properties: {} },
  output: { schema: { type: 'object' }, render: () => [] },
  execute: async () => ({ content: [] }),
});

/** A fake DSH host: one global registry, one agent scope, captured hooks. */
function host({ globals = [], agentVisible = null, events = [], config = { defer: ['mcp__phone__*', 'mcp__context__ctx_stats'] } } = {}) {
  const registered = [];
  const shadows = [];
  const sections = [];
  const listeners = new Map();
  const appended = [];
  const globalView = { visible: new Map(globals.map((definition) => [definition.name, definition])) };
  const agentBase = new Map((agentVisible ?? globals).map((definition) => [definition.name, definition]));
  const agentView = () => {
    // A scoped registration shadows the agent's inherited definition of the same name.
    const visible = new Map(agentBase);
    for (const definition of shadows) visible.set(definition.name, definition);
    return { visible };
  };
  const agent = {
    id: 'agent-1',
    session: {
      snapshotEvents: () => events,
      append(type, data, options) { appended.push({ type, data, options }); return { seq: events.length + appended.length }; },
    },
    ctx: {
      inject(dependencies, callback) {
        assert.deepEqual(dependencies, ['tools']);
        callback({
          tools: {
            register(definition) {
              shadows.push(definition);
              return () => { const index = shadows.indexOf(definition); if (index >= 0) shadows.splice(index, 1); };
            },
          },
        });
        return { dispose() {} };
      },
    },
  };
  const ctx = {
    logger: { warn() {} },
    tools: {
      view(scope) { return scope === undefined ? globalView : agentView(); },
      definitions() { return [...agentView().visible.values()]; },
      register(definition) { registered.push(definition); return () => {}; },
    },
    systemPrompt: { section(section) { sections.push(section); return () => {}; } },
    effect(fn) { return fn(); },
    on(event, handler) { listeners.set(event, handler); return () => {}; },
    get(service) { return service === 'agents' ? { list: () => [agent] } : undefined; },
  };
  apply(ctx, config);
  return { ctx, agent, registered, shadows, sections, listeners, appended, agentView };
}

test('glob only treats * as a wildcard and anchors both ends', () => {
  assert.equal(globToRegExp('mcp__phone__*').test('mcp__phone__screen'), true);
  assert.equal(globToRegExp('mcp__phone__*').test('x_mcp__phone__screen'), false);
  assert.equal(globToRegExp('a.b').test('a.b'), true);
  assert.equal(globToRegExp('a.b').test('axb'), false);
  const patterns = compilePatterns(undefined);
  assert.equal(matchesAny(patterns, 'mcp__phone__tap'), true);
  assert.equal(matchesAny(patterns, 'mcp__context__ctx_search'), false);
  assert.equal(matchesAny(patterns, 'bash'), false);
});

test('an explicit deploy list replaces the defaults', () => {
  const patterns = compilePatterns(['only_this']);
  assert.equal(matchesAny(patterns, 'only_this'), true);
  assert.equal(matchesAny(patterns, 'mcp__phone__screen'), false);
});

test('firstClause stops at the first sentence and bounds the length', () => {
  assert.equal(firstClause('打开应用。后面不显示'), '打开应用');
  assert.equal(firstClause('x'.repeat(200)).length, 81);
  assert.equal(firstClause('  '), '');
});

test('a wildcard deployment defers everything outside the keep list and never load_tools', async () => {
  const globals = [tool('bash'), tool('web_search'), tool('job_output'), tool('mcp__phone__screen'), tool('load_tools')];
  const { agent, listeners, shadows } = host({
    globals,
    config: { defer: ['*'], keep: ['bash', 'web_search'] },
  });
  await listeners.get('agent/created')({ agent });
  assert.deepEqual(shadows.map((definition) => definition.name).sort(), ['job_output', 'mcp__phone__screen']);
});

test('agent/created registers deferred shadows for matching global tools only', async () => {
  const globals = [tool('mcp__phone__screen'), tool('mcp__phone__tap'), tool('mcp__context__ctx_stats'), tool('mcp__context__ctx_search'), tool('bash')];
  const { agent, shadows, listeners } = host({ globals });
  assert.equal(typeof listeners.get('agent/created'), 'function');
  await listeners.get('agent/created')({ agent });
  assert.deepEqual(shadows.map((definition) => definition.name).sort(), ['mcp__context__ctx_stats', 'mcp__phone__screen', 'mcp__phone__tap']);
  for (const definition of shadows) assert.equal(definition.deferLoading, true);
});

test('a restricted-away tool is never resurrected as a shadow', async () => {
  const globals = [tool('mcp__phone__screen'), tool('bash')];
  const visible = globals.filter((definition) => definition.name === 'bash');
  const { agent, listeners, shadows } = host({ globals, agentVisible: visible });
  await listeners.get('agent/created')({ agent });
  assert.equal(shadows.length, 0, 'the diagnostics-style allow:[] must stay empty');
});

test('load_tools appends one developer/message referencing the current header', async () => {
  const globals = [tool('mcp__phone__screen'), tool('web_search')];
  const events = [
    { seq: 1, type: 'turn/start', data: { turn: 2 } },
    { seq: 2, type: 'step/start', data: { turn: 2, step: 3 } },
    { seq: 3, type: 'request/header', data: { header: { tools: globals.map(({ output, execute, ...schema }) => schema) } } },
  ];
  const { agent, listeners, registered, appended, shadows } = host({ globals, events });
  await listeners.get('agent/created')({ agent });
  const loadTools = registered.find((definition) => definition.name === 'load_tools');
  assert.ok(loadTools, 'load_tools must be registered globally');

  const result = loadTools.execute({ tools: ['mcp__phone__screen'] }, { agent });
  assert.match(result.content[0].text, /Loaded: mcp__phone__screen/);
  assert.equal(appended.length, 1);
  assert.equal(appended[0].type, 'developer/message');
  assert.equal(appended[0].options.surfaceOp, 'append');
  assert.equal(appended[0].data.turn, 2);
  assert.equal(appended[0].data.step, 3);
  assert.equal(appended[0].data.headerSeq, 3);
  assert.deepEqual(appended[0].data.message.content, [{ type: 'tool-addition', toolName: 'mcp__phone__screen' }]);
  assert.equal(appended[0].data.message.role, 'developer');
  assert.equal(typeof appended[0].data.message.id, 'string');
  assert.equal(shadows.find((definition) => definition.name === 'mcp__phone__screen').deferLoading, true, 'loading must not remove the deferral declaration');
});

test('load_tools refuses unknown, active, and repeated names without touching the log', async () => {
  const globals = [tool('mcp__phone__screen'), tool('web_search')];
  const events = [
    { seq: 1, type: 'step/start', data: { turn: 1, step: 1 } },
    { seq: 2, type: 'request/header', data: { header: { tools: globals.map(({ output, execute, ...schema }) => schema) } } },
  ];
  const { agent, listeners, registered, appended } = host({ globals, events });
  await listeners.get('agent/created')({ agent });
  const loadTools = registered.find((definition) => definition.name === 'load_tools');
  const first = loadTools.execute({ tools: ['unknown', 'web_search'] }, { agent });
  assert.match(first.content[0].text, /unknown: not available/);
  assert.match(first.content[0].text, /web_search: already active/);
  assert.equal(appended.length, 0);
  loadTools.execute({ tools: ['mcp__phone__screen'] }, { agent });
  const again = loadTools.execute({ tools: ['mcp__phone__screen'] }, { agent });
  assert.match(again.content[0].text, /Loaded: mcp__phone__screen/);
  assert.equal(appended.length, 1, 'a repeated load must not append a second addition');
});

test('load_tools reports a deferred name that the current header has not declared yet', async () => {
  const globals = [tool('mcp__phone__screen')];
  const events = [
    { seq: 1, type: 'step/start', data: { turn: 1, step: 1 } },
    { seq: 2, type: 'request/header', data: { header: { tools: [tool('web_search')] } } },
  ];
  const { agent, listeners, registered, appended } = host({ globals, events });
  await listeners.get('agent/created')({ agent });
  const loadTools = registered.find((definition) => definition.name === 'load_tools');
  const result = loadTools.execute({ tools: ['mcp__phone__screen'] }, { agent });
  assert.match(result.content[0].text, /not in the current request header yet/);
  assert.equal(appended.length, 0);
});

test('the catalog lists deferred tools and drops loaded ones', () => {
  const definitions = [tool('mcp__phone__screen', '读取当前屏幕。细节'), tool('bash', 'run')];
  definitions[0].deferLoading = true;
  const text = catalogText(definitions);
  assert.match(text, /<deferred_tools>/);
  assert.match(text, /- mcp__phone__screen: 读取当前屏幕/);
  assert.doesNotMatch(text, /- bash/);
  assert.equal(catalogText(definitions, new Set(['mcp__phone__screen'])), '');
  assert.equal(catalogText([tool('bash')]), '');
});

test('the catalog section is wired to the scope view', async () => {
  const globals = [tool('mcp__phone__screen', 'screen')];
  const { sections, agent, listeners } = host({ globals });
  await listeners.get('agent/created')({ agent });
  const catalog = sections.find((section) => section.name === 'deepone:deferred-tools');
  assert.ok(catalog, 'the catalog section must be registered');
  assert.equal(catalog.text({ scope: undefined }), '');
  assert.match(catalog.text({ scope: agent }), /mcp__phone__screen/);
});

test('lastRequestPosition keeps the latest turn/step/header and its declarations', () => {
  const events = [
    { seq: 1, type: 'step/start', data: { turn: 1, step: 1 } },
    { seq: 2, type: 'request/header', data: { header: { tools: [{ name: 'a' }] } } },
    { seq: 3, type: 'step/start', data: { turn: 1, step: 2 } },
  ];
  assert.deepEqual(lastRequestPosition(events), { turn: 1, step: 2, headerSeq: 2, headerTools: [{ name: 'a' }] });
});

test('toolAdditionMessage mirrors the dsh-llm developer message shape', () => {
  const message = toolAdditionMessage(['a', 'b'], 'id-1');
  assert.deepEqual(message, {
    id: 'id-1',
    role: 'developer',
    content: [{ type: 'tool-addition', toolName: 'a' }, { type: 'tool-addition', toolName: 'b' }],
    source: { kind: 'tool-registry' },
  });
});
