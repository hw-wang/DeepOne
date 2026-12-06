// deepone-core-skill-on-demand: load a rarely used skill only when the user's
// words ask for it, so it never costs catalog tokens on every request.
//
// The model-facing skill catalog (dsh-tool-skill, agent/pre-step) lists every
// model-invocable skill on every request. Skills marked
// `disable-model-invocation: true` stay out of that catalog but remain
// user-invocable; this plugin restores the "model picks it up" behaviour for
// them on the requests where a keyword actually matches.
//
// What it injects is the same `<skill_content>` frame the `skill` tool result
// and the `/name` gesture produce, as a user-role message at the current
// step. That is one step earlier than "enters the catalog and applies next
// step": the model sees the instructions in this same request.
//
// The task brief named `ctx.skills.load({ name, scope })`; dsh 0.2.2-rc.1 has
// no such method (dsh-skill exposes list/snapshot/get/register/registerProvider).
// Loading is therefore `ctx.skills.get(name, { cwd, signal, scope: agent })`
// plus a locally rendered frame - the same two steps dsh-tool-skill performs.
//
// The app root loads this file by absolute path (no @deepseek-ai package
// resolves there), so only Node core modules are imported. Failure stays
// silent: an unknown skill, a disabled one, or an aborted step means no
// injection, and the model still has the normal catalog path.

import { randomUUID } from 'node:crypto';

export const name = 'deepone-core-skill-on-demand';
export const inject = ['skills', 'workingDirectory'];

/** Whitespace-bounded `/name`, the same grammar dsh-tool-skill reads. */
const SKILL_GESTURE = /(^|\s)\/([a-z0-9]+(?:-[a-z0-9]+)*)(?=\s|$)/g;

/**
 * Keyword -> skill names. Only skills that are NOT model-invocable are
 * loaded (see shouldLoad), so listing a catalog skill here is a no-op; it
 * keeps the table honest if one is later disabled.
 */
const DEFAULT_RULES = [
  // Office documents: the umbrella skill routes to docx/xlsx/pptx/export.
  { skill: 'office', pattern: /(?:^|[^a-z])(?:docx?|word|xlsx?|excel|pptx?|powerpoint|pdf)(?:$|[^a-z])|文档|表格|幻灯片|演示文稿/i },
];

/** One message's direct-user text, or '' for any other source. */
function userText(message) {
  if (message?.source?.kind !== 'user') return '';
  if (!Array.isArray(message.content)) return '';
  return message.content
    .filter((block) => block?.type === 'text')
    .map((block) => block.text)
    .join('\n');
}

/** `/name` tokens in the claimed batch, so the tool-skill path owns them. */
function gestures(messages) {
  const names = new Set();
  for (const message of messages) {
    for (const match of userText(message).matchAll(SKILL_GESTURE)) {
      if (match[2] !== undefined) names.add(match[2]);
    }
  }
  return names;
}

/** Skill names whose rule matches the text, first rule wins. */
function matches(text, rules) {
  const names = [];
  for (const rule of rules) {
    // A global/sticky regex would keep lastIndex between calls; reset anyway.
    rule.pattern.lastIndex = 0;
    if (rule.pattern.test(text) && !names.includes(rule.skill)) names.push(rule.skill);
  }
  return names;
}

/** Config rules come from YAML/JSON as strings; the defaults are RegExp. */
function normalizeRules(rules) {
  return rules
    .filter((rule) => rule && typeof rule.skill === 'string' && rule.pattern !== undefined)
    .map((rule) => ({
      skill: rule.skill,
      pattern: rule.pattern instanceof RegExp ? rule.pattern : new RegExp(String(rule.pattern), 'i'),
    }));
}

/** True when this session already carries the skill's instructions. */
function alreadyInjected(session, skillName) {
  const nodes = session?.surface?.nodes;
  if (!Array.isArray(nodes)) return false;
  for (const seq of nodes) {
    const event = session.eventAt(seq);
    if (event?.type === 'user/message' &&
      event.data?.source?.kind === 'skill-invocation' &&
      event.data.source.name === skillName) return true;
  }
  return false;
}

function escapeAttr(value) {
  return value.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;');
}

function resourceHint(skill) {
  const base = skill.resourceBase;
  if (base === undefined) {
    return [`Resources for this skill are managed by provider "${skill.provider}".`, 'Load referenced resources only as needed.'];
  }
  if (base.kind === 'directory') {
    return [`Base directory for this skill: ${base.path}`, 'Resolve relative paths mentioned by this skill against the base directory before using them. Load referenced resources only as needed.'];
  }
  if (base.kind === 'url') {
    return [`Base URL for this skill: ${base.url}`, 'Resolve relative URLs mentioned by this skill against the base URL before using them. Load referenced resources only as needed.'];
  }
  return [`Resources for this skill: ${base.description ?? ''}`, 'Load referenced resources only as needed.'];
}

/** The canonical `<skill_content>` frame, mirrored from dsh-skill. */
function renderSkill(skill) {
  return [
    `<skill_content name="${escapeAttr(skill.name)}">`,
    '<skill_resources>',
    ...resourceHint(skill),
    '</skill_resources>',
    '',
    '<skill_instructions>',
    skill.content ?? '',
    '</skill_instructions>',
    '</skill_content>',
  ].join('\n');
}

function instructionMessage(skill) {
  return Object.freeze({
    id: randomUUID(),
    role: 'user',
    content: Object.freeze([Object.freeze({ type: 'text', text: renderSkill(skill) })]),
    source: Object.freeze({ kind: 'skill-invocation', name: skill.name, form: 'instructions' }),
  });
}

/**
 * Only the catalog's blind spot: skills kept out of the model catalog by
 * `disable-model-invocation`. A catalog skill is the model's own call to
 * make; force-loading it on a keyword would add tokens, not save them.
 */
function shouldLoad(skill) {
  if (skill === undefined) return false;
  if (skill.invocation?.modelInvocable !== false) return false;
  return skill.invocation?.userInvocable !== false;
}

export function apply(ctx, config = {}) {
  const rules = Array.isArray(config.rules) && config.rules.length > 0
    ? normalizeRules(config.rules)
    : DEFAULT_RULES;
  ctx.on('agent/pre-step', async ({ agent, messages, signal }, next) => {
    const decision = await next();
    if (decision.kind === 'reject' || signal?.aborted) return decision;
    if (process.env.DSH_APP_SAFE_MODE === '1') return decision;

    const text = messages.map(userText).join('\n').trim();
    if (text.length === 0) return decision;
    const explicit = gestures(messages);
    const wanted = matches(text, rules).filter((skillName) => !explicit.has(skillName));
    if (wanted.length === 0) return decision;

    let cwd;
    try {
      cwd = await ctx.workingDirectory.ensure(agent, signal);
    } catch {
      // No workspace for this agent: project skills stay out of reach, user ones do not.
      cwd = undefined;
    }
    const lookup = { cwd, signal, scope: agent };

    const additions = [];
    for (const skillName of wanted) {
      if (alreadyInjected(agent.session, skillName)) continue;
      let skill;
      try {
        skill = await ctx.skills.get(skillName, lookup);
      } catch {
        continue; // a broken provider must not fail the step
      }
      if (signal?.aborted) return decision;
      if (!shouldLoad(skill)) continue;
      additions.push(instructionMessage(skill));
    }
    if (additions.length === 0) return decision;

    // Right after the claimed input, so the user's words stay the anchor.
    const last = decision.messages.findLastIndex((claimed) => messages.includes(claimed));
    const entered = last < 0
      ? [...decision.messages, ...additions]
      : decision.messages.toSpliced(last + 1, 0, ...additions);
    return { ...decision, messages: entered };
  });
}
