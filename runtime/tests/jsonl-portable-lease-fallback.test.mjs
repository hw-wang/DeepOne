// Contract for jsonl-portable-lease-fallback.diff: a session lease must still be
// exclusive when the filesystem cannot flock (Android shared storage is FUSE and
// answers ENOSYS). Runs the fixture twice: once with the real native flock, once
// with it stubbed to ENOSYS so the portable record is exercised.
//
// DSH_PREFIX=<patched prefix> node --test runtime/tests/jsonl-portable-lease-fallback.test.mjs
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execute = promisify(execFile);
const worker = fileURLToPath(new URL('./fixtures/portable-lease-worker.mjs', import.meta.url));

test('flock 不可用时会话写锁回落到独占创建，并保持互斥', {
  skip: !process.env.DSH_PREFIX && 'requires a prepared DSH_PREFIX',
}, async t => {
  const root = await mkdtemp(join(tmpdir(), 'dsh-portable-lease-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const invoke = async mode => {
    const { stdout } = await execute(process.execPath, [worker, mode, join(root, mode)], { env: process.env });
    return JSON.parse(stdout);
  };

  // The native flock addon ships per-platform; the build host is Linux.
  if (process.platform === 'linux') {
    const normal = (await invoke('normal')).normal;
    assert.equal(normal.lock, true, 'flock 路径仍然建出并保留 session.lock');
    assert.equal(normal.ownerWhileOpen, false, 'flock 可用时不写 .owner 记录');
  }

  const unsupported = await invoke('enosys');
  assert.equal(unsupported.fallback.ownerWhileOpen, true, 'ENOSYS 时以独占创建取得所有权');
  assert.match(unsupported.fallback.record, /^\d+\n$/, '记录持有者 pid');
  assert.equal(unsupported.fallback.ownerAfterClose, false, '释放后删除记录');

  assert.deepEqual(
    { refused: unsupported.liveHolder.refused, name: unsupported.liveHolder.name },
    { refused: true, name: 'SessionAlreadyOwnedError' },
    '持有者进程仍在时拒绝第二个写者',
  );
  assert.deepEqual(
    { acquired: unsupported.staleHolder.acquired, ownerAfterClose: unsupported.staleHolder.ownerAfterClose },
    { acquired: true, ownerAfterClose: false },
    '持有者进程已死时接管并清理残留记录',
  );
});
