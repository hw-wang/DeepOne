// omni-context-result-index: Context Mode's PostToolUse replacement as a native
// DSH plugin.
//
// Ports the part of Context Mode 2.2.1's Claude Code hook (`hook.mjs`,
// PostToolUse) that DSH never ran: a large tool result is indexed into the
// context-mode FTS store, and what the model reads is cut to its
// best-matching part plus a `ctx_search` pointer. The read guard next door
// handles whole-file `read`s; this covers `bash`, `web_fetch`, `grep`,
// `web_search` and MCP tools, whose results Context Mode never sees.
//
// Why a native plugin and not the hook bridge: `@deepseek-ai/dsh-hooks-claude-code`
// maps PostToolUse only to `decision: block` and `additionalContext`;
// `hook.output.updatedToolOutput` is not honored, so a command hook cannot
// replace the tool result. (The bridge is also not mounted by rtbuild.) The
// native `tools/post-execute` decision `{kind:'accept', content}` is the
// extension point that can replace the model-facing projection while keeping
// the tool's value.
//
// Failure is open, like the guard: no Context Mode tools (server not
// connected), an error result, a non-text projection, an indexing timeout, or
// any internal error leaves the result untouched. `toolSet` admission is
// checked with the same call the guard uses, so a session that cannot see
// ctx_index also cannot be handed a ctx_search pointer.

export const name = 'omni-context-result-index';
export const inject = ['tools'];

// Upstream's CTX_REPLACE_TRIGGER_BYTES default (hook.mjs: Mr = 4096).
const TRIGGER_BYTES = readLimit(process.env.CTX_REPLACE_TRIGGER_BYTES, 4096);
const INDEX_TIMEOUT_MS = 10_000;
const SUMMARY_BYTES = 3000;
const LABEL_MAX = 120;

/** Tools whose results are indexed. `read` is included because the guard only
 *  denies whole-file Markdown/JSON/README reads; a large .txt or .log read
 *  still arrives whole. Ranged reads are the documented path through a big
 *  file and are left alone, as upstream does. grep and glob are indexed from
 *  their value (the complete list), not their capped rendering. */
const TARGETS = new Set(['bash', 'web_fetch', 'web_search', 'grep', 'glob', 'read', 'fetch', 'shell', 'exec']);

const INDEX_TOOL = 'mcp__context__ctx_index';
const SEARCH_TOOL = 'mcp__context__ctx_search';
const CONTEXT_PREFIX = 'mcp__context__';

function readLimit(raw, fallback) {
  const value = Number(raw);
  return Number.isSafeInteger(value) && value > 0 ? value : fallback;
}

function bytes(text) {
  return Buffer.byteLength(text, 'utf8');
}

/** The model-facing text of a successful result, or undefined when the
 *  projection carries anything but text (images must reach the model whole). */
function textOf(result) {
  if (result === undefined || result.isError === true) return undefined;
  const blocks = result.content;
  if (!Array.isArray(blocks) || blocks.length === 0) return undefined;
  const parts = [];
  for (const block of blocks) {
    if (block === null || typeof block !== 'object' || block.type !== 'text' || typeof block.text !== 'string') return undefined;
    parts.push(block.text);
  }
  const text = parts.join('\n');
  return text === '' ? undefined : text;
}

/** The lossless text to index. grep and glob cap their rendered content but
 *  keep every item in the value; indexing the value stores the complete list,
 *  not the inline sample. */
function payloadOf(exec, result) {
  const value = result?.value;
  if (exec.name === 'grep' && Array.isArray(value?.matches)) {
    const text = value.matches.map((match) => `${match.path}:${match.lineNumber}: ${match.line}`).join('\n');
    if (text !== '') return text;
  }
  if (exec.name === 'glob' && Array.isArray(value?.paths)) {
    const text = value.paths.join('\n');
    if (text !== '') return text;
  }
  return textOf(result);
}

function toolsReady(ctx, exec) {
  try {
    const get = (tool) => exec.toolSet === undefined
      ? ctx.tools.get(tool, exec.agent)
      : ctx.tools.get(tool, exec.agent, exec.toolSet);
    return get(INDEX_TOOL) !== undefined && get(SEARCH_TOOL) !== undefined;
  } catch {
    // An API mismatch must not turn into a replacement.
    return false;
  }
}

/** The call's own target, used as the source label and the search hint. */
function targetOf(exec) {
  const args = exec.arguments;
  if (args === null || typeof args !== 'object') return '';
  for (const key of ['description', 'command', 'file_path', 'pattern', 'url', 'query', 'path']) {
    const value = args[key];
    if (typeof value === 'string' && value.trim() !== '') return value.trim().split('\n')[0];
  }
  return '';
}

function labelFor(exec) {
  const target = targetOf(exec);
  // Upstream suffixes the call identity so `source:` selects one output, not
  // every output of the same command (hook.mjs: `...#` + callId). Keep the
  // suffix inside the cap: truncating it away would merge labels.
  const suffix = typeof exec.callId === 'string' && exec.callId !== '' ? '#' + exec.callId.slice(0, 12) : '';
  const base = target === '' ? exec.name : exec.name + ': ' + target;
  return base.slice(0, Math.max(1, LABEL_MAX - suffix.length)) + suffix;
}

/** Words worth matching: ASCII tokens and CJK bigrams from the call target. */
function termsOf(query) {
  const terms = new Set();
  const text = String(query).toLowerCase().slice(0, 400);
  for (const word of text.match(/[a-z0-9_]{2,}/g) ?? []) {
    if (terms.size >= 24) break;
    terms.add(word.slice(0, 32));
  }
  for (const run of text.match(/[\u4e00-\u9fff]{2,}/g) ?? []) {
    for (let i = 0; i + 2 <= run.length && terms.size < 24; i += 1) terms.add(run.slice(i, i + 2));
  }
  return [...terms];
}

function clip(line, max) {
  return line.length * 3 <= max ? line : line.slice(0, Math.floor(max / 3));
}

/** Upstream's "best-matching part": the lines that share words with the call
 *  target, or the head when nothing matches. */
function bestPart(text, query, budget) {
  const lines = text.split('\n');
  const terms = termsOf(query);
  const scored = [];
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    if (line.trim() === '') continue;
    const clipped = clip(line, 400);
    const lowered = clipped.toLowerCase();
    let score = 0;
    for (const term of terms) if (lowered.includes(term)) score += 1;
    if (score > 0) scored.push({ index, score, text: clipped });
  }
  scored.sort((a, b) => b.score - a.score || a.index - b.index);

  const picked = new Map();
  let used = 0;
  if (scored.length > 0) {
    for (const entry of scored) {
      if (picked.size >= 6) break;
      if (used + bytes(entry.text) + 1 > budget) continue;
      picked.set(entry.index, entry.text);
      used += bytes(entry.text) + 1;
    }
  } else {
    for (let index = 0; index < lines.length && index < 20 && used < budget; index += 1) {
      if (lines[index].trim() === '') continue;
      const clipped = clip(lines[index], 400);
      if (used + bytes(clipped) + 1 > budget) break;
      picked.set(index, clipped);
      used += bytes(clipped) + 1;
    }
  }
  if (picked.size === 0) return Buffer.from(text).subarray(0, budget).toString('utf8');
  return [...picked.entries()].sort((a, b) => a[0] - b[0]).map(([, line]) => line).join('\n');
}

function timeoutSignal(signal) {
  const timeout = AbortSignal.timeout(INDEX_TIMEOUT_MS);
  if (signal === undefined) return timeout;
  try {
    return AbortSignal.any([signal, timeout]);
  } catch {
    return timeout;
  }
}

/** Index the whole text under `label`; true only when the server accepted it. */
async function indexText(ctx, exec, text, label) {
  if (exec.signal !== undefined && exec.signal.aborted) return false;
  try {
    const batch = await ctx.tools.execute({
      calls: [{
        type: 'tool-call',
        id: 'ctx-index-' + (exec.callId ?? Date.now().toString(36)),
        name: INDEX_TOOL,
        arguments: JSON.stringify({ content: text, source: label }),
      }],
      signal: timeoutSignal(exec.signal),
      ...exec.agent === undefined ? {} : { agent: exec.agent },
      ...exec.toolSet === undefined ? {} : { toolSet: exec.toolSet },
    });
    const result = batch?.results?.[0]?.result;
    return result !== undefined && result.isError !== true;
  } catch {
    return false;
  }
}

/** Optional full-text file through the spill store (the same seam
 *  dsh-spill-policy uses); returns its model-readable locator. */
async function saveFullText(ctx, exec, text) {
  try {
    const store = typeof ctx.get === 'function' ? ctx.get('spillStore') : undefined;
    if (store === undefined || typeof store.saveText !== 'function') return undefined;
    const sessionId = exec.agent?.session?.header?.id;
    if (sessionId === undefined) return undefined;
    const saved = await store.saveText({
      owner: { sessionId },
      source: { kind: 'tool', toolName: exec.name, callId: String(exec.callId ?? 'result'), label: 'result' },
      suggestedName: exec.name.replace(/[^a-zA-Z0-9._-]/g, '_') + '.txt',
      content: text,
    });
    return typeof saved?.locator === 'string' ? saved.locator : undefined;
  } catch {
    return undefined;
  }
}

function replacement(text, label, query, path) {
  const summary = bestPart(text, query, SUMMARY_BYTES);
  // Upstream passes the source label as the query; the target + tool name is
  // the same idea without needing the session's last prompt.
  const term = query.trim().slice(0, 200) || 'search';
  const search = `ctx_search({queries:[${JSON.stringify(term)}], source:${JSON.stringify(label)}})`;
  const note =
    `\n\n[context-mode] The full output (${bytes(text)} B) is stored as ` +
    `${JSON.stringify(label)}; above is the best-matching part. ${search} searches the whole output.` +
    (path === undefined ? '' : ` If ctx_search is not enough, the full text is at ${path}.`);
  return summary + note;
}

export function apply(ctx) {
  ctx.on('tools/post-execute', async (exec, result, next) => {
    const downstream = await next();
    if (downstream?.kind === 'block') return downstream;

    // Context Mode's own calls must not be indexed (that would recurse), and a
    // nested program call is summarized by its parent, not by the transcript.
    if (exec.name.startsWith(CONTEXT_PREFIX) || exec.parent !== undefined) return downstream;
    if (!TARGETS.has(exec.name) && !exec.name.startsWith('mcp__')) return downstream;
    if (exec.name === 'read') {
      const args = exec.arguments;
      if (args !== null && typeof args === 'object' && (args.offset !== undefined || args.limit !== undefined)) return downstream;
    }

    const text = payloadOf(exec, result);
    if (text === undefined) return downstream;
    if (bytes(text) <= TRIGGER_BYTES) return downstream;
    if (!toolsReady(ctx, exec)) return downstream;

    const label = labelFor(exec);
    const [indexed, path] = await Promise.all([
      indexText(ctx, exec, text, label),
      saveFullText(ctx, exec, text),
    ]);
    // Indexing is the promise the note makes; without it, leaving the result
    // whole is the only honest outcome.
    if (!indexed) return downstream;

    const content = [{ type: 'text', text: replacement(text, label, targetOf(exec) + ' ' + exec.name, path) }];
    return {
      kind: 'accept',
      content,
      ...downstream?.additionalContexts === undefined ? {} : { additionalContexts: downstream.additionalContexts },
    };
  });
}
