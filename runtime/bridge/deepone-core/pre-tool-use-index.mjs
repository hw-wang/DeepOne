// pre-tool-use-index: DSH hooks bridge port of omni-dxj's
// `.claude/hooks/auto-index-large-files.mjs`.
//
// Runs as a command hook on the harness `PreToolUse` seam (payload on stdin,
// Claude Code shape). A whole-file `read` of an oversized README / settings.json
// / JSON / Markdown is denied before its bytes reach the conversation, and the
// model is told to index it with Context Mode (ctx_index) and query it with
// ctx_search, or to read it in ranges with offset / limit.
//
// Failure is open: an unknown event, an unreadable path, or any internal error
// prints nothing and exits 0, so the read proceeds. A guard must never cost the
// model its only way to read a file.
//
// Output contract (@deepseek-ai/dsh-hook-protocol): exit 0 + JSON
//   {"hookSpecificOutput":{"hookEventName":"PreToolUse",
//     "permissionDecision":"deny","permissionDecisionReason":"..."}}
// The bridge maps that to a `deny` with the reason shown to the model.

import { readFileSync, statSync } from 'node:fs';
import { basename, extname, isAbsolute, join } from 'node:path';

// Thresholds in bytes, copied from omni-dxj's hook. First matching rule wins.
const SIZE_THRESHOLD = {
  README: 2 * 1024,      // README.md
  SETTINGS: 1 * 1024,    // settings.json under .claude
  JSON: 10 * 1024,       // any other .json
  MARKDOWN: 5 * 1024,    // any other .md
};

// Same skip list as the source hook, as plain substrings.
const SKIP = ['node_modules', '_archives', '.Trash'];

const SUMMARY_LINES = 20;
const SUMMARY_READ_BYTES = 8 * 1024;

const INDEX_TOOL = 'mcp__context__ctx_index';
const SEARCH_TOOL = 'mcp__context__ctx_search';
const EXECUTE_TOOL = 'mcp__context__ctx_execute';

/** True when the payload names a whole-file read of an interesting file. */
function isCandidate(payload) {
  if (payload.hook_event_name !== 'PreToolUse') return false;
  const tool = payload.tool_name;
  if (tool !== 'read' && tool !== 'Read') return false;
  const args = payload.tool_input;
  if (args === null || typeof args !== 'object') return false;
  const file = args.file_path;
  if (typeof file !== 'string' || file === '') return false;
  // A ranged read is the documented way to work through a large file.
  if (args.offset !== undefined || args.limit !== undefined) return false;
  return !SKIP.some((segment) => file.includes(segment));
}

/**
 * The existing file for a path the model wrote.
 *
 * Under PRoot the tool sees the guest path (`/root/workspace/...`); under
 * Direct the same file may be spelled absolutely or relative to the session
 * cwd. A relative path resolves against the payload `cwd` first, then against
 * the known workspace roots, so a stat succeeds in both launch worlds.
 */
function existingPath(file, cwd) {
  const candidates = [];
  if (isAbsolute(file)) {
    candidates.push(file);
  } else {
    if (typeof cwd === 'string' && cwd !== '') candidates.push(join(cwd, file));
    const runtimeRoot = process.env.DSH_GO_RUNTIME_ROOT;
    if (typeof runtimeRoot === 'string' && runtimeRoot !== '') {
      candidates.push(join(runtimeRoot, 'root', 'workspace', file));
    }
    candidates.push(join('/root/workspace', file));
  }
  for (const candidate of candidates) {
    try {
      if (statSync(candidate).isFile()) return candidate;
    } catch {
      // Try the next spelling; a missing file is the read tool's error to report.
    }
  }
  return undefined;
}

/** The threshold for one file, or undefined when the file is not classified. */
function thresholdFor(file) {
  const name = basename(file);
  const ext = extname(file).toLowerCase();
  if (name === 'README.md') return SIZE_THRESHOLD.README;
  if (name === 'settings.json' && file.includes('.claude')) return SIZE_THRESHOLD.SETTINGS;
  if (ext === '.json') return SIZE_THRESHOLD.JSON;
  if (ext === '.md') return SIZE_THRESHOLD.MARKDOWN;
  return undefined;
}

/** The first lines, so the model can orient before choosing a query. */
function headLines(file) {
  try {
    const text = readFileSync(file, 'utf8').slice(0, SUMMARY_READ_BYTES);
    return text.split('\n').slice(0, SUMMARY_LINES).join('\n');
  } catch {
    return '';
  }
}

/** The ctx_index source label, matching the source hook: `a / b / c.md`. */
function sourceLabel(file) {
  return file.replace(/^\.\//, '').replace(/\//g, ' / ');
}

function kib(bytes) {
  return (bytes / 1024).toFixed(1) + 'KB';
}

/** The denial reason shown to the model. */
function denial(given, file, size, threshold, summary) {
  const label = sourceLabel(given);
  const shown = given === file ? given : `${given} (${file})`;
  return (
    `文件 ${basename(file)} 大小 ${kib(size)}，超过阈值 ${kib(threshold)}（${shown}）。\n\n` +
    '请先建索引，再用 ctx_search 检索：\n\n' +
    '1. 建索引：\n' +
    `   ${INDEX_TOOL}({ path: ${JSON.stringify(file)}, source: ${JSON.stringify(label)} })\n\n` +
    '2. 检索：\n' +
    `   ${SEARCH_TOOL}({ queries: ["你要找的内容"], source: ${JSON.stringify(label)} })\n\n` +
    `文件前 ${SUMMARY_LINES} 行摘要：\n${summary}\n\n` +
    '---\n' +
    '如果确实需要全文（比如要编辑），用 read 带 offset / limit 分段读取，或：\n' +
    `   ${EXECUTE_TOOL}({ language: "shell", code: ${JSON.stringify('head -50 ' + JSON.stringify(file))} })\n`
  );
}

/** The deny decision for this payload, or undefined to let the read through. */
function decide(payload) {
  if (!isCandidate(payload)) return undefined;
  const given = payload.tool_input.file_path;
  const file = existingPath(given, payload.cwd);
  if (file === undefined) return undefined;

  const threshold = thresholdFor(file);
  if (threshold === undefined) return undefined;

  let size;
  try {
    size = statSync(file).size;
  } catch {
    return undefined;
  }
  if (size <= threshold) return undefined;

  return {
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: denial(given, file, size, threshold, headLines(file)),
    },
  };
}

/** Read the whole stdin stream. */
async function readStdin() {
  const chunks = [];
  for await (const chunk of process.stdin) chunks.push(chunk);
  return Buffer.concat(chunks).toString('utf8');
}

async function main() {
  const raw = await readStdin();
  let payload;
  try {
    payload = JSON.parse(raw);
  } catch {
    return; // Not a JSON payload: nothing to gate.
  }
  if (payload === null || typeof payload !== 'object') return;

  let decision;
  try {
    decision = decide(payload);
  } catch (error) {
    // Fail open; the bridge logs a failing hook and continues anyway.
    console.error(`pre-tool-use-index: ${error instanceof Error ? error.message : String(error)}`);
    return;
  }
  if (decision !== undefined) process.stdout.write(JSON.stringify(decision));
}

await main();
