// Integration check for runtime/plugins/deepone-core/tool-defer.mjs against the
// real DSH registry: a scoped shadow must shadow the global of the same name,
// keep deferLoading, and leave `load_tools` able to append the tool addition.
//   DSH_PREFIX=/path/to/dsh node --test runtime/tests/tool-defer-registry.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const require = createRequire(resolve(process.env.DSH_PREFIX, 'package.json'));
const { Context } = await import(pathToFileURL(require.resolve('@deepseek-ai/cordis')));
const { SystemPrompt } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-system-prompt')));
const { ToolRuntime } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-tools')));
const { bindScopeParent, createScope, scopeTarget } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-scope')));
const toolDefer = await import(pathToFileURL(resolve(new URL('..', import.meta.url).pathname, 'plugins/deepone-core/tool-defer.mjs')));

const definition = (name) => ({
  name,
  description: `the ${name} tool`,
  parameters: { type: 'object', properties: {} },
  output: { schema: { type: 'object', properties: {} }, render: () => [] },
  execute: async () => ({}),
});

/** One fake agent with a session log just after its first request header. */
function fakeAgent(tools) {
  const appended = [];
  const events = [
    { seq: 1, type: 'step/start', data: { turn: 1, step: 1 } },
    { seq: 2, type: 'request/header', data: { header: { tools } } },
  ];
  const agent = {
    id: 'registry-agent',
    session: {
      snapshotEvents: () => events,
      append(type, data, options) { appended.push({ type, data, options }); return { seq: 99 }; },
    },
  };
  return { agent, appended };
}

test('a scoped shadow carries deferLoading and shadows the global tool', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer).await();

  const global = definition('mcp__phone__screen');
  const core = definition('web_search');
  ctx.tools.register(global);
  ctx.tools.register(core);

  const { agent } = fakeAgent([global, core]);
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.dispose());

  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });

  const view = ctx.tools.view(agent);
  const shadow = view.visible.get('mcp__phone__screen');
  assert.notEqual(shadow, global, 'the agent must see a scoped shadow, not the global definition');
  assert.equal(shadow.deferLoading, true);
  assert.equal(shadow.execute, global.execute, 'the shadow keeps the global executor');
  assert.equal(view.visible.get('web_search').deferLoading, undefined);
  assert.equal(ctx.tools.view().visible.get('mcp__phone__screen').deferLoading, undefined, 'the global view is untouched');
});

test('load_tools appends a header-referenced tool addition for a deferred tool', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer).await();

  const global = definition('mcp__phone__screen');
  ctx.tools.register(global);
  const { agent, appended } = fakeAgent([global]);
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.dispose());
  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });

  const loadTools = ctx.tools.get('load_tools');
  assert.ok(loadTools, 'load_tools is registered globally');
  const result = await loadTools.execute({ tools: ['mcp__phone__screen'] }, { agent });
  assert.match(result.content[0].text, /Loaded: mcp__phone__screen/);
  assert.equal(appended.length, 1);
  assert.equal(appended[0].type, 'developer/message');
  assert.equal(appended[0].data.headerSeq, 2);
  assert.equal(appended[0].data.turn, 1);
  assert.equal(appended[0].data.step, 1);
  assert.deepEqual(appended[0].data.message.content, [{ type: 'tool-addition', toolName: 'mcp__phone__screen' }]);
});

test('a tool that arrives after the agent is created is deferred by the rescan', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer).await();

  const global = definition('mcp__phone__screen');
  const { agent } = fakeAgent([global]);
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.dispose());
  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });
  assert.equal(ctx.tools.view(agent).visible.get('mcp__phone__screen'), undefined, 'not registered yet');

  ctx.tools.register(global);
  await new Promise((resolve) => queueMicrotask(resolve));
  await new Promise((resolve) => setTimeout(resolve, 0));
  const shadow = ctx.tools.view(agent).visible.get('mcp__phone__screen');
  assert.ok(shadow, 'the late tool is shadowed');
  assert.equal(shadow.deferLoading, true);
});

test('a second late tool refreshes the same scope without a duplicate registration', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer).await();

  const first = definition('mcp__phone__screen');
  const second = definition('mcp__phone__tap');
  ctx.tools.register(first);
  const { agent } = fakeAgent([first]);
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.dispose());
  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });
  assert.equal(ctx.tools.view(agent).visible.get('mcp__phone__screen').deferLoading, true);

  ctx.tools.register(second);
  await new Promise((resolve) => setTimeout(resolve, 0));
  const view = ctx.tools.view(agent).visible;
  assert.equal(view.get('mcp__phone__screen').deferLoading, true);
  assert.equal(view.get('mcp__phone__tap').deferLoading, true, 'the refreshed scope keeps the old shadow and adds the new one');
});

test('a tool in an ancestor preset scope is deferred by an agent-scoped shadow', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer, { defer: ['*'], keep: ['bash'] }).await();

  // Simulate a preset: its tools live in a generation scope that is the
  // agent scope's parent (dsh-agent-preset-registry binds it that way).
  const generationKey = {};
  const generation = createScope(ctx, generationKey);
  t.after(() => generation.dispose());
  const job = definition('job_output');
  const bash = definition('bash');
  generation.ctx.inject(['tools'], (scope) => {
    scope.tools.register(job);
    scope.tools.register(bash);
  });

  const { agent } = fakeAgent([job, bash]);
  const agentScope = createScope(ctx, agent);
  agent.ctx = agentScope.ctx;
  bindScopeParent(agent, generationKey);
  t.after(() => agentScope.dispose());
  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });

  const view = ctx.tools.view(agent).visible;
  assert.equal(view.get('job_output').deferLoading, true, 'the preset tool is shadowed in the agent scope');
  assert.equal(view.get('bash').deferLoading, undefined, 'the keep list stays expanded');
});

test('the catalog section lists the deferred name for the agent and stops after load', async (t) => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}).await();
  await ctx.plugin(ToolRuntime).await();
  await ctx.plugin(toolDefer).await();

  const global = definition('mcp__phone__screen');
  ctx.tools.register(global);
  const { agent } = fakeAgent([global]);
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.dispose());
  await ctx.serial(scopeTarget(agent, agent), 'agent/created', { agent, source: 'startup' });

  const section = ctx.systemPrompt.layers.global.sections.get('deepone:deferred-tools');
  assert.ok(section, 'the catalog section is active');
  assert.match(section.text({ scope: agent }), /mcp__phone__screen/);

  await ctx.tools.get('load_tools').execute({ tools: ['mcp__phone__screen'] }, { agent });
  assert.ok(!/mcp__phone__screen/.test(section.text({ scope: agent })), 'a loaded tool leaves the catalog');
});
