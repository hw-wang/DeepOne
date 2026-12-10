// Repair v4 session logs that a plugin wrote with a surface event before the
// system prompt. The persistence reader requires the first surface event to be
// a protected `system/message`; a `user/message` (the old deepone-core notice)
// written on `agent/created` occupied node 0, so the log is rejected on any
// cold read ("system/message requires a protected first surface head").
//
// This tool moves every surface event that precedes the first system/message
// to just after it, renumbers the whole log, and rewrites the seq references
// the moved window could carry. It does not invent, drop, or edit a message's
// content. A dry run is the default; pass --apply to write. Originals are kept
// as `<name>.bak-YYYYMMDD-HHMMSS`.
//
//   node /opt/dsh-app/deepone-core/tools/repair-session-logs.mjs
//   node /opt/dsh-app/deepone-core/tools/repair-session-logs.mjs --apply
//   node ... --root /root/.dsh/sessions --apply
//
// Run while the engine is stopped, or at least while the target sessions have
// no live agent: the engine caches open sessions in memory and would rewrite
// a repaired file with its own state.
//
// Exit codes: 0 nothing to do or all repaired; 1 a log could not be repaired
// (left untouched); 2 bad usage.

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SURFACE_TYPES = new Set(['system/message', 'developer/message', 'user/message', 'assistant/message', 'tool/result']);

/** Seq-bearing fields the engine writes outside message content. */
const SEQ_FIELDS = ['startSeq', 'endSeq', 'headerSeq', 'sourceEventSeq'];
const SEQ_LISTS = ['sourceEventSeqs', 'messageSeqs', 'shadowedSeqs'];

export function isSurface(event) {
  return event !== null && typeof event === 'object' && SURFACE_TYPES.has(event.type);
}

/**
 * Reorder and renumber one event list.
 * @param {object[]} events parsed events, contiguous seq starting at 0
 * @returns {{events: object[], moved: number} | null} null when already valid
 */
export function repairEvents(events) {
  const firstSystem = events.findIndex((event) => event?.type === 'system/message');
  if (firstSystem < 0) return null;
  const movedIndexes = [];
  for (let i = 0; i < firstSystem; i++) if (isSurface(events[i])) movedIndexes.push(i);
  if (movedIndexes.length === 0) return null;

  const moved = new Set(movedIndexes);
  const order = [];
  for (let i = 0; i < events.length; i++) {
    if (i === firstSystem) {
      order.push(i);
      for (const index of movedIndexes) order.push(index);
    }
    if (!moved.has(i) && i !== firstSystem) order.push(i);
  }

  const remap = new Map();
  order.forEach((oldIndex, newIndex) => remap.set(events[oldIndex].seq, newIndex));
  const renumbered = order.map((oldIndex, newIndex) => {
    const copy = structuredClone(events[oldIndex]);
    copy.seq = newIndex;
    rewriteReferences(copy, remap);
    return copy;
  });
  return { events: renumbered, moved: movedIndexes.length };
}

/** Rewrite the seq references an event may carry, without touching message text. */
export function rewriteReferences(event, remap) {
  const remapValue = (value) => (Number.isSafeInteger(value) && remap.has(value) ? remap.get(value) : value);
  const remapObject = (object) => {
    if (object === null || typeof object !== 'object' || Array.isArray(object)) return;
    for (const key of SEQ_FIELDS) if (Object.hasOwn(object, key)) object[key] = remapValue(object[key]);
    for (const key of SEQ_LISTS) {
      if (Array.isArray(object[key])) object[key] = object[key].map(remapValue);
    }
    if (object.shadowedRange && typeof object.shadowedRange === 'object') {
      for (const key of ['start', 'end']) {
        if (Object.hasOwn(object.shadowedRange, key)) object.shadowedRange[key] = remapValue(object.shadowedRange[key]);
      }
    }
  };
  remapObject(event);
  remapObject(event.data);
  if (event.surfaceOp !== null && typeof event.surfaceOp === 'object') remapObject(event.surfaceOp);
}

/**
 * Check the invariants the persistence reader enforces for the shapes this
 * tool can produce. Throws with a readable reason.
 */
export function validateRepaired(events) {
  let step = null;
  let surfaceSeen = false;
  for (const [index, event] of events.entries()) {
    if (event.seq !== index) throw new Error(`seq ${event.seq} at index ${index} is not contiguous`);
    if (event.type === 'step/start') step = { turn: event.data?.turn, step: event.data?.step };
    else if (event.type === 'step/end' || event.type === 'turn/end') step = null;
    if (!isSurface(event)) continue;
    if (!surfaceSeen) {
      surfaceSeen = true;
      if (event.type !== 'system/message') throw new Error(`first surface event is ${event.type}, not system/message`);
    }
    if (event.type === 'system/message') {
      const turn = event.data?.turn;
      const number = event.data?.step;
      if (step === null || step.turn !== turn || step.step !== number) throw new Error(`system/message at seq ${event.seq} is outside its open step`);
    }
  }
}

/** Read one zstd JSONL log: [headerLine, ...eventLines]. */
export function readLog(file) {
  const raw = zlib.zstdDecompressSync(fs.readFileSync(file)).toString('utf8');
  const lines = raw.split('\n').filter((line) => line.trim() !== '');
  if (lines.length === 0) throw new Error('empty log');
  const header = JSON.parse(lines[0]);
  const events = lines.slice(1).map((line, index) => {
    const event = JSON.parse(line);
    if (event.seq !== index) throw new Error(`event at line ${index + 2} has seq ${event.seq}`);
    return event;
  });
  return { header, events };
}

/** Serialize [header, ...events] as one zstd frame the reader accepts. */
export function writeLogBytes(header, events) {
  const text = [JSON.stringify(header), ...events.map((event) => JSON.stringify(event))].join('\n') + '\n';
  return zlib.zstdCompressSync(Buffer.from(text, 'utf8'));
}

export function titleOf(events) {
  for (const event of events) {
    if (event.type !== 'session/title') continue;
    const title = event.data?.title;
    if (typeof title === 'string' && title.trim() !== '') return title.trim();
  }
  return '';
}

/** All session log files under a sessions root. */
export function sessionFiles(root) {
  const files = [];
  if (!fs.existsSync(root)) return files;
  for (const workspace of fs.readdirSync(root, { withFileTypes: true })) {
    if (!workspace.isDirectory()) continue;
    const workspaceDir = path.join(root, workspace.name);
    for (const session of fs.readdirSync(workspaceDir, { withFileTypes: true })) {
      if (!session.isDirectory()) continue;
      for (const name of ['session.v4.jsonl.zstd', 'session.v4.jsonl']) {
        const file = path.join(workspaceDir, session.name, name);
        if (fs.existsSync(file)) files.push(file);
      }
    }
  }
  return files;
}

function timestamp() {
  const now = new Date();
  const pad = (value) => String(value).padStart(2, '0');
  return `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
}

function main(argv) {
  let apply = false;
  let root = '/root/.dsh/sessions';
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--apply') apply = true;
    else if (argv[i] === '--root') {
      root = argv[++i];
      if (!root) {
        console.error('repair-session-logs: --root needs a path');
        return 2;
      }
    } else {
      console.error(`repair-session-logs: unknown argument ${argv[i]}`);
      return 2;
    }
  }
  const files = sessionFiles(root);
  if (files.length === 0) {
    console.log(`no session logs under ${root}`);
    return 0;
  }
  let failed = 0;
  let changed = 0;
  for (const file of files) {
    let log;
    try {
      log = readLog(file);
    } catch (error) {
      console.log(`SKIP  ${file}: unreadable (${error.message})`);
      continue;
    }
    let repaired;
    try {
      repaired = repairEvents(log.events);
    } catch (error) {
      console.log(`FAIL  ${file}: ${error.message}`);
      failed++;
      continue;
    }
    if (repaired === null) continue;
    const title = titleOf(log.events) || path.basename(path.dirname(file));
    try {
      validateRepaired(repaired.events);
    } catch (error) {
      console.log(`FAIL  ${file}: ${error.message}`);
      failed++;
      continue;
    }
    changed++;
    console.log(`${apply ? 'FIX ' : 'DRY '} ${title} (${path.basename(path.dirname(file))}): moved ${repaired.moved} surface event(s) after the first system/message`);
    if (!apply) continue;
    try {
      fs.renameSync(file, `${file}.bak-${timestamp()}`);
      const temporary = `${file}.tmp-${process.pid}`;
      fs.writeFileSync(temporary, writeLogBytes(log.header, repaired.events));
      fs.renameSync(temporary, file);
    } catch (error) {
      console.log(`FAIL  ${file}: ${error.message}`);
      failed++;
    }
  }
  console.log(`${apply ? 'repaired' : 'repairable'} ${changed} of ${files.length} session log(s); ${failed} failed`);
  return failed === 0 ? 0 : 1;
}

const invokedDirectly = process.argv[1] !== undefined && import.meta.url === pathToFileURL(process.argv[1]).href;
if (invokedDirectly) process.exitCode = main(process.argv.slice(2));
