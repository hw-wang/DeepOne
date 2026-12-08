// omni-context-read-guard: Context Mode's hook enhancement as a native DSH plugin.
//
// Ports `.claude/hooks/auto-index-large-files.mjs` (omni-dxj): a whole-file
// `read` of a large README / JSON / Markdown is denied before it lands in the
// conversation, and the model is told to index it with Context Mode first.
// Claude Code needs a PreToolUse hook for this because Context Mode only
// intercepts files it already indexed; DSH lets the same rule live in the
// `tools/pre-execute` waterfall, so it also works on the phone runtime where
// the Claude Code hooks bridge is not mounted.
//
// Failure is open: no Context Mode tools (server not connected), an unknown or
// unreadable path, or any internal error lets the read through. A guard must
// never cost the model its only way to read a file.
//
// Two divergences from the source hook are deliberate: a ranged read
// (`offset`/`limit`) is allowed because it is the documented way through a big
// file, and the denial's ctx_search example uses 2.2.1's `queries` array — the
// source's `ctx_search({ query, scope })` is rejected by this server's schema.

import { closeSync, openSync, readSync, statSync } from 'node:fs';
import { basename, isAbsolute, join } from 'node:path';

export const name = 'omni-context-read-guard';
export const inject = ['tools'];

// Mirrors omni-dxj's hook thresholds. First matching rule wins.
const RULES = [
  { matches: (file) => basename(file) === 'README.md', bytes: 2 * 1024 },
  { matches: (file) => basename(file) === 'settings.json' && file.includes('/.claude/'), bytes: 1 * 1024 },
  { matches: (file) => file.endsWith('.json'), bytes: 10 * 1024 },
  { matches: (file) => file.endsWith('.md'), bytes: 5 * 1024 },
];

const SKIP = ['/node_modules/', '/_archives/', '/.Trash/'];
const SUMMARY_LINES = 20;
const SUMMARY_READ_BYTES = 8 * 1024;

const INDEX_TOOL = 'mcp__context__ctx_index';
const SEARCH_TOOL = 'mcp__context__ctx_search';

/** The workspace in both launch worlds: guest path under PRoot, physical path under Direct. */
function workspaceCandidates(file) {
  if (isAbsolute(file)) return [file];
  const candidates = [join(process.cwd(), file)];
  const root = process.env.DSH_GO_RUNTIME_ROOT;
  if (typeof root === 'string' && root !== '') candidates.push(join(root, 'root', 'workspace', file));
  candidates.push(join('/root/workspace', file));
  return candidates;
}

/** The real path of an existing candidate, or undefined. */
function existingPath(file) {
  for (const candidate of workspaceCandidates(file)) {
    try {
      if (statSync(candidate).isFile()) return candidate;
    } catch {
      // Try the next spelling; a missing file is the read tool's error to report.
    }
  }
  return undefined;
}

function ruleFor(file) {
  return RULES.find((rule) => rule.matches(file));
}

function contextToolsReady(ctx, exec) {
  try {
    const get = (tool) => exec.toolSet === undefined
      ? ctx.tools.get(tool, exec.agent)
      : ctx.tools.get(tool, exec.agent, exec.toolSet);
    return get(INDEX_TOOL) !== undefined && get(SEARCH_TOOL) !== undefined;
  } catch {
    // An API mismatch must not turn into a read denial.
    return false;
  }
}

function headLines(file) {
  let fd;
  try {
    // Read a bounded prefix: the denial is a nudge, not a copy of the file.
    fd = openSync(file, 'r');
    const buffer = Buffer.allocUnsafe(SUMMARY_READ_BYTES);
    const read = readSync(fd, buffer, 0, SUMMARY_READ_BYTES, 0);
    return buffer.subarray(0, read).toString('utf8').split('\n').slice(0, SUMMARY_LINES).join('\n');
  } catch {
    return '';
  } finally {
    if (fd !== undefined) {
      try { closeSync(fd); } catch { /* nothing left to close */ }
    }
  }
}

function kib(bytes) {
  return (bytes / 1024).toFixed(1) + 'KB';
}

function denial(file, size, limit, summary) {
  return {
    kind: 'deny',
    reason:
      `整份读取被 Context Mode 拦下：${file} 有 ${kib(size)}，超过 ${kib(limit)} 阈值。\n\n` +
      '先建索引再检索（ctx_search 默认检索当前工作区）：\n' +
      `  ${INDEX_TOOL}({ path: "${file}" })\n` +
      `  ${SEARCH_TOOL}({ queries: ["要找的内容"] })\n\n` +
      '需要原文片段时，用 read 带 offset / limit 分段读，或：\n' +
      `  mcp__context__ctx_execute({ language: "shell", code: "sed -n '1,80p' '${file}'" })\n\n` +
      `文件前 ${SUMMARY_LINES} 行：\n${summary}`,
  };
}

/** The pre-execute gate for one call, or undefined to let the pipeline continue. */
function gate(ctx, exec) {
  if (exec.name !== 'read') return undefined;
  const args = exec.arguments;
  if (args === null || typeof args !== 'object') return undefined;
  const file = args.file_path;
  if (typeof file !== 'string' || file === '') return undefined;
  // A ranged read is the documented way to work through a large file.
  if (args.offset !== undefined || args.limit !== undefined) return undefined;

  const existing = existingPath(file);
  if (existing === undefined) return undefined;
  if (SKIP.some((segment) => existing.includes(segment))) return undefined;
  const rule = ruleFor(existing);
  if (rule === undefined) return undefined;

  let size;
  try {
    size = statSync(existing).size;
  } catch {
    return undefined;
  }
  if (size <= rule.bytes) return undefined;
  if (!contextToolsReady(ctx, exec)) return undefined;

  return denial(existing, size, rule.bytes, headLines(existing));
}

export function apply(ctx) {
  ctx.on('tools/pre-execute', (exec, next) => gate(ctx, exec) ?? next());
}
