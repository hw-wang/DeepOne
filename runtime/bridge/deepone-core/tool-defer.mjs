// deepone-core-tool-defer: keep low-frequency tool schemas out of every
// request until the model asks for one.
//
// DSH/DeepSeek already speak `defer_loading`: `dsh-tools` preserves
// `deferLoading: true` on a definition, `dsh-system-prompt` keeps it through
// assembly, and `dsh-llm-deepseek` sends `defer_loading: true`. What the
// runtime did not have was a deployment-side switch, so all 52-69 tools were
// expanded on every step (the report measured 55.6K chars / ~18K tokens).
//
// This plugin is that switch, with no vendor patch:
//   * On `agent/created` (and whenever the registry changes) it registers a
//     scope-local shadow of every matching global tool with
//     `deferLoading: true`. A scoped tool shadows the global of the same name,
//     so the header carries the deferred marker instead of the global
//     definition. Restrictions still win: a name the agent cannot currently
//     see is never shadowed (the diagnostics preset's `allow: []` stays empty).
//   * It publishes a short catalog of the deferred names for the system
//     prompt, so the model knows what exists without paying for the schemas.
//   * It registers `load_tools`. Calling it appends a `developer/message`
//     with `tool-addition` blocks referencing the current request header,
//     which is exactly the load path DeepSeek documents for `defer_loading`.
//     `dsh-llm`'s `projectToolUpdates` keeps that addition (the tool was not
//     "offered" while deferred) and the adapter serializes it as a system
//     `tool_addition`; the schema is available from the next step on.
//
// Failure is contained: if a shadow cannot be registered, the tool simply
// stays expanded. A deferral must never cost the model a tool.

import { randomUUID } from 'node:crypto';

export const name = 'deepone-core-tool-defer';
export const inject = ['tools', 'systemPrompt'];

/** Tool-name coverage when the deployment config omits `defer`. */
export const DEFAULT_DEFER = Object.freeze([
  // Every phone-control tool: 17 on Android, 13 on iOS, 5 on HarmonyOS.
  'mcp__phone__*',
  // Context Mode keeps execute/search/index inline; the rest are maintenance.
  'mcp__context__ctx_batch',
  'mcp__context__ctx_doctor',
  'mcp__context__ctx_purge',
  'mcp__context__ctx_resume',
  'mcp__context__ctx_stats',
  'mcp__context__ctx_upgrade',
]);

/**
 * Core tools that always stay expanded. A deployment that sets
 * `defer: ['*']` keeps this set inline and defers everything else.
 *
 * The test is whether something already in the prompt names the tool as an
 * immediate next action:
 *   - file/shell core is used on nearly every step;
 *   - `skill` turns an advertised skill name into instructions;
 *   - the Context Mode guard and result indexer tell the model to call
 *     ctx_index / ctx_search straight away, and the server instructions steer
 *     large output through ctx_execute;
 *   - meow-memory's injected system guide lists all eight memory tools, and
 *     its automatic reflection turn asks for the memory calls in one output.
 * Everything else is safe to leave behind `load_tools`.
 */
export const DEFAULT_KEEP = Object.freeze([
  'read',
  'write',
  'edit',
  'glob',
  'grep',
  'bash',
  'pwsh',
  'skill',
  'ask_user_question',
  'todo_write',
  'web_search',
  'web_fetch',
  'mcp__context__ctx_execute',
  'mcp__context__ctx_search',
  'mcp__context__ctx_index',
  'memory_remember',
  'memory_update',
  'memory_search',
  'memory_read',
  'memory_project',
  'memory_find_similar',
  'memory_home',
  'memory_dream',
]);

/** The meta tool itself can never be deferred. */
const LOAD_TOOL = 'load_tools';

/** Section placement: just before the MCP server descriptions (3100). */
const CATALOG_ORDER = 3050;
const CATALOG_NAME = 'deepone:deferred-tools';
/** DeepSeek function-name contract, same bound the MCP bridge enforces. */
const TOOL_NAME = /^[A-Za-z0-9_-]{1,64}$/;

/** Compile one `*`-glob (the only wildcard the config needs). */
export function globToRegExp(pattern) {
  const escaped = String(pattern).replace(/[.+?^${}()|[\]\\]/g, '\\$&');
  return new RegExp(`^${escaped.replaceAll('*', '.*')}$`);
}

/** Compile the configured patterns, falling back to the defaults. */
export function compilePatterns(configured) {
  const list = Array.isArray(configured) && configured.length > 0 ? configured : DEFAULT_DEFER;
  return list.filter((entry) => typeof entry === 'string' && entry.length > 0).map(globToRegExp);
}

/** Whether a tool name is in the deferred set. */
export function matchesAny(patterns, toolName) {
  return patterns.some((pattern) => pattern.test(toolName));
}

/** First clause of a tool description, for the catalog. */
export function firstClause(description, limit = 80) {
  const text = String(description ?? '').replace(/\s+/g, ' ').trim();
  if (text.length === 0) return '';
  const stop = text.slice(0, limit).search(/[。！？.!?]/);
  if (stop > 0) return text.slice(0, stop);
  return text.length > limit ? `${text.slice(0, limit)}…` : text;
}

/** The catalog text for one scope, or '' when nothing is deferred. */
export function catalogText(definitions, loaded) {
  const deferred = definitions.filter((definition) =>
    definition.deferLoading === true && !(loaded?.has(definition.name)));
  if (deferred.length === 0) return '';
  return [
    '<deferred_tools>',
    'These tools exist but their schemas are not loaded. Call load_tools with the exact name to load one; it becomes available on the next step. Do not guess a deferred tool\'s arguments before loading it.',
    ...deferred.map((definition) => `- ${definition.name}: ${firstClause(definition.description)}`),
    '</deferred_tools>',
  ].join('\n');
}

/** The latest turn, step, and request-header sequence in a session log. */
export function lastRequestPosition(events) {
  let turn;
  let step;
  let headerSeq;
  let headerTools;
  for (const event of events) {
    if (event.type === 'step/start') {
      turn = event.data.turn;
      step = event.data.step;
    } else if (event.type === 'request/header') {
      headerSeq = event.seq;
      headerTools = event.data.header?.tools ?? [];
    }
  }
  return { turn, step, headerSeq, headerTools };
}

/** A developer message carrying tool-addition blocks. Mirrors dsh-llm's factory. */
export function toolAdditionMessage(toolNames, uuid) {
  return {
    id: uuid,
    role: 'developer',
    content: toolNames.map((toolName) => ({ type: 'tool-addition', toolName })),
    source: { kind: 'tool-registry' },
  };
}

export function apply(ctx, config = {}) {
  const patterns = compilePatterns(config.defer);
  const keep = Array.isArray(config.keep) && config.keep.length > 0
    ? config.keep.filter((entry) => typeof entry === 'string').map(globToRegExp)
    : DEFAULT_KEEP.map(globToRegExp);
  const isDeferred = (toolName) => toolName !== LOAD_TOOL
    && matchesAny(patterns, toolName)
    && !matchesAny(keep, toolName);
  /** agent -> { fiber, desired: [name, definition][] } */
  const shadows = new WeakMap();
  /** agent -> Set<toolName> already loaded through load_tools */
  const loaded = new WeakMap();
  /** Per-agent reconcile chains: a scope cannot drop its shadow while the next mounts. */
  const chains = new WeakMap();
  /** Agents with a deferred microtask reconcile queued. */
  const scheduled = new WeakSet();

  const loadedFor = (agent) => {
    let set = loaded.get(agent);
    if (set === undefined) {
      set = new Set();
      // A restored session already carries additions; start from those so the
      // catalog never re-lists a tool the model loaded before the restart.
      try {
        for (const update of agent.session.toolHistory().updates) {
          for (const tool of update.additions) set.add(tool.name);
        }
      } catch {
        // No folded history yet: nothing has been loaded.
      }
      loaded.set(agent, set);
    }
    return set;
  };

  function desiredShadows(agent, current) {
    // The agent view already merges the global layer with the preset's
    // ancestor scope, so this covers MCP tools and the standard preset's
    // file/web/job tools alike.
    const visible = ctx.tools.view(agent);
    const tracked = new Set((current?.desired ?? []).map(([toolName]) => toolName));
    const desired = [];
    for (const [toolName, definition] of visible.visible) {
      if (!isDeferred(toolName)) continue;
      if (definition.deferLoading === true) {
        // Already deferred: ours (keep the name so a refresh re-mounts it) or
        // another plugin's (leave it alone, but it stays loadable).
        if (tracked.has(toolName)) desired.push([toolName, definition]);
        continue;
      }
      desired.push([toolName, definition]);
    }
    return desired;
  }

  /** The preset revision an agent is bound to, when the registry is mounted. */
  function presetOf(agent) {
    try {
      return ctx.get('agentPresets')?.composedPreset?.(agent.ctx);
    } catch {
      return undefined;
    }
  }

  // Names identify the set. A re-synced definition keeps its first shadow,
  // which is the schema the model was given; re-registering would churn the
  // request header and the prefix cache for no behaviour change.
  function sameShadows(current, desired) {
    if (current === undefined || current.desired.length !== desired.length) return false;
    return desired.every(([name], index) => current.desired[index][0] === name);
  }

  async function reconcile(agent) {
    const preset = presetOf(agent);
    let current = shadows.get(agent);
    // A preset rebind replaces the ancestor layer under our shadows. Rebuild
    // from the fresh definitions so the loaded tool calls the live plugin,
    // not the disposed generation's closure.
    if (current !== undefined && preset !== undefined && current.preset !== undefined && current.preset !== preset) {
      try { await current.fiber?.dispose?.(); } catch { /* the agent may already be gone */ }
      shadows.delete(agent);
      current = undefined;
    }
    let desired;
    try {
      desired = desiredShadows(agent, current);
    } catch {
      return; // registry not ready; the next tools/change retries
    }
    if (sameShadows(current, desired)) return;
    try { await current?.fiber?.dispose?.(); } catch { /* the agent may already be gone */ }
    if (desired.length === 0) {
      shadows.delete(agent);
      return;
    }
    const snapshot = desired;
    try {
      // A scoped registration needs a context that injected `tools`; the
      // agent's own context does not carry our inject list, so mount a fiber
      // under it (the same pattern dsh-file-reference-local uses).
      const fiber = agent.ctx.inject(['tools'], (scope) => {
        for (const [toolName, definition] of snapshot) {
          try {
            scope.tools.register({ ...definition, deferLoading: true });
          } catch (error) {
            // Keep the tool expanded rather than fail the agent.
            ctx.logger?.warn?.(`tool-defer: cannot defer "${toolName}": ${String(error)}`);
          }
        }
      });
      shadows.set(agent, { fiber, desired, preset });
    } catch (error) {
      shadows.delete(agent);
      ctx.logger?.warn?.(`tool-defer: cannot mount deferral for "${agent.id ?? 'agent'}": ${String(error)}`);
    }
  }

  /** Serialize reconciles per agent; `immediate` is awaited by agent creation. */
  function ensureAgent(agent, immediate = false) {
    if (agent === undefined) return Promise.resolve();
    const run = () => reconcile(agent).catch((error) => {
      ctx.logger?.warn?.(`tool-defer: reconcile failed: ${String(error)}`);
    });
    if (immediate) {
      const task = (chains.get(agent) ?? Promise.resolve()).then(run, run);
      chains.set(agent, task);
      return task;
    }
    if (scheduled.has(agent)) return Promise.resolve();
    scheduled.add(agent);
    queueMicrotask(() => {
      scheduled.delete(agent);
      const task = (chains.get(agent) ?? Promise.resolve()).then(run, run);
      chains.set(agent, task);
    });
    return Promise.resolve();
  }

  /** Agents announced while this plugin is loaded (the service list is a fallback). */
  const live = new Set();

  function liveAgents() {
    const agents = new Set(live);
    try {
      for (const agent of ctx.get('agents')?.list?.() ?? []) agents.add(agent);
    } catch {
      // The agent service is optional here; the created hook still tracks them.
    }
    return [...agents];
  }

  // Global catalog section: recomputed per assembly, so a loaded name leaves it.
  try {
    ctx.systemPrompt.section({
      name: CATALOG_NAME,
      order: CATALOG_ORDER,
      text: ({ scope }) => {
        if (scope === undefined) return '';
        try {
          return catalogText(ctx.tools.definitions(scope), loadedFor(scope));
        } catch {
          return '';
        }
      },
    });
  } catch (error) {
    ctx.logger?.warn?.(`tool-defer: cannot register catalog section: ${String(error)}`);
  }

  /**
   * Load deferred tools for the calling agent. Returns the value shape the
   * tool registry expects; throws only on a programming error.
   */
  function load(agent, requested) {
    const names = Array.isArray(requested) ? requested : [];
    const loadedSet = loadedFor(agent);
    const loadedNow = [];
    const seen = new Set();
    const already = [];
    const rejected = [];
    let view;
    try {
      view = ctx.tools.view(agent);
    } catch {
      throw new Error('tool registry is unavailable');
    }
    for (const raw of names) {
      const toolName = String(raw);
      if (seen.has(toolName)) continue;
      seen.add(toolName);
      if (!TOOL_NAME.test(toolName)) {
        rejected.push(`${toolName}: not a valid tool name`);
        continue;
      }
      const definition = view.visible.get(toolName);
      if (definition === undefined) {
        rejected.push(`${toolName}: not available in this session`);
        continue;
      }
      if (definition.deferLoading !== true) {
        rejected.push(`${toolName}: already active`);
        continue;
      }
      if (loadedSet.has(toolName)) {
        already.push(toolName);
        continue;
      }
      loadedNow.push(toolName);
    }

    if (loadedNow.length > 0) {
      const { turn, step, headerSeq, headerTools } = lastRequestPosition(agent.session.snapshotEvents());
      if (headerSeq === undefined || turn === undefined || step === undefined) {
        throw new Error('no request header to load a tool against');
      }
      const declared = new Set((headerTools ?? []).map((tool) => tool.name));
      const loadable = [];
      for (const toolName of loadedNow) {
        if (declared.has(toolName)) loadable.push(toolName);
        else rejected.push(`${toolName}: not in the current request header yet`);
      }
      if (loadable.length > 0) {
        agent.session.append('developer/message', {
          turn,
          step,
          headerSeq,
          message: toolAdditionMessage(loadable, randomUUID()),
        }, { surfaceOp: 'append' });
        for (const toolName of loadable) loadedSet.add(toolName);
      }
    }

    const loadedAll = [...loadedNow.filter((name) => loadedSet.has(name)), ...already];
    const text = [
      loadedAll.length > 0 ? `Loaded: ${loadedAll.join(', ')}` : 'Nothing loaded.',
      ...rejected.length > 0 ? [`Skipped: ${rejected.join('; ')}`] : [],
    ].filter(Boolean).join('\n');
    return { content: [{ type: 'text', text }] };
  }

  // One small meta tool keeps the catalog actionable.
  try {
    ctx.tools.register({
      name: 'load_tools',
      description: 'Load the schemas of deferred tools by exact name. Low-frequency tools are not expanded until loaded; call this when you need one, then use it on the next step. The deferred names are listed in <deferred_tools>.',
      parameters: {
        type: 'object',
        properties: {
          tools: {
            type: 'array',
            items: { type: 'string' },
            description: 'Exact deferred tool names to load, for example mcp__phone__screen.',
          },
        },
        required: ['tools'],
        additionalProperties: false,
      },
      output: {
        schema: {
          type: 'object',
          properties: { content: { type: 'array', items: {} } },
          required: ['content'],
          additionalProperties: false,
        },
        render(_args, value) {
          return (value.content ?? []).map((block) => ({ type: 'text', text: String(block.text ?? '') }));
        },
      },
      execute(args, exec) {
        if (exec?.agent === undefined) throw new Error('load_tools requires an agent');
        return load(exec.agent, args?.tools);
      },
    });
  } catch (error) {
    ctx.logger?.warn?.(`tool-defer: cannot register load_tools: ${String(error)}`);
  }

  // Agent creation is serial and awaited: settle the deferral before the
  // agent's first request so the header already carries the markers.
  ctx.on('agent/created', ({ agent }) => {
    live.add(agent);
    return ensureAgent(agent, true);
  });
  ctx.on('agent/disposed', ({ agent }) => live.delete(agent));
  // MCP servers register their tools asynchronously. Debounce the rescan so a
  // whole `tools/list` batch lands before the scope shadows are mounted.
  ctx.on('tools/change', () => {
    for (const agent of liveAgents()) ensureAgent(agent);
  });
  // Agents that already exist when this plugin mounts.
  for (const agent of liveAgents()) ensureAgent(agent, true);
  // Drop the scope fibers we mounted if this plugin itself unloads.
  ctx.effect(() => () => {
    for (const agent of live) {
      try { shadows.get(agent)?.fiber?.dispose?.(); } catch { /* agent teardown owns the rest */ }
    }
    live.clear();
  }, 'tool-defer cleanup');
}
