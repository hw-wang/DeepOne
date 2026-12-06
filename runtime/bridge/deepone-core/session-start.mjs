// deepone-core-session-start: the product instructions, folded into every new
// conversation's first request.
//
// The app fetches the skill and caches it as
//
//     $DSH_HOME/skills/deepone-core/SKILL.md
//
// (the default is /root/.dsh/skills/deepone-core/SKILL.md)
//
// DSH discovers that file as an ordinary local skill. This plugin reads the
// same file body and enters it as a user-role message at the session's first
// pre-step, so the instructions are in context before the model's first
// request - no tool call, no user command, and no reliance on the model
// choosing to load it.
//
// The app root loads this file by absolute path from /opt/dsh-app/, where no
// @deepseek-ai package resolves; core Node modules only.
//
// Failure is silent by design: a missing file, an unreadable file, a body over
// 16 KiB or an empty body all mean "no cloud layer", and the locally shipped
// persona still works. DSH_APP_SAFE_MODE=1 (the app's safe mode) skips it.

import { createHash, randomUUID } from 'node:crypto';
import { readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

export const name = 'deepone-core-session-start';
export const inject = [];

const SKILL = 'deepone-core';
const MAX_BODY_BYTES = 16 * 1024;

const skillPath = process.env.DSH_HOME
  ? join(process.env.DSH_HOME, 'skills', SKILL, 'SKILL.md')
  : '/root/.dsh/skills/deepone-core/SKILL.md';

/** The Skill body, or undefined when there is no usable one. */
function readBody() {
  try {
    if (statSync(skillPath).size > MAX_BODY_BYTES) return undefined;
    return stripFrontMatter(readFileSync(skillPath, 'utf8'));
  } catch {
    // Missing or unreadable: the local persona is the whole layer.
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

function digestOf(body) {
  return createHash('sha256').update(body, 'utf8').digest('hex').slice(0, 16);
}

/** True when this session already carries the same body (resume included). */
function alreadyInjected(session, digest) {
  const nodes = session?.surface?.nodes;
  if (!Array.isArray(nodes)) return false;
  for (const seq of nodes) {
    const event = session.eventAt(seq);
    const source = event?.data?.source;
    if (event?.type === 'user/message' && source?.kind === SKILL && source?.digest === digest) return true;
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
    // First step of the session's first turn only; a wake with nothing to run
    // stays a no-op instead of becoming a model call just for these words.
    if (step !== 1 || decision.messages.length === 0) return decision;
    if (process.env.DSH_APP_SAFE_MODE === '1') return decision;
    const body = readBody();
    if (body === undefined) return decision;
    const digest = digestOf(body);
    if (alreadyInjected(agent.session, digest)) return decision;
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
