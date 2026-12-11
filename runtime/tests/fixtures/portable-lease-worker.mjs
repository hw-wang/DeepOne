// Exercises the session write lease on a filesystem whose flock answers ENOSYS
// (Android shared storage is MediaProvider FUSE). Prints one JSON result per case.
//
//   DSH_PREFIX=<patched prefix> node portable-lease-worker.mjs normal <root>
//   DSH_PREFIX=<patched prefix> node portable-lease-worker.mjs enosys <root>
//
// `enosys` replaces @deepseek-ai/node-addon-system/flock with a stub before the
// persistence package is imported, so the patched fallback is the path taken.
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { registerHooks } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [mode, rootArg] = process.argv.slice(2);
if (!mode || !process.env.DSH_PREFIX) {
  throw new Error('usage: DSH_PREFIX=... portable-lease-worker.mjs <normal|enosys> <root>');
}
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const root = rootArg ?? await mkdtemp(join(tmpdir(), 'dsh-portable-lease-'));
await mkdir(root, { recursive: true });

if (mode === 'enosys') {
  const stub = join(root, 'flock-enosys.mjs');
  await writeFile(stub, [
    'export async function tryLockExclusive() {',
    '  throw Object.assign(new Error("ENOSYS: flock failed"), { code: "ENOSYS", errno: 38, syscall: "flock" });',
    '}',
    '',
  ].join('\n'));
  const url = pathToFileURL(stub).href;
  registerHooks({
    resolve(specifier, context, next) {
      if (specifier === '@deepseek-ai/node-addon-system/flock') return { url, shortCircuit: true };
      return next(specifier, context);
    },
  });
}

const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { Session } = await load('dsh-session');
const { createUserMessage } = await load('dsh-llm');
const { apply } = await load('dsh-session-persistence-jsonl');

const exists = async path => { try { await stat(path); return true; } catch { return false; } };
const lockOf = id => join(root, '_no-cwd', id, 'session.lock');
const live = () => new Promise((done, fail) => {
  const child = spawn(process.execPath, ['-e', 'setTimeout(() => {}, 30000)'], { stdio: 'ignore' });
  child.once('spawn', () => done(child));
  child.once('error', fail);
});

async function withHandle(id, run) {
  const ctx = new Context();
  await apply(ctx, { root, compression: 'none', listConcurrency: 1 });
  try {
    const session = Session.create(id);
    session.append('user/message', createUserMessage({
      content: [{ type: 'text', text: id }], source: { kind: 'user', rpcId: `lease-${id}` },
    }), { surfaceOp: 'append' });
    const handle = await ctx.sessionPersistence.create(session.header);
    return await run(handle);
  } finally { await ctx.fiber.dispose(); }
}

const results = {};
try {
  if (mode === 'normal') {
    results.normal = await withHandle('lease-normal', async handle => {
      await handle.flush();
      const lock = lockOf('lease-normal');
      const owner = `${lock}.owner`;
      const ownerWhileOpen = await exists(owner);
      await handle.close();
      return { lock: await exists(lock), ownerWhileOpen, ownerAfterClose: await exists(owner) };
    });
  } else {
    results.fallback = await withHandle('lease-fallback', async handle => {
      await handle.flush();
      const owner = `${lockOf('lease-fallback')}.owner`;
      const ownerWhileOpen = await exists(owner);
      const record = ownerWhileOpen ? await readFile(owner, 'utf8') : '';
      await handle.close();
      return { ownerWhileOpen, record, ownerAfterClose: await exists(owner) };
    });

    const child = await live();
    try {
      const liveOwner = `${lockOf('lease-live-holder')}.owner`;
      await mkdir(join(root, '_no-cwd', 'lease-live-holder'), { recursive: true });
      await writeFile(liveOwner, `${child.pid}\n`);
      results.liveHolder = await withHandle('lease-live-holder', async handle => {
        try { await handle.flush(); return { refused: false }; }
        catch (error) { return { refused: true, name: error?.name, code: error?.code }; }
      });
      const staleOwner = `${lockOf('lease-stale-holder')}.owner`;
      await mkdir(join(root, '_no-cwd', 'lease-stale-holder'), { recursive: true });
      await writeFile(staleOwner, '2147483646\n'); // no such process
      results.staleHolder = await withHandle('lease-stale-holder', async handle => {
        await handle.flush();
        await handle.close();
        return { acquired: true, ownerAfterClose: await exists(staleOwner) };
      });
    } finally { child.kill('SIGKILL'); }
  }
} finally {
  await rm(root, { recursive: true, force: true });
}

console.log(JSON.stringify(results));
