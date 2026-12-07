// Unit tests for runtime/bridge/omni-context/tool-result-index.mjs (the port of
// Context Mode's PostToolUse replacement to DSH's tools/post-execute waterfall).
//   node --test runtime/tests/omni-context-result-index.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { apply } from '../bridge/omni-context/tool-result-index.mjs';

/** The plugin as DSH registers it, with an injectable Context Mode server. */
function harness({ ready = true, indexOk = true, spill = false } = {}) {
  let handler;
  const indexed = [];
  const saved = [];
  const ctx = {
    tools: {
      get: () => (ready ? Object.freeze({}) : undefined),
      async execute(input) {
        const call = input.calls[0];
        indexed.push({ name: call.name, args: JSON.parse(call.arguments), input });
        return {
          results: [{
            callId: call.id,
            result: indexOk
              ? { isError: false, content: [{ type: 'text', text: 'Indexed.' }] }
              : { isError: true, content: [{ type: 'text', text: 'index failed' }] },
          }],
        };
      },
    },
    get(name) {
      if (name !== 'spillStore' || !spill) return undefined;
      return {
        async saveText(input) {
          saved.push(input);
          return { locator: '/tmp/dsh-spill-test/result.txt' };
        },
      };
    },
    on(event, fn) {
      if (event === 'tools/post-execute') handler = fn;
    },
  };
  apply(ctx);
  assert.equal(typeof handler, 'function', 'the plugin must register tools/post-execute');
  const accept = () => Promise.resolve({ kind: 'accept' });
  return { indexed, saved, run: (exec, result, next = accept) => handler(exec, result, next) };
}

const textResult = (text) => ({ isError: false, content: [{ type: 'text', text }], value: { text } });
const agent = { session: { header: { id: 'fixture-session' } } };

/** A 59KB news feed: a long JSON body with the two facts the model needs. */
function feed() {
  const rows = Array.from({ length: 400 }, (_, i) => `{"id":${i},"title":"market item ${i}","body":"${'x'.repeat(120)}"}`);
  rows[12] = '{"title":"11月末外汇储备 33841 亿美元"}';
  rows[220] = '{"title":"央行连续第 25 个月增持黄金"}';
  return rows.join('\n');
}

test('a 59KB web_fetch result is indexed and cut to a summary with a ctx_search pointer', async () => {
  const text = feed();
  assert.ok(Buffer.byteLength(text) > 59 * 1024);
  const h = harness();
  const decision = await h.run(
    { name: 'web_fetch', callId: 'call-12345678', arguments: { url: 'https://zhibo.sina.com.cn/api/zhibo/feed' }, agent },
    textResult(text),
  );
  assert.equal(decision.kind, 'accept');
  const shown = decision.content[0].text;
  assert.ok(Buffer.byteLength(shown) < 4096, `the model-facing text must stay small, got ${Buffer.byteLength(shown)}`);
  assert.match(shown, /ctx_search\(\{queries:\[[^\]]+\], source:"web_fetch: https:\/\/zhibo\.sina\.com\.cn\/api\/zhibo\/feed#call-1234567"/);
  assert.match(shown, /The full output \(\d+ B\)/);
  assert.match(shown, /market item 0/, 'the head of a body with no matching words is the summary');

  assert.equal(h.indexed.length, 1, 'the full output must be indexed once');
  const call = h.indexed[0];
  assert.equal(call.name, 'mcp__context__ctx_index');
  assert.equal(call.args.content, text, 'the index must receive every byte, not the summary');
  assert.equal(call.args.source, 'web_fetch: https://zhibo.sina.com.cn/api/zhibo/feed#call-1234567');
});

test('the full text is also saved through the spill store when one is loaded', async () => {
  const h = harness({ spill: true });
  const decision = await h.run(
    { name: 'bash', callId: 'call-1', arguments: { command: 'cat feed.json' }, agent },
    textResult(feed()),
  );
  assert.equal(h.saved.length, 1);
  assert.match(decision.content[0].text, /If ctx_search is not enough, the full text is at \/tmp\/dsh-spill-test\/result\.txt/);
});

test('a matching line beyond the head is the part kept for the model', async () => {
  const body = Array.from({ length: 200 }, (_, i) => `line ${i}: filler ${'y'.repeat(80)}`);
  body[150] = 'line 150: ERROR FAIL in checkout';
  const h = harness();
  const decision = await h.run(
    { name: 'bash', callId: 'call-10', arguments: { command: 'grep FAIL checkout.log' }, agent },
    textResult(body.join('\n')),
  );
  const shown = decision.content[0].text;
  assert.match(shown, /ERROR FAIL in checkout/, 'the line matching the command should be kept');
  assert.doesNotMatch(shown, /line 0: filler/, 'matching parts replace the head when words match');
});

test('downstream additional context survives the replacement', async () => {
  const h = harness();
  const note = { role: 'user', content: [{ type: 'text', text: 'downstream note' }] };
  const decision = await h.run(
    { name: 'bash', callId: 'call-11', arguments: { command: 'cat big.log' }, agent },
    textResult(feed()),
    async () => ({ kind: 'accept', additionalContexts: [note] }),
  );
  assert.deepEqual(decision.additionalContexts, [note]);
});

test('a small result passes through untouched', async () => {
  const h = harness();
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'bash', callId: 'call-2', arguments: { command: 'ls' }, agent },
    textResult('a.txt\nb.txt\n'),
    async () => downstream,
  );
  assert.equal(decision, downstream);
  assert.equal(h.indexed.length, 0);
});

test('an error result is left alone', async () => {
  const h = harness();
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'web_fetch', callId: 'call-3', arguments: { url: 'https://x' }, agent },
    { isError: true, content: [{ type: 'text', text: 'timed out' }] },
    async () => downstream,
  );
  assert.equal(decision, downstream);
  assert.equal(h.indexed.length, 0);
});

test('without Context Mode tools the result is left alone (fail open)', async () => {
  const h = harness({ ready: false });
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'bash', callId: 'call-4', arguments: { command: 'cat big.log' }, agent },
    textResult(feed()),
    async () => downstream,
  );
  assert.equal(decision, downstream);
  assert.equal(h.indexed.length, 0);
});

test('a failed index leaves the result whole rather than pointing at nothing', async () => {
  const h = harness({ indexOk: false });
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'bash', callId: 'call-5', arguments: { command: 'cat big.log' }, agent },
    textResult(feed()),
    async () => downstream,
  );
  assert.equal(decision, downstream);
});

test('a ranged read is the documented path through a big file', async () => {
  const h = harness();
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'read', callId: 'call-6', arguments: { file_path: 'big.txt', offset: 1, limit: 100 }, agent },
    textResult(feed()),
    async () => downstream,
  );
  assert.equal(decision, downstream);
  assert.equal(h.indexed.length, 0);
});

test('Context Mode calls are not re-indexed', async () => {
  const h = harness();
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'mcp__context__ctx_search', callId: 'call-7', arguments: { queries: ['x'] }, agent },
    textResult(feed()),
    async () => downstream,
  );
  assert.equal(decision, downstream);
  assert.equal(h.indexed.length, 0);
});

test('grep is indexed from the complete match value, not the capped rendering', async () => {
  const matches = Array.from({ length: 900 }, (_, i) => ({ path: 'src/a.mjs', lineNumber: i + 1, line: `match-${i}` }));
  const rendered = 'Found 250 of 900 matches\n\nsrc/a.mjs\nLine 1: match-0';
  const h = harness();
  const decision = await h.run(
    { name: 'grep', callId: 'call-8', arguments: { pattern: 'match' }, agent },
    { isError: false, content: [{ type: 'text', text: rendered }], value: { matches } },
  );
  assert.equal(h.indexed.length, 1);
  const indexed = h.indexed[0].args.content;
  assert.match(indexed, /^src\/a\.mjs:1: match-0/m);
  assert.match(indexed, /src\/a\.mjs:900: match-899/);
  assert.match(decision.content[0].text, /Found|match-0/);
});

test('an image result must reach the model whole', async () => {
  const h = harness();
  const downstream = { kind: 'accept' };
  const decision = await h.run(
    { name: 'read', callId: 'call-9', arguments: { file_path: 'shot.png' }, agent },
    { isError: false, content: [{ type: 'image', data: 'AAAA', mimeType: 'image/png' }] },
    async () => downstream,
  );
  assert.equal(decision, downstream);
});
