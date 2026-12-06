// post-tool-use-security: DSH hooks bridge port of omni-dxj's
// `.claude/hooks/auto-security-check.mjs`.
//
// Runs as a command hook on the harness `PostToolUse` seam (payload on stdin,
// Claude Code shape). After the model writes or edits a file, the file on disk
// is scanned for two kinds of problems:
//
//   1. hardcoded secrets — every file, line by line (api_key/password/token
//      assignments, AWS key ids, PEM private keys, sk- style keys);
//   2. risky code — gated by extension (TLS verification disabled, command
//      injection through a shell, Python shell=True / os.system, AES ECB,
//      Node createCipher/createDecipher).
//
// The source hook reported hits through `systemMessage`, which the DSH bridge
// logs and drops (`hooks-claude-code: ... systemMessage, which is not yet
// surfaced (ignored)`). This port therefore emits `hookSpecificOutput.
// additionalContext`, which the bridge turns into a user message the model
// reads after the tool result. It warns; it never blocks or undoes the write.
//
// Failure is open: an unknown event, a tool this port does not cover, an
// unreadable file, or any internal error prints nothing and exits 0.
//
// Output contract (@deepseek-ai/dsh-hook-protocol): exit 0 + JSON
//   {"hookSpecificOutput":{"hookEventName":"PostToolUse",
//     "additionalContext":"..."}}

import { readFileSync, statSync } from 'node:fs';
import { basename, extname, isAbsolute, join } from 'node:path';

/** Secret rules, any file. Copied verbatim from the source hook. */
const SECRET_RULES = [
  {
    name: 'hardcoded-secret',
    desc: '疑似明文密钥赋值',
    re: /(?:api[_\-]?key|password|passwd|secret|token|access[_\-]?key)\s*[:=]\s*["'][^"'\s]{8,}["']/i,
  },
  {
    name: 'aws-key',
    desc: 'AWS Access Key ID',
    re: /\bAKIA[0-9A-Z]{16}\b/,
  },
  {
    name: 'private-key-header',
    desc: 'PEM 私钥',
    re: /-----BEGIN\s+(?:RSA\s+)?PRIVATE KEY-----/,
  },
  {
    name: 'openai-key',
    desc: 'OpenAI / Anthropic 风格 key',
    re: /\bsk-[A-Za-z0-9]{20,}\b/,
  },
];

/** Code rules, gated by extension. Copied verbatim from the source hook. */
const CODE_RULES = [
  {
    name: 'tls-disabled',
    desc: 'TLS 证书校验被关闭',
    ext: ['.go', '.js', '.mjs', '.ts', '.py'],
    re: /\bInsecureSkipVerify\s*:\s*true\b|rejectUnauthorized\s*:\s*false|\bverify\s*=\s*False\b/,
  },
  {
    name: 'node-exec-injection',
    desc: 'Node child_process.exec 拼接命令',
    ext: ['.js', '.mjs', '.ts'],
    re: /(?<![a-zA-Z0-9_.])exec\s*\(/,
  },
  {
    name: 'go-exec-shell',
    desc: 'Go exec.Command 调用 shell',
    ext: ['.go'],
    re: /exec\.Command\(\s*"(?:sh|bash|\/bin\/sh|\/bin\/bash)"/,
  },
  {
    name: 'python-subprocess-shell',
    desc: 'Python subprocess shell=True',
    ext: ['.py'],
    re: /subprocess\.(?:run|call|Popen|check_output|check_call)\([^)]*shell\s*=\s*True/,
  },
  {
    name: 'python-os-system',
    desc: 'Python os.system',
    ext: ['.py'],
    re: /\bos\.system\s*\(/,
  },
  {
    name: 'aes-ecb',
    desc: 'AES ECB 模式（不安全）',
    ext: ['.go', '.js', '.mjs', '.ts', '.py'],
    re: /\bAES\.MODE_ECB\b|\bmodes\.ECB\s*\(|["']aes-\d+-ecb["']/,
  },
  {
    name: 'node-createcipher',
    desc: 'Node crypto.createCipher/createDecipher（无 IV）',
    ext: ['.js', '.mjs', '.ts'],
    re: /\bcrypto\.(?:createCipher|createDecipher)\b/,
  },
];

// Tools whose arguments name written files. DSH spells them lowercase; the
// capitalized forms are accepted so a Claude Code config copy keeps working.
const FILE_TOOLS = new Set(['write', 'Write', 'edit', 'Edit', 'multiedit', 'MultiEdit']);
const PATCH_TOOLS = new Set(['apply_patch', 'ApplyPatch']);

// Same skip list as the source hook.
const SKIP_SEGMENTS = ['node_modules', '_archives', '.Trash', '.git'];

const MAX_HITS_PER_RULE = 3;
const MAX_SUMMARY_LEN = 120;

// Not in the source hook: on a phone a generated multi-megabyte file would
// cost a full read and regex pass after every write. Above this, skip.
const MAX_SCAN_BYTES = 1024 * 1024;

/** True when the payload is a post-write event for a covered tool. */
function isCandidate(payload) {
  if (payload.hook_event_name !== 'PostToolUse') return false;
  const tool = payload.tool_name;
  return FILE_TOOLS.has(tool) || PATCH_TOOLS.has(tool);
}

/** True for paths the source hook skipped. */
function shouldSkipPath(file) {
  if (typeof file !== 'string' || file === '') return true;
  const norm = file.replace(/\\/g, '/');
  return SKIP_SEGMENTS.some((segment) => norm.split('/').includes(segment));
}

/**
 * Every file the call wrote.
 *
 * write/edit name one file in `file_path`; a MultiEdit-style payload may carry
 * `edits[].file_path`; apply_patch is multi-file, so the paths are read from
 * the patch headers. Paths that were deleted are not in the patch as targets.
 */
function writtenFiles(tool, args) {
  if (args === null || typeof args !== 'object') return [];
  if (PATCH_TOOLS.has(tool)) {
    const patch = args.input ?? args.patch ?? args.patch_text;
    if (typeof patch !== 'string') return [];
    const files = [];
    for (const line of patch.split(/\r?\n/)) {
      const match = /^\*\*\* (?:Update|Add) File: (.+)$/.exec(line) ||
        /^\*\*\* Move to: (.+)$/.exec(line);
      if (match) files.push(match[1].trim());
    }
    return files;
  }
  const files = [];
  if (typeof args.file_path === 'string') files.push(args.file_path);
  else if (typeof args.path === 'string') files.push(args.path); // the source hook's MultiEdit fallback
  if (Array.isArray(args.edits)) {
    for (const edit of args.edits) {
      if (edit !== null && typeof edit === 'object' && typeof edit.file_path === 'string') {
        files.push(edit.file_path);
      }
    }
  }
  return files;
}

/**
 * The existing file for a path the model wrote.
 *
 * Under PRoot the tool sees the guest path (`/root/workspace/...`); under
 * Direct a relative path resolves against the session cwd. Mirrors
 * pre-tool-use-index.mjs so both hooks agree on what "this file" means.
 */
function existingPath(file, cwd) {
  if (isAbsolute(file)) return file;
  if (typeof cwd === 'string' && cwd !== '') {
    const joined = join(cwd, file);
    try {
      if (statSync(joined).isFile()) return joined;
    } catch {
      // fall through
    }
  }
  const runtimeRoot = process.env.DSH_GO_RUNTIME_ROOT;
  if (typeof runtimeRoot === 'string' && runtimeRoot !== '') {
    const joined = join(runtimeRoot, 'root', 'workspace', file);
    try {
      if (statSync(joined).isFile()) return joined;
    } catch {
      // fall through
    }
  }
  return join('/root/workspace', file);
}

function summarize(line) {
  const s = line.trim();
  return s.length > MAX_SUMMARY_LEN ? s.slice(0, MAX_SUMMARY_LEN) + '…' : s;
}

/** Findings for one file, or an empty list. */
function scanFile(filePath) {
  let size;
  try {
    size = statSync(filePath).size;
  } catch {
    return [];
  }
  if (size > MAX_SCAN_BYTES) return [];

  let content;
  try {
    content = readFileSync(filePath, 'utf8');
  } catch {
    return [];
  }
  if (content.includes('\0')) return []; // binary

  const ext = extname(filePath).toLowerCase();
  const lines = content.split(/\r?\n/);
  const findings = [];

  for (const rule of SECRET_RULES) {
    const hits = [];
    for (const line of lines) {
      if (rule.re.test(line)) {
        hits.push(summarize(line));
        if (hits.length >= MAX_HITS_PER_RULE) break;
      }
    }
    if (hits.length) findings.push({ rule, hits });
  }

  for (const rule of CODE_RULES) {
    if (!rule.ext.includes(ext)) continue;
    const hits = [];
    for (const line of lines) {
      if (rule.re.test(line)) {
        hits.push(summarize(line));
        if (hits.length >= MAX_HITS_PER_RULE) break;
      }
    }
    if (hits.length) findings.push({ rule, hits });
  }

  return findings;
}

function describe(file, findings) {
  const body = findings
    .map(({ rule, hits }) => `- ${rule.desc}（${rule.name}）：\n${hits.map((h) => `    ${h}`).join('\n')}`)
    .join('\n');
  return `⚠️ 安全警告 [${basename(file)}]：\n${body}`;
}

/** The warning text for this payload, or undefined to stay silent. */
function decide(payload) {
  if (!isCandidate(payload)) return undefined;

  const files = writtenFiles(payload.tool_name, payload.tool_input);
  const sections = [];
  for (const given of files) {
    if (shouldSkipPath(given)) continue;
    const file = existingPath(given, payload.cwd);
    const findings = scanFile(file);
    if (findings.length === 0) continue;
    sections.push(describe(given === file ? file : given, findings));
  }
  if (sections.length === 0) return undefined;

  return {
    hookSpecificOutput: {
      hookEventName: 'PostToolUse',
      additionalContext: sections.join('\n\n'),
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
    return;
  }
  if (payload === null || typeof payload !== 'object') return;

  let warning;
  try {
    warning = decide(payload);
  } catch (error) {
    console.error(`post-tool-use-security: ${error instanceof Error ? error.message : String(error)}`);
    return;
  }
  if (warning !== undefined) process.stdout.write(JSON.stringify(warning));
}

await main();
