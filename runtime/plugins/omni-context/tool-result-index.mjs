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
// The summary is a directory plus excerpts: the first distinct non-empty lines
// as a table of contents (the model can locate a section before paying for a
// ctx_search), then the two most relevant excerpts.
const TITLE_CHARS = 120;
const TITLE_COUNT = 20;
const TITLE_SHARE = 0.4;
const SEGMENTS = 2;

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

function clipChars(text, max) {
  return text.length <= max ? text : text.slice(0, max);
}

/** Non-empty blocks of consecutive lines. A block is one paragraph, and an
 *  excerpt never crosses a blank-line boundary. */
function blocksOf(lines) {
  const blocks = [];
  let start = -1;
  for (let index = 0; index < lines.length; index += 1) {
    if (lines[index].trim() === '') {
      if (start >= 0) {
        blocks.push({ start, end: index - 1 });
        start = -1;
      }
    } else if (start < 0) {
      start = index;
    }
  }
  if (start >= 0) blocks.push({ start, end: lines.length - 1 });
  return blocks;
}

/** One excerpt of a block, anchored at `focus`: the focus line and a
 *  contiguous run of neighbours around it, within `budget` bytes, never
 *  reusing lines another excerpt already showed. */
function excerpt(lines, start, end, focus, budget, usedLines) {
  if (usedLines.has(focus) || lines[focus].trim() === '') return '';
  const picked = new Set([focus]);
  let used = bytes(clip(lines[focus], 400)) + 1;
  const add = (index) => {
    if (index < start || index > end || usedLines.has(index)) return false;
    const line = lines[index];
    if (line.trim() === '') return false;
    const clipped = clip(line, 400);
    const cost = bytes(clipped) + 1;
    if (used + cost > budget) return false;
    picked.add(index);
    used += cost;
    return true;
  };

  // Grow both ways one line at a time; a direction that no longer fits stops,
  // so the excerpt stays one contiguous run around the anchor.
  let down = focus + 1;
  let up = focus - 1;
  let downOpen = down <= end;
  let upOpen = up >= start;
  while (downOpen || upOpen) {
    if (downOpen) {
      if (add(down)) down += 1;
      else downOpen = false;
      if (down > end) downOpen = false;
    }
    if (upOpen) {
      if (add(up)) up -= 1;
      else upOpen = false;
      if (up < start) upOpen = false;
    }
  }

  for (const index of picked) usedLines.add(index);
  return [...picked]
    .sort((a, b) => a - b)
    .map((index) => clip(lines[index], 400))
    .join('\n');
}

/** The model-facing summary: a directory of the first distinct non-empty lines,
 *  then the excerpts around the lines that share words with the call target (the
 *  head when nothing matches). Both stay inside `budget` bytes. */
function bestPart(text, query, budget) {
  const lines = text.split('\n');
  const terms = termsOf(query);

  const titleBudget = Math.floor(budget * TITLE_SHARE);
  const titles = [];
  const seen = new Set();
  let titleUsed = 0;
  for (const line of lines) {
    if (titles.length >= TITLE_COUNT) break;
    const title = clipChars(line.trim(), TITLE_CHARS);
    if (title === '' || seen.has(title)) continue;
    const cost = bytes(title) + 3; // "- " + newline
    if (titleUsed + cost > titleBudget) break;
    seen.add(title);
    titles.push(title);
    titleUsed += cost;
  }
  const titleBlock = titles.length === 0 ? '' : '[章节]\n' + titles.map((title) => '- ' + title).join('\n');

  const scored = [];
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    if (line.trim() === '') continue;
    const clipped = clip(line, 400);
    const lowered = clipped.toLowerCase();
    let score = 0;
    for (const term of terms) if (lowered.includes(term)) score += 1;
    if (score > 0) scored.push({ index, score });
  }
  scored.sort((a, b) => b.score - a.score || a.index - b.index);

  const blocks = blocksOf(lines);
  const blockOf = (index) => blocks.find((block) => index >= block.start && index <= block.end);
  const usedLines = new Set();
  const segments = [];
  let remaining = budget - (titleBlock === '' ? 0 : bytes(titleBlock) + 2) - bytes('[匹配内容]\n');

  // Candidates in score order; an anchor already covered by an earlier excerpt
  // is skipped, so the excerpts are distinct windows. Without matches, the head
  // of each block stands in.
  const candidates = scored.length > 0
    ? scored.map((entry) => entry.index)
    : blocks.map((block) => block.start);
  for (const anchor of candidates) {
    if (segments.length >= SEGMENTS || remaining <= 0) break;
    if (usedLines.has(anchor)) continue;
    const block = blockOf(anchor);
    if (block === undefined) continue;
    const share = Math.floor(remaining / (SEGMENTS - segments.length));
    const segment = excerpt(lines, block.start, block.end, anchor, share, usedLines);
    if (segment === '') continue;
    segments.push(segment);
    remaining -= bytes(segment) + 2;
  }

  const sections = [];
  if (titleBlock !== '') sections.push(titleBlock);
  if (segments.length > 0) sections.push('[匹配内容]\n' + segments.join('\n\n'));
  if (sections.length === 0) return Buffer.from(text).subarray(0, budget).toString('utf8');
  return sections.join('\n\n');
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

function replacement(text, label, query) {
  const summary = bestPart(text, query, SUMMARY_BYTES);
  // Upstream passes the source label as the query; the target + tool name is
  // the same idea without needing the session's last prompt.
  const term = query.trim().slice(0, 200) || 'search';
  const search = `ctx_search({queries:[${JSON.stringify(term)}], source:${JSON.stringify(label)}})`;
  // The size tells the model how much is behind the pointer before it pays a
  // search for it: bytes, lines, and non-empty blocks.
  const lines = text.split('\n');
  const lineCount = lines.length;
  const sectionCount = blocksOf(lines).length;
  const note =
    `\n\n[context-mode] The full output (${bytes(text)} B, ${lineCount} line${lineCount === 1 ? '' : 's'}, ` +
    `${sectionCount} section${sectionCount === 1 ? '' : 's'}) is stored as ` +
    `${JSON.stringify(label)}; above are the section list and the best-matching parts. ${search} searches the whole output.`;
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
    const indexed = await indexText(ctx, exec, text, label);
    // Indexing is the promise the note makes; without it, leaving the result
    // whole is the only honest outcome.
    if (!indexed) return downstream;

    const content = [{ type: 'text', text: replacement(text, label, targetOf(exec) + ' ' + exec.name) }];
    return {
      kind: 'accept',
      content,
      ...downstream?.additionalContexts === undefined ? {} : { additionalContexts: downstream.additionalContexts },
    };
  });
}
