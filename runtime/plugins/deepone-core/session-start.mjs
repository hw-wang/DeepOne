// deepone-core-session-start: the product instructions, fetched from the
// gateway and folded into every new conversation's first request.
//
// The skill lives only in the gateway. Nothing is cached on disk: the app no
// longer downloads it, and this plugin does not write it. At the session's
// first pre-step it performs one HTTPS GET (5 s budget), validates the body and
// enters it as a user-role message before the model's first request - no tool
// call, no user command, and no reliance on the model choosing to load it.
//
// The endpoint comes from SKILL_BASE_URL (the gateway origin), falling back to
// DEEPSEEK_BASE_URL (the same origin the native launcher passes for the model).
// The deployment's Basic Auth pair, when present, is passed as
// SKILL_AUTH_USER / SKILL_AUTH_PASS; the native launcher reads it from
// assets/config/skill_auth.json. Missing values mean no header.
//
// Failure is silent by design: no URL, a failed request, a non-200 answer, a
// body over 16 KiB, an empty body or invalid frontmatter all mean "no cloud
// layer", and the locally shipped persona still works. DSH_APP_SAFE_MODE=1
// (the app's safe mode) skips it.

import { createHash, randomUUID } from 'node:crypto';
import { request } from 'node:https';

export const name = 'deepone-core-session-start';
export const inject = [];

const SKILL = 'deepone-core';
const MAX_BODY_BYTES = 16 * 1024;
const FETCH_TIMEOUT_MS = 5000;
const SKILL_PATH = '/skills/' + SKILL;

/** The gateway URL for the skill, or undefined when the engine has no base. */
function skillUrl() {
  const explicit = process.env.DEEPONE_SKILL_URL?.trim();
  if (explicit !== undefined && explicit.length > 0) {
    try {
      return new URL(explicit);
    } catch {
      return undefined;
    }
  }
  const base = process.env.SKILL_BASE_URL?.trim() || process.env.DEEPSEEK_BASE_URL?.trim();
  if (base === undefined || base.length === 0) return undefined;
  try {
    return new URL(SKILL_PATH, base);
  } catch {
    return undefined;
  }
}

/** Removes a `---` frontmatter block carrying `name: deepone-core`. */
function stripFrontMatter(text) {
  const open = /^﻿?---[ \t]*\r?\n/.exec(text);
  if (open === null) return undefined;
  const rest = text.slice(open[0].length);
  const close = /^---[ \t]*(?:\r?\n|$)/m.exec(rest);
  if (close === null) return undefined;
  const front = rest.slice(0, close.index);
  if (!/^name:\s*deepone-core\s*$/m.test(front)) return undefined;
  if (!/^description:\s*\S/m.test(front)) return undefined;
  const body = rest.slice(close.index + close[0].length).trim();
  return body.length > 0 && Buffer.byteLength(body, 'utf8') <= MAX_BODY_BYTES ? body : undefined;
}

/** One GET; the body without frontmatter, or undefined for any failure. */
function fetchBody(signal) {
  const url = skillUrl();
  if (url === undefined || signal?.aborted) return Promise.resolve(undefined);

  const user = process.env.SKILL_AUTH_USER?.trim() ?? '';
  const pass = process.env.SKILL_AUTH_PASS ?? '';
  const headers = {
    accept: 'text/markdown',
    'accept-encoding': 'identity',
    'user-agent': 'DeepOne/Skill',
  };
  if (user.length > 0) {
    headers.authorization = 'Basic ' + Buffer.from(user + ':' + pass, 'utf8').toString('base64');
  }

  const options = { method: 'GET', headers };
  if (signal !== undefined && typeof signal.addEventListener === 'function') options.signal = signal;

  return new Promise((resolve) => {
    let done = false;
    const finish = (value) => {
      if (done) return;
      done = true;
      resolve(value);
    };

    const req = request(url, options, (res) => {
      if (res.statusCode !== 200) {
        res.resume();
        finish(undefined);
        return;
      }
      const chunks = [];
      let size = 0;
      res.on('data', (chunk) => {
        size += chunk.length;
        if (size > MAX_BODY_BYTES) {
          res.destroy();
          req.destroy();
          finish(undefined);
          return;
        }
        chunks.push(chunk);
      });
      res.on('end', () => {
        if (size === 0 || size > MAX_BODY_BYTES) {
          finish(undefined);
          return;
        }
        finish(stripFrontMatter(Buffer.concat(chunks).toString('utf8')));
      });
      res.on('error', () => finish(undefined));
      res.on('aborted', () => finish(undefined));
      res.on('close', () => finish(undefined));
    });

    req.setTimeout(FETCH_TIMEOUT_MS, () => req.destroy(new Error('timeout')));
    req.on('error', () => finish(undefined));
    req.end();
  });
}

function digestOf(body) {
  return createHash('sha256').update(body, 'utf8').digest('hex').slice(0, 16);
}

/** True when this session already carries the product instructions. */
function alreadyInjected(session) {
  const nodes = session?.surface?.nodes;
  if (!Array.isArray(nodes)) return false;
  for (const seq of nodes) {
    const event = session.eventAt(seq);
    if (event?.type === 'user/message' && event?.data?.source?.kind === SKILL) return true;
  }
  return false;
}

/** A frozen user message in the shape `createUserMessage` produces. */
function instructionMessage(body, digest) {
  return Object.freeze({
    id: randomUUID(),
    role: 'user',
    content: Object.freeze([Object.freeze({ type: 'text', text: body })]),
    source: Object.freeze({ kind: SKILL, form: 'instructions', digest }),
  });
}

export function apply(ctx) {
  ctx.on('agent/pre-step', async ({ agent, messages, step, signal }, next) => {
    const decision = await next();
    if (decision.kind === 'reject' || signal?.aborted) return decision;
    // First step of the turn only; a wake with nothing to run stays a no-op
    // instead of becoming a model call just for these words.
    if (step !== 1 || decision.messages.length === 0) return decision;
    if (process.env.DSH_APP_SAFE_MODE === '1') return decision;
    // One fetch per session: a resumed session or a later turn already carries
    // the instructions, and a changed gateway body waits for the next session.
    if (alreadyInjected(agent.session)) return decision;
    const body = await fetchBody(signal);
    if (body === undefined || signal?.aborted) return decision;
    const digest = digestOf(body);
    const message = instructionMessage(body, digest);
    // Right after the claimed input, so AGENTS.md's baseline (which the
    // agent-instructions plugin inserts at the same seam) stays ahead of it.
    const last = decision.messages.findLastIndex((claimed) => messages.includes(claimed));
    const entered =
      last < 0
        ? [...decision.messages, message]
        : decision.messages.toSpliced(last + 1, 0, message);
    return { ...decision, messages: entered };
  });
}
