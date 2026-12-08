// Unit tests for runtime/plugins/omni-context/read-guard.mjs (the port of
// omni-dxj's auto-index-large-files hook to DSH's tools/pre-execute gate).
//   node --test runtime/tests/omni-context-read-guard.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { apply } from '../plugins/omni-context/read-guard.mjs';

/** A root with the files the guard classifies by name/extension. */
function workspace(context) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'omni-context-')));
  context.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const mk = (rel, bytes) => {
    const file = path.join(root, rel);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, 'x'.repeat(bytes));
    return file;
  };
  return { root, mk };
}

/** The guard as DSH registers it, with an injectable "Context Mode is connected" answer. */
function harness({ ready = true } = {}) {
  let handler;
  const ctx = {
    tools: { get: () => (ready ? Object.freeze({}) : undefined) },
    on(event, fn) {
      if (event === 'tools/pre-execute') handler = fn;
    },
  };
  apply(ctx);
  assert.equal(typeof handler, 'function', 'the plugin must register tools/pre-execute');
  return (exec) => handler(exec, () => ({ kind: 'allow' }));
}

const read = (file, extra = {}) => ({ name: 'read', arguments: { file_path: file, ...extra } });

test('a large README is denied once Context Mode is connected', (context) => {
  const { mk } = workspace(context);
  const file = mk('README.md', 3 * 1024);
  const verdict = harness()(read(file));
  assert.equal(verdict.kind, 'deny');
  assert.match(verdict.reason, /mcp__context__ctx_index/);
  assert.match(verdict.reason, /mcp__context__ctx_search/);
  assert.match(verdict.reason, /offset \/ limit/);
});

test('the denial carries the first lines so the model can orient', (context) => {
  const { mk } = workspace(context);
  const file = mk('README.md', 3 * 1024);
  fs.writeFileSync(file, 'LINE-ONE\n' + 'x'.repeat(3 * 1024));
  assert.match(harness()(read(file)).reason, /LINE-ONE/);
});

test('without Context Mode tools the read is allowed (fail open)', (context) => {
  const { mk } = workspace(context);
  const file = mk('README.md', 3 * 1024);
  assert.equal(harness({ ready: false })(read(file)).kind, 'allow');
});

test('a ranged read is allowed: offset and limit are the documented path through a big file', (context) => {
  const { mk } = workspace(context);
  const file = mk('README.md', 3 * 1024);
  assert.equal(harness()(read(file, { offset: 1 })).kind, 'allow');
  assert.equal(harness()(read(file, { limit: 100 })).kind, 'allow');
});

test('files under the thresholds, and unknown extensions, pass', (context) => {
  const { mk } = workspace(context);
  assert.equal(harness()(read(mk('README.md', 1024))).kind, 'allow');
  assert.equal(harness()(read(mk('notes.md', 4 * 1024))).kind, 'allow');
  assert.equal(harness()(read(mk('data.json', 9 * 1024))).kind, 'allow');
  assert.equal(harness()(read(mk('big.txt', 64 * 1024))).kind, 'allow');
});

test('JSON and Markdown use their own thresholds', (context) => {
  const { mk } = workspace(context);
  assert.equal(harness()(read(mk('data.json', 11 * 1024))).kind, 'deny');
  assert.equal(harness()(read(mk('notes.md', 6 * 1024))).kind, 'deny');
});

test('a .claude/settings.json is denied from 1KB', (context) => {
  const { mk } = workspace(context);
  assert.equal(harness()(read(mk('.claude/settings.json', 2 * 1024))).kind, 'deny');
});

test('node_modules, _archives and .Trash stay readable', (context) => {
  const { mk } = workspace(context);
  assert.equal(harness()(read(mk('node_modules/pkg/README.md', 8 * 1024))).kind, 'allow');
  assert.equal(harness()(read(mk('_archives/README.md', 8 * 1024))).kind, 'allow');
  assert.equal(harness()(read(mk('.Trash/notes.md', 8 * 1024))).kind, 'allow');
});

test('a missing file or a non-read tool is the pipeline’s business, not the guard’s', (context) => {
  const { root } = workspace(context);
  assert.equal(harness()(read(path.join(root, 'absent.md'))).kind, 'allow');
  assert.equal(harness()({ name: 'write', arguments: { file_path: path.join(root, 'x') } }).kind, 'allow');
  assert.equal(harness()({ name: 'read', arguments: {} }).kind, 'allow');
});
